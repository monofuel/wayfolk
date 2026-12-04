## Run a controller's Lua to its next skill boundary without world authority.
## The recorded calls and their real receipts are the program's continuation.
import std/[json, strutils]
import lua53

const
  MaxRemoteScript* = 8_192
  MaxRemoteCalls = 8
  WoodSpecies = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"]
  StructureShapes = ["pyramid", "platform", "wall"]
  StructureAxes = ["width", "height", "depth"]
  BuildHeights = -64'i64 .. 319'i64
  Boundary = "Wayfolk skill boundary"
  Prelude = """
local history, limit, boundary = ...
local check, raise, argc = assert, error, select
local pending, index = nil, 0
local function call(...)
  index = index + 1
  check(index <= limit, "a job can call at most eight skills or observations")
  local args, count = {...}, argc("#", ...)
  local previous = history[index]
  if previous then
    check(count == #previous.call, "the script changed a recorded skill call")
    for i = 1, count do
      check(args[i] == previous.call[i], "the script changed a recorded skill call")
    end
    return previous.receipt
  end
  pending = {args = args, count = count}
  raise(boundary, 0)
end
function gather_wood(...) return call("gather_wood", ...) end
function craft(...) return call("craft", ...) end
function walk_to(...) return call("walk_to", ...) end
function say(...) return call("say", ...) end
function observe(...) return call("observe", ...) end
function mine(...) return call("mine", ...) end
function build_structure(...) return call("build_structure", ...) end
return function() return pending, index end
"""

proc ordinaryItem(item: string): bool =
  ## Return whether `item` has the shape of a plain vanilla item ID.
  item.len in 1..96 and item.allCharsInSet({'a'..'z', '0'..'9', '_'}) and item != "air"

proc validatedCall(lua: PState, index: cint, history: JsonNode): JsonNode =
  discard lua.getfield(index, "count")
  let count = lua.toInt(-1)
  lua.pop()
  discard lua.getfield(index, "args")
  let args = lua.gettop()
  discard lua.geti(args, 1)
  let skill = lua.toString(-1)
  lua.pop()
  var step = %*{"skill": skill}
  var call = %*[skill]
  case skill
  of "gather_wood":
    if count != 4 or lua.geti(args, 2) != TSTRING or lua.geti(args, 3) != TNUMBER or lua.geti(args, 4) != TSTRING:
      raise newException(ValueError, "gather_wood needs a species, integer count and destination")
    let species = lua.toString(-3, 12)
    let quantity = lua.toInt(-2)
    let destination = lua.toString(-1, 5)
    if species notin WoodSpecies or quantity notin 1..64 or destination.toLowerAscii != "wood":
      raise newException(ValueError, "expected a vanilla tree species, 1 to 64 logs and Wood storage")
    step["item"] = %(species & "_log")
    step["count"] = %quantity
    call.add %species
    call.add %quantity
    call.add %destination
  of "craft":
    if count notin [3'i64, 4'i64] or lua.geti(args, 2) != TSTRING or lua.geti(args, 3) != TNUMBER:
      raise newException(ValueError, "craft needs an item ID and integer count, with an optional chest label")
    let item = lua.toString(-2, 97)
    let quantity = lua.toInt(-1)
    if not item.ordinaryItem or quantity notin 1..64:
      raise newException(ValueError, "craft expects an ordinary item ID and a count from 1 to 64")
    step["item"] = %item
    step["count"] = %quantity
    call.add %item
    call.add %quantity
    if count == 4:
      if lua.geti(args, 4) != TSTRING:
        raise newException(ValueError, "the destination must be a chest label")
      let destination = lua.toString(-1, 161)
      if destination.strip().len notin 1..160 or destination.find({'\x00'..'\x1f', '\x7f'}) >= 0:
        raise newException(ValueError, "the chest label is empty or invalid")
      step["destination"] = %destination
      call.add %destination
  of "mine":
    if count != 3 or lua.geti(args, 2) != TSTRING or lua.geti(args, 3) != TNUMBER:
      raise newException(ValueError, "mine needs a mined drop item ID and integer count")
    let item = lua.toString(-2, 97)
    let quantity = lua.toInt(-1)
    if not item.ordinaryItem or quantity notin 1..64:
      raise newException(ValueError, "mine expects an ordinary drop item ID and a count from 1 to 64")
    step["item"] = %item
    step["count"] = %quantity
    call.add %item
    call.add %quantity
  of "build_structure":
    # Shape, dimensions, material and an explicit block origin; the trusted
    # host checks geometry limits, the material and the surveyed site.
    if count notin [6'i64, 9'i64] or lua.geti(args, 2) != TSTRING:
      raise newException(ValueError, "build_structure needs shape, width, height, depth and material, optionally with x, y, z")
    let shape = lua.toString(-1, 9)
    lua.pop()
    if shape notin StructureShapes:
      raise newException(ValueError, "build_structure shape is pyramid, platform or wall")
    step["shape"] = %shape
    call.add %shape
    for i, axis in StructureAxes:
      if lua.geti(args, i + 3) != TNUMBER:
        raise newException(ValueError, "build_structure needs integer width, height and depth")
      let size = lua.toInt(-1)
      lua.pop()
      if size notin 1'i64..9'i64: raise newException(ValueError, "build_structure dimensions are 1 to 9 blocks")
      step[axis] = %size
      call.add %size
    if lua.geti(args, 6) != TSTRING:
      raise newException(ValueError, "build_structure needs a building material item ID")
    let material = lua.toString(-1, 97)
    lua.pop()
    if not material.ordinaryItem:
      raise newException(ValueError, "build_structure expects an ordinary material item ID")
    step["material"] = %material
    call.add %material
    if count == 9:
      for i, axis in ["x", "y", "z"]:
        if lua.geti(args, i + 7) != TNUMBER:
          raise newException(ValueError, "build_structure needs integer x, y and z")
        let value = lua.toInt(-1)
        lua.pop()
        if (axis == "y" and value notin BuildHeights) or (axis != "y" and value notin -30_000_000'i64..30_000_000'i64):
          raise newException(ValueError, "build_structure position is outside the Overworld bounds")
        step[axis] = %value
        call.add %value
  of "walk_to":
    if count != 4: raise newException(ValueError, "walk_to needs numeric x, y and z")
    for i, axis in ["x", "y", "z"]:
      if lua.geti(args, i + 2) != TNUMBER:
        raise newException(ValueError, "walk_to needs numeric x, y and z")
      let value = %lua.coordinateNumber(-1)
      lua.pop()
      step[axis] = value
      call.add value
  of "say":
    if count != 2 or lua.geti(args, 2) != TSTRING:
      raise newException(ValueError, "say needs a short chat message")
    let original = lua.toString(-1, 241)
    let message = original.strip()
    if original.len > 240 or message.len == 0 or message.startsWith("/") or
        message.find({'\x00'..'\x1f', '\x7f'}) >= 0:
      raise newException(ValueError, "say requires a short plain chat message")
    for entry in history:
      if entry["call"][0].getStr == "say":
        raise newException(ValueError, "only one chat message is permitted per job")
    step["text"] = %message
    call.add %original
  of "observe":
    if count != 1: raise newException(ValueError, "observe takes no arguments")
  else:
    raise newException(ValueError, "unsupported skill")
  %*{"step": step, "call": call}

