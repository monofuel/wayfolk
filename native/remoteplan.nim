## Run an external Lua program through ordinary skills and replay saved receipts.

import
  std/[options, strutils],
  jsony,
  game_actions, lua53, lua_values, remote_lua_wire, remote_wire, structure_skills, tree_skills, wire_fields

const
  MaxRemoteScript* = 8_192
  MaxRemoteCalls = 8
  Boundary = "Wayfolk skill boundary"

type
  RemoteSkill = enum
    rsWood = "gather_wood", rsCraft = "craft", rsWalk = "walk_to", rsSay = "say",
    rsObserve = "observe", rsMine = "mine", rsBuild = "build_structure"

  BlockCoordinates = object
    x, y, z: int

  WalkCoordinates = object
    x, y, z: float64

  MaterialStep = object
    skill: RemoteSkill
    item: string
    count: int
    destination: Option[string]

  BuildStep = object
    skill: RemoteSkill
    shape, material: string
    width, height, depth: int
    x, y, z: Option[int]

  WalkStep = object
    skill: RemoteSkill
    x, y, z: float64

  TextStep = object
    skill: RemoteSkill
    text: string

  ObserveStep = object
    skill: RemoteSkill

  ArgumentKind = enum
    textArgument, integerArgument, numberArgument

  RemoteArgument = object
    case kind: ArgumentKind
    of textArgument: text: string
    of integerArgument: whole: int
    of numberArgument: number: float64

  SkillCall = object
    arguments: seq[RemoteArgument]
    case skill: RemoteSkill
    of rsWood, rsCraft, rsMine:
      item: string
      count: int
      destination: Option[string]
    of rsBuild:
      shape: StructureSpec
      material: string
      origin: Option[BlockCoordinates]
    of rsWalk: walk: WalkCoordinates
    of rsSay: text: string
    of rsObserve: discard

  RemoteRound* = object
    case done*: bool
    of true: reason*: string
    of false: pending: SkillCall

  FinishedRound = object
    done: bool
    reason: string

  PendingRound[T] = object
    step: T
    call: seq[RemoteArgument]

  HistoryEntry = object
    arguments: seq[RemoteArgument]
    receipt: Option[RemoteResult]

  Program = object
    vm: PState
    history: seq[HistoryEntry]
    index: int
    pending: Option[SkillCall]

var runningProgram {.threadvar.}: ptr Program

proc dumpHook(text: var string, argument: RemoteArgument) =
  ## Emit the original primitive argument representation for durable replays.
  case argument.kind
  of textArgument: text.dumpHook(argument.text)
  of integerArgument: text.dumpHook(argument.whole)
  of numberArgument: text.dumpHook(argument.number)

proc numberArgument(number: float64): RemoteArgument =
  ## Keep integral and fractional encodings compatible for exact replays.
  if number in -30_000_000.0..30_000_000.0 and number == number.int.float64:
    RemoteArgument(kind: integerArgument, whole: number.int)
  else: RemoteArgument(kind: numberArgument, number: number)

proc readArgument(L: PState, index: cint): RemoteArgument =
  ## Only primitive values cross into the skill dispatcher.
  case L.kind(index)
  of TSTRING: RemoteArgument(kind: textArgument, text: L.toString(index, 241))
  of TNUMBER: numberArgument(L.toNumber(index))
  else: raise newException(ValueError, "skills require plain string or number arguments")

proc callArguments(L: PState, skill: RemoteSkill): seq[RemoteArgument] =
  ## Capture bounded Lua primitive values before an action can be submitted.
  result = @[RemoteArgument(kind: textArgument, text: $skill)]
  if L.gettop() > 8: raise newException(ValueError, "too many skill arguments")
  for index in 1..L.gettop(): result.add L.readArgument(index)

proc numeric(value: RemoteArgument): float64 =
  ## Compare integral and fractional encodings of the same Lua number.
  if value.kind == integerArgument: value.whole.float64 else: value.number

proc parseHook(text: string, offset: var int, argument: var RemoteArgument) =
  ## Preserve the primitive argument used to match a previously committed call.
  text.eatSpace(offset)
  if offset >= text.len: raise newException(ValueError, "invalid saved skill argument")
  case text[offset]
  of '"':
    var value: string
    text.parseHook(offset, value)
    argument = RemoteArgument(kind: textArgument, text: value)
  of '-', '0'..'9':
    var value: float64
    text.parseHook(offset, value)
    argument = numberArgument(value)
  else: raise newException(ValueError, "invalid saved skill argument")

