## Runs each folk's Lua policy once per server tick against the shared
## buffers. Lua can read the snapshot and set the folk's inputs, nothing else.

import
  std/[base64, hashes, json, locks, math, monotimes, os, sequtils, sets, strutils, tables, times],
  bridge, lua53, decide, navigation, boundedjson, chattools, observations, ownership, memories, remoteplan
from folks import nil

const
  SaveMemoryEveryTicks = 100
  MaxQueryRadius = 24
  ManagedBuildingIds = ["home", "storage_shed", "workshop", "bulk_store"]
  BuildingEditsKey = "building_edits"
  BuildingEditActions = ["break", "place"]
  MaxBuildingEdits = 128
  MaxBuildingEditActors = 8
  PlayerUuidLength = 36
  EyeHeight = 1.62
  DefaultFiles = [
    ("lib.lua", staticRead("lua/lib.lua")),
    ("skills.lua", staticRead("lua/skills.lua")),
    ("build.lua", staticRead("lua/build.lua")),
    ("policy.lua", staticRead("lua/policy.lua"))
  ]
  StorageModules = [
    ("storage_consolidation.lua", staticRead("lua/storage_consolidation.lua")),
    ("storage_turns.lua", staticRead("lua/storage_turns.lua"))
  ]

type
  EventKind = enum
    ekChat, ekDecision, ekQuery

  Event = object
    kind: EventKind
    senderId: int32
    sender, text, key, choice, recipient, actor: string
    queryId: int
    results, agentEvidence: string
    agentQueuedAt: int64

  Action = object
    forward, strafe, yaw, pitch: float32
    jump, sprint, sneak, mine, use, deposit, withdraw, craft: bool
    selectSlot, swapFrom, swapTo: int8
    depositItem, withdrawItem, craftItem: int32

  QueryReq* = object
    id*: int
    folk*, kind*, name*: string
    radius*: int

  Folk = ref object
    name: string
    entityId: int32
    L: PState
    events: seq[Event]
    pending: seq[string]
    lastError: string
    action: Action
    slot: int
    policyOverride: string
    memory: JsonNode
    memoryDirty: bool
    staging: bool
    activeChat: Event
    inChat: bool
    agentEvidence: string
    agentQueuedAt: int64
    actionCalls: seq[ToolRequest]
    actionMessages: seq[string]
    handlingAction: bool
    decisionChats: Table[string, Event]
    remoteLease: string
    invHash, dropsHash, playersHash: Hash
    snapshotAt: uint64
    exactQuery: int
    exactAnsweredAt: uint64
    exactReply: JsonNode

var
  luaDir: string
  folkByName: OrderedTable[string, Folk]
  despawnedMemory: Table[string, JsonNode]
  playerNames: Table[int32, string]
  publicRecipients: Table[string, seq[string]]
  blockNames, itemNames: seq[string]
  blockIds, itemIds: Table[string, int32]
  queries: seq[QueryReq]
  nextQueryId = 1
  eventLock: Lock
  logs: Channel[string]
  cur: Folk
  world: Buffer
  tickNow: int64
  snapshotSerial: uint64
  ticksSinceSave: int
  lastPlayerCount: int
  profile: array[5, int64]
  profileTicks: int
  activeBundle, candidateBundle: JsonNode
  staged: OrderedTable[string, PState]
  generation* = 1
  checkpointRequested: bool
  outstanding: Table[int, string]
  writes: seq[string]
  importQueue: seq[JsonNode]
  restoredWorld: seq[byte]
  logsOpen: bool
  chatObservations: seq[Observation]
  chatQueryIds: Table[int, tuple[observation: Observation, index: int]]
  devResults: Table[int, string]
  devSequence: int

const
  ProfileEveryTicks = 1200
  ProfileNames = ["poll", "reload", "snapshot", "events", "update"]

template timed(phase: int, body: untyped) =
  let t0 = getMonoTime()
  body
  profile[phase] += (getMonoTime() - t0).inNanoseconds

initLock(eventLock)

proc log*(line: string) =
  if not logsOpen:
    logs.open()
    logsOpen = true
  logs.send(line)

proc pendingLogs*(): int =
  if logsOpen: logs.peek() else: 0

proc takeLog*(): string =
  if not logsOpen: return ""
  let (ok, line) = logs.tryRecv()
  if ok: line else: ""

proc fail(folk: Folk, msg: string) =
  ## Logs a policy error once until it changes.
  if msg != folk.lastError:
    folk.lastError = msg
    log(folk.name & ": " & msg)

proc setNames*(kind: int, names: string) =
  ## Registry names by numeric id: kind 0 = blocks, 1 = items.
  var list = names.split('\n')
  var ids: Table[string, int32]
  for i, name in list:
    ids[name] = i.int32
    ids[name.replace("minecraft:", "")] = i.int32
  if kind == 0:
    blockNames = list
    blockIds = ids
  else:
    itemNames = list
    itemIds = ids

proc shortName(names: seq[string], id: int32): string =
  if id >= 0 and id < names.len:
    names[id].replace("minecraft:", "")
  else:
    ""

# --- Lua <-> JSON (memory) --------------------------------------------------

proc absIndex(L: PState, idx: cint): cint =
  if idx < 0: L.gettop() + idx + 1 else: idx

proc toJsonValue(L: PState, idx: cint, depth: int, nodes: var int,
    visiting: var HashSet[pointer]): JsonNode =
  let idx = L.absIndex(idx)
  inc nodes
  if nodes > 4096 or depth > 16:
    raise newException(ValueError, "memory exceeds depth or node limit")
  case L.kind(idx)
  of TBOOLEAN: newJBool(L.toBool(idx))
  of TNUMBER:
    let n = L.toNumber(idx)
    if classify(n) in {fcNan, fcInf, fcNegInf}:
      raise newException(ValueError, "memory numbers must be finite")
    if n == floor(n) and abs(n) < 1e15: newJInt(n.int) else: newJFloat(n)
  of TSTRING: newJString(L.toString(idx))
  of TTABLE:
    let identity = L.toPointer(idx)
    if identity in visiting:
      raise newException(ValueError, "memory cannot contain cycles")
    visiting.incl identity
    defer: visiting.excl identity
    var arr: Table[int, JsonNode]
    var obj = newJObject()
    L.pushnil()
    while L.next(idx) != 0:
      let v = L.toJsonValue(-1, depth + 1, nodes, visiting)
      if L.kind(-2) == TNUMBER:
        let key = L.toInt(-2)
        if key notin 1'i64 .. 4096'i64:
          raise newException(ValueError, "memory array keys must be consecutive positive integers")
        arr[key.int] = v
      elif L.kind(-2) == TSTRING:
        obj[L.toString(-2)] = v
      else:
        raise newException(ValueError, "memory keys must be strings or array indices")
      L.pop()
    if obj.len == 0 and arr.len > 0:
      var j = newJArray()
      for i in 1 .. arr.len:
        if i notin arr:
          raise newException(ValueError, "memory array contains holes")
        j.add arr[i]
      j
    else:
      if arr.len > 0:
        raise newException(ValueError, "memory cannot mix array and object keys")
      obj
  of TNIL: newJNull()
  else: raise newException(ValueError, "memory contains an unsupported value")

proc toJson(L: PState, idx: cint): JsonNode =
  var nodes: int
  var visiting: HashSet[pointer]
  let top = L.gettop()
  try:
    result = L.toJsonValue(idx, 2, nodes, visiting)
  finally:
    L.settop(top)

proc memoryPath(name: string): string =
  if name.len notin 1 .. 64 or name.anyIt(it notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}):
    raise newException(ValueError, "invalid folk name for persistent memory")
  luaDir.parentDir / "memory" / (name & ".json")

proc memoryDocument(text: string): JsonNode =
  result = parseBoundedJson(text, 65_536, 16, 4096)
  if result.kind != JObject:
    raise newException(ValueError, "persistent memory must be an object")

proc loadMemory(folk: Folk) =
  ## Prefer the latest in-session state while its durable write may be in flight.
  folk.memory = newJObject()
  if luaDir == "":
    return
  if despawnedMemory.hasKey(folk.name):
    folk.memory=despawnedMemory[folk.name].copy()
    despawnedMemory.del(folk.name)
    folk.memoryDirty=true
    return
  let path = memoryPath(folk.name)
  for candidate in [path, path & ".previous"]:
    if not fileExists(candidate): continue
    try:
      if getFileSize(candidate) > 65_536:
        raise newException(ValueError, "persistent memory exceeds 64 KiB limit")
      folk.memory = memoryDocument(readFile(candidate))
      folk.memoryDirty = candidate != path
      return
    except CatchableError as e:
      log(folk.name & ": invalid memory record: " & e.msg)

proc saveMemory(folk: Folk) =
  if luaDir == "" or not folk.memoryDirty:
    return
  writes.add $(%*{"path": memoryPath(folk.name), "contents": $folk.memory})
  folk.memoryDirty = false

proc pendingWrites*(): int = writes.len
proc takeWrite*(): string =
  if writes.len > 0:
    result = writes[0]
    writes.delete(0)
    if writes.len == 0: writes = @[]

# --- Lua API ---------------------------------------------------------------

proc folkF64(offset: int): float64 =
  world.read[:float64](cur.slot + offset)

proc luaMove(L: PState): cint {.cdecl.} =
  cur.action.forward = clamp(L.toNumber(1), -1, 1).float32
  cur.action.strafe = clamp(L.toNumber(2), -1, 1).float32

proc luaLook(L: PState): cint {.cdecl.} =
  cur.action.yaw = (L.toNumber(1, cur.action.yaw) mod 360).float32
  cur.action.pitch = clamp(L.toNumber(2, cur.action.pitch), -90, 90).float32

proc luaLookAt(L: PState): cint {.cdecl.} =
  let eyeHeight = if L.kind(4) <= TNIL: EyeHeight else: L.coordinateNumber(4)
  if eyeHeight < 0.5 or eyeHeight > 2:
    raise newException(ValueError, "eye height is outside player bounds")
  let
    dx = L.coordinateNumber(1) - folkF64(FolkPosX)
    dy = L.coordinateNumber(2) - (folkF64(FolkPosY) + eyeHeight)
    dz = L.coordinateNumber(3) - folkF64(FolkPosZ)
  cur.action.yaw = radToDeg(arctan2(-dx, dz)).float32
  cur.action.pitch = (-radToDeg(arctan2(dy, sqrt(dx * dx + dz * dz)))).float32

proc onArg(L: PState): bool =
  L.kind(1) <= TNIL or L.toBool(1)

proc luaJump(L: PState): cint {.cdecl.} =
  cur.action.jump = true

proc luaSprint(L: PState): cint {.cdecl.} =
  cur.action.sprint = L.onArg()

proc luaSneak(L: PState): cint {.cdecl.} =
  cur.action.sneak = L.onArg()

proc luaMine(L: PState): cint {.cdecl.} =
  cur.action.mine = L.onArg()

proc luaUse(L: PState): cint {.cdecl.} =
  cur.action.use = true

proc luaSelectSlot(L: PState): cint {.cdecl.} =
  cur.action.selectSlot = int8(clamp(L.toInt(1), 0, 8))

proc luaDeposit(L: PState): cint {.cdecl.} =
  ## deposit(itemName?) -> false if the item name is unknown.
  var item = 0'i32
  if L.kind(1) == TSTRING:
    item = itemIds.getOrDefault(L.toString(1), -1)
    if item < 0:
      L.pushbool(false)
      return 1
  cur.action.deposit = true
  cur.action.depositItem = item
  L.pushbool(true)
  1

proc luaWithdraw(L: PState): cint {.cdecl.} =
  ## withdraw(itemName?) -> false if the item name is unknown.
  var item = 0'i32
  if L.kind(1) == TSTRING:
    item = itemIds.getOrDefault(L.toString(1), -1)
    if item < 0:
      L.pushbool(false)
      return 1
  cur.action.withdraw = true
  cur.action.withdrawItem = item
  L.pushbool(true)
  1

proc luaCraft(L: PState): cint {.cdecl.} =
  ## craft(itemName) -> false if the item name is unknown. Crafts one batch
  ## if a recipe fits the inventory (3x3 recipes need a crafting table in
  ## reach); check the inventory a tick later.
  let item = itemIds.getOrDefault(L.toString(1), -1)
  if item <= 0:
    L.pushbool(false)
    return 1
  cur.action.craft = true
  cur.action.craftItem = item
  L.pushbool(true)
  1

proc luaSwapSlots(L: PState): cint {.cdecl.} =
  ## swapSlots(from, to): swap inventory slot `from` (0-35) with hotbar slot
  ## `to` (0-8), like pressing a number key over an item.
  cur.action.swapFrom = int8(clamp(L.toInt(1), 0, 35))
  cur.action.swapTo = int8(clamp(L.toInt(2), 0, 8))

