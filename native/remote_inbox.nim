## Pure inbox, authority and capability rules for the persistent remote
## controller. The serve loop persists typed state atomically before acting.
import
  std/[options, sets, strutils],
  jsony,
  game_actions

type
  InboxMessage* = object
    id*: int64
    sender*, actor*, authority*, text*, recipient*, session*: string

  Absorbed* = object
    fresh*: seq[InboxMessage]
    established*: bool   ## this GET only set the high water mark
    overflow*: bool      ## messages after the cursor were lost by the server

  InboxWireEntry* = object
    id*: int64
    actor*, authority*, recipient*: string
    sender*, text*: Option[string]

  InboxCursor* = object
    session*: string
    cursor*: int64
    established*: bool

  ConversationLine* = object
    recipient*, line*: string

const
  MaxHistory* = 32          ## bounded conversation lines kept off-server
  MaxLine* = 256
  MaxSay* = 200
  MaxCraftOutputs* = 4
  MaxCraftCount* = 64
  Authorities* = ["unowned", "owner", "delegate", "none"]
  ControlWords = ["stop", "stay", "cancel"]
  WoodLogs* = ["oak_log", "spruce_log", "birch_log", "jungle_log", "acacia_log",
    "dark_oak_log", "mangrove_log", "cherry_log"]

proc absorb*(inbox: var InboxCursor, session: string, entries: openArray[InboxWireEntry]): Absorbed =
  ## Advance the durable cursor without replaying chat from a new session.
  var
    highest = 0'i64
    lowest = int64.high
    messages: seq[InboxMessage]
  for entry in entries:
    if entry.id <= 0 or entry.actor == "" or entry.authority notin Authorities or
        entry.text.isNone or entry.sender.isNone: continue
    messages.add InboxMessage(id: entry.id, sender: entry.sender.get, actor: entry.actor,
      authority: entry.authority, text: entry.text.get, recipient: entry.recipient, session: session)
    highest = max(highest, entry.id)
    lowest = min(lowest, entry.id)
  if inbox.session != session or not inbox.established:
    inbox = InboxCursor(session: session, cursor: highest, established: true)
    result.established = true
    return
  let cursor = inbox.cursor
  result.overflow = messages.len > 0 and lowest > cursor + 1
  for m in messages:
    if m.id > cursor: result.fresh.add m
  if highest > cursor: inbox.cursor = highest

proc control*(text: string): string =
  ## Exact stop/stay/cancel request, else "".
  let word = text.strip.toLowerAscii.strip(chars = {'!', '.', ' '})
  if word in ControlWords: word else: ""

proc mayStop*(jobActor: string, m: InboxMessage): bool =
  ## Only the job's own actor or the current owner may stop it.
  m.authority != "none" and (m.actor == jobActor or m.authority == "owner")

proc mayCommand*(m: InboxMessage): bool =
  ## Authority to start new physical work.
  m.authority in ["unowned", "owner", "delegate"]

proc conversation*(history: seq[ConversationLine], recipient: string): seq[string] =
  ## Return only conversation lines belonging to this exact reply route.
  for entry in history:
    if entry.recipient == recipient: result.add entry.line

proc remember*(history: var seq[ConversationLine], recipient, line: string) =
  ## Keep bounded history without mixing private and public reply routes.
  history.add ConversationLine(recipient: recipient, line: line[0 ..< min(line.len, MaxLine)])
  while history.len > MaxHistory: history.delete(0)

proc ordinaryItem*(item: string): bool =
  ## Check the short registry spelling used by the remote controller's skill calls.
  item.len in 1..64 and item.allCharsInSet({'a'..'z', '0'..'9', '_'}) and
    not item.startsWith('_') and not item.endsWith('_')

proc itemPlan(details: ActionArguments, skill: string): tuple[lua: string, accepted, rejected: seq[string]] =
  ## Do not submit a subset when any requested output is invalid.
  var seen: HashSet[string]
  if details.malformed != 0: return
  for entry in details.items:
    let item = entry.item.toLowerAscii
    let count = entry.count
    if not item.ordinaryItem or count notin 1..MaxCraftCount or item in seen or
        result.accepted.len >= MaxCraftOutputs:
      result.rejected.add item
      continue
    seen.incl item
    result.accepted.add item
    let destination = if skill == "craft" and details.name != "": ", " & toJson(details.name) else: ""
    result.lua.add skill & "(" & toJson(item) & ", " & $count & destination & ")\n"
  if result.rejected.len > 0:
    result.lua = ""

proc craftPlan*(details: ActionArguments): tuple[lua: string, accepted, rejected: seq[string]] =
  ## Compose the approved craft calls while preserving every requested output.
  itemPlan(details, "craft")

proc minePlan*(details: ActionArguments): string =
  ## Compose the existing implicit mining calls without substituting a stated site.
  if details.name != "": return ""
  itemPlan(details, "mine").lua

proc structurePlan*(details: ActionArguments): string =
  ## Compose the approved structure geometry and material for the server executor.
  if details.structure.isNone or details.items.len != 1 or details.malformed != 0 or details.name != "":
    return ""
  let spec = details.structure.get
  let (shape, width, height, depth) = (spec.shape, spec.width, spec.height, spec.depth)
  if shape notin ["pyramid", "wall", "platform"]: return ""
  let material = details.items[0].item
  if not material.ordinaryItem or width notin 1..9 or height notin 1..5 or depth notin 1..9: return ""
  "build_structure(" & toJson(shape) & ", " & $width & ", " & $height & ", " & $depth & ", " & toJson(material) & ")"

proc woodPlan*(details: ActionArguments): string =
  ## Compose the exact wood request and preserve its optional chest label.
  if details.items.len != 1 or details.malformed != 0: return ""
  let item = details.items[0].item
  let count = details.items[0].count
  if item notin WoodLogs or count notin 1..MaxCraftCount: return ""
  let destination = if details.name == "": "" else: ", " & toJson(details.name)
  "gather_wood(" & toJson(item[0..^5]) & ", " & $count & destination & ")"

proc sayPlan*(text: string): string =
  ## Quote one short Minecraft chat line. The server chooses the route.
  var line = text.replace('\n', ' ').replace('\r', ' ').strip
  if line.find({'\x00'..'\x1f', '\x7f'}) >= 0 or line.startsWith("/"): return ""
  if line.len > MaxSay: line = line[0 ..< MaxSay]
  if line == "": return ""
  "say(" & toJson(line) & ")"

proc eventHeader*(session, id: string): string =
  ## Build a cursor-specific event identity for reconnect and duplicate detection.
  session & ":" & id
