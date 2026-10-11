## Runs each folk's Lua policy once per server tick against the shared
## buffers. Lua can read the snapshot and set the folk's inputs, nothing else.

import
  std/[locks, math, os, tables, times],
  bridge, lua53, decide
from folks import nil

const
  InstrBudget = 200_000
  ReloadEveryTicks = 20
  EyeHeight = 1.62
  DefaultFiles = [
    ("skills.lua", staticRead("lua/skills.lua")),
    ("policy.lua", staticRead("lua/policy.lua"))
  ]

type
  EventKind = enum
    ekChat, ekDecision

  Event = object
    kind: EventKind
    senderId: int32
    sender, text, key, choice: string

  Action = object
    forward, strafe, yaw, pitch: float32
    jump, sprint, sneak: bool

  Folk = ref object
    name: string
    entityId: int32
    L: PState
    events: seq[Event]
    pending: seq[string]
    lastError: string
    action: Action
    slot: int

var
  luaDir: string
  stamps: seq[Time]
  folkByName: OrderedTable[string, Folk]
  playerNames: Table[int32, string]
  eventLock: Lock
  logs: Channel[string]
  cur: Folk
  world: Buffer
  tickNow: int64
  ticksSinceReload: int
  lastPlayerCount: int

initLock(eventLock)
logs.open()

proc log*(line: string) =
  logs.send(line)

proc pendingLogs*(): int =
  logs.peek()

proc takeLog*(): string =
  let (ok, line) = logs.tryRecv()
  if ok: line else: ""

proc fail(folk: Folk, msg: string) =
  ## Logs a policy error once until it changes.
  if msg != folk.lastError:
    folk.lastError = msg
    log(folk.name & ": " & msg)

# --- Lua API ---------------------------------------------------------------

proc folkF64(offset: int): float64 =
  world.read[:float64](cur.slot + offset)

proc luaMove(L: PState): cint {.cdecl.} =
  cur.action.forward = clamp(L.toNumber(1).float32, -1, 1)
  cur.action.strafe = clamp(L.toNumber(2).float32, -1, 1)

proc luaLook(L: PState): cint {.cdecl.} =
  cur.action.yaw = L.toNumber(1, cur.action.yaw).float32
  cur.action.pitch = clamp(L.toNumber(2, cur.action.pitch).float32, -90, 90)

proc luaLookAt(L: PState): cint {.cdecl.} =
  let
    dx = L.toNumber(1) - folkF64(FolkPosX)
    dy = L.toNumber(2) - (folkF64(FolkPosY) + EyeHeight)
    dz = L.toNumber(3) - folkF64(FolkPosZ)
  cur.action.yaw = radToDeg(arctan2(-dx, dz)).float32
  cur.action.pitch = (-radToDeg(arctan2(dy, sqrt(dx * dx + dz * dz)))).float32

proc onArg(L: PState): bool =
  L.kind(1) == TNIL or L.toBool(1)

proc luaJump(L: PState): cint {.cdecl.} =
  cur.action.jump = true

proc luaSprint(L: PState): cint {.cdecl.} =
  cur.action.sprint = L.onArg()

proc luaSneak(L: PState): cint {.cdecl.} =
  cur.action.sneak = L.onArg()

proc luaSay(L: PState): cint {.cdecl.} =
  try:
    folks.say(cur.name, L.toString(1))
  except CatchableError:
    discard

proc luaLog(L: PState): cint {.cdecl.} =
  try:
    log(cur.name & ": " & L.toString(1))
  except CatchableError:
    discard

proc luaDecide(L: PState): cint {.cdecl.} =
  ## decide(key, instructions, options, state) -> true if a request was sent.
  let key = L.toString(1)
  if key in cur.pending or L.kind(3) != TTABLE:
    L.pushbool(false)
    return 1
  var job = DecisionJob(folk: cur.name, key: key,
    instructions: L.toString(2), state: L.toString(4))
  L.pushnil()
  while L.next(3) != 0:
    job.options.add((L.toString(-2), L.toString(-1)))
    L.pop()
  if job.options.len == 0:
    L.pushbool(false)
    return 1
  try:
    decide.ask(job)
    cur.pending.add key
    L.pushbool(true)
  except CatchableError:
    L.pushbool(false)
  1

proc gridIndex(L: PState): int =
  let
    dx = L.toInt(1).int + GridWidth div 2
    dy = L.toInt(2).int + 2
    dz = L.toInt(3).int + GridDepth div 2
  if dx notin 0 ..< GridWidth or dy notin 0 ..< GridHeight or dz notin 0 ..< GridDepth:
    return -1
  dx + dz * GridWidth + dy * GridWidth * GridDepth

