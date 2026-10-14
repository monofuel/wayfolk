## Runs each folk's Lua policy once per server tick against the shared
## buffers. Lua can read the snapshot and set the folk's inputs, nothing else.

import
  std/[base64, hashes, json, locks, math, monotimes, os, sequtils, sets, strutils, tables, times],
  bridge, lua53, decide, navigation, boundedjson
from folks import nil

const
  SaveMemoryEveryTicks = 100
  MaxQueryRadius = 24
  EyeHeight = 1.62
  DefaultFiles = [
    ("lib.lua", staticRead("lua/lib.lua")),
    ("skills.lua", staticRead("lua/skills.lua")),
    ("build.lua", staticRead("lua/build.lua")),
    ("policy.lua", staticRead("lua/policy.lua"))
  ]

type
  EventKind = enum
    ekChat, ekDecision, ekQuery

  Event = object
    kind: EventKind
    senderId: int32
    sender, text, key, choice: string
    queryId: int
    results: string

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
    decisionChats: Table[string, Event]
    invHash, dropsHash, playersHash: Hash

var
  luaDir: string
  folkByName: OrderedTable[string, Folk]
  playerNames: Table[int32, string]
  blockNames, itemNames: seq[string]
  blockIds, itemIds: Table[string, int32]
  queries: seq[QueryReq]
  nextQueryId = 1
  eventLock: Lock
  logs: Channel[string]
  cur: Folk
  world: Buffer
  tickNow: int64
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

proc pushJson(L: PState, node: JsonNode) =
  case node.kind
  of JNull: L.pushnil()
  of JBool: L.pushbool(node.getBool)
  of JInt: L.pushinteger(node.getBiggestInt)
  of JFloat: L.pushnumber(node.getFloat)
  of JString: L.pushstring(node.getStr)
  of JArray:
    L.createtable(cint(node.len), 0)
    for i, v in node.elems:
      L.pushJson(v)
      L.seti(-2, i + 1)
  of JObject:
    L.createtable(0, cint(node.len))
    for k, v in node.fields:
      L.pushJson(v)
      L.setfield(-2, k.cstring)

proc memoryPath(name: string): string =
  if name.len notin 1 .. 64 or name.anyIt(it notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}):
    raise newException(ValueError, "invalid folk name for persistent memory")
  luaDir.parentDir / "memory" / (name & ".json")

proc memoryDocument(text: string): JsonNode =
  result = parseBoundedJson(text, 65_536, 16, 4096)
  if result.kind != JObject:
    raise newException(ValueError, "persistent memory must be an object")

proc loadMemory(folk: Folk) =
  folk.memory = newJObject()
  if luaDir == "":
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

proc luaSay(L: PState): cint {.cdecl.} =
  if L.toString(1).len > 4096: raise newException(ValueError, "chat message exceeds size limit")
  try:
    folks.say(cur.name, L.toString(1))
  except CatchableError:
    discard

proc luaReply(L: PState): cint {.cdecl.} =
  if L.toString(1).len > 16_384: raise newException(ValueError, "reply hint exceeds size limit")
  ## reply(hint?): ask the chat LLM for one line, steered by `hint`.
  try:
    folks.reply(cur.name, L.toString(1))
  except CatchableError:
    discard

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
  ## decide(key, instructions, options, state) -> true if a request was sent.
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
  try:
    decide.ask(job)
    cur.pending.add key
    if cur.inChat: cur.decisionChats[key] = cur.activeChat
    L.pushbool(true)
  except CatchableError:
    L.pushbool(false)
  1

proc luaFindBlocks(L: PState): cint {.cdecl.} =
  ## query.findBlocks(name, radius) -> request id; answered via on_query.
  ## `name` may use `*` as a wildcard, e.g. "*_log".
  if L.kind(1) != TSTRING or L.toString(1).len > 256 or queries.len >= 64:
    raise newException(ValueError, "invalid block query or too many queued queries")
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    queries.add QueryReq(id: id, folk: cur.name, kind: "findBlocks",
      name: L.toString(1), radius: clamp(L.toInt(2, 16).int, 1, MaxQueryRadius))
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
  L.enqueueInteraction("inspect", $(%*{"x": L.toInt(1), "y": L.toInt(2), "z": L.toInt(3)}))

