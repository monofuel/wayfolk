## Convert the fixed Lua world requests to the server's typed wire fields.

import
  std/[algorithm, options, tables],
  jsony,
  ../[lua53, lua_values, wire_fields]

type
  BlockRead* = object
    x*, y*, z*: int64
    storageId*: Option[string]

  BlockSearchPage* = object
    pattern*, after*: string

  EntityRead* = object
    id*: int64
    uuid*: Option[string]

  ExcludedArea = object
    x0, x1, z0, z1: int64

  ExcludedSupport = object
    x, y, z: int64

  PathRead* = object
    x, z, radius: float64
    targetY: Option[float64]
    avoid: Option[ExcludedArea]
    avoidSupport: Option[ExcludedSupport]

  RecipeRead* = object
    item: string
    candidates: Option[seq[string]]

  RecipeCraft* = object
    recipe, output: string
    use: Table[string, int64]

proc dumpHook*(text: var string, read: BlockRead) =
  ## Emit the storage identity only when reading an already bound transfer target.
  text.dumpPresent(read)

proc dumpHook*(text: var string, read: EntityRead) =
  ## Leave UUID absent for entity queries that only use the actor ID.
  text.dumpPresent(read)

proc dumpHook*(text: var string, read: PathRead) =
  ## Omit missing elevation and excluded cells as in the current Java protocol.
  text.dumpPresent(read)

proc dumpHook*(text: var string, read: RecipeRead) =
  ## Preserve the difference between unfiltered and candidate-filtered recipes.
  text.dumpPresent(read)

proc stringField(L: PState, table: cint, key: cstring): string =
  ## Read one required string field from a trusted policy's request table.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind != TSTRING: raise newException(ValueError, "expected a string field: " & $key)
  L.toString(-1)

proc numericField(L: PState, table: cint, key: cstring): Option[float64] =
  ## Access optional finite numbers without silently turning a missing field into zero.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind <= TNIL: return none(float64)
  if kind != TNUMBER: raise newException(ValueError, "expected a numeric field: " & $key)
  some(L.coordinateNumber(-1))

proc requiredNumber(L: PState, table: cint, key: cstring): float64 =
  ## Reject an incomplete coordinate before submitting the request to Minecraft.
  let value = L.numericField(table, key)
  if value.isNone: raise newException(ValueError, "missing numeric field: " & $key)
  value.get()

proc readPath*(L: PState): PathRead =
  ## Adapt the supported path parameters and exact excluded cells as one request.
  if L.kind(1) != TTABLE: raise newException(ValueError, "path query requires an object")
  let top = L.gettop()
  defer: L.settop(top)
  result = PathRead(x: L.requiredNumber(1, "x"), z: L.requiredNumber(1, "z"),
    radius: L.requiredNumber(1, "radius"),
    targetY: L.numericField(1, "targetY"))
  let areaKind = L.getfield(1, "avoid")
  if areaKind notin {TNIL, TTABLE}: raise newException(ValueError, "path exclusion area must be an object")
  if areaKind == TTABLE:
    let area = L.absIndex(-1)
    result.avoid = some(ExcludedArea(x0: L.requiredNumber(area, "x0").int64,
      x1: L.requiredNumber(area, "x1").int64, z0: L.requiredNumber(area, "z0").int64,
      z1: L.requiredNumber(area, "z1").int64))
  L.pop()
  let supportKind = L.getfield(1, "avoidSupport")
  if supportKind notin {TNIL, TTABLE}: raise newException(ValueError, "path support exclusion must be an object")
  if supportKind == TTABLE:
    let position = L.absIndex(-1)
    result.avoidSupport = some(ExcludedSupport(x: L.requiredNumber(position, "x").int64,
      y: L.requiredNumber(position, "y").int64, z: L.requiredNumber(position, "z").int64))
  L.pop()

proc readRecipe*(L: PState): RecipeRead =
  ## Decode the ordinary output ID and the optional observed item candidates.
  if L.kind(1) != TTABLE: raise newException(ValueError, "recipe query needs an exact item")
  let top = L.gettop()
  defer: L.settop(top)
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) != TSTRING or L.toString(-2) notin ["item", "candidates"]:
      raise newException(ValueError, "unsupported recipe argument")
    L.pop()
  result.item = L.stringField(1, "item")
  let candidateKind = L.getfield(1, "candidates")
  if candidateKind == TNIL: return
  if candidateKind != TTABLE: raise newException(ValueError, "recipe candidates must be item IDs")
  let array = L.absIndex(-1)
  var indexed: seq[tuple[index: int, item: string]]
  L.pushnil()
  while L.next(array) != 0:
    if L.kind(-2) != TNUMBER or L.kind(-1) != TSTRING:
      raise newException(ValueError, "recipe candidates must be an array of item IDs")
    indexed.add (L.toInt(-2).int, L.toString(-1))
    L.pop()
  indexed.sort(proc(a, b: tuple[index: int, item: string]): int =
    ## Preserve the caller's original ordering of item candidates.
    cmp(a.index,b.index))
  var candidates: seq[string]
  for i, value in indexed:
    if value.index != i + 1: raise newException(ValueError, "recipe candidates must be a contiguous array")
    candidates.add value.item
  result.candidates = some(candidates)

proc readCraft*(L: PState): RecipeCraft =
  ## Decode the exact recipe and integer allowance before queuing any craft.
  if L.kind(1) != TTABLE: raise newException(ValueError, "craft request needs a recipe, output and ingredient allowance")
  let top = L.gettop()
  defer: L.settop(top)
  result.recipe = L.stringField(1, "recipe")
  result.output = L.stringField(1, "output")
  if L.getfield(1, "use") != TTABLE:
    raise newException(ValueError, "craft request needs a recipe, output and ingredient allowance")
  let allowance = L.absIndex(-1)
  L.pushnil()
  while L.next(allowance) != 0:
    let count = L.toInt(-1, -1)
    if L.kind(-2) != TSTRING or count < 0:
      raise newException(ValueError, "craft request needs integer allowances for exact items")
    result.use[L.toString(-2)] = count
    L.pop()