proc luaBlockAt(L: PState): cint {.cdecl.} =
  let i = L.gridIndex()
  if i < 0:
    L.pushnil()
  else:
    L.pushinteger(world.read[:int32](cur.slot + FolkGrid + i * 4))
  1

proc luaBlockSolid(L: PState): cint {.cdecl.} =
  let i = L.gridIndex()
  if i < 0:
    L.pushnil()
  else:
    L.pushbool(world.read[:int32](cur.slot + FolkGrid + i * 4) != 0)
  1

proc countHook(L: PState, ar: pointer) {.cdecl, stackTrace: off, lineTrace: off.} =
  # lua_error longjmps out of this frame, so it must hold nothing Nim tracks.
  L.pushcstring("instruction budget exceeded")
  discard L.error()

proc registerApi(L: PState) =
  L.register("move", luaMove)
  L.register("look", luaLook)
  L.register("lookAt", luaLookAt)
  L.register("jump", luaJump)
  L.register("sprint", luaSprint)
  L.register("sneak", luaSneak)
  L.register("say", luaSay)
  L.register("log", luaLog)
  L.register("decide", luaDecide)
  L.createtable(0, 2)
  L.setFn("at", luaBlockAt)
  L.setFn("solid", luaBlockSolid)
  L.setglobal("blocks")

# --- States and files ------------------------------------------------------

proc filePath(name: string): string =
  luaDir / name

proc fileStamps(): seq[Time] =
  for (name, _) in DefaultFiles:
    try:
      result.add getLastModificationTime(filePath(name))
    except OSError:
      result.add Time()

proc newState(folk: Folk): (PState, string) =
  let L = newstate()
  L.openSandbox()
  L.registerApi()
  for (name, fallback) in DefaultFiles:
    var code = fallback
    if luaDir != "":
      try:
        code = readFile(filePath(name))
      except IOError:
        discard
    let err = L.load(code, name)
    if err != "":
      L.close()
      return (nil, err)
  (L, "")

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
  ## Writes the default Lua files into `dir` unless they already exist.
  luaDir = dir
  if luaDir == "":
    return
  createDir(luaDir)
  for (name, code) in DefaultFiles:
    if not fileExists(filePath(name)):
      writeFile(filePath(name), code)
  stamps = fileStamps()

proc shutdown*() =
  for folk in folkByName.values:
    if folk.L != nil:
      folk.L.close()
  folkByName.clear()

proc addFolk*(name: string, entityId: int32) =
  let folk = Folk(name: name, entityId: entityId)
  folk.rebuild()
  folkByName[name] = folk

proc removeFolk*(name: string) =
  if name in folkByName:
    let folk = folkByName[name]
    if folk.L != nil:
      folk.L.close()
    folkByName.del(name)

proc playerJoined*(id: int32, name: string) =
  withLock eventLock:
    playerNames[id] = name

proc heard*(senderId: int32, sender, text: string) =
  ## A human said something; every folk gets an `on_chat` event.
  withLock eventLock:
    playerNames[senderId] = sender
    for folk in folkByName.values:
      folk.events.add Event(kind: ekChat, senderId: senderId,
        sender: sender, text: text)

proc deliverDecision*(d: Decision) =
  if d.folk notin folkByName:
    return
  let folk = folkByName[d.folk]
  let i = folk.pending.find(d.key)
  if i >= 0:
    folk.pending.delete(i)
  if d.error != "":
    log(d.folk & ": decide(" & d.key & ") failed: " & d.error)
    return
  withLock eventLock:
    folk.events.add Event(kind: ekDecision, key: d.key, choice: d.choice)

proc reloadLua*(): string =
  ## Rebuilds every folk's Lua state now. Returns the errors, if any.
  stamps = fileStamps()
  for folk in folkByName.values:
    folk.rebuild()
    if folk.lastError != "":
      result.add folk.name & ": " & folk.lastError & "\n"

proc checkReload() =
  if luaDir == "":
    return
  let now = fileStamps()
  if now == stamps:
    return
  stamps = now
  for folk in folkByName.values:
    folk.rebuild()
    if folk.lastError == "":
      log(folk.name & ": reloaded Lua policy")

# --- Per tick ---------------------------------------------------------------

proc setNum(L: PState, name: string, v: float64) =
  L.pushnumber(v)
  L.setfield(-2, name.cstring)

