## Compile a controller's bounded Lua program into data-only skill calls.
## The compiler VM has no connection to the bot policy, Minecraft or the host.
import std/[json, strutils]
import lua53

const
  MaxRemoteScript* = 8_192
  WoodSpecies = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"]
  Prelude = """
local steps = {}
local assert = assert
local function add(kind, ...)
  assert(#steps < 8, "a plan can contain at most eight skill calls")
  steps[#steps+1] = {kind, ...}
end
function gather_wood(species, count, destination)
  add("gather_wood", species, count, destination)
end
function walk_to(x, y, z)
  add("walk_to", x, y, z)
end
function say(message)
  add("say", message)
end
return function() return steps end
"""

proc planRemote*(code: string): JsonNode =
  ## Validate the entire plan before its first action can enter the world.
  if code.len notin 1..MaxRemoteScript: raise newException(ValueError, "invalid remote Lua size")
  let lua = newstate()
  if lua == nil: raise newException(ValueError, "could not allocate the plan sandbox")
  defer: lua.close()
  lua.openPlanBase()
  for i, source in [Prelude, code]:
    let error = lua.compile(source, "remote plan")
    if error != "": raise newException(ValueError, error)
    lua.budget(20_000, 5)
    let failure = lua.call(0, ord(i == 0), maxError=400)
    lua.budget(0)
    if failure != "": raise newException(ValueError, failure)
  let failure = lua.call(0, 1)
  if failure != "": raise newException(ValueError, failure)
  result = newJArray()
  var speech = false
  for i in 1..8:
    if lua.geti(1, i) == TNIL:
      lua.pop()
      break
    let kind = lua.geti(2, 1)
    let skill = lua.toString(3)
    lua.pop()
    if kind != TSTRING: raise newException(ValueError, "invalid skill")
    case skill
    of "gather_wood":
      let speciesKind = lua.geti(2, 2)
      let countKind = lua.geti(2, 3)
      let destinationKind = lua.geti(2, 4)
      if speciesKind != TSTRING or countKind != TNUMBER or destinationKind != TSTRING:
        raise newException(ValueError, "gather_wood needs a species, integer count and destination")
      let species = lua.toString(3)
      let count = lua.toInt(4)
      if species notin WoodSpecies or count notin 1..64 or lua.toString(5).toLowerAscii != "wood":
        raise newException(ValueError, "expected a vanilla tree species, 1 to 64 logs and Wood storage")
      result.add %*{"skill": skill, "item": species & "_log", "count": count}
      lua.pop(3)
    of "walk_to":
      var step = %*{"skill": skill}
      for i, axis in ["x", "y", "z"]:
        if lua.geti(2, i + 2) != TNUMBER:
          raise newException(ValueError, "walk_to needs numeric x, y and z")
        step[axis] = %lua.coordinateNumber(-1)
        lua.pop()
      result.add step
    of "say":
      if lua.geti(2, 2) != TSTRING:
        raise newException(ValueError, "say needs a short chat message")
      let message = lua.toString(3).strip()
      if speech or message.len notin 1..240 or message.startsWith("/") or
          message.find({'\x00'..'\x1f', '\x7f'}) >= 0:
        raise newException(ValueError, "only one short plain chat message is permitted per plan")
      result.add %*{"skill": skill, "text": message}
      speech = true
      lua.pop()
    else:
      raise newException(ValueError, "unsupported skill")
    lua.pop()
  if result.len == 0: raise newException(ValueError, "plan contains no skill calls")