proc deliveryContext(folk: Folk): tuple[recipient,actor,sender:string] =
  ## Keep event replies and resumable request updates in their original channel.
  if folk.inChat: return (folk.activeChat.recipient,folk.activeChat.actor,folk.activeChat.sender)
  let job=folk.memory{"__job"}
  if job!=nil and job{"kind"}.getStr=="approach_player":
    return (job{"payload","recipient"}.getStr,job{"payload","actor"}.getStr,job{"payload","sender"}.getStr)
  if job!=nil and job{"kind"}.getStr=="request":
    let id=job{"payload","id"}.getInt
    let requests=folk.memory{"requests"}
    if requests!=nil and requests.kind==JArray:
      for request in requests:
        if request{"id"}.getInt==id:
          return (request{"recipient"}.getStr,request{"actor"}.getStr,request{"sender"}.getStr)

proc luaSay(L: PState): cint {.cdecl.} =
  if cur.memory{"__remote"}.getBool(): return 0
  if L.toString(1).len > 4096: raise newException(ValueError, "chat message exceeds size limit")
  var recipient=cur.deliveryContext().recipient
  if L.kind(2)==TSTRING:
    let key=L.toString(2)
    var matched=false
    let chats=cur.memory{"pending_chats"}
    if chats!=nil and chats.kind==JArray:
      for chat in chats:
        if chat{"key"}.getStr==key:
          recipient=chat{"recipient"}.getStr
          matched=true
          break
    if not matched: raise newException(ValueError,"the pending chat reply context is unavailable")
  let text=L.toString(1)
  if cur.handlingAction and recipient==cur.activeChat.recipient:
    cur.actionMessages.add text
    return 0
  if cur.agentEvidence!="" and cur.inChat and recipient==cur.activeChat.recipient:
    try: folks.rememberAgentTools(cur.name,recipient,cur.agentEvidence,text,cur.agentQueuedAt)
    except CatchableError: discard
    cur.agentEvidence.setLen(0)
  try:
    folks.say(cur.name, text, recipient)
  except CatchableError:
    discard

proc luaRemoteSay(L: PState): cint {.cdecl.} =
  if cur.remoteLease == "" or ownership.owned(cur.name): return 0
  let bound = L.toBool(3)
  let recipient = L.toString(2)
  if recipient != "" and (not bound or not ownership.validUuid(recipient)): return 0
  let last = cur.memory{"__remote_spoke"}.getBiggestInt()
  let interval = if bound: 20 else: 300
  if last > 0 and tickNow >= last and tickNow - last < interval: return 0
  folks.say(cur.name, L.toString(1), recipient)
  cur.memory["__remote_spoke"] = %tickNow
  cur.memoryDirty = true
  L.pushbool(true)
  1

proc luaRemoteNext(L: PState): cint {.cdecl.} =
  if cur.remoteLease == "" or ownership.owned(cur.name):
    raise newException(ValueError, "the remote controller no longer owns this job")
  let code = L.toString(1)
  let history = L.toJson(2)
  let next =
    try: nextRemote(code, history)
    except ValueError as e: %*{"done": true, "reason": e.msg}
  L.pushJson(next)
  1

proc luaNotifyRequester(L: PState): cint {.cdecl.} =
  ## notifyRequester(id, text): send `text` on the original public or private
  ## route recorded with remembered request `id`.
  if L.toString(2).len > 4096: raise newException(ValueError, "chat message exceeds size limit")
  let id = L.toInt(1)
  let requests = cur.memory{"requests"}
  if requests != nil and requests.kind == JArray:
    for request in requests:
      if request{"id"}.getInt == id:
        try: folks.say(cur.name, L.toString(2), request{"recipient"}.getStr)
        except CatchableError: discard
        return 0
  raise newException(ValueError, "the request reply route is unavailable")

proc luaReply(L: PState): cint {.cdecl.} =
  ## Request a conversational reply with optional message and activity context.
  if L.toString(1).len > 16_384: raise newException(ValueError, "reply hint exceeds size limit")
  if L.toString(2).len > 4096: raise newException(ValueError, "reply message exceeds size limit")
  try:
    let context=cur.deliveryContext()
    let access=L.toString(5)
    if access notin ["","remember","forget"]: raise newException(ValueError,"invalid memory access")
    let speakerAt=if L.kind(6)==TTABLE: $L.toJson(6) else: ""
    if speakerAt.len>4096: raise newException(ValueError,"speaker observation exceeds size limit")
    folks.reply(cur.name, L.toString(1), L.toString(2), L.kind(3) <= TNIL or L.toBool(3),
      L.toBool(4),context.recipient,context.actor,access,context.sender,cur.memory{"display_name"}.getStr,speakerAt)
  except CatchableError:
    discard

proc luaAgentTurn(L: PState): cint {.cdecl.} =
  ## Enqueue one agent turn bound to the authenticated pending chat.
  if not folks.storagePlannerRunning() or cur.staging or cur.memory{"__remote"}.getBool(): return 0
  let key = L.toString(1)
  let intent = L.toString(2)
  let hint = L.toString(3)
  L.pushbool(false)
  if not intent.startsWith("intent:") or key != intent.replace("intent:", "agent:") or
      key.len > 128 or hint.len > 4096 or key in cur.pending or cur.pending.len >= 16 or
      L.kind(4)!=TTABLE:
    return 1
  let offered = $L.toJson(4)
  if offered.len>16_384: return 1
  let chats = cur.memory{"pending_chats"}
  if chats == nil or chats.kind != JArray: return 1
  for chat in chats:
    if chat{"key"}.getStr != intent: continue
    let message=chat{"text"}.getStr
    let actor=chat{"actor"}.getStr
    if message.len>4096: return 1
    let observed=chat{"observed"}
    try:
      folks.reply(cur.name, hint, message, includeStatus = false,
        recipient = chat{"recipient"}.getStr, actor = actor,
        canEditMemory = ownership.validUuid(actor),
        speakerAt = (if observed.isNil or observed.kind!=JObject: "" else: $observed),
        speaker = chat{"sender"}.getStr, displayName = cur.memory{"display_name"}.getStr,
        storageKey = key, agentActions = (if offered == "[]": "{}" else: offered))
    except CatchableError:
      return 1
    cur.pending.add key
    cur.decisionChats[key] = Event(kind: ekChat, senderId: chat{"senderId"}.getInt.int32,
      sender: chat{"sender"}.getStr, text: message, key: chat{"messageKey"}.getStr,
      recipient: chat{"recipient"}.getStr, actor: chat{"actor"}.getStr)
    L.pop()
    L.pushbool(true)
    break
  1

proc luaAgentPending(L: PState): cint {.cdecl.} =
  L.pushbool(L.toString(1) in cur.pending)
  1

proc luaRecallLocation(L: PState): cint {.cdecl.} =
  ## recallLocation(name, actor, private) -> {x,y,z,key,scope} or nil, reason.
  ## Resolves a named place only from player-taught facts visible to that
  ## speaker and channel, using the cached store without file IO; reasons are
  ## "unknown", "no coordinates", "ambiguous", "pending" or "unavailable".
  if L.toString(1).len > 128 or L.toString(2).len > 64:
    raise newException(ValueError, "location lookup exceeds size limit")
  var found: JsonNode
  try:
    found = memories.locate(memories.factsDirectory, cur.name, L.toString(2), L.toBool(3), L.toString(1))
  except CatchableError as error:
    log(cur.name & ": remembered location lookup failed: " & error.msg)
    found = %*{"ok": false, "reason": "unavailable"}
  if found{"ok"}.getBool:
    L.pushJson(found)
    return 1
  L.pushnil()
  L.pushstring(found{"reason"}.getStr)
  2

proc luaLog(L: PState): cint {.cdecl.} =
  if L.toString(1).len > 4096: raise newException(ValueError, "log message exceeds size limit")
  try:
    log(cur.name & ": " & L.toString(1))
  except CatchableError:
    discard

proc luaStatus(L: PState): cint {.cdecl.} =
  if L.toString(1).len > 2048: raise newException(ValueError, "status exceeds size limit")
  ## status(text): what the folk is doing, shown to its chat brain.
  try:
    folks.setStatus(cur.name, L.toString(1))
  except CatchableError:
    discard

proc luaDecide(L: PState): cint {.cdecl.} =
  ## decide(key, instructions, options, state, extract?) -> true if a request was sent.
  ## `extract.items` asks for at most that many typed item IDs and counts.
  ## `extract.name` requests a bounded name, validated by the consuming skill.
  ## `extract.requiredItems` keeps a validated action's argument retry nonempty.
  let key = L.toString(1)
  if key.len notin 1 .. 128 or cur.pending.len >= 16:
    raise newException(ValueError, "invalid decision key or too many pending decisions")
  if key in cur.pending or L.kind(3) != TTABLE:
    L.pushbool(false)
    return 1
  var job = DecisionJob(folk: cur.name, key: key,
    instructions: L.toString(2), state: L.toString(4))
  if job.instructions.len > 16_384 or job.state.len > 16_384:
    raise newException(ValueError, "decision input exceeds size limit")
  var optionBytes: int
  L.pushnil()
  while L.next(3) != 0:
    if job.options.len >= 128:
      raise newException(ValueError, "decision options exceed 128 entries")
    job.options.add((L.toString(-2), L.toString(-1)))
    optionBytes += job.options[^1][0].len + job.options[^1][1].len
    if optionBytes > 32_768: raise newException(ValueError, "decision options exceed size limit")
    L.pop()
  if job.options.len == 0:
    L.pushbool(false)
    return 1
  if L.kind(5) == TTABLE:
    discard L.getfield(5, "items")
    let slots = L.toInt(-1)
    L.pop()
    discard L.getfield(5,"name")
    job.nameField=L.toBool(-1)
    L.pop()
    discard L.getfield(5,"structure")
    job.structureField=L.toBool(-1)
    L.pop()
    if (slots==0 and not job.nameField and not job.structureField) or slots<0 or slots>decide.MaxRequestedItems.int64:
      raise newException(ValueError, "decision item extraction must request between one and " &
        $decide.MaxRequestedItems & " items")
    job.itemSlots = slots.int
    discard L.getfield(5,"requiredItems")
    job.requiredItems=L.toBool(-1)
    L.pop()
    if job.requiredItems and job.itemSlots==0:
      raise newException(ValueError,"required item extraction needs item slots")
  try:
    decide.ask(job)
    cur.pending.add key
    if cur.inChat: cur.decisionChats[key] = cur.activeChat
    else:
      let chats=cur.memory{"pending_chats"}
      if chats!=nil and chats.kind==JArray:
        for chat in chats:
          let intent=chat{"key"}.getStr
          if key==intent or key==intent.replace("intent:","chat_verify:") or key==intent.replace("intent:","intent_args:"):
            cur.decisionChats[key]=Event(kind:ekChat,senderId:chat{"senderId"}.getInt.int32,
              sender:chat{"sender"}.getStr,text:chat{"text"}.getStr,key:chat{"messageKey"}.getStr,
              recipient:chat{"recipient"}.getStr,actor:chat{"actor"}.getStr)
            break
    L.pushbool(true)
  except CatchableError:
    L.pushbool(false)
  1

proc luaDecisionTimeout(L:PState):cint {.cdecl.} =
  L.pushinteger((decide.timeoutSeconds()+10)*20)
  1

proc luaWallClock(L: PState): cint {.cdecl.} =
  ## wallClock() -> Unix seconds. Unlike `tick`, it does not restart with
  ## the server, so persisted ages stay meaningful across restarts.
  L.pushinteger(getTime().toUnix)
  1

proc luaFindBlocks(L: PState): cint {.cdecl.} =
  ## query.findBlocks(name, radius, after=nil) -> request id; on_query reply.
  ## `after` is a previously observed "x,y,z" cursor, not a query centre.
  if L.kind(1) != TSTRING or L.toString(1).len > 256 or queries.len >= 64:
    raise newException(ValueError, "invalid block query or too many queued queries")
  var name=L.toString(1)
  if L.gettop()>=3 and L.kind(3)!=TNIL:
    if L.kind(3)!=TSTRING:raise newException(ValueError,"invalid observed block cursor")
    let after=L.toString(3)
    let parts=after.split(',')
    if parts.len!=3:raise newException(ValueError,"invalid observed block cursor")
    for part in parts:
      let coordinate=parseBiggestInt(part)
      if coordinate<low(int32) or coordinate>high(int32):raise newException(ValueError,"invalid observed block cursor")
    name= $(%*{"pattern":name,"after":after})
    if name.len>256:raise newException(ValueError,"block query exceeds payload limit")
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    queries.add QueryReq(id: id, folk: cur.name, kind: "findBlocks",
      name: name, radius: clamp(L.toInt(2, 16).int, 1, MaxQueryRadius))
    outstanding[id] = cur.name
  L.pushinteger(id)
  1

