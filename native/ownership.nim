## Persistent bot ownership and owner-granted command delegation.
##
## Each record is keyed by the bot's stable native identity, so renames,
## respawns and restarts keep the same owner. Owners and delegates are real
## Minecraft player UUIDs supplied by the server, never names taken from chat
## text or speech recognition. Bots without a record keep the original open
## behavior where every player may give requests.
##
## Changes never write files on the calling (server) thread. Each change is
## queued; the host takes its whole-store write descriptor, performs the
## durable write elsewhere and reports the result with `complete`. Until then
## authority is the more restrictive of the durable and requested states, so
## revocations apply at once while grants wait for the confirmed write.

import
  std/[json, options, os, sequtils, strutils, tables, times],
  jsony

const
  Schema = 1
  MaxBots = 64
  MaxDelegates = 8
  MaxStoreBytes = 65_536
  MaxKnownPlayers = 256
  UuidLength = 36
  BotNameStemLength = 4
  BotNameSuffix = "farer"
  MaxBotNameCandidates = 32

type
  Authority* = enum
    auUnowned = "unowned"
    auOwner = "owner"
    auDelegate = "delegate"
    auNone = "none"

  Delegate* = object
    uuid*, name*, grantedBy*: string
    grantedAt*: int64

  BotOwner* = object
    identity*, botUuid*, ownerUuid*, ownerName*: string
    assignedAt*: int64
    revision*: int
    delegates*: seq[Delegate]

  ChangeOrigin* = enum
    coCommand = "command"
    coChat = "chat"

  ChangeResult* = object
    ok*: bool
    ## True while the change waits for its durable write; `message` then
    ## arrives later as a `Completion` with the same ticket.
    pending*: bool
    ticket*: int
    message*: string
    target*: string

  ReplyRoute* = object
    ## Where a completion message goes: the command source, or the bot's
    ## reply channel (`recipient` is empty for public chat).
    origin*: ChangeOrigin
    folk*, recipient*: string

  Completion* = object
    ticket*: int
    ok*: bool
    message*: string
    route*: ReplyRoute

  Provision* = object
    ## A player's own bot: `bot` is empty when they have none yet, `saved`
    ## is true once its assignment is durable, and `taken` means the
    ## requested name belongs to another player or bot.
    bot*: string
    saved*, taken*: bool
    ticket*: int
    message*: string

  PendingChange = object
    ticket: int
    identity: string
    after: BotOwner
    removed: bool
    message, failure: string
    route: ReplyRoute

  OwnershipDocument = object
    schema: int
    bots: Option[seq[BotOwner]]

  KnownPlayer = object
    uuid, name: string

  OwnershipSnapshot = object
    path: string
    store: OwnershipDocument
    players: seq[KnownPlayer]

  StoreWrite = object
    path, contents, ack: string

var
  storePath: string
  durable, projected: OrderedTable[string, BotOwner]
  pending: seq[PendingChange]
  inflight, nextTicket: int
  outbox: seq[string]
  knownPlayers: Table[string, tuple[uuid, name: string]]

proc validUuid*(value: string): bool =
  ## Accept only the canonical 36-character textual UUID form.
  if value.len != UuidLength: return false
  for i, c in value:
    if i in [8, 13, 18, 23]:
      if c != '-': return false
    elif c notin HexDigits: return false
  true

proc documentOf(records: OrderedTable[string, BotOwner]): OwnershipDocument =
  ## Serialize ownership records as the durable store document.
  OwnershipDocument(schema: Schema, bots: some(toSeq(records.values)))

proc document*(): JsonNode =
  ## The durable store document as last confirmed written.
  fromJson(toJson(documentOf(durable)), JsonNode)

