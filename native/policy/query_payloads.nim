## Convert Lua world requests to typed Minecraft query payloads.

import
  std/[algorithm, options, tables],
  jsony,
  ../bot/materials,
  ../[lua53, lua_values, wire_fields]

type
  BlockRead* = object
    x*, y*, z*: int64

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
    avoidSupport, streetFrom: Option[ExcludedSupport]
    paving, pavingSuffixes: Option[seq[string]]

  RecipeRead* = object
    item: string
    candidates: Option[seq[string]]

  RecipeCraft* = object
    recipe, output: string
    use: Table[string, int64]

  HeldUse* = object
    release: Option[bool]
    slot: Option[int64]
    item: Option[string]

proc dumpHook*(text: var string, use: HeldUse) =
  ## Encode a held item use request.
  text.dumpPresent(use)

proc dumpHook*(text: var string, read: BlockRead) =
  ## Encode block coordinates cleanly.
  text.dumpPresent(read)

proc dumpHook*(text: var string, read: EntityRead) =
  ## Encode an entity ID read request.
  text.dumpPresent(read)

proc dumpHook*(text: var string, read: PathRead) =
  ## Encode pathfinder parameters.
  text.dumpPresent(read)

proc dumpHook*(text: var string, read: RecipeRead) =
  ## Encode recipe lookup arguments.
  text.dumpPresent(read)

proc stringField*(L: PState, table: cint, key: cstring): string =
  ## Read one required string field from a Lua table.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind != TSTRING: raise newException(ValueError, "expected a string field: " & $key)
  L.toString(-1)

proc numericField(L: PState, table: cint, key: cstring): Option[float64] =
  ## Read an optional finite number from a Lua table.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind <= TNIL: return none(float64)
  if kind != TNUMBER: raise newException(ValueError, "expected a numeric field: " & $key)
  some(L.coordinateNumber(-1))

proc requiredNumber(L: PState, table: cint, key: cstring): float64 =
  ## Read a required finite number from a Lua table.
  let value = L.numericField(table, key)
  if value.isNone: raise newException(ValueError, "missing numeric field: " & $key)
  value.get()

proc optionalInt*(L: PState, table: cint, key: cstring): Option[int64] =
  ## Read an optional exact integer from a Lua table.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind == TNIL: return
  if kind != TNUMBER: raise newException(ValueError, "expected an integer field: " & $key)
  let number = L.toNumber(-1)
  if number < float64(int32.low) or number > float64(int32.high) or float64(int64(number)) != number:
    raise newException(ValueError, "expected an integer field: " & $key)
  some(int64(number))

proc requiredInt*(L: PState, table: cint, key: cstring): int64 =
  ## Read a required integer from a Lua table.
  let value = L.optionalInt(table, key)
  if value.isNone: raise newException(ValueError, "missing integer field: " & $key)
  value.get()

proc optionalBool*(L: PState, table: cint, key: cstring): Option[bool] =
  ## Read an optional boolean from a Lua table.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind == TNIL: return
  if kind != TBOOLEAN: raise newException(ValueError, "expected a boolean field: " & $key)
  some(L.toBool(-1))

proc readPath*(L: PState): PathRead =
  ## Decode a Lua path request table.
  if L.kind(1) != TTABLE: raise newException(ValueError, "path query requires an object")
  let top = L.gettop()
  defer: L.settop(top)
  result = PathRead(x: L.requiredNumber(1, "x"), z: L.requiredNumber(1, "z"),
    radius: L.requiredNumber(1, "radius"),
    targetY: L.numericField(1, "targetY"))
  let areaKind = L.getfield(1, "avoid")
  if areaKind == TTABLE:
    let area = L.absIndex(-1)
    result.avoid = some(ExcludedArea(x0: L.requiredNumber(area, "x0").int64,
      x1: L.requiredNumber(area, "x1").int64, z0: L.requiredNumber(area, "z0").int64,
      z1: L.requiredNumber(area, "z1").int64))
  L.pop()
  for key in ["avoidSupport", "streetFrom"]:
    let field = L.getfield(1, key.cstring)
    if field == TTABLE:
      let position = L.absIndex(-1)
      let pos = some(ExcludedSupport(x: L.requiredNumber(position, "x").int64,
        y: L.requiredNumber(position, "y").int64, z: L.requiredNumber(position, "z").int64))
      if key == "streetFrom":
        result.streetFrom = pos
        result.paving = some(@Paving)
        result.pavingSuffixes = some(@PavingSuffixes)
      else: result.avoidSupport = pos
    elif field != TNIL:
      raise newException(ValueError, key & " requires a block position")
    L.pop()

proc readRecipe*(L: PState): RecipeRead =
  ## Decode a Lua recipe lookup table.
  if L.kind(1) != TTABLE: raise newException(ValueError, "recipe query needs an exact item")
  let top = L.gettop()
  defer: L.settop(top)
  result.item = L.stringField(1, "item")
  let candidateKind = L.getfield(1, "candidates")
  if candidateKind == TTABLE:
    let arr = L.absIndex(-1)
    var indexed: seq[tuple[index: int, item: string]]
    L.pushnil()
    while L.next(arr) != 0:
      if L.kind(-2) == TNUMBER and L.kind(-1) == TSTRING:
        indexed.add (L.toInt(-2).int, L.toString(-1))
      L.pop()
    indexed.sort(proc(a, b: tuple[index: int, item: string]): int = cmp(a.index, b.index))
    var candidates: seq[string]
    for value in indexed: candidates.add value.item
    result.candidates = some(candidates)

proc readCraft*(L: PState): RecipeCraft =
  ## Decode an exact recipe craft request.
  if L.kind(1) != TTABLE: raise newException(ValueError, "craft request needs recipe, output, and use")
  let top = L.gettop()
  defer: L.settop(top)
  result.recipe = L.stringField(1, "recipe")
  result.output = L.stringField(1, "output")
  if L.getfield(1, "use") != TTABLE:
    raise newException(ValueError, "craft request needs use table")
  let allowance = L.absIndex(-1)
  L.pushnil()
  while L.next(allowance) != 0:
    let count = L.toInt(-1, -1)
    if L.kind(-2) == TSTRING and count >= 0:
      result.use[L.toString(-2)] = count
    L.pop()

proc readHeldUse*(L: PState): HeldUse =
  ## Decode a held-item use request.
  if L.kind(1) != TTABLE: raise newException(ValueError, "held item use must be an object")
  result.release = L.optionalBool(1, "release")
  if result.release.get(false): return
  result.slot = some(L.requiredInt(1, "slot"))
  result.item = some(L.stringField(1, "item"))