proc renameHook(entry: var HistoryEntry, key: var string) =
  ## Decode the saved Lua key without using it as an application field name.
  if key == "call": key = "arguments"

proc restoreHistory(saved: string): seq[HistoryEntry] =
  ## Decode the bounded, durable continuation captured at the Lua boundary.
  if not saved.strip(leading = true, trailing = false).startsWith('['):
    raise newException(ValueError, "invalid remote skill history")
  result = fromJson(saved, seq[HistoryEntry])
  if result.len > MaxRemoteCalls:
    raise newException(ValueError, "invalid remote skill history")
  for entry in result:
    if entry.arguments.len notin 1..9:
      raise newException(ValueError, "invalid saved skill call")

proc restoreHistory(L: PState, index: cint): seq[HistoryEntry] =
  ## Read the retained policy continuation and its receipts in their native types.
  let index = L.absIndex(index)
  let top = L.gettop()
  defer: L.settop(top)
  for i in 1..L.remoteListSize(index, MaxRemoteCalls):
    if L.geti(index, i) != TTABLE: raise newException(ValueError, "invalid saved skill call")
    let entry = L.absIndex(-1)
    discard L.getfield(entry, "call")
    let count = L.remoteListSize(-1, 9)
    if count == 0: raise newException(ValueError, "invalid saved skill call")
    let arguments = L.absIndex(-1)
    var saved: HistoryEntry
    for key in 1..count:
      discard L.geti(arguments, key)
      saved.arguments.add L.readArgument(-1)
      L.pop()
    L.pop()
    if L.getfield(entry, "receipt") > TNIL:
      saved.receipt = some(L.readRemoteResult(-1))
    L.pop(2)
    result.add saved

proc sameArguments(arguments, saved: openArray[RemoteArgument]): bool =
  ## Replay only the same primitive values, allowing equivalent numeric spellings.
  if arguments.len != saved.len: return false
  for index, expected in arguments:
    let actual = saved[index]
    if expected.kind == textArgument or actual.kind == textArgument:
      if expected.kind != actual.kind or expected.text != actual.text: return false
    elif expected.numeric() != actual.numeric():
      return false
  true

proc requireText(value: RemoteArgument, label: string, maxLength: int): string =
  ## Reject missing, oversized or non-string arguments at the skill boundary.
  if value.kind != textArgument or value.text.len notin 1..maxLength:
    raise newException(ValueError, label)
  value.text

proc requireItem(value: RemoteArgument): string =
  ## Recognize an exact plain Minecraft item ID passed by a controller.
  result = value.requireText("expected an ordinary item ID", 96)
  if result == "air" or not result.shortItemId(96):
    raise newException(ValueError, "expected an ordinary item ID")

proc integer(value: RemoteArgument, label: string): int =
  ## Read the integral representation before the shared skill checks its domain bounds.
  if value.kind != integerArgument: raise newException(ValueError, label)
  value.whole

proc integer(value: RemoteArgument, allowed: Slice[int], label: string): int =
  ## Require the bounded value needed by a coordinate or item-count argument.
  result = value.integer(label)
  if result notin allowed: raise newException(ValueError, label)

proc coordinate(value: RemoteArgument): float64 =
  ## Retain a fractional walk target within the finite game coordinate range.
  if value.kind == textArgument:
    raise newException(ValueError, "walk_to needs numeric Minecraft coordinates")
  let number = value.numeric()
  if number notin -30_000_000.0..30_000_000.0:
    raise newException(ValueError, "walk_to needs numeric Minecraft coordinates")
  number

proc chestLabel(value: RemoteArgument): string =
  ## Read an optional destination when the caller explicitly supplies one.
  let label = value.requireText("the destination must be a chest label", 160)
  result = label.strip()
  if result.len == 0 or label.find({'\x00'..'\x1f', '\x7f'}) >= 0:
    raise newException(ValueError, "the chest label is empty or invalid")