proc parseRecords(document: OwnershipDocument): OrderedTable[string, BotOwner] =
  ## Validate a complete store; any malformed record rejects the whole document.
  if document.schema != Schema or document.bots.isNone or document.bots.get.len > MaxBots:
    raise newException(ValueError, "ownership store is unreadable")
  for record in document.bots.get:
    if record.identity.len notin 1..64 or not validUuid(record.ownerUuid) or
        (record.botUuid != "" and not validUuid(record.botUuid)) or record.delegates.len > MaxDelegates:
      raise newException(ValueError, "ownership record is unreadable")
    for delegate in record.delegates:
      if not validUuid(delegate.uuid) or delegate.uuid == record.ownerUuid:
        raise newException(ValueError, "ownership delegate is unreadable")
    if result.hasKey(record.identity): raise newException(ValueError, "duplicate ownership record")
    result[record.identity] = record

proc apply(records: var OrderedTable[string, BotOwner], change: PendingChange) =
  ## Replace or remove one bot's record.
  if change.removed: records.del(change.identity)
  else: records[change.identity] = change.after

proc load*(directory: string) =
  ## Load ownership from `<directory>/ownership.json` once at startup; an
  ## empty directory keeps the store in memory only (tests). Unreadable
  ## stores raise instead of silently dropping every owner.
  durable.clear()
  projected.clear()
  pending.setLen(0)
  outbox.setLen(0)
  inflight = 0
  storePath = if directory == "": "" else: directory / "ownership.json"
  if storePath == "" or not fileExists(storePath): return
  if getFileSize(storePath) > MaxStoreBytes: raise newException(ValueError, "ownership store exceeds its size limit")
  durable = parseRecords(fromJson(readFile(storePath), OwnershipDocument))
  projected = durable

proc quiescent*(): bool =
  ## True when no ownership change is waiting for its durable write.
  pending.len == 0

proc exportState*(): JsonNode =
  ## Snapshot ownership and known player identities for native reload. Reload
  ## waits for `quiescent`, so only durable records are carried across.
  if pending.len > 0: raise newException(ValueError, "an ownership change is still being saved")
  var snapshot = OwnershipSnapshot(path: storePath, store: documentOf(durable))
  for player in knownPlayers.values:
    snapshot.players.add KnownPlayer(uuid: player.uuid, name: player.name)
  fromJson(toJson(snapshot), JsonNode)

proc importState*(node: JsonNode) =
  ## Restore a snapshot taken by `exportState`.
  let snapshot = fromJson($node, OwnershipSnapshot)
  storePath = snapshot.path
  durable = parseRecords(snapshot.store)
  projected = durable
  pending.setLen(0)
  outbox.setLen(0)
  inflight = 0
  knownPlayers.clear()
  for player in snapshot.players:
    knownPlayers[player.name.toLowerAscii] = (player.uuid, player.name)

proc reset*() =
  ## Forget in-memory state; durable records stay on disk.
  durable.clear()
  projected.clear()
  pending.setLen(0)
  outbox.setLen(0)
  inflight = 0
  knownPlayers.clear()
  storePath = ""

proc notePlayer*(uuid, name: string) =
  ## Remember an authenticated player's current name for delegation lookups.
  if not validUuid(uuid) or name.len notin 1..16: return
  for key, player in knownPlayers.pairs:
    if player.uuid == uuid and key != name.toLowerAscii:
      knownPlayers.del(key)
      break
  if knownPlayers.len >= MaxKnownPlayers and not knownPlayers.hasKey(name.toLowerAscii): return
  knownPlayers[name.toLowerAscii] = (uuid, name)

proc record*(identity: string): BotOwner =
  ## The requested ownership record for a bot, or an empty record when unowned.
  projected.getOrDefault(identity)

proc owned*(identity: string): bool =
  ## True when the bot has, or is being given, an owner.
  projected.hasKey(identity)

proc ownedBots*(): seq[string] =
  ## Stable identities of every owned bot, in assignment order.
  for identity in projected.keys: result.add identity