proc luaRegion(L: PState): cint {.cdecl.} =
  ## query.region(x1, y1, z1, x2, y2, z2) -> request id; on_query gets every
  ## non-air block in the box as {x, y, z, block}. At most 16x16x16.
  if queries.len >= 64:
    raise newException(ValueError, "too many queued region queries")
  let id = nextQueryId
  inc nextQueryId
  var box: seq[string]
  for i in 1 .. 6:
    box.add $L.toInt(cint(i))
  for i in 1 .. 3:
    if abs(parseBiggestInt(box[i - 1]) - parseBiggestInt(box[i + 2])) >= 16:
      raise newException(ValueError, "region sides must be at most 16 blocks")
  withLock eventLock:
    queries.add QueryReq(id: id, folk: cur.name, kind: "region", name: box.join(","))
    outstanding[id] = cur.name
  L.pushinteger(id)
  1

proc enqueueInteraction(L: PState, kind, payload: string): cint =
  ## Queue a bounded world request without waiting for Java on the game tick.
  if queries.len >= 64 or payload.len > 4096:
    raise newException(ValueError, "world interaction exceeds queue or payload limit")
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    queries.add QueryReq(id: id, folk: cur.name, kind: kind, name: payload)
    outstanding[id] = cur.name
  L.pushinteger(id)
  1

proc luaInspect(L: PState): cint {.cdecl.} =
  ## Request block state and container contents at bounded world coordinates.
  let payload = %*{"x": L.toInt(1), "y": L.toInt(2), "z": L.toInt(3)}
  if L.gettop() >= 4 and L.kind(4) != TNIL:
    payload["storageId"] = %L.toString(4)
  L.enqueueInteraction("inspect", $payload)

proc luaInspectInventory(L: PState): cint {.cdecl.} =
  ## Request current carried stack metadata without changing the snapshot ABI.
  L.enqueueInteraction("inventory", "")

proc luaSurvival(L:PState):cint {.cdecl.} =
  ## Observe actual equipment, food, health and nearby hostile mobs.
  L.enqueueInteraction("survival", "")

proc luaLivestock(L:PState):cint {.cdecl.} =
  ## Observe bounded loaded cows, sheep and chickens without claiming ownership.
  L.enqueueInteraction("livestock", "")

proc luaVillagers(L:PState):cint {.cdecl.} =
  ## Observe visible loaded villagers without opening or generating trades.
  L.enqueueInteraction("villagers", "")

proc luaVillagerOffers(L:PState):cint {.cdecl.} =
  ## Explicit ordinary menu interaction, not a passive or remote observation.
  let id=L.toNumber(1)
  let uuid=L.toString(2)
  if id<1 or id>float64(int32.high) or float64(int64(id))!=id or uuid.len!=36:
    raise newException(ValueError,"a reached trader's observed integer id and UUID are required")
  L.enqueueInteraction("villagerOffers",$(%*{"id":int64(id),"uuid":uuid}))

proc luaVillagerTrade(L:PState):cint {.cdecl.} =
  ## One owned slot-specific purchase; Java revalidates the actual vanilla menu.
  let payload=L.toJson(1)
  if payload.kind!=JObject: raise newException(ValueError,"trade plan must be an object")
  L.enqueueInteraction("villagerTrade",$payload)

proc luaVillagerTradeResolve(L:PState):cint {.cdecl.} =
  ## Ordered receipt recovery/cancellation; never opens or buys from a shop.
  let plan=L.toJson(1)
  if plan.kind!=JObject: raise newException(ValueError,"retained trade plan must be an object")
  L.enqueueInteraction("villagerTradeResolve",$(%*{"plan":plan,"cancel":L.toBool(2)}))

proc luaVillagerTradeLatest(L:PState):cint {.cdecl.} =
  ## Read the own player's terminal predecessor; unknown outcomes refuse.
  L.enqueueInteraction("villagerTradeResolve","{\"latest\":true}")

proc luaUseHeld(L:PState):cint {.cdecl.} =
  ## Use a selected held armor or food item through normal Minecraft mechanics.
  let payload=L.toJson(1)
  if payload.kind!=JObject: raise newException(ValueError,"held item use must be an object")
  L.enqueueInteraction("useHeld",$payload)

proc luaAttackEntity(L:PState):cint {.cdecl.} =
  ## Request a normal charged melee swing against a visible nearby hostile.
  let number=L.toNumber(1)
  if number<1 or number>float64(int32.high): raise newException(ValueError,"invalid hostile entity id")
  let id=int64(number)
  if float64(id)!=number: raise newException(ValueError,"hostile entity id must be an integer")
  L.enqueueInteraction("attackEntity",$(%*{"id":id}))

proc luaMinecraftPath(L: PState): cint {.cdecl.} =
  ## Ask Minecraft's server-thread pathfinder for collision-aware walking nodes.
  let payload=L.toJson(1)
  if payload.kind!=JObject: raise newException(ValueError,"path query requires an object")
  L.enqueueInteraction("path",$payload)

proc luaRecipe(L: PState): cint {.cdecl.} =
  ## Request fixed recipes for an exact item from the server's active recipe manager.
  let payload = L.toJson(1)
  if payload.kind != JObject or payload{"item"}.isNil or payload["item"].kind != JString:
    raise newException(ValueError, "recipe query needs an exact item")
  L.enqueueInteraction("recipe", $payload)

proc luaCraftRecipe(L: PState): cint {.cdecl.} =
  ## Request one batch of an exact crafting recipe using only listed carried items.
  let payload = L.toJson(1)
  if payload.kind != JObject or payload{"recipe"}.isNil or payload{"output"}.isNil or
      payload{"use"}.isNil or payload["use"].kind != JObject:
    raise newException(ValueError, "craft request needs a recipe, output and ingredient allowance")
  L.enqueueInteraction("craft", $payload)

proc waitingExact(folk: Folk): bool =
  ## Java drains after the current world snapshot. Neither dequeuing nor
  ## answering a transfer makes that snapshot safe for reconciliation.
  folk.exactQuery != 0 and (folk.exactQuery in outstanding or folk.snapshotAt <= folk.exactAnsweredAt or
    folk.snapshotAt != snapshotSerial)

proc luaExactReady(L: PState): cint {.cdecl.} =
  ## Poll only this folk's guarded write without retaining abandoned Lua events.
  let ready = not cur.waitingExact()
  if L.gettop() == 0: L.pushbool(ready)
  elif ready and L.toInt(1).int == cur.exactQuery and cur.exactReply != nil: L.pushJson(cur.exactReply)
  else: L.pushnil()
  1

proc luaInteract(L: PState): cint {.cdecl.} =
  ## Request a survival interaction; Java checks reach and the current block.
  let payload = L.toJson(1)
  if payload.kind != JObject:
    raise newException(ValueError, "world interaction must be an object")
  if payload.hasKey("exactStack"):
    let receipt = cur.memory{"__transfer"}
    if not L.toBool(2) or cur.memory{"__remote"}.getBool() or cur.waitingExact() or
        payload{"action"}.getStr() != "transfer" or receipt{"handler"}.getStr() != "food_consolidation" or
        receipt{"schema"}.getInt() != 1 or receipt{"exactMoved"} != %false or
        payload{"exactStack"} != receipt{"payload"}{"exactStack"}:
      raise newException(ValueError, "exact food transfers require a compatible pending custody receipt")
    for field in ["item", "direction", "count", "slot", "fromSlot", "requirePlain"]:
      if payload{field} != receipt{field}:
        raise newException(ValueError, "exact food transfer disagrees with its custody receipt")
    for axis in ["x", "y", "z"]:
      if payload{axis} != receipt{"target"}{axis}:
        raise newException(ValueError, "exact food transfer disagrees with its custody target")
    result = L.enqueueInteraction("interact", $payload)
    cur.exactQuery = L.toInt(-1).int
    cur.exactReply = nil
    return
  L.enqueueInteraction("interact", $payload)

proc luaChooseName(L: PState): cint {.cdecl.} =
  ## Ask the server to apply a name, retaining the bot's stable UUID and identity.
  let name=L.toString(1)
  if name.len notin 1..16 or not name.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_'}):
    raise newException(ValueError,"name must be 1-16 letters, numbers or underscores")
  L.enqueueInteraction("chooseName",name)

proc setInt(L: PState, name: string, v: int64)

proc routeCell(L: PState, index: cint): RouteCell =
  ## Read a coordinate triple without retaining Lua handles.
  discard L.geti(index, 1)
  result.x = clamp(L.toInt(-1), -30_000_000'i64, 30_000_000'i64).int
  L.pop()
  discard L.geti(index, 2)
  result.y = clamp(L.toInt(-1), -30_000_000'i64, 30_000_000'i64).int
  L.pop()
  discard L.geti(index, 3)
  result.z = clamp(L.toInt(-1), -30_000_000'i64, 30_000_000'i64).int
  L.pop()

proc luaPlanRoute(L: PState): cint {.cdecl.} =
  ## Plan a bounded surveyed route with optional starting pillar blocks.
  let top = L.gettop()
  try:
    if L.kind(1) != TTABLE or L.kind(2) != TTABLE or L.kind(3) != TTABLE:
      L.pushnil()
      return 1
    var terrain: Terrain
    if L.geti(1, 1) != TTABLE:
      L.pop()
      L.pushnil()
      return 1
    terrain.low = L.routeCell(L.gettop())
    L.pop()
    if L.geti(1, 2) != TTABLE:
      L.pop()
      L.pushnil()
      return 1
    terrain.high = L.routeCell(L.gettop())
    L.pop()
    let size: RouteCell = (terrain.high.x - terrain.low.x + 1,
      terrain.high.y - terrain.low.y + 1, terrain.high.z - terrain.low.z + 1)
    if size.x notin 1 .. 32 or size.y notin 1 .. 16 or size.z notin 1 .. 32:
      L.pushnil()
      return 1
    for i in 1 .. size.x * size.y * size.z:
      if L.geti(2, i) != TTABLE:
        L.pop()
        break
      let index = L.gettop()
      discard L.getfield(index, "x")
      let x = L.toInt(-1).int
      L.pop()
      discard L.getfield(index, "y")
      let y = L.toInt(-1).int
      L.pop()
      discard L.getfield(index, "z")
      let z = L.toInt(-1).int
      L.pop()
      discard L.getfield(index, "block")
      terrain.blocks[(x, y, z)] = L.toString(-1)
      L.pop()
      discard L.getfield(index, "preferred")
      if L.toBool(-1): terrain.preferred[(x,y,z)] = true
      L.pop(2)
    let route = navigation.planRoute(terrain, L.routeCell(3), L.coordinateNumber(4),
      L.coordinateNumber(5), clamp(L.toNumber(6, 1), 0.15, 4), clamp(L.toInt(7).int, 0, 3))
    if route.steps.len == 0:
      L.pushnil()
      return 1
    L.createtable(0, 2)
    L.setInt("climb", route.climb)
    L.createtable(route.steps.len.cint, 0)
    for i, step in route.steps:
      L.createtable(0, 4)
      L.setInt("x", step.cell.x)
      L.setInt("y", step.cell.y)
      L.setInt("z", step.cell.z)
      L.createtable(step.clear.len.cint, 0)
      for j, cell in step.clear:
        L.createtable(3, 0)
        L.pushinteger(cell.x)
        L.seti(-2, 1)
        L.pushinteger(cell.y)
        L.seti(-2, 2)
        L.pushinteger(cell.z)
        L.seti(-2, 3)
        L.seti(-2, j + 1)
      L.setfield(-2, "clear")
      L.seti(-2, i + 1)
    L.setfield(-2, "steps")
  except CatchableError as error:
    log("route planning failed: " & error.msg)
    L.settop(top)
    L.pushnil()
  1

proc luaMemoryGet(L: PState): cint {.cdecl.} =
  let key = L.toString(1)
  if cur.memory.hasKey(key):
    L.pushJson(cur.memory[key])
  else:
    L.pushnil()
  1