proc decodeCall(skill: RemoteSkill, values: seq[RemoteArgument]): SkillCall =
  ## Decode a previously unseen call using the shared gameplay shape checks.
  let argc = values.len - 1
  result = SkillCall(skill: skill, arguments: values)
  case skill
  of rsWood, rsCraft, rsMine:
    if (skill in {rsWood, rsCraft} and argc notin [2, 3]) or
        (skill == rsMine and argc != 2):
      raise newException(ValueError, "expected item or species, integer count and any supported destination")
    result.count = values[2].integer(1..MaxRequestedCount, "skill count must be an integer from 1 to " & $MaxRequestedCount)
    if skill == rsWood:
      let species = values[1].requireText("expected a vanilla tree species", 12)
      result.item = species & "_log"
      if result.item.logSpecies == "":
        raise newException(ValueError, "expected a vanilla tree species")
    else:
      result.item = values[1].requireItem()
    if argc == 3: result.destination = some(values[3].chestLabel())
  of rsBuild:
    if argc notin [5, 8]:
      raise newException(ValueError, "build_structure needs shape, width, height, depth and material, optionally with x, y, z")
    let dimensions = "build_structure needs integer width, height and depth"
    result.shape = StructureSpec(shape: values[1].requireText("expected a structure shape", 9),
      width: values[2].integer(dimensions), height: values[3].integer(dimensions),
      depth: values[4].integer(dimensions))
    let problem = structureProblem(result.shape)
    if problem != "": raise newException(ValueError, problem)
    result.material = values[5].requireItem()
    if argc == 8:
      let bounds = "structure position is outside the Minecraft world"
      result.origin = some(BlockCoordinates(x: values[6].integer(-30_000_000..30_000_000, bounds),
        y: values[7].integer(-64..319, bounds), z: values[8].integer(-30_000_000..30_000_000, bounds)))
  of rsWalk:
    if argc != 3: raise newException(ValueError, "walk_to needs numeric x, y and z")
    result.walk = WalkCoordinates(x: values[1].coordinate(), y: values[2].coordinate(), z: values[3].coordinate())
  of rsSay:
    if argc != 1: raise newException(ValueError, "say needs a short chat message")
    let text = values[1].requireText("say needs a short chat message", 240).strip()
    if text.len == 0 or text.startsWith("/") or text.find({'\x00'..'\x1f', '\x7f'}) >= 0:
      raise newException(ValueError, "say requires a short plain chat message")
    result.text = text
  of rsObserve:
    if argc != 0: raise newException(ValueError, "observe takes no arguments")

proc dumpHook(text: var string, step: MaterialStep) =
  ## Preserve the previous omission of optional destinations.
  text.dumpPresent(step)

proc dumpHook(text: var string, step: BuildStep) =
  ## Omit coordinates when the skill uses the accepted interaction's site.
  text.dumpPresent(step)

proc finishedRemoteRound*(reason: string): RemoteRound =
  ## Report a terminal program outcome without a pending world action.
  RemoteRound(done: true, reason: reason)

template withStep(call: SkillCall, payload, body: untyped) =
  ## Use the same step fields for the live adapter and wire round-trip tests.
  let skill = call.skill
  template writeStep(value: untyped) =
    let payload {.inject.} = value
    body
  case skill
  of rsWood, rsCraft, rsMine:
    writeStep(MaterialStep(skill: skill, item: call.item, count: call.count, destination: call.destination))
  of rsBuild:
    var step = BuildStep(skill: skill, shape: call.shape.shape, material: call.material,
      width: call.shape.width, height: call.shape.height, depth: call.shape.depth)
    if call.origin.isSome:
      let site = call.origin.get()
      step.x = some(site.x)
      step.y = some(site.y)
      step.z = some(site.z)
    writeStep(step)
  of rsWalk: writeStep(WalkStep(skill: skill, x: call.walk.x, y: call.walk.y, z: call.walk.z))
  of rsSay: writeStep(TextStep(skill: skill, text: call.text))
  of rsObserve: writeStep(ObserveStep(skill: skill))

proc dumpHook*(text: var string, round: RemoteRound) =
  ## Serialize the existing recorded step and call, or its terminal outcome.
  if round.done:
    text.dumpHook(FinishedRound(done: true, reason: round.reason))
  else:
    withStep(round.pending, payload):
      text.dumpHook(PendingRound[typeof(payload)](step: payload, call: round.pending.arguments))

proc pushRemoteRound*(L: PState, round: RemoteRound) =
  ## Pass the next action to the policy or finish the original external program.
  if round.done:
    L.pushRemoteValue(FinishedRound(done: true, reason: round.reason))
    return
  L.createtable(0, 2)
  withStep(round.pending, payload): L.pushRemoteValue(payload)
  L.setfield(-2, "step")
  let arguments = round.pending.arguments
  L.createtable(arguments.len.cint, 0)
  for index, argument in arguments:
    case argument.kind
    of textArgument: L.pushstring(argument.text)
    of integerArgument: L.pushinteger(argument.whole)
    of numberArgument: L.pushnumber(argument.number)
    L.seti(-2, index + 1)
  L.setfield(-2, "call")