proc pushWorld(L: PState, playerCount: int) =
  L.createtable(0, 14)
  L.pushinteger(cur.entityId)
  L.setfield(-2, "id")
  L.pushstring(cur.name)
  L.setfield(-2, "name")
  L.setNum("x", folkF64(FolkPosX))
  L.setNum("y", folkF64(FolkPosY))
  L.setNum("z", folkF64(FolkPosZ))
  L.setNum("vx", world.read[:float32](cur.slot + FolkVelX))
  L.setNum("vy", world.read[:float32](cur.slot + FolkVelY))
  L.setNum("vz", world.read[:float32](cur.slot + FolkVelZ))
  L.setNum("yaw", world.read[:float32](cur.slot + FolkYaw))
  L.setNum("pitch", world.read[:float32](cur.slot + FolkPitch))
  L.setNum("health", world.read[:float32](cur.slot + FolkHealth))
  L.pushbool(world.read[:uint8](cur.slot + FolkOnGround) != 0)
  L.setfield(-2, "onGround")
  L.pushbool(world.read[:uint8](cur.slot + FolkHorizontalCollision) != 0)
  L.setfield(-2, "blocked")
  L.setglobal("me")

  L.createtable(cint(playerCount), 0)
  for i in 0 ..< playerCount:
    let p = playerSlot(i)
    let id = world.read[:int32](p + PlayerEntityId)
    L.createtable(0, 5)
    L.pushinteger(id)
    L.setfield(-2, "id")
    L.pushstring(playerNames.getOrDefault(id))
    L.setfield(-2, "name")
    L.setNum("x", world.read[:float64](p + PlayerPosX))
    L.setNum("y", world.read[:float64](p + PlayerPosY))
    L.setNum("z", world.read[:float64](p + PlayerPosZ))
    L.seti(-2, i + 1)
  L.setglobal("players")

  L.pushinteger(tickNow)
  L.setglobal("tick")

proc callGuarded(folk: Folk, fn: string, args: openArray[string]): bool =
  ## Calls a global Lua function if the policy defines it. False on error.
  let L = folk.L
  if L.getglobal(fn.cstring) != TFUNCTION:
    L.pop()
    return true
  for a in args:
    L.pushstring(a)
  L.sethook(countHook, MASKCOUNT, InstrBudget)
  let err = L.call(args.len)
  L.sethook(nil, 0, 0)
  if err != "":
    folk.fail(fn & ": " & err)
    return false
  true

proc runFolk(folk: Folk, playerCount: int) =
  let L = folk.L
  folk.action = Action(
    yaw: world.read[:float32](folk.slot + FolkYaw),
    pitch: world.read[:float32](folk.slot + FolkPitch))
  if L == nil:
    return
  cur = folk
  pushWorld(L, playerCount)
  var events: seq[Event]
  withLock eventLock:
    swap(events, folk.events)
  for e in events:
    case e.kind
    of ekChat:
      if L.getglobal("on_chat") == TFUNCTION:
        L.pushinteger(e.senderId)
        L.pushstring(e.sender)
        L.pushstring(e.text)
        L.sethook(countHook, MASKCOUNT, InstrBudget)
        let err = L.call(3)
        L.sethook(nil, 0, 0)
        if err != "":
          folk.fail("on_chat: " & err)
      else:
        L.pop()
    of ekDecision:
      discard folk.callGuarded("on_decision", [e.key, e.choice])
  if not folk.callGuarded("update", []):
    folk.action = Action(yaw: folk.action.yaw, pitch: folk.action.pitch)
  cur = nil

proc evalLua*(folkName, code: string): string =
  ## Runs a snippet in a folk's Lua state against the latest snapshot.
  if folkName notin folkByName:
    return "error: no folk named " & folkName
  let folk = folkByName[folkName]
  if folk.L == nil:
    return "error: " & folk.name & " has no working Lua state: " & folk.lastError
  if world == nil:
    return "error: no snapshot yet"
  cur = folk
  pushWorld(folk.L, lastPlayerCount)
  folk.L.sethook(countHook, MASKCOUNT, InstrBudget)
  result = folk.L.eval(code)
  folk.L.sethook(nil, 0, 0)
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

proc tick*(worldBuf, actions: Buffer) =
  world = worldBuf
  tickNow = world.read[:int64](HeaderTick)
  for d in decide.poll():
    deliverDecision(d)
  inc ticksSinceReload
  if ticksSinceReload >= ReloadEveryTicks:
    ticksSinceReload = 0
    checkReload()

  let
    folkCount = min(world.read[:int32](HeaderFolkCount).int, MaxFolks)
    playerCount = min(world.read[:int32](HeaderPlayerCount).int, MaxPlayers)
  lastPlayerCount = playerCount
  for i in 0 ..< folkCount:
    let
      slot = folkSlot(i)
      id = world.read[:int32](slot + FolkEntityId)
    var action = Action(
      yaw: world.read[:float32](slot + FolkYaw),
      pitch: world.read[:float32](slot + FolkPitch))
    for folk in folkByName.values:
      if folk.entityId == id:
        folk.slot = slot
        folk.runFolk(playerCount)
        action = folk.action
        break
    writeAction(actions, i, action)