proc luaMemorySet(L: PState): cint {.cdecl.} =
  if L.kind(1) != TSTRING:
    raise newException(ValueError, "memory keys must be strings")
  let key = L.toString(1)
  if key.len notin 1 .. 128:
    raise newException(ValueError, "memory keys must contain between 1 and 128 bytes")
  if key == "__transfer" and cur.waitingExact():
    raise newException(ValueError, "the exact food transfer still needs a server receipt and fresh snapshot")
  var candidate = cur.memory.copy()
  if L.kind(2) <= TNIL:
    if candidate.hasKey(key):
      candidate.delete(key)
  else:
    candidate[key] = L.toJson(2)
  if ($candidate).len > 65_536:
    raise newException(ValueError, "memory exceeds 64 KiB limit")
  cur.memory = memoryDocument($candidate)
  cur.memoryDirty = true
  if key == "__transfer" and not cur.memory.hasKey(key):
    cur.exactQuery = 0
    cur.exactReply = nil

proc luaMemoryKeys(L: PState): cint {.cdecl.} =
  L.createtable(cint(cur.memory.len), 0)
  var i = 1
  for k in cur.memory.keys:
    L.pushstring(k)
    L.seti(-2, i)
    inc i
  1

proc luaBlockName(L: PState): cint {.cdecl.} =
  L.pushstring(blockNames.shortName(L.toInt(1).int32))
  1

proc luaItemName(L: PState): cint {.cdecl.} =
  L.pushstring(itemNames.shortName(L.toInt(1).int32))
  1

proc luaBlockId(L: PState): cint {.cdecl.} =
  let id = blockIds.getOrDefault(L.toString(1), -1)
  if id < 0: L.pushnil() else: L.pushinteger(id)
  1

proc luaItemId(L: PState): cint {.cdecl.} =
  let id = itemIds.getOrDefault(L.toString(1), -1)
  if id < 0: L.pushnil() else: L.pushinteger(id)
  1

proc gridIndex(L: PState): int =
  if world == nil or cur.slot <= 0:
    return -1
  let
    x = L.toInt(1)
    y = L.toInt(2)
    z = L.toInt(3)
  if x notin -4'i64 .. 4'i64 or y notin -2'i64 .. 2'i64 or z notin -4'i64 .. 4'i64:
    return -1
  let
    dx = x.int + GridWidth div 2
    dy = y.int + 2
    dz = z.int + GridDepth div 2
  if dx notin 0 ..< GridWidth or dy notin 0 ..< GridHeight or dz notin 0 ..< GridDepth:
    return -1
  dx + dz * GridWidth + dy * GridWidth * GridDepth

proc gridBlock(i: int): int32 =
  world.read[:int32](cur.slot + FolkGrid + i * 4)

proc luaBlockAt(L: PState): cint {.cdecl.} =
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushinteger(gridBlock(i))
  1

proc luaBlockSolid(L: PState): cint {.cdecl.} =
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushbool(gridBlock(i) != 0)
  1

proc luaBlockNameAt(L: PState): cint {.cdecl.} =
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushstring(blockNames.shortName(gridBlock(i)))
  1

proc luaOwnershipAuthority(L: PState): cint {.cdecl.} =
  ## ownership.authority([actor]) -> "unowned", "owner", "delegate" or "none".
  ## Without an argument it classifies the authenticated sender of the chat
  ## event being handled; outside such an event the sender is unknown.
  let actor=if L.kind(1)==TSTRING: L.toString(1) elif cur.inChat: cur.activeChat.actor else: ""
  L.pushstring($ownership.authority(cur.name,actor))
  1

proc luaOwnershipSettled(L: PState): cint {.cdecl.} =
  ## ownership.settled() -> true when no ownership change is waiting to be saved.
  L.pushbool(ownership.quiescent())
  1

proc luaOwnershipOwner(L: PState): cint {.cdecl.} =
  ## ownership.owner() -> the owner's player name, or nil for an unowned bot.
  let record=ownership.record(cur.name)
  if record.ownerUuid=="": L.pushnil() else: L.pushstring(record.ownerName)
  1

proc luaOwnershipChange(L: PState): cint {.cdecl.} =
  ## ownership.change("grant"|"revoke", playerName) -> ok, message, targetUuid, pending.
  ## The actor is the authenticated sender of the chat event being handled,
  ## never a name or UUID supplied by Lua or the model. When `pending` is true
  ## the message is empty: the bot replies on the same route after the change
  ## is durably saved, or explains that it could not be saved.
  let action=L.toString(1)
  if action notin ["grant","revoke"]: raise newException(ValueError,"invalid ownership change")
  var change: ChangeResult
  if not cur.inChat or not ownership.validUuid(cur.activeChat.actor):
    change=ChangeResult(message:"I couldn't confirm who asked for that; please ask me again.")
  else:
    try:
      let route=ReplyRoute(origin:coChat,folk:cur.name,recipient:cur.activeChat.recipient)
      change=if action=="grant": ownership.grant(cur.name,cur.activeChat.actor,L.toString(2),route)
        else: ownership.revoke(cur.name,cur.activeChat.actor,L.toString(2),route)
      if change.ok: log(cur.name & ": ownership " & action & " by " & cur.activeChat.actor & " target=" & change.target &
        (if change.pending: " saving ticket=" & $change.ticket else: ""))
    except CatchableError as error:
      log(cur.name & ": ownership change failed: " & error.msg)
      change=ChangeResult(message:"I couldn't save that change just now.")
  L.pushbool(change.ok)
  L.pushstring(change.message)
  L.pushstring(change.target)
  L.pushbool(change.pending)
  4

proc luaResetBudget(L: PState): cint {.cdecl.} =
  ## resetBudget(co): a fresh instruction budget for a coroutine about to be
  ## resumed. Coroutines keep the hook they were created with, and its count
  ## would otherwise run down across every tick of a long task.
  let co = L.tothread(1)
  if co != nil:
    co.hookThread()

proc guardCallback(fn: CFunction) =
  if cur == nil:
    raise newException(ValueError, "Lua callback has no folk context")
  if cur.staging and fn notin [luaMemoryGet, luaMemoryKeys, luaBlockName,
      luaItemName, luaBlockId, luaItemId, luaBlockAt, luaBlockSolid,
      luaBlockNameAt, luaResetBudget, luaOwnershipAuthority, luaOwnershipOwner]:
    raise newException(ValueError, "bootstrap may only read the snapshot and memory")

callbackGuard = guardCallback

proc registerApi(L: PState) =
  L.register("move", luaMove)
  L.register("look", luaLook)
  L.register("lookAt", luaLookAt)
  L.register("jump", luaJump)
  L.register("sprint", luaSprint)
  L.register("sneak", luaSneak)
  L.register("mine", luaMine)
  L.register("use", luaUse)
  L.register("selectSlot", luaSelectSlot)
  L.register("deposit", luaDeposit)
  L.register("withdraw", luaWithdraw)
  L.register("craft", luaCraft)
  L.register("swapSlots", luaSwapSlots)
  L.register("say", luaSay)
  L.register("remoteSay", luaRemoteSay)
  L.register("remoteNext", luaRemoteNext)
  L.register("notifyRequester", luaNotifyRequester)
  L.register("reply", luaReply)
  L.register("agentTurn", luaAgentTurn)
  L.register("agentPending", luaAgentPending)
  L.register("recallLocation", luaRecallLocation)
  L.register("log", luaLog)
  L.register("status", luaStatus)
  L.register("decide", luaDecide)
  L.register("decisionTimeoutTicks", luaDecisionTimeout)
  L.register("wallClock", luaWallClock)
  L.register("resetBudget", luaResetBudget)
  L.register("blockName", luaBlockName)
  L.register("itemName", luaItemName)
  L.register("blockId", luaBlockId)
  L.register("itemId", luaItemId)
  L.register("planRoute", luaPlanRoute)
  L.createtable(0, 3)
  L.setFn("at", luaBlockAt)
  L.setFn("solid", luaBlockSolid)
  L.setFn("name", luaBlockNameAt)
  L.setglobal("blocks")
  L.createtable(0, 4)
  L.setFn("findBlocks", luaFindBlocks)
  L.setFn("region", luaRegion)
  L.setFn("inspect", luaInspect)
  L.setFn("interact", luaInteract)
  L.setFn("exactReady", luaExactReady)
  L.setFn("recipe", luaRecipe)
  L.setFn("craft", luaCraftRecipe)
  L.setFn("chooseName",luaChooseName)
  L.setFn("inventory",luaInspectInventory)
  L.setFn("survival",luaSurvival)
  L.setFn("livestock",luaLivestock)
  L.setFn("villagers",luaVillagers)
  L.setFn("villagerOffers",luaVillagerOffers)
  L.setFn("villagerTrade",luaVillagerTrade)
  L.setFn("villagerTradeResolve",luaVillagerTradeResolve)
  L.setFn("villagerTradeLatest",luaVillagerTradeLatest)
  L.setFn("useHeld",luaUseHeld)
  L.setFn("attackEntity",luaAttackEntity)
  L.setFn("path",luaMinecraftPath)
  L.setglobal("query")
  L.createtable(0, 3)
  L.setFn("get", luaMemoryGet)
  L.setFn("set", luaMemorySet)
  L.setFn("keys", luaMemoryKeys)
  L.setglobal("memory")
  L.createtable(0, 4)
  L.setFn("authority", luaOwnershipAuthority)
  L.setFn("owner", luaOwnershipOwner)
  L.setFn("change", luaOwnershipChange)
  L.setFn("settled", luaOwnershipSettled)
  L.setglobal("ownership")

# --- States and files ------------------------------------------------------

proc filePath(name: string): string =
  luaDir / name

proc pushWorld(L: PState, playerCount: int)

proc newState(folk: Folk, bundle: JsonNode = nil): (PState, string) =
  ## Prepare and compile source in the empty VM before starting the unchanged
  ## Lua execution budget.
  let L = newstate()
  if L == nil:
    return (nil, "could not allocate Lua state")
  let previous = cur
  let context = Folk(name: folk.name, entityId: folk.entityId,
    slot: folk.slot, memory: folk.memory.copy(), staging: true)
  cur = context
  defer: cur = previous
  try:
    var sources: seq[(string,string)]
    for (name, fallback) in DefaultFiles:
      var code = fallback
      if name == "policy.lua" and folk.policyOverride != "":
        code = folk.policyOverride
      elif bundle != nil:
        code = bundle[name].getStr()
      elif activeBundle != nil:
        code = activeBundle[name].getStr()
      elif luaDir != "":
        try:
          code = readFile(filePath(name))
        except IOError:
          discard
      sources.add (name,code)
      if name == "skills.lua":
        # These bounded built-in chunks add capabilities without changing the
        # four-file live bundle or its existing per-chunk sandbox limits.
        sources.add StorageModules
    L.openSandbox()
    L.registerApi()
    if world != nil and folk.slot > 0:
      pushWorld(L, lastPlayerCount)
    else:
      L.createtable(0, 2)
      L.pushstring(folk.name)
      L.setfield(-2, "name")
      L.setglobal("me")
      for name in ["inventory", "drops", "players"]:
        L.createtable(0, 0)
        L.setglobal(name.cstring)
      L.pushinteger(0)
      L.setglobal("tick")
    # Compile in reverse so the first file's chunk ends up on top and runs first.
    for i in countdown(sources.high, 0):
      let err = L.compile(sources[i][1], sources[i][0])
      if err != "":
        raise newException(LuaError, sources[i][0] & ": " & err)
    L.budget()
    for (name,_) in sources:
      let err = L.call(0)
      if err != "":
        raise newException(LuaError, name & ": " & err)
    for name in ["update", "on_chat", "on_decision", "on_query", "on_task_done"]:
      let kind = L.getglobal(name.cstring)
      L.pop()
      if kind != TFUNCTION and (name == "update" or kind != TNIL):
        raise newException(LuaError, name & " must be a function")
    if folk.memory{"__remote"}.getBool():
      for name in ["remoteControl", "remoteUpdate"]:
        let kind = L.getglobal(name.cstring)
        L.pop()
        if kind != TFUNCTION: raise newException(LuaError, "the remote bot needs " & name)
    if bundle!=nil and folk.memory.hasKey("__transfer"):
      if L.eval("reload_validate()")!="true":
        raise newException(LuaError,"pending container transfer validation failed")
      if folk.memory{"__transfer"}{"payload"}{"exactStack"} != nil and
          L.eval("type(jobs.exactStackTransfer)") != "function":
        raise newException(LuaError, "pending exact food transfer requires receipt-aware Lua")
    L.budget(0)
    result = (L, "")
  except CatchableError as e:
    L.close()
    result = (nil, e.msg)

proc rebuild(folk: Folk) =
  let (L, err) = newState(folk)
  if err != "":
    folk.fail(err)
    return
  if folk.L != nil:
    folk.L.close()
  folk.L = L
  folk.lastError = ""