proc nextRemote*(code: string, history: JsonNode): JsonNode =
  ## Replay only script evaluation. Past calls return saved evidence and cannot
  ## repeat effects. Validate the next call before handing it to the executor.
  if code.len notin 1..MaxRemoteScript: raise newException(ValueError, "invalid remote Lua size")
  let lua = newstate()
  if lua == nil: raise newException(ValueError, "could not allocate the program sandbox")
  defer: lua.close()
  lua.openPlanBase()
  let preludeError = lua.compile(Prelude, "remote runtime")
  if preludeError != "": raise newException(ValueError, preludeError)
  lua.pushJson(history)
  lua.pushinteger(MaxRemoteCalls)
  lua.pushstring(Boundary)
  let setupError = lua.call(3, 1, maxError=400)
  if setupError != "": raise newException(ValueError, setupError)
  let error = lua.compile(code, "remote job")
  if error != "": raise newException(ValueError, error)
  lua.budget(20_000, 5)
  let failure = lua.call(0, 2, maxError=400)
  lua.budget(0)
  if failure != "" and failure != Boundary: raise newException(ValueError, failure)

  # The getter's private upvalues cannot be forged by the submitted program.
  lua.pushvalue(1)
  let readError = lua.call(0, 2, maxError=400)
  if readError != "": raise newException(ValueError, readError)
  let index = lua.toInt(-1)
  if failure == Boundary and lua.kind(-2) == TTABLE and index == history.len + 1:
    return lua.validatedCall(lua.gettop() - 1, history)
  if failure != "" or index != history.len:
    raise newException(ValueError, "the script did not replay its recorded skills")
  if index == 0: raise newException(ValueError, "program called no skills or observations")

  var reason = ""
  case lua.kind(2)
  of TNIL:
    for entry in history:
      let receipt = entry["receipt"]
      if not receipt{"ok"}.getBool():
        reason = receipt{"reason"}.getStr("a skill outcome was not confirmed")
        break
  of TBOOLEAN:
    if not lua.toBool(2):
      reason = if lua.kind(3) == TSTRING: lua.toString(3, 400) else: "the script reported an unfinished goal"
      if reason == "": reason = "the script reported an unfinished goal"
  else: raise newException(ValueError, "return true, false with a reason, or no value")
  %*{"done": true, "reason": reason}