proc classify(records: OrderedTable[string, BotOwner], identity, actor: string): Authority =
  ## Classify an actor against one view of the store.
  if not records.hasKey(identity): return auUnowned
  let record = records[identity]
  if not validUuid(actor): return auNone
  if actor == record.ownerUuid: return auOwner
  for delegate in record.delegates:
    if delegate.uuid == actor: return auDelegate
  auNone

proc rank(level: Authority): int =
  ## Order authorities from most to least restrictive for unsaved changes.
  case level
  of auNone: 0
  of auDelegate: 1
  of auUnowned: 2
  of auOwner: 3

proc authority*(identity, actor: string): Authority =
  ## Classify an authenticated actor UUID for one bot. An empty or malformed
  ## actor has no authority over an owned bot. While a change is unsaved the
  ## more restrictive of the durable and requested classifications applies.
  let saved = classify(durable, identity, actor)
  let requested = classify(projected, identity, actor)
  if rank(requested) < rank(saved): requested else: saved

proc ownedBot*(ownerUuid: string): string =
  ## The bot a player effectively owns, or an empty string.
  for record in projected.values:
    if record.ownerUuid == ownerUuid and authority(record.identity, ownerUuid) == auOwner:
      return record.identity

proc dispatch() =
  ## Hand the oldest unsaved change to the host as one whole-store write.
  if inflight != 0 or pending.len == 0 or storePath == "": return
  # Each change was size-checked against exactly this state when queued.
  var next = durable
  next.apply(pending[0])
  inflight = pending[0].ticket
  outbox.add toJson(StoreWrite(path: storePath, contents: toJson(documentOf(next)), ack: "ownership:" & $inflight))

proc enqueue(change: var PendingChange): ChangeResult =
  ## Record a validated change. Memory-only stores commit at once.
  if storePath == "":
    durable.apply(change)
    projected.apply(change)
    return ChangeResult(ok: true, message: change.message)
  inc nextTicket
  change.ticket = nextTicket
  var next = durable
  for queued in pending: next.apply(queued)
  next.apply(change)
  if toJson(documentOf(next)).len > MaxStoreBytes: return ChangeResult(message: "The ownership store is full.")
  projected = next
  pending.add change
  dispatch()
  ChangeResult(ok: true, pending: true, ticket: change.ticket)

proc pendingWrites*(): int =
  ## Number of durable writes waiting for the host to take them.
  outbox.len

proc takeWrite*(): string =
  ## Take the next `{"path","contents","ack"}` write descriptor.
  if outbox.len > 0:
    result = outbox[0]
    outbox.delete(0)

proc complete*(ack: string, ok: bool, error = ""): seq[Completion] =
  ## Apply the result of the write identified by `ack`. A failure discards
  ## that change and every change queued after it, because those were
  ## validated against a state that never became durable.
  if pending.len == 0 or ack != "ownership:" & $inflight or pending[0].ticket != inflight:
    raise newException(ValueError, "unexpected ownership write acknowledgement " & ack)
  inflight = 0
  if ok:
    durable.apply(pending[0])
    result.add Completion(ticket: pending[0].ticket, ok: true, message: pending[0].message, route: pending[0].route)
    pending.delete(0)
  else:
    for change in pending:
      result.add Completion(ticket: change.ticket, message: change.failure, route: change.route)
    pending.setLen(0)
    projected = durable
  dispatch()