proc start*(dir: string) =
  ## Writes the default Lua files into `dir`. A file is only replaced when it
  ## still matches the default written last time (recorded in `.defaults`),
  ## so edited files are never touched.
  luaDir = dir
  if not logsOpen:
    logs.open()
    logsOpen = true
  ownership.load(if dir == "": "" else: dir.parentDir)
  if luaDir == "":
    return
  createDir(luaDir)
  let recordPath = luaDir / ".defaults"
  var record = newJObject()
  try:
    record = parseFile(recordPath)
  except CatchableError:
    discard
  for (name, code) in DefaultFiles:
    let path = filePath(name)
    var write = not fileExists(path)
    if not write and record.hasKey(name):
      try:
        write = $hash(readFile(path)) == record[name].getStr
      except IOError:
        discard
    if write:
      writeFile(path, code)
      record[name] = newJString($hash(code))
  writeFile(recordPath, record.pretty)
  activeBundle = newJObject()
  for (name, fallback) in DefaultFiles:
    activeBundle[name] = %(if fileExists(filePath(name)): readFile(filePath(name)) else: fallback)

proc shutdown*() =
  chatObservations.setLen(0)
  devResults.clear()
  devSequence = 0
  chatQueryIds.clear()
  for folk in folkByName.values:
    folk.saveMemory()
    if folk.L != nil:
      folk.L.close()
  folkByName = default(OrderedTable[string, Folk])
  despawnedMemory.clear()
  withLock eventLock:
    queries = @[]
    outstanding = default(Table[int, string])
  for L in staged.values: L.close()
  staged = default(OrderedTable[string, PState])
  candidateBundle = nil
  activeBundle = nil
  world = nil
  cur = nil
  checkpointRequested = false
  playerNames = default(Table[int32, string])
  publicRecipients.clear()
  blockNames = @[]
  itemNames = @[]
  blockIds = default(Table[string, int32])
  itemIds = default(Table[string, int32])
  importQueue = @[]
  restoredWorld = @[]
  luaDir = ""
  ownership.reset()
  if logsOpen:
    while logs.tryRecv().dataAvailable: discard
    logs.close()
    logs = default(Channel[string])
    logsOpen = false

proc addFolk*(name: string, entityId: int32, displayName="") =
  ## Load state under a stable key and accept the server's authoritative name view.
  let folk = Folk(name: name, entityId: entityId)
  folk.loadMemory()
  if displayName!="":
    folk.memory["display_name"]= %displayName
    folk.memoryDirty=true
  folk.rebuild()
  folkByName[name] = folk

proc removeFolk*(name: string) =
  ## Retire a controller without racing an immediate respawn against file IO.
  if name in folkByName:
    let folk = folkByName[name]
    if folk.exactQuery != 0:
      withLock eventLock:
        # A queued request is addressed by name; don't let it hit a successor.
        queries.keepItIf(it.id != folk.exactQuery)
        outstanding.del(folk.exactQuery)
    folk.saveMemory()
    if luaDir!="": despawnedMemory[name]=folk.memory.copy()
    if folk.L != nil:
      folk.L.close()
    folkByName.del(name)

proc setPolicy*(name, code: string): string =
  ## Replaces a folk's policy.lua with `code` (tests). Returns the error.
  if name notin folkByName:
    return "no folk named " & name
  let folk = folkByName[name]
  let previous = folk.policyOverride
  folk.policyOverride = code
  folk.rebuild()
  if folk.lastError != "": folk.policyOverride = previous
  folk.lastError

proc playerJoined*(id: int32, name: string) =
  withLock eventLock:
    playerNames[id] = name

proc playerIdentity*(uuid, name: string) =
  ## Record a server-authenticated player name for ownership delegation.
  ownership.notePlayer(uuid, name)

proc ownershipWritten*(ack: string, ok: bool, error = ""): seq[Completion] =
  ## Apply a durable ownership write result on the server thread. Chat
  ## changes are answered on their original route now; command completions
  ## are returned for the host to deliver to the command source.
  if not ok: log("ownership write failed: " & error)
  for completion in ownership.complete(ack, ok, error):
    log("ownership change " & $completion.ticket & (if completion.ok: " saved" else: " not saved"))
    if completion.route.origin == coChat:
      folks.say(completion.route.folk, completion.message, completion.route.recipient)
    else: result.add completion

proc addressWord(word:string):string =
  word.strip(chars={'\x00'..'\xff'}-{'a'..'z','A'..'Z','0'..'9','_','@'}).toLowerAscii

proc addressNotice(actor,message:string,candidates:seq[string]) =
  var bot=ownership.ownedBot(actor)
  if bot notin folkByName:
    if candidates.len>0: bot=candidates[0]
    else:
      for name in folkByName.keys: bot=name; break
  if bot in folkByName: folks.say(bot,message)

proc namedBots(word: string): seq[string] =
  ## Stable names are ordinary game addresses. Free-form display nicknames
  ## require @: a nickname such as an English auxiliary is otherwise just
  ## speech, never evidence to reroute/cache another player's bot.
  let name=word.strip(chars={'\x00'..'\xff'}-{'a'..'z','A'..'Z','0'..'9','_'}).toLowerAscii
  for identity in folkByName.keys:
    if identity.toLowerAscii==name: return @[identity]
  if not word.startsWith("@"): return
  for identity,folk in folkByName:
    if name!="" and folk.memory{"display_name"}.getStr.toLowerAscii==name: result.add identity

proc publicAudience(actor, text: string): seq[string] =
  ## Resolve addresses before creating a bot's chat job. The audience is sticky
  ## until a different explicit bot/group address or removal; private messages
  ## do not switch it. With no saved audience (including cold startup), use the
  ## speaker's own bot. Hot reload retains it. Selection never grants authority.
  let words=text.strip.replace(","," ").replace(":"," ").replace("&"," and ").splitWhitespace
  var i=0
  while i<words.len and namedBots(words[i]).len==0 and
      addressWord(words[i]) in ["hey","hi","hello","please","can","could","would","will"]: inc i
  if i<words.len:
    let word=addressWord(words[i])
    let next=if i+1<words.len:addressWord(words[i+1]) else:""
    let third=if i+2<words.len:addressWord(words[i+2]) else:""
    let collective=word in ["everyone","everybody","bots"] or
      (word in ["all","both"] and (next in ["bots","you"] or (next=="of" and third=="you"))) or
      (word=="you" and next in ["two","all","both"])
    if collective:
      for name in folkByName.keys: result.add name
    else:
      while i<words.len:
        let matches=namedBots(words[i])
        if matches.len>1:
          addressNotice(actor,"Several bots use that name. Please use /tell with a unique bot name: " & matches.join(", ") & ".",matches)
          return @[]
        if matches.len==0:
          if words[i].startsWith("@"):
            addressNotice(actor,"I couldn't find that bot. Try its Minecraft name or @nickname.",@[])
            return @[]
          break
        if matches[0] notin result: result.add matches[0]
        inc i
        if i<words.len and addressWord(words[i])=="and": inc i
  if result.len==0 and ownership.validUuid(actor):
    for name in publicRecipients.getOrDefault(actor):
      if name in folkByName: result.add name
    if result.len==0:
      let own=ownership.ownedBot(actor)
      if own in folkByName: result.add own
  if result.len>0 and ownership.validUuid(actor): publicRecipients[actor]=result
  # Standalone/unowned worlds and legacy callers keep public interaction.
  # Per-bot owner/delegate checks remain authoritative after routing.
  if result.len==0:
    for name in folkByName.keys: result.add name

proc heard*(senderId: int32, sender, text: string, actor="") =
  ## Route public chat without sending one player's task to unrelated bots.
  ownership.notePlayer(actor, sender)
  withLock eventLock:
    playerNames[senderId] = sender
    let messageKey = "chat:" & $getMonoTime().ticks & ":" & $nextQueryId
    inc nextQueryId
    for name in publicAudience(actor,text):
      let folk=folkByName[name]
      if folk.memory{"__remote"}.getBool(): continue
      folk.events.add Event(kind: ekChat, senderId: senderId,
        sender: sender, text: text, key: messageKey,actor:actor)

proc heardPrivate*(folkName: string, senderId: int32, sender, text, recipient: string) =
  ## Enqueue a private message only for the named bot, retaining its reply route.
  if recipient.len!=36: raise newException(ValueError,"private chat needs a player UUID")
  if folkName notin folkByName: raise newException(ValueError,"private message target is not a live bot")
  if folkByName[folkName].memory{"__remote"}.getBool(): return
  ownership.notePlayer(recipient, sender)
  withLock eventLock:
    playerNames[senderId]=sender
    let key="whisper:" & $getMonoTime().ticks & ":" & $nextQueryId
    inc nextQueryId
    folkByName[folkName].events.add Event(kind:ekChat,senderId:senderId,sender:sender,text:text,key:key,recipient:recipient,actor:recipient)

proc jsonCoordinate(node: JsonNode, field: string): (bool, int) =
  ## Read an integral coordinate field from a memory object.
  let value = node{field}
  if value != nil and value.kind == JInt: return (true, value.getInt())
  if value != nil and value.kind == JFloat and value.getFloat() == floor(value.getFloat()):
    return (true, value.getFloat().int)
  (false, 0)

proc managedBuildingAt(memory: JsonNode, x, y, z: int): string =
  ## Name the managed bot building whose maintained cells include a position,
  ## or return an empty string. Maintained cells are the floor and roof
  ## layers, the wall ring and the furnished layer inside the recorded
  ## footprint; the human's own house is never managed.
  let buildings = memory{"settlement", "buildings"}
  if buildings == nil or buildings.kind != JObject: return ""
  for id in ManagedBuildingIds:
    let box = buildings{id, "footprint"}
    if box == nil or box.kind != JObject: continue
    var bounds: array[6, int]
    var complete = true
    for i, field in ["x0", "x1", "z0", "z1", "y0", "y1"]:
      let (ok, value) = box.jsonCoordinate(field)
      if ok: bounds[i] = value else: complete = false
    if not complete: continue
    let (x0, x1, z0, z1, y0, y1) = (bounds[0], bounds[1], bounds[2], bounds[3], bounds[4], bounds[5])
    if x notin x0 .. x1 or z notin z0 .. z1 or y notin y0 .. y1: continue
    let ring = x == x0 or x == x1 or z == z0 or z == z1
    if ring or y == y0 or y == y0 + 1 or y == y1: return id

proc markBuildingOverflow(edits: JsonNode, id: string) =
  ## Count an edit that could not be recorded; the building then needs review.
  if not edits.hasKey("overflow") or edits["overflow"].kind != JObject:
    edits["overflow"] = newJObject()
  edits["overflow"][id] = %(edits["overflow"]{id}.getInt(0) + 1)

proc recordBuildingEdit*(folkName, actor: string, x, y, z: int32, action: string) =
  ## Record an authoritative human block edit for a bot's managed buildings.
  ## Java forwards break/place events from non-bot players in the bot's level;
  ## edits outside managed building cells are ignored. Records persist in
  ## the bot's memory under `building_edits` and are never evicted: past the
  ## bound, or when memory is full, the building is marked as overflowed.
  ## The `overflow` action marks every managed building after lost events.
  if action notin BuildingEditActions and action != "overflow":
    raise newException(ValueError, "unknown building edit action: " & action)
  if action != "overflow" and actor.len != PlayerUuidLength:
    raise newException(ValueError, "building edits need the player's UUID")
  let live = folkName in folkByName
  if not live and not despawnedMemory.hasKey(folkName): return
  let memory = if live: folkByName[folkName].memory else: despawnedMemory[folkName]
  var ids: seq[string]
  if action == "overflow":
    for id in ManagedBuildingIds:
      if memory{"settlement", "buildings", id, "footprint"} != nil: ids.add id
  else:
    let id = memory.managedBuildingAt(x.int, y.int, z.int)
    if id != "": ids.add id
  if ids.len == 0: return
  var candidate = memory.copy()
  if not candidate.hasKey(BuildingEditsKey) or candidate[BuildingEditsKey].kind != JObject:
    candidate[BuildingEditsKey] = newJObject()
  let edits = candidate[BuildingEditsKey]
  # Lua writes an empty table back as an object, so normalize each field.
  if not edits.hasKey("actors") or edits["actors"].kind != JArray: edits["actors"] = newJArray()
  for field in ["cells", "overflow"]:
    if not edits.hasKey(field) or edits[field].kind != JObject: edits[field] = newJObject()
  if action == "overflow":
    for id in ids: edits.markBuildingOverflow(id)
  else:
    let key = $x & "," & $y & "," & $z
    var actorIndex = -1
    for i, known in edits["actors"].elems:
      if known.getStr() == actor: actorIndex = i
    if actorIndex < 0 and edits["actors"].len < MaxBuildingEditActors:
      edits["actors"].add %actor
      actorIndex = edits["actors"].len - 1
    if actorIndex < 0 or (not edits["cells"].hasKey(key) and edits["cells"].len >= MaxBuildingEdits):
      edits.markBuildingOverflow(ids[0])
    else:
      edits["cells"][key] = %(ids[0] & "|" & action & "|" & $actorIndex)
  var accepted: JsonNode
  try:
    accepted = memoryDocument($candidate)
  except ValueError:
    # Memory is full: keep only an overflow count so the building is reviewed.
    candidate = memory.copy()
    if not candidate.hasKey(BuildingEditsKey) or candidate[BuildingEditsKey].kind != JObject:
      candidate[BuildingEditsKey] = newJObject()
    for id in ids: candidate[BuildingEditsKey].markBuildingOverflow(id)
    accepted = memoryDocument($candidate)
  if live:
    folkByName[folkName].memory = accepted
    folkByName[folkName].memoryDirty = true
  else:
    despawnedMemory[folkName] = accepted
    if luaDir != "":
      writes.add $(%*{"path": memoryPath(folkName), "contents": $accepted})
  log(folkName & ": recorded human " & action & " in " & ids.join(", ") & " at " & $x & "," & $y & "," & $z)