proc invokeSkill(L: PState, skill: RemoteSkill): cint =
  ## Return recorded outcomes or suspend before the next new world action.
  let program = runningProgram
  if program == nil or program.vm != L:
    raise newException(ValueError, "the remote Lua program is not running")
  if program.index >= MaxRemoteCalls:
    raise newException(ValueError, "a job can call at most eight skills or observations")
  let arguments = callArguments(L, skill)
  let index = program.index
  inc program.index
  if index < program.history.len:
    let previous = program.history[index]
    if not sameArguments(arguments, previous.arguments):
      raise newException(ValueError, "the script changed a recorded skill call")
    if previous.receipt.isNone: raise newException(ValueError, "the previous skill has no receipt")
    L.pushRemoteValue(previous.receipt.get())
    return 1
  program.pending = some(decodeCall(skill, arguments))
  raise newException(ValueError, Boundary)

template skillCallback(name, skill: untyped) =
  proc name(L: PState): cint {.cdecl.} =
    ## Invoke a single registered operation in this sandbox.
    invokeSkill(L, skill)

skillCallback(remoteWood, rsWood)
skillCallback(remoteCraft, rsCraft)
skillCallback(remoteWalk, rsWalk)
skillCallback(remoteSay, rsSay)
skillCallback(remoteObserve, rsObserve)
skillCallback(remoteMine, rsMine)
skillCallback(remoteBuild, rsBuild)

const bindings = [(rsWood, remoteWood), (rsCraft, remoteCraft), (rsWalk, remoteWalk),
  (rsSay, remoteSay), (rsObserve, remoteObserve), (rsMine, remoteMine), (rsBuild, remoteBuild)]

proc remoteSkillCallback*(fn: CFunction): bool =
  ## Identify callbacks guarded by their isolated program, rather than a live world actor.
  if runningProgram == nil: return false
  for (_, callback) in bindings:
    if fn == callback: return true

proc runRemote(code: string, recorded: seq[HistoryEntry]): RemoteRound =
  ## Interpret one bounded program without repeating any world effect from its history.
  if code.len notin 1..MaxRemoteScript: raise newException(ValueError, "invalid remote Lua size")
  let lua = newstate()
  if lua == nil: raise newException(ValueError, "could not allocate the program sandbox")
  defer: lua.close()
  lua.openPlanBase()
  for (skill, callback) in bindings: lua.register($skill, callback)
  let error = lua.compile(code, "remote job")
  if error != "": raise newException(ValueError, error)
  var program = Program(vm: lua, history: recorded)
  let previousProgram = runningProgram
  runningProgram = addr program
  defer: runningProgram = previousProgram
  lua.budget(20_000, 5)
  let failure = lua.call(0, 2, maxError=400)
  lua.budget(0)
  # Lua adds a source location to native errors. Only the host's pending call
  # can suspend execution, regardless of what error text a program generates.
  if failure != "" and program.pending.isSome:
    return RemoteRound(done: false, pending: program.pending.get())
  if failure != "": raise newException(ValueError, failure)
  if program.index != recorded.len:
    raise newException(ValueError, "the script did not replay its recorded skills")
  if program.index == 0:
    raise newException(ValueError, "program called no skills or observations")

  var reason = ""
  case lua.kind(1)
  of TNIL:
    for entry in recorded:
      let receipt = entry.receipt.get()
      if not receipt.ok:
        reason = receipt.reason.get("a skill outcome was not confirmed")
        break
  of TBOOLEAN:
    if not lua.toBool(1):
      reason = if lua.kind(2) == TSTRING: lua.toString(2, 400) else: ""
      if reason == "": reason = "the script reported an unfinished goal"
  else: raise newException(ValueError, "return true, false with a reason, or no value")
  finishedRemoteRound(reason)

proc nextRemote*(code: string, history = "[]"): RemoteRound =
  ## Start an external program or read an existing serialized continuation.
  runRemote(code, restoreHistory(history))

proc nextRemote*(code: string, L: PState, index: cint): RemoteRound =
  ## Resume the same external program against its recorded Lua receipts.
  runRemote(code, L.restoreHistory(index))
