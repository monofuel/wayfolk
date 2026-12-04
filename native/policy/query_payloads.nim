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

  MerchantStack = object
    item: string
    count: int64
    custom: bool
    damage, maxDamage: Option[int64]

  MerchantPayment = object
    slot, count_before: int64

  MerchantTrade* = object
    operation, uuid: string
    previous_operation: Option[string]
    id, offer, output_slot: int64
    cost, cost_b, result: MerchantStack
    sources: seq[MerchantPayment]

  MerchantRecovery* = object
    plan*: MerchantTrade
    cancel*: bool

  LatestMerchantReceipt* = object
    latest*: bool

  HeldUse* = object
    release: Option[bool]
    slot: Option[int64]
    item: Option[string]

proc dumpHook(text: var string, stack: MerchantStack) =
  ## Keep the observed durability fields on damageable trade stacks only.
  text.dumpPresent(stack)

proc dumpHook*(text: var string, trade: MerchantTrade) =
  ## Use the same JSON fields for purchase and recovery of the retained receipt.
  text.dumpPresent(trade)

proc dumpHook*(text: var string, use: HeldUse) =
  ## Encode a release or a held slot and item without guessing missing values.
  text.dumpPresent(use)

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

proc stringField*(L: PState, table: cint, key: cstring): string =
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

proc optionalInt*(L: PState, table: cint, key: cstring): Option[int64] =
  ## Read an integer without coercing an observed string or dropping a fraction.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind == TNIL: return
  if kind != TNUMBER:
    raise newException(ValueError, "expected an integer field: " & $key)
  let number = L.toNumber(-1)
  if number < float64(int32.low) or number > float64(int32.high) or
      float64(int64(number)) != number:
    raise newException(ValueError, "expected an integer field: " & $key)
  some(int64(number))

proc requiredInt*(L: PState, table: cint, key: cstring): int64 =
  ## Reject a missing quantity or slot before dispatch.
  let value = L.optionalInt(table, key)
  if value.isNone: raise newException(ValueError, "missing integer field: " & $key)
  value.get()

proc optionalBool*(L: PState, table: cint, key: cstring): Option[bool] =
  ## Preserve omitted flags and explicit false separately.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind == TNIL: return
  if kind != TBOOLEAN: raise newException(ValueError, "expected a boolean field: " & $key)
  some(L.toBool(-1))

proc merchantStack(L: PState, table: cint, key: cstring): MerchantStack =
  ## Preserve the exact observed vanilla stack for Java's offer comparison.
  let kind = L.getfield(table, key)
  defer: L.pop()
  if kind != TTABLE: raise newException(ValueError, "expected an observed stack: " & $key)
  let stack = L.absIndex(-1)
  let custom = L.optionalBool(stack, "custom")
  if custom.isNone: raise newException(ValueError, "missing observed custom-stack flag")
  MerchantStack(item: L.stringField(stack, "item"), count: L.requiredInt(stack, "count"),
    custom: custom.get(), damage: L.optionalInt(stack, "damage"),
    maxDamage: L.optionalInt(stack, "maxDamage"))

proc readMerchantTrade*(L: PState): MerchantTrade =
  ## Decode the retained ordered ordinary payment and output slot plan.
  if L.kind(1) != TTABLE: raise newException(ValueError, "trade plan must be an object")
  let top = L.gettop()
  defer: L.settop(top)
  result = MerchantTrade(operation: L.stringField(1, "operation"), uuid: L.stringField(1, "uuid"),
    id: L.requiredInt(1, "id"), offer: L.requiredInt(1, "offer"),
    output_slot: L.requiredInt(1, "output_slot"), cost: L.merchantStack(1, "cost"),
    cost_b: L.merchantStack(1, "cost_b"), result: L.merchantStack(1, "result"))
  let previousKind = L.getfield(1, "previous_operation")
  if previousKind != TNIL:
    if previousKind != TSTRING:
      raise newException(ValueError, "previous trade operation must be a string")
    result.previous_operation = some(L.toString(-1))
  L.pop()
  if L.getfield(1, "sources") != TTABLE:
    raise newException(ValueError, "trade plan needs payment slots")
  let sources = L.absIndex(-1)
  var indexed: seq[tuple[index: int64, payment: MerchantPayment]]
  L.pushnil()
  while L.next(sources) != 0:
    let index = L.toInt(-2, 0)
    if L.kind(-2) != TNUMBER or index < 1 or L.kind(-1) != TTABLE:
      raise newException(ValueError, "trade payment slots must form an array")
    let payment = L.absIndex(-1)
    indexed.add (index, MerchantPayment(slot: L.requiredInt(payment, "slot"),
      count_before: L.requiredInt(payment, "count_before")))
    L.pop()
  indexed.sort(proc(a, b: tuple[index: int64, payment: MerchantPayment]): int =
    ## Keep the exact primary and secondary payment order from the stored receipt.
    cmp(a.index, b.index))
  for i, entry in indexed:
    if entry.index != i + 1: raise newException(ValueError, "trade payment slots must form a contiguous array")
    result.sources.add entry.payment

proc readHeldUse*(L: PState): HeldUse =
  ## Distinguish releasing an item from using an observed stack in a slot.
  if L.kind(1) != TTABLE: raise newException(ValueError, "held item use must be an object")
  result.release = L.optionalBool(1, "release")
  if result.release.get(false): return
  result.slot = some(L.requiredInt(1, "slot"))
  result.item = some(L.stringField(1, "item"))