proc deliverDecision*(d: Decision) =
  if d.generation != 0 and d.generation != generation:
    return
  if d.folk notin folkByName:
    return
  let folk = folkByName[d.folk]
  let i = folk.pending.find(d.key)
  if i >= 0:
    folk.pending.delete(i)
  if d.error != "":
    log(d.folk & ": decide(" & d.key & ") failed: " & d.error)
  withLock eventLock:
    folk.events.add Event(kind: ekDecision, key: d.key, choice: (if d.error == "": d.choice else: ""),
      results: (if d.error == "" or d.details.startsWith("{"): d.details
        else: $(%*{"provider_error":d.error[0..<min(d.error.len,1024)]})))

proc deliverAgentTurn(turn: folks.StorageTurn) =
  if turn.folk notin folkByName or not turn.key.startsWith("agent:"): return
  let folk=folkByName[turn.folk]
  let index=folk.pending.find(turn.key)
  if index<0: return
  folk.pending.delete(index)
  withLock eventLock:
    folk.events.add Event(kind:ekDecision,key:turn.key,results:turn.details,
      agentEvidence:turn.evidence,agentQueuedAt:turn.queuedAt)

proc pendingQueries*(): int =
  withLock eventLock:
    result = queries.len

proc takeQuery*(): QueryReq =
  withLock eventLock:
    if queries.len > 0:
      result = queries[0]
      queries.delete(0)

proc discardChatObservations() =
  ## Drop only read queries whose chat worker has finished or been disposed.
  for id in chatQueryIds.keys: outstanding.del(id)
  withLock eventLock:
    queries.keepItIf(it.id notin chatQueryIds)
  chatQueryIds.clear()
  chatObservations.setLen(0)
  devResults.clear()

proc devInspect*(folkName, name, arguments: string): int =
  if chatObservations.len >= 64: raise newException(ValueError, "observation queue full")
  if folkName notin folkByName or world == nil: raise newException(ValueError, "no current folk snapshot")
  let folk = folkByName[folkName]
  if folk.slot == 0: raise newException(ValueError, "no current folk snapshot")
  var inventory = newJArray()
  for i in 0..<InventorySize:
    let count = world.read[:int32](folk.slot+FolkInventory+i*8+4)
    if count > 0:
      inventory.add %*{"slot":i,"item":itemNames.shortName(world.read[:int32](folk.slot+FolkInventory+i*8)),"count":count}
  let position = %*{"x":world.read[:float64](folk.slot+FolkPosX),"y":world.read[:float64](folk.slot+FolkPosY),"z":world.read[:float64](folk.slot+FolkPosZ)}
  dec devSequence
  let request = ToolRequest(id:devSequence, folk:folkName, name:name, arguments:arguments,
    generation:generation, deadline:getMonoTime().ticks+10_000_000_000)
  let observation = beginObservation(request, folk.memory, inventory, position, tickNow)
  if observation.queries.len == 0: devResults[request.id] = $finishObservation(observation, tickNow)
  else: chatObservations.add observation
  request.id

proc devInspectResult*(id: int): string =
  if devResults.hasKey(id):
    result = devResults[id]
    devResults.del(id)

proc devInspectCancel*(id: int) =
  devResults.del(id)
  var ids: seq[int]
  for queryId, item in chatQueryIds:
    if item.observation.request.id == id: ids.add queryId
  for queryId in ids:
    chatQueryIds.del(queryId)
    outstanding.del(queryId)
  withLock eventLock: queries.keepItIf(it.id notin ids)
  chatObservations.keepItIf(it.request.id != id)

proc devSignals*(): string =
  var value = newJObject()
  for name, folk in folkByName:
    var node = newJObject()
    for key in ["requests", "capability_requests", "request_report", "cleanup_blocked"]:
      if folk.memory.hasKey(key): node[key] = folk.memory[key].copy()
    if folk.memory.hasKey("homestead_blocked") and folk.memory["homestead_blocked"].kind == JObject:
      var blockers = newJObject()
      for choice, blocked in folk.memory["homestead_blocked"]:
        if blocked.kind == JObject:
          var detail = newJObject()
          if blocked.hasKey("reason"): detail["reason"] = blocked["reason"].copy()
          blockers[choice] = detail
      node["homestead_blocked"] = blockers
    if folk.lastError != "": node["runtime_failure"] = %folk.lastError
    value[name] = node
  $value

proc observationReply(request: ToolRequest, value: JsonNode) =
  if request.id < 0: devResults[request.id] = $value
  else: chattools.respond(request, value)

proc processChatTools() =
  ## Bind actions to their live chat and dispatch bounded world reads.
  for request in chattools.poll():
    if request.generation!=generation or getMonoTime().ticks>=request.deadline: continue
    try:
      if request.folk notin folkByName: raise newException(ValueError,"the bot is no longer in this world")
      let folk=folkByName[request.folk]
      if request.name=="game_action":
        if request.turnKey notin folk.pending or not folk.decisionChats.hasKey(request.turnKey):
          raise newException(ValueError,"the original request is no longer pending")
        if not ownership.validUuid(folk.decisionChats[request.turnKey].actor):
          raise newException(ValueError,"the requesting player could not be identified")
        folk.actionCalls.add request
        continue
      if world==nil or folk.slot==0: raise newException(ValueError,"a current world snapshot is unavailable")
      var inventory=newJArray()
      for i in 0..<InventorySize:
        let count=world.read[:int32](folk.slot+FolkInventory+i*8+4)
        if count>0:
          inventory.add %*{"slot":i,"item":itemNames.shortName(world.read[:int32](folk.slot+FolkInventory+i*8)),"count":count}
      let position= %*{"x":world.read[:float64](folk.slot+FolkPosX),"y":world.read[:float64](folk.slot+FolkPosY),"z":world.read[:float64](folk.slot+FolkPosZ)}
      let observation=beginObservation(request,folk.memory,inventory,position,tickNow)
      if observation.queries.len==0: chattools.respond(request,finishObservation(observation,tickNow))
      else: chatObservations.add observation
    except CatchableError as error:
      log("chat tool failed: " & error.msg & "\n" & error.getStackTrace())
      chattools.respond(request,%*{"ok":false,"complete":false,"error":error.msg})
  var dispatched=0
  var remaining: seq[Observation]
  for observation in chatObservations:
    if observation.request.generation!=generation or getMonoTime().ticks>=observation.request.deadline:
      if observation.request.id < 0:
        devResults[observation.request.id] = $(%*{"ok":false,"error":"observation expired or generation changed","complete":false})
      var discardIds: seq[int]
      for id,item in chatQueryIds:
        if item.observation==observation: discardIds.add id
      for id in discardIds:
        chatQueryIds.del(id)
        outstanding.del(id)
      withLock eventLock:
        queries.keepItIf(it.id notin discardIds)
      continue
    if observation.cursor==observation.queries.len and observation.waiting==0:
      try: observationReply(observation.request,finishObservation(observation,tickNow))
      except CatchableError as error:
        log("chat observation failed: " & error.msg & "\n" & error.getStackTrace())
        observationReply(observation.request,%*{"ok":false,"complete":false,"error":error.msg})
      continue
    while observation.cursor<observation.queries.len and dispatched<4 and queries.len<64:
      let id=nextQueryId
      inc nextQueryId
      let index=observation.cursor
      withLock eventLock:
        let kind=if observation.itemValidation and index==observation.queries.high: "recipe" else: observation.queryKind
        queries.add QueryReq(id:id,folk:observation.request.folk,kind:kind,name: $observation.queries[index])
        outstanding[id]=observation.request.folk
      chatQueryIds[id]=(observation,index)
      inc observation.cursor
      inc observation.waiting
      inc dispatched
    remaining.add observation
  chatObservations=remaining

proc queryResult*(id: int, folkName, results: string) =
  ## Java's answer to a world query, including exact guarded write outcomes.
  if folkName notin folkByName or outstanding.getOrDefault(id) != folkName:
    return
  outstanding.del(id)
  let folk = folkByName[folkName]
  if id == folk.exactQuery:
    folk.exactAnsweredAt = snapshotSerial
    let receipt = folk.memory["__transfer"]
    # Record terminal evidence independently of the Lua coroutine/event queue.
    # A malformed or unsupported result is uncertainty, not proof of no write.
    var moved = -1
    var reason = "invalid exact food transfer receipt"
    try:
      let reply = parseBoundedJson(results, 32_768, 8, 512)
      if reply{"ok"} == %false and reply{"moved"} == nil:
        moved = 0
        reason = reply{"error"}.getStr("the exact food transfer was refused")
      elif reply{"ok"} == %true and reply{"moved"} == receipt{"count"}:
        moved = receipt["count"].getInt()
    except CatchableError:
      discard
    receipt["exactMoved"] = %moved
    folk.memoryDirty = true
    folk.exactReply = if moved > 0: %*{"ok":true,"moved":moved}
      else: %*{"ok":false,"error":reason[0..<min(reason.len, 256)]}
    return
  if id in chatQueryIds:
    let item=chatQueryIds[id]
    chatQueryIds.del(id)
    try: item.observation.answers[item.index]=parseBoundedJson(results,65_536,16,8192)
    except CatchableError as error:
      log("invalid chat observation: " & error.msg)
      item.observation.answers[item.index]= %*{"ok":false,"error":"invalid world observation"}
    dec item.observation.waiting
    return
  withLock eventLock:
    folk.events.add Event(kind: ekQuery, queryId: id, results: results)

proc cancelLua*() =
  for L in staged.values: L.close()
  staged.clear()
  candidateBundle = nil

proc prepareLua*(bundle: string) =
  cancelLua()
  let candidate = parseBoundedJson(bundle, 4_194_304, 4, 16)
  if candidate.kind != JObject or candidate.len != DefaultFiles.len:
    raise newException(ValueError, "reload requires the complete four-file Lua bundle")
  for (name, _) in DefaultFiles:
    if not candidate.hasKey(name) or candidate[name].kind != JString or candidate[name].getStr().len > 262_144:
      raise newException(ValueError, "invalid or oversized Lua bundle: " & name)
  candidateBundle = candidate

proc stageLua*(): bool =
  if candidateBundle == nil:
    raise newException(ValueError, "no Lua bundle prepared")
  for folk in folkByName.values:
    if folk.name notin staged:
      let (L, error) = newState(folk, candidateBundle)
      if error != "":
        cancelLua()
        raise newException(ValueError, folk.name & ": " & error)
      staged[folk.name] = L
      return false
  if staged.len != folkByName.len:
    cancelLua()
    raise newException(ValueError, "folk roster changed during reload")
  true

proc requestCheckpoint*() =
  checkpointRequested = true
  for folk in folkByName.values:
    if folk.L != nil:
      folk.L.pushbool(true)
      folk.L.setglobal("reloadRequested")

proc checkpointsReady*(): bool =
  result = true
  for folk in folkByName.values:
    if folk.waitingExact(): return false
    if folk.L != nil:
      cur = folk
      folk.L.budget()
      try:
        if folk.L.eval("reload_ready()") != "true": result = false
      finally:
        folk.L.budget(0)
        cur = nil

proc resumeReload*() =
  checkpointRequested = false
  for folk in folkByName.values:
    if folk.L != nil:
      cur = folk
      folk.L.budget()
      try:
        discard folk.L.eval("reload_abort()")
      finally:
        folk.L.budget(0)
        cur = nil