proc assign*(identity, botUuid, ownerUuid, ownerName: string, route = ReplyRoute()): ChangeResult =
  ## Administratively assign an unowned bot to a player. One bot per player.
  if identity.len notin 1..64: return ChangeResult(message: "That bot name is invalid.")
  if not validUuid(ownerUuid) or (botUuid != "" and not validUuid(botUuid)):
    return ChangeResult(message: "That player identity is invalid.")
  for record in projected.values:
    if record.ownerUuid == ownerUuid and record.identity != identity:
      return ChangeResult(message: ownerName & " already owns " & record.identity & ".")
  if projected.hasKey(identity):
    if projected[identity].ownerUuid == ownerUuid and not pending.anyIt(it.identity == identity):
      return ChangeResult(ok: true, message: identity & " already belongs to " & ownerName & ".")
    return ChangeResult(message: identity & " already belongs to " & projected[identity].ownerName &
      ". Clear its owner first.")
  if projected.len >= MaxBots: return ChangeResult(message: "The ownership store is full.")
  notePlayer(ownerUuid, ownerName)
  var change = PendingChange(identity: identity, route: route,
    after: BotOwner(identity: identity, botUuid: botUuid, ownerUuid: ownerUuid,
      ownerName: ownerName, assignedAt: getTime().toUnix, revision: 1),
    message: identity & " now belongs to " & ownerName & ".",
    failure: "Couldn't save that ownership change, so " & identity & " still has no owner.")
  result = enqueue(change)
  result.target = ownerUuid

proc botNameCandidates*(playerName: string): seq[string] =
  ## Default names for a player's own bot, in preference order: the first
  ## four name characters plus "farer" (Treeform gets Treefarer), then
  ## numbered alternatives (Treefarer2, Treefarer3, ...) for collisions.
  var stem = ""
  for c in playerName:
    if c in IdentChars and stem.len < BotNameStemLength: stem.add c
  if stem.len == 0: stem = "Way"
  stem[0] = stem[0].toUpperAscii
  result.add stem & BotNameSuffix
  for n in 2..MaxBotNameCandidates: result.add stem & BotNameSuffix & $n

proc ownerBot*(ownerUuid: string): tuple[identity: string, saved: bool] =
  ## The bot recorded for an owner, including an assignment still being
  ## saved; `saved` is true once that assignment is durable.
  for record in projected.values:
    if record.ownerUuid == ownerUuid:
      let saved = durable.getOrDefault(record.identity).ownerUuid == ownerUuid
      return (record.identity, saved)

proc nameTaken(identity: string): bool =
  ## True when a known player or any recorded bot already uses the name,
  ## ignoring case as Minecraft does.
  let key = identity.toLowerAscii
  if knownPlayers.hasKey(key): return true
  for record in projected.values:
    if record.identity.toLowerAscii == key: return true
  for record in durable.values:
    if record.identity.toLowerAscii == key: return true

proc provision*(ownerUuid, ownerName, identity, botUuid: string): Provision =
  ## Give an authenticated player one bot of their own. A player who owns a
  ## bot, or whose assignment is still being saved, keeps it, so repeated
  ## joins never add another. Otherwise `identity` is assigned unless a known
  ## player or recorded bot uses that name; an empty `identity` only reports
  ## the existing bot. The host must confirm that no saved player data or
  ## memory already uses `identity` before offering it.
  if not validUuid(ownerUuid): return Provision(message: "That player identity is invalid.")
  let existing = ownerBot(ownerUuid)
  if existing.identity != "": return Provision(bot: existing.identity, saved: existing.saved)
  if identity == "": return
  if identity.len notin 1..16 or not identity.allCharsInSet(IdentChars) or nameTaken(identity):
    return Provision(taken: true, message: identity & " is already taken.")
  let change = assign(identity, botUuid, ownerUuid, ownerName)
  if not change.ok: return Provision(message: change.message)
  Provision(bot: identity, saved: not change.pending, ticket: change.ticket, message: change.message)

proc clear*(identity: string, route = ReplyRoute()): ChangeResult =
  ## Administratively remove a bot's owner and all delegations.
  if not projected.hasKey(identity): return ChangeResult(message: identity & " has no owner.")
  var change = PendingChange(identity: identity, removed: true, route: route,
    message: identity & " no longer has an owner.",
    failure: "Couldn't save that ownership change, so " & identity & " keeps its owner.")
  enqueue(change)