proc luaInteract(L: PState): cint {.cdecl.} =
  ## Request a survival interaction; Java checks reach and the current block.
  let payload = L.toJson(1)
  if payload.kind != JObject:
    raise newException(ValueError, "world interaction must be an object")
  L.enqueueInteraction("interact", $payload)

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
      luaBlockNameAt, luaResetBudget]:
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
  L.register("reply", luaReply)
  L.register("log", luaLog)
  L.register("status", luaStatus)
  L.register("decide", luaDecide)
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
  L.setglobal("query")
  L.createtable(0, 3)
  L.setFn("get", luaMemoryGet)
  L.setFn("set", luaMemorySet)
  L.setFn("keys", luaMemoryKeys)
  L.setglobal("memory")

# --- States and files ------------------------------------------------------

proc filePath(name: string): string =
  luaDir / name

proc pushWorld(L: PState, playerCount: int)

proc newState(folk: Folk, bundle: JsonNode = nil): (PState, string) =
  let L = newstate()
  if L == nil:
    return (nil, "could not allocate Lua state")
  let previous = cur
  let context = Folk(name: folk.name, entityId: folk.entityId,
    slot: folk.slot, memory: folk.memory.copy(), staging: true)
  cur = context
  defer: cur = previous
  try:
    L.budget()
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
      let err = L.load(code, name)
      if err != "":
        raise newException(LuaError, name & ": " & err)
    for name in ["update", "on_chat", "on_decision", "on_query", "on_task_done"]:
      let kind = L.getglobal(name.cstring)
      L.pop()
      if kind != TFUNCTION and (name == "update" or kind != TNIL):
        raise newException(LuaError, name & " must be a function")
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
  for folk in folkByName.values:
    folk.saveMemory()
    if folk.L != nil:
      folk.L.close()
  folkByName = default(OrderedTable[string, Folk])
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
  blockNames = @[]
  itemNames = @[]
  blockIds = default(Table[string, int32])
  itemIds = default(Table[string, int32])
  importQueue = @[]
  restoredWorld = @[]
  luaDir = ""
  if logsOpen:
    while logs.tryRecv().dataAvailable: discard
    logs.close()
    logs = default(Channel[string])
    logsOpen = false

proc addFolk*(name: string, entityId: int32) =
  let folk = Folk(name: name, entityId: entityId)
  folk.loadMemory()
  folk.rebuild()
  folkByName[name] = folk

proc removeFolk*(name: string) =
  if name in folkByName:
    let folk = folkByName[name]
    folk.saveMemory()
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

proc heard*(senderId: int32, sender, text: string) =
  ## A human said something; every folk gets an `on_chat` event.
  withLock eventLock:
    playerNames[senderId] = sender
    let messageKey = "chat:" & $getMonoTime().ticks & ":" & $nextQueryId
    inc nextQueryId
    for folk in folkByName.values:
      folk.events.add Event(kind: ekChat, senderId: senderId,
        sender: sender, text: text, key: messageKey)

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
    folk.decisionChats.del(d.key)
    log(d.folk & ": decide(" & d.key & ") failed: " & d.error)
  withLock eventLock:
    folk.events.add Event(kind: ekDecision, key: d.key, choice: (if d.error == "": d.choice else: ""))

proc pendingQueries*(): int =
  withLock eventLock:
    result = queries.len

proc takeQuery*(): QueryReq =
  withLock eventLock:
    if queries.len > 0:
      result = queries[0]
      queries.delete(0)