proc commitLua*() =
  if staged.len != folkByName.len or candidateBundle == nil or not checkpointsReady():
    raise newException(ValueError, "Lua reload has not reached a safe checkpoint")
  inc generation
  decide.setGeneration(generation)
  folks.setGeneration(generation)
  discardChatObservations()
  outstanding.clear()
  queries.setLen(0)
  for name, folk in folkByName.mpairs:
    let previous = folk.L
    folk.L = staged[name]
    if previous != nil: previous.close()
    folk.invHash = 0
    folk.dropsHash = 0
    folk.playersHash = 0
    folk.lastError = ""
    folk.events.keepItIf(it.kind != ekQuery and it.kind != ekDecision)
    for event in folk.decisionChats.values:
      folk.events.insert(event, 0)
    folk.decisionChats.clear()
    folk.pending.setLen(0)
  activeBundle = candidateBundle
  candidateBundle = nil
  staged.clear()
  checkpointRequested = false

proc reloadLua*(): string =
  ## Rebuilds every folk's Lua state now. Returns the errors, if any.
  result = "Lua reload requires the reload coordinator"

proc exportState*(): JsonNode =
  if not checkpointsReady():
    raise newException(ValueError, "bots have not reached checkpoints")
  discardChatObservations()
  result = %*{"bundle": activeBundle, "folks": [], "players": [],
    "blocks": blockNames, "items": itemNames, "nextQueryId": nextQueryId,
    "directory": luaDir, "writes": writes, "despawnedMemory":despawnedMemory,"world": "",
    "publicRecipients":publicRecipients}
  if world != nil:
    var bytes = newSeq[byte](WorldBufferSize)
    copyMem(bytes[0].addr, world, bytes.len)
    result["world"] = %encode(bytes)
  for folk in folkByName.values:
    result["folks"].add %*{"name": folk.name, "entityId": folk.entityId,
      "memory": folk.memory, "override": folk.policyOverride, "events": folk.events,
      "pending": folk.pending, "decisionChats": folk.decisionChats, "remoteLease": folk.remoteLease}
  for id, name in playerNames:
    result["players"].add %*{"id": id, "name": name}
  result["ownership"] = ownership.exportState()

proc importState*(node: JsonNode) =
  if not logsOpen:
    logs.open()
    logsOpen = true
  activeBundle = node["bundle"]
  if activeBundle == nil or activeBundle.kind == JNull:
    activeBundle = newJObject()
    for (name, code) in DefaultFiles: activeBundle[name] = %code
  luaDir = node["directory"].getStr()
  despawnedMemory=if node.hasKey("despawnedMemory"):node["despawnedMemory"].to(Table[string,JsonNode]) else:default(Table[string,JsonNode])
  setNames(0, node["blocks"].to(seq[string]).join("\n"))
  setNames(1, node["items"].to(seq[string]).join("\n"))
  for value in node["players"]:
    playerNames[value["id"].getInt().int32] = value["name"].getStr()
  nextQueryId = node["nextQueryId"].getInt()
  writes = node["writes"].to(seq[string])
  publicRecipients.clear()
  let recipients=node{"publicRecipients"}
  if recipients!=nil and recipients.kind==JObject:
    for actor,name in recipients:
      if ownership.validUuid(actor) and name.kind==JArray:
        for identity in name:
          if identity.kind==JString: publicRecipients.mgetOrPut(actor,@[]).add identity.getStr
  if node.hasKey("ownership"): ownership.importState(node["ownership"])
  else: ownership.load(if luaDir == "": "" else: luaDir.parentDir)
  importQueue = node["folks"].elems
  if node["world"].getStr() != "":
    let decoded = decode(node["world"].getStr())
    if decoded.len != WorldBufferSize:
      raise newException(ValueError, "invalid world snapshot length")
    restoredWorld = newSeq[byte](WorldBufferSize)
    copyMem(restoredWorld[0].addr, decoded[0].unsafeAddr, WorldBufferSize)
    world = cast[Buffer](restoredWorld[0].addr)
    lastPlayerCount = clamp(world.read[:int32](HeaderPlayerCount).int, 0, MaxPlayers)

proc restoreEvent(node: JsonNode): Event =
  ## Older checkpoints have no agent tool evidence on saved events.
  if not node.hasKey("agentEvidence"): node["agentEvidence"] = %""
  if not node.hasKey("agentQueuedAt"): node["agentQueuedAt"] = %0
  node.to(Event)

proc restoreStep*(): bool =
  if importQueue.len > 0:
    let value = importQueue[0]
    let name = value["name"].getStr()
    let folk = Folk(name: name, entityId: value["entityId"].getInt().int32,
      memory: value["memory"].copy(), memoryDirty: true,
      policyOverride: value["override"].getStr(), pending: value["pending"].to(seq[string]))
    for event in value["events"]: folk.events.add restoreEvent(event)
    for key, event in value["decisionChats"]: folk.decisionChats[key] = restoreEvent(event)
    folk.remoteLease = value{"remoteLease"}.getStr()
    if world != nil:
      for i in 0 ..< clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks):
        if world.read[:int32](folkSlot(i) + FolkEntityId) == folk.entityId:
          folk.slot = folkSlot(i)
    folk.rebuild()
    if folk.L == nil:
      raise newException(ValueError, name & ": " & folk.lastError)
    folkByName[name] = folk
    importQueue.delete(0)
    return false
  true

# --- Per tick ---------------------------------------------------------------

proc setNum(L: PState, name: string, v: float64) =
  L.pushnumber(v)
  L.setfield(-2, name.cstring)

proc setInt(L: PState, name: string, v: int64) =
  L.pushinteger(v)
  L.setfield(-2, name.cstring)

proc setLook(L: PState, base, hitOff, xOff, yOff, zOff, blockOff: int) =
  ## Sets or clears `look` on the table on top of the stack, reusing the
  ## existing look table when there is one.
  if world.read[:uint8](base + hitOff) == 0:
    L.pushnil()
    L.setfield(-2, "look")
    return
  if L.getfield(-1, "look") != TTABLE:
    L.pop()
    L.createtable(0, 4)
    L.pushvalue(-1)
    L.setfield(-3, "look")
  L.setInt("x", world.read[:int32](base + xOff))
  L.setInt("y", world.read[:int32](base + yOff))
  L.setInt("z", world.read[:int32](base + zOff))
  L.pushstring(blockNames.shortName(world.read[:int32](base + blockOff)))
  L.setfield(-2, "block")
  L.pop()

proc globalTable(L: PState, name: cstring, nrec: cint) =
  ## Pushes global `name`, creating it as a table if it isn't one.
  if L.getglobal(name) != TTABLE:
    L.pop()
    L.createtable(0, nrec)
    L.pushvalue(-1)
    L.setglobal(name)

proc entry(L: PState, i: int, nrec: cint) =
  ## Pushes arr[i] of the array on top of the stack, creating it as a table
  ## if needed, so per-tick lists reuse their tables instead of allocating.
  if L.geti(-1, i) != TTABLE:
    L.pop()
    L.createtable(0, nrec)
    L.pushvalue(-1)
    L.seti(-3, i)

proc truncate(L: PState, count: int) =
  ## Removes entries past `count` from the array on top of the stack.
  var i = count + 1
  while i <= MaxContainerSlots and L.geti(-1, i) != TNIL:
    L.pop()
    L.pushnil()
    L.seti(-2, i)
    inc i
  if i <= MaxContainerSlots: L.pop()

proc isGlobalTable(L: PState, name: cstring): bool =
  result = L.getglobal(name) == TTABLE
  L.pop()

proc regionHash(offset, len: int): Hash =
  hashData(world[offset].addr, len)

proc updateDrops(L: PState, s, dropCount: int) =
  L.globalTable("drops", 0)
  for i in 0 ..< dropCount:
    let d = s + FolkDrops + i * DropSize
    L.entry(i + 1, 5)
    L.setNum("x", world.read[:float64](d + DropPosX))
    L.setNum("y", world.read[:float64](d + DropPosY))
    L.setNum("z", world.read[:float64](d + DropPosZ))
    L.pushstring(itemNames.shortName(world.read[:int32](d + DropItem)))
    L.setfield(-2, "item")
    L.setInt("count", world.read[:int32](d + DropCount))
    L.pop()
  L.truncate(dropCount)
  L.pop()

proc updatePlayers(L: PState, playerCount: int) =
  L.globalTable("players", 0)
  for i in 0 ..< playerCount:
    let p = playerSlot(i)
    let id = world.read[:int32](p + PlayerEntityId)
    L.entry(i + 1, 6)
    L.setInt("id", id)
    L.pushstring(playerNames.getOrDefault(id))
    L.setfield(-2, "name")
    L.setNum("x", world.read[:float64](p + PlayerPosX))
    L.setNum("y", world.read[:float64](p + PlayerPosY))
    L.setNum("z", world.read[:float64](p + PlayerPosZ))
    L.setLook(p, PlayerLookHit, PlayerLookX, PlayerLookY, PlayerLookZ, PlayerLookBlock)
    if L.getfield(-1, "look") == TTABLE:
      let hi = world.read[:uint64](p + PlayerLookStorageHi)
      let lo = world.read[:uint64](p + PlayerLookStorageLo)
      if hi == 0 and lo == 0: L.pushnil()
      else:
        let id = (toHex(hi, 16) & toHex(lo, 16)).toLowerAscii
        L.pushstring(id[0..7] & "-" & id[8..11] & "-" & id[12..15] & "-" & id[16..19] & "-" & id[20..31])
      L.setfield(-2, "storageId")
    L.pop()
    L.pop()
  L.truncate(playerCount)
  L.pop()

proc pushWorld(L: PState, playerCount: int) =
  ## Refreshes the Lua view of the snapshot, reusing tables: `me`, `drops` and
  ## `players` are updated in place, `inventory` is rebuilt only when it
  ## changed.
  let s = cur.slot
  L.globalTable("me", 20)
  L.setInt("id", cur.entityId)
  L.pushstring(cur.name)
  L.setfield(-2, "name")
  L.pushstring(cur.memory{"display_name"}.getStr(cur.name))
  L.setfield(-2,"displayName")
  L.setNum("x", folkF64(FolkPosX))
  L.setNum("y", folkF64(FolkPosY))
  L.setNum("z", folkF64(FolkPosZ))
  L.setNum("vx", world.read[:float32](s + FolkVelX))
  L.setNum("vy", world.read[:float32](s + FolkVelY))
  L.setNum("vz", world.read[:float32](s + FolkVelZ))
  L.setNum("yaw", world.read[:float32](s + FolkYaw))
  L.setNum("pitch", world.read[:float32](s + FolkPitch))
  L.setNum("health", world.read[:float32](s + FolkHealth))
  L.setNum("mining", world.read[:float32](s + FolkMining))
  L.setInt("slot", world.read[:int32](s + FolkSelectedSlot))
  L.pushbool(world.read[:uint8](s + FolkOnGround) != 0)
  L.setfield(-2, "onGround")
  L.pushbool(world.read[:uint8](s + FolkHorizontalCollision) != 0)
  L.setfield(-2, "blocked")
  L.setLook(s, FolkLookHit, FolkLookX, FolkLookY, FolkLookZ, FolkLookBlock)
  if world.read[:uint8](s + FolkLookHit) != 0:
    discard L.getfield(-1, "look")
    L.setInt("face", world.read[:uint8](s + FolkLookFace).int)
    L.pop()
  let containerCount = world.read[:int32](s + FolkContainerCount).int
  if containerCount < 0:
    L.pushnil()
  else:
    L.createtable(cint(containerCount), 0)
    var n = 1
    for i in 0 ..< min(containerCount, MaxContainerSlots):
      let
        item = world.read[:int32](s + FolkContainer + i * 8)
        count = world.read[:int32](s + FolkContainer + i * 8 + 4)
      if count > 0:
        L.createtable(0, 3)
        L.setInt("slot", i)
        L.pushstring(itemNames.shortName(item))
        L.setfield(-2, "item")
        L.setInt("count", count)
        L.seti(-2, n)
        inc n
  L.setfield(-2, "container")
  L.pop()

  let invHash = regionHash(s + FolkInventory, InventorySize * 8)
  if invHash != cur.invHash or not L.isGlobalTable("inventory"):
    cur.invHash = invHash
    L.createtable(InventorySize, 0)
    var n = 1
    for i in 0 ..< InventorySize:
      let
        item = world.read[:int32](s + FolkInventory + i * 8)
        count = world.read[:int32](s + FolkInventory + i * 8 + 4)
      if count > 0:
        L.createtable(0, 4)
        L.setInt("slot", i)
        L.pushstring(itemNames.shortName(item))
        L.setfield(-2, "item")
        L.setInt("id", item)
        L.setInt("count", count)
        L.seti(-2, n)
        inc n
    L.setglobal("inventory")

  let dropCount = clamp(world.read[:int32](s + FolkDropCount).int, 0, MaxDrops)
  # This flag must exist even when an initially empty drop table hits the
  # unchanged-data cache. Saturation is unknown, never proof of absence.
  L.pushbool(dropCount < MaxDrops)
  L.setglobal("dropsComplete")
  let dropsHash = regionHash(s + FolkDropCount, 4) !& regionHash(s + FolkDrops, dropCount * DropSize)
  if dropsHash != cur.dropsHash or not L.isGlobalTable("drops"):
    cur.dropsHash = dropsHash
    L.updateDrops(s, dropCount)

  let playersHash = regionHash(PlayersOffset, playerCount * PlayerSlotSize) !& hash(playerNames.len)
  if playersHash != cur.playersHash or not L.isGlobalTable("players"):
    cur.playersHash = playersHash
    L.updatePlayers(playerCount)

  L.pushinteger(tickNow)
  L.setglobal("tick")