proc resolvePlayer(record: BotOwner, name: string): tuple[uuid, name: string] =
  ## Resolve a spoken or typed player name to a server-authenticated UUID.
  let key = name.strip.toLowerAscii
  for delegate in record.delegates:
    if delegate.name.toLowerAscii == key: return (delegate.uuid, delegate.name)
  knownPlayers.getOrDefault(key)

proc grant*(identity, actor, targetName: string, route = ReplyRoute()): ChangeResult =
  ## Let the owner allow another known player to give this bot requests. The
  ## grant takes effect once its durable write is confirmed.
  if not projected.hasKey(identity): return ChangeResult(message: "I don't have an owner, so anyone can already ask me for help.")
  var record = projected[identity]
  if authority(identity, actor) != auOwner:
    return ChangeResult(message: "Only " & record.ownerName & " can change who gives me tasks.")
  let target = record.resolvePlayer(targetName)
  if target.uuid == "":
    return ChangeResult(message: "I don't know a player named " & targetName.strip & " yet. They need to be online first.")
  if target.uuid == record.ownerUuid: return ChangeResult(message: "You already own me.", target: target.uuid)
  for delegate in record.delegates:
    if delegate.uuid == target.uuid:
      return ChangeResult(ok: true, message: "I already take tasks from " & target.name & ".", target: target.uuid)
  if record.delegates.len >= MaxDelegates:
    return ChangeResult(message: "I can't take tasks from more players; remove someone first.")
  record.delegates.add Delegate(uuid: target.uuid, name: target.name, grantedBy: actor, grantedAt: getTime().toUnix)
  inc record.revision
  var change = PendingChange(identity: identity, after: record, route: route,
    message: "Okay, I'll take tasks from " & target.name & " too.",
    failure: "I couldn't save that, so I'm still not taking tasks from " & target.name & ". Please ask again.")
  result = enqueue(change)
  result.target = target.uuid

proc revoke*(identity, actor, targetName: string, route = ReplyRoute()): ChangeResult =
  ## Let the owner stop accepting requests from a delegate. The delegate loses
  ## authority immediately; a failed write restores the saved permission.
  if not projected.hasKey(identity): return ChangeResult(message: "I don't have an owner, so there is nobody to remove.")
  var record = projected[identity]
  if authority(identity, actor) != auOwner:
    return ChangeResult(message: "Only " & record.ownerName & " can change who gives me tasks.")
  let target = record.resolvePlayer(targetName)
  var index = -1
  for i, delegate in record.delegates:
    if delegate.uuid == target.uuid and target.uuid != "": index = i
  if index < 0:
    return ChangeResult(ok: true, message: "I wasn't taking tasks from " & targetName.strip & ".", target: target.uuid)
  let name = record.delegates[index].name
  record.delegates.delete(index)
  inc record.revision
  var change = PendingChange(identity: identity, after: record, route: route,
    message: "Okay, I'll stop taking tasks from " & name & ".",
    failure: "I couldn't save that, so " & name & " can still give me tasks. Please ask again.")
  result = enqueue(change)
  result.target = target.uuid

proc voiceTarget*(player, bot: string): tuple[bot, message: string] =
  ## Choose the bot an authenticated player may pair voice with: their own
  ## bot when `bot` is empty, otherwise the named bot if they own it or its
  ## owner allows them. Unowned bots stay text-only. `bot` is empty on refusal.
  var target = bot
  if target == "":
    target = ownedBot(player)
    if target == "":
      return ("", "You don't own a Wayfolk bot. To talk to a bot whose owner allows you, " &
        "add its name: /wayfolk pair <code> <bot>.")
  case authority(target, player)
  of auOwner, auDelegate: (target, "")
  of auUnowned: ("", target & " has no owner yet. A server operator can assign one with /wayfolk owner.")
  of auNone: ("", target & " takes tasks only from " & record(target).ownerName & " and the players they allow.")