proc queryResult*(id: int, folkName, results: string) =
  ## Java's answer to a query: "x,y,z;x,y,z".
  if folkName notin folkByName or outstanding.getOrDefault(id) != folkName:
    return
  outstanding.del(id)
  withLock eventLock:
    folkByName[folkName].events.add Event(kind: ekQuery, queryId: id, results: results)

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
  result = %*{"bundle": activeBundle, "folks": [], "players": [],
    "blocks": blockNames, "items": itemNames, "nextQueryId": nextQueryId,
    "directory": luaDir, "writes": writes, "world": ""}
  if world != nil:
    var bytes = newSeq[byte](WorldBufferSize)
    copyMem(bytes[0].addr, world, bytes.len)
    result["world"] = %encode(bytes)
  for folk in folkByName.values:
    result["folks"].add %*{"name": folk.name, "entityId": folk.entityId,
      "memory": folk.memory, "override": folk.policyOverride, "events": folk.events,
      "pending": folk.pending, "decisionChats": folk.decisionChats}
  for id, name in playerNames:
    result["players"].add %*{"id": id, "name": name}

proc importState*(node: JsonNode) =
  if not logsOpen:
    logs.open()
    logsOpen = true
  activeBundle = node["bundle"]
  if activeBundle == nil or activeBundle.kind == JNull:
    activeBundle = newJObject()
    for (name, code) in DefaultFiles: activeBundle[name] = %code
  luaDir = node["directory"].getStr()
  setNames(0, node["blocks"].to(seq[string]).join("\n"))
  setNames(1, node["items"].to(seq[string]).join("\n"))
  for value in node["players"]:
    playerNames[value["id"].getInt().int32] = value["name"].getStr()
  nextQueryId = node["nextQueryId"].getInt()
  writes = node["writes"].to(seq[string])
  importQueue = node["folks"].elems
  if node["world"].getStr() != "":
    let decoded = decode(node["world"].getStr())
    if decoded.len != WorldBufferSize:
      raise newException(ValueError, "invalid world snapshot length")
    restoredWorld = newSeq[byte](WorldBufferSize)
    copyMem(restoredWorld[0].addr, decoded[0].unsafeAddr, WorldBufferSize)
    world = cast[Buffer](restoredWorld[0].addr)
    lastPlayerCount = clamp(world.read[:int32](HeaderPlayerCount).int, 0, MaxPlayers)

proc restoreStep*(): bool =
  if importQueue.len > 0:
    let value = importQueue[0]
    let name = value["name"].getStr()
    let folk = Folk(name: name, entityId: value["entityId"].getInt().int32,
      memory: value["memory"].copy(), memoryDirty: true,
      policyOverride: value["override"].getStr(), events: value["events"].to(seq[Event]),
      pending: value["pending"].to(seq[string]), decisionChats: value["decisionChats"].to(Table[string, Event]))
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
        discard folk.callGlobal("on_chat", 4)
        folk.inChat = false
    of ekDecision:
      if L.prepare("on_decision"):
        L.pushstring(e.key)
        L.pushstring(e.choice)
        discard folk.callGlobal("on_decision", 2)
      folk.decisionChats.del(e.key)
    of ekQuery:
      if L.prepare("on_query"):
        L.pushinteger(e.queryId)
        L.pushResults(e.results)
        discard folk.callGlobal("on_query", 2)
  profile[3] += (getMonoTime() - t0).inNanoseconds
  let t1 = getMonoTime()
  if L.prepare("update") and not folk.callGlobal("update", 0):
    folk.action = Action(yaw: folk.action.yaw, pitch: folk.action.pitch, selectSlot: -1, swapFrom: -1)
  profile[4] += (getMonoTime() - t1).inNanoseconds
  if L.gettop() != 0:
    folk.fail("Lua stack left unbalanced (" & $L.gettop() & ")")
    L.settop(0)
  cur = nil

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
  timed(0):
    for d in decide.poll():
      deliverDecision(d)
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
        try:
          folk.runFolk(playerCount)
        except CatchableError as e:
          folk.fail(e.msg)
          folk.action = action
        action = folk.action
        break
    writeAction(actions, i, action)