proc callGlobal(folk: Folk, fn: string, nargs: int): bool =
  ## Calls a global Lua function with `nargs` values already pushed on top of
  ## it. Skips quietly if the policy doesn't define it. False on error.
  let L = folk.L
  let err = L.call(nargs)
  if err != "":
    folk.fail(fn & ": " & err)
    return false
  true

proc prepare(L: PState, fn: string): bool =
  if L.getglobal(fn.cstring) != TFUNCTION:
    L.pop()
    return false
  true

proc remoteControl*(name, lease, op, id, code: string): string =
  ## The host calls this on the server thread after checking the controller.
  ## User Lua executes only in the disconnected program sandbox.
  let folk = folkByName.getOrDefault(name)
  if op == "suspend":
    if folk != nil and folk.remoteLease == lease: folk.remoteLease = ""
    return "{\"ok\":true}"
  if folk == nil or folk.L == nil or ownership.owned(name):
    raise newException(ValueError, "remote bot is offline or has a local owner")
  let L = folk.L
  cur = folk
  defer:
    L.budget(0)
    L.settop(0)
    cur = nil
  if not L.prepare("remoteControl"):
    raise newException(ValueError, "the loaded policy does not support remote jobs")
  if op == "enable":
    if not folk.memory{"__remote"}.getBool():
      for key in ["__job", "__transfer", "background_job", "job", "requests", "pending_chats"]:
        let value = folk.memory{key}
        if value != nil and value.kind != JNull and (value.kind != JArray or value.len > 0):
          raise newException(ValueError, "remote mode requires a dedicated bot without local work")
      folk.memory["__remote"] = %true
      folk.memoryDirty = true
      folk.saveMemory()
    folk.remoteLease = lease
    return "{\"ok\":true}"
  if lease == "" or folk.remoteLease != lease or op notin ["submit", "submit_event", "status", "cancel"]:
    raise newException(ValueError, "remote controller is unavailable")
  var payload = %*{"id": id}
  if op in ["submit", "submit_event"]:
    var program = code
    if op == "submit_event":
      let event = parseBoundedJson(code, 32_768, 8, 64)
      if not ownership.validUuid(event{"actor"}.getStr) or
          event{"recipient"}.getStr notin ["", event{"actor"}.getStr]:
        raise newException(ValueError, "remote player context is unavailable")
      payload["event"] = event
      program = event["lua"].getStr
      event.delete("lua")
    payload["pending"] = nextRemote(program, newJArray())
    payload["code"] = %program
  L.budget(20_000, 5)
  L.pushstring(if op == "submit_event": "submit" else: op)
  L.pushstring(lease)
  L.pushJson(payload)
  let error = L.call(3, 1)
  if error != "": raise newException(ValueError, error)
  let response = L.toJson(-1)
  response["version"] = %1
  let results = response{"results"}
  if results != nil and results.kind == JObject and results.len == 0:
    response["results"] = newJArray()
  elif results != nil and results.kind == JArray:
    for receipt in results:
      let items = receipt{"inventory"}
      if items != nil and items.kind == JObject and items.len == 0:
        receipt["inventory"] = newJArray()
  result = $response

proc pushResults(L: PState, results: string) =
  if results.startsWith("{"):
    L.pushJson(parseBoundedJson(results, 131_072, 8, 2048))
    return
  if results.startsWith("error:"):
    L.pushbool(false)
    return
  L.createtable(0, 0)
  var n = 1
  for part in results.split(';'):
    let c = part.split(',')
    if c.len notin 3 .. 4:
      continue
    try:
      L.createtable(0, 4)
      L.setInt("x", parseInt(c[0]))
      L.setInt("y", parseInt(c[1]))
      L.setInt("z", parseInt(c[2]))
      if c.len == 4:
        L.pushstring(c[3])
        L.setfield(-2, "block")
      L.seti(-2, n)
      inc n
    except ValueError:
      L.pop()

proc runFolk(folk: Folk, playerCount: int) =
  let L = folk.L
  folk.action = Action(
    yaw: world.read[:float32](folk.slot + FolkYaw),
    pitch: world.read[:float32](folk.slot + FolkPitch),
    selectSlot: -1, swapFrom: -1)
  if L == nil:
    return
  cur = folk
  L.budget()
  defer:
    L.budget(0)
    L.settop(0)
    cur = nil
    folk.inChat = false
  timed(2):
    pushWorld(L, playerCount)
  var events: seq[Event]
  withLock eventLock:
    swap(events, folk.events)
  let t0 = getMonoTime()
  for e in events:
    case e.kind
    of ekChat:
      if L.prepare("on_chat"):
        folk.activeChat = e
        folk.inChat = true
        L.pushinteger(e.senderId)
        L.pushstring(e.sender)
        L.pushstring(e.text)
        L.pushstring(e.key)
        L.pushstring(e.recipient)
        L.pushstring(e.actor)
        discard folk.callGlobal("on_chat", 6)
        folk.inChat = false
    of ekDecision:
      if folk.decisionChats.hasKey(e.key):
        folk.activeChat=folk.decisionChats[e.key]
        folk.inChat=true
        folk.agentEvidence=e.agentEvidence
        folk.agentQueuedAt=e.agentQueuedAt
      if L.prepare("on_decision"):
        L.pushstring(e.key)
        L.pushstring(e.choice)
        if e.results.startsWith("{"): L.pushJson(parseBoundedJson(e.results, 16_384, 8, 512))
        else: L.pushnil()
        discard folk.callGlobal("on_decision", 3)
      folk.inChat=false
      folk.agentEvidence.setLen(0)
      folk.decisionChats.del(e.key)
    of ekQuery:
      if L.prepare("on_query"):
        L.pushinteger(e.queryId)
        L.pushResults(e.results)
        discard folk.callGlobal("on_query", 2)
  for request in move(folk.actionCalls):
    if request.generation!=generation or getMonoTime().ticks>=request.deadline: continue
    let details=parseBoundedJson(request.arguments,4096,8,512)
    if request.turnKey notin folk.pending or not folk.decisionChats.hasKey(request.turnKey) or
        not L.prepare("on_agent_action"):
      chattools.respond(request,%*{"ok":false,"error":"the original request is no longer pending"})
      continue
    folk.activeChat=folk.decisionChats[request.turnKey]
    folk.inChat=true
    folk.handlingAction=true
    folk.actionMessages.setLen(0)
    let before=folk.memory{"request_sequence"}.getInt
    L.pushstring(request.turnKey)
    L.pushstring(details{"choice"}.getStr)
    L.pushJson(details{"arguments"})
    let ok=folk.callGlobal("on_agent_action",3)
    folk.handlingAction=false
    folk.inChat=false
    let after=folk.memory{"request_sequence"}.getInt
    let receipt = %*{"ok":ok,"policy_reply":folk.actionMessages.join(" ")}
    if after>before: receipt["queued_request_ids"] = %(toSeq(before+1..after))
    if not ok: receipt["error"] = %"the game could not finish handling the action"
    chattools.respond(request,receipt)
    folk.actionMessages.setLen(0)
  profile[3] += (getMonoTime() - t0).inNanoseconds
  let t1 = getMonoTime()
  var ok = true
  if folk.memory{"__remote"}.getBool():
    if folk.remoteLease != "" and not ownership.owned(folk.name) and L.prepare("remoteUpdate"):
      L.pushstring(folk.remoteLease)
      ok = folk.callGlobal("remoteUpdate", 1)
  elif L.prepare("update"):
    ok = folk.callGlobal("update", 0)
  if not ok:
    folk.action = Action(yaw: folk.action.yaw, pitch: folk.action.pitch, selectSlot: -1, swapFrom: -1)
  profile[4] += (getMonoTime() - t1).inNanoseconds
  if L.gettop() != 0:
    folk.fail("Lua stack left unbalanced (" & $L.gettop() & ")")
    L.settop(0)
  cur = nil

proc memorySnapshot*(folkName: string): JsonNode =
  ## Copy an actor's remembered state for its host-side monitor.
  if folkName in folkByName: folkByName[folkName].memory.copy()
  else: newJObject()

proc flushMemory*(folkName: string) =
  ## Queue the actor's dirty checkpoint for its host's existing IO worker.
  if folkName in folkByName: folkByName[folkName].saveMemory()

proc evalLua*(folkName, code: string): string =
  ## Runs a snippet in a folk's Lua state against the latest snapshot.
  if folkName notin folkByName:
    return "error: no folk named " & folkName
  let folk = folkByName[folkName]
  if folk.L == nil:
    return "error: " & folk.name & " has no working Lua state: " & folk.lastError
  if world == nil or folk.slot == 0:
    return "error: no snapshot yet"
  cur = folk
  folk.L.budget()
  try:
    pushWorld(folk.L, lastPlayerCount)
    result = folk.L.eval(code)
  except CatchableError as e:
    result = "error: " & e.msg
  finally:
    folk.L.budget(0)
    folk.L.settop(0)
    cur = nil

proc writeAction(actions: Buffer, i: int, a: Action) =
  let s = actionSlot(i)
  actions.write(s + ActionForward, a.forward)
  actions.write(s + ActionStrafe, a.strafe)
  actions.write(s + ActionYaw, a.yaw)
  actions.write(s + ActionPitch, a.pitch)
  actions.write(s + ActionJump, uint8(a.jump))
  actions.write(s + ActionSprint, uint8(a.sprint))
  actions.write(s + ActionSneak, uint8(a.sneak))
  actions.write(s + ActionMine, uint8(a.mine))
  actions.write(s + ActionUse, uint8(a.use))
  actions.write(s + ActionDeposit, uint8(a.deposit))
  actions.write(s + ActionSelectSlot, a.selectSlot)
  actions.write(s + ActionDepositItem, a.depositItem)
  actions.write(s + ActionWithdraw, uint8(a.withdraw))
  actions.write(s + ActionWithdrawItem, a.withdrawItem)
  actions.write(s + ActionCraft, uint8(a.craft))
  actions.write(s + ActionCraftItem, a.craftItem)
  actions.write(s + ActionSwapFrom, a.swapFrom)
  actions.write(s + ActionSwapTo, a.swapTo)

proc tick*(worldBuf, actions: Buffer) =
  world = worldBuf
  tickNow = world.read[:int64](HeaderTick)
  inc snapshotSerial
  timed(0):
    for d in decide.poll():
      deliverDecision(d)
    for turn in folks.pollStorageTurns(): deliverAgentTurn(turn)
  memories.poll()
  inc profileTicks
  if profileTicks >= ProfileEveryTicks:
    var line = "profile per tick:"
    for i, name in ProfileNames:
      line.add " " & name & " " & formatFloat(profile[i].float / profileTicks.float / 1000, ffDecimal, 1) & "us"
      profile[i] = 0
    log(line)
    profileTicks = 0
  inc ticksSinceSave
  if ticksSinceSave >= SaveMemoryEveryTicks:
    ticksSinceSave = 0
    for folk in folkByName.values:
      folk.saveMemory()

  let
    folkCount = clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks)
    playerCount = clamp(world.read[:int32](HeaderPlayerCount).int, 0, MaxPlayers)
  lastPlayerCount = playerCount
  for i in 0 ..< folkCount:
    let
      slot = folkSlot(i)
      id = world.read[:int32](slot + FolkEntityId)
    var action = Action(
      yaw: world.read[:float32](slot + FolkYaw),
      pitch: world.read[:float32](slot + FolkPitch),
      selectSlot: -1, swapFrom: -1)
    for folk in folkByName.values:
      if folk.entityId == id:
        folk.slot = slot
        folk.snapshotAt = snapshotSerial
        try:
          folk.runFolk(playerCount)
        except CatchableError as e:
          folk.fail(e.msg)
          folk.action = action
        action = folk.action
        break
    writeAction(actions, i, action)
  processChatTools()
