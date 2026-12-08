## Prepare an ordinary metal batch using observed ingredient stock and recipe heat.

import
  std/[algorithm, options, sets, strutils, tables],
  ../furnace_skills,
  ../storage_skills/recipe_budget,
  ./[batch, workshop]

type
  SmeltSupplyState* = enum
    smeltSupplyConfirmed, smeltSupplyEmpty, smeltSupplyUnavailable

  SmeltSupplyReceipt* = object
    state*: SmeltSupplyState
    count*: int
    problem*: Option[string]

const FieldWoodSpecies = [
  "acacia", "bamboo", "birch", "cherry", "dark_oak", "jungle", "mangrove", "oak", "spruce"]

proc metalRecipeInputs*(output: string): seq[string] =
  ## Keep stable input order across field and workshop recipes for the requested output.
  for (input, resultItem) in MetalRecipes:
    if output == "" or output == resultItem: result.add input
  result.sort()

proc smeltSupplyCandidates*(names: openArray[string]; counts: Table[string, int]): seq[string] =
  ## Keep recipe preference among the items positively observed in this inventory.
  for name in names:
    if counts.getOrDefault(name) > 0: result.add(name)

proc nextLoadedSmeltCandidate*(names: openArray[string]; after: int; count: proc(item: string): int): Option[int] =
  ## Advance in recipe order using the census corrected by previous source attempts.
  for index in after ..< names.len:
    if count(names[index]) > 0: return some(index + 1)

proc smeltWithdrawalLimit*(wanted: Option[int]): int =
  ## Bound one source attempt independently of the whole requested quantity.
  min(SmeltBatchCapacity, wanted.get(SmeltBatchCapacity))

proc smeltSupplyNeed*(wanted, carried, stored, retained, ordinary: int): int =
  ## Withdraw only the deficit and any missing floor, leaving other reserved stock intact.
  if carried >= wanted or stored <= 0: return
  let floor = workshopStockBalance(ordinary, retained).keepStored
  if stored > floor:
    result = min(stored, wanted - carried + floor)

proc smeltWithdrawalReceipt*(wanted: int; remaining: Option[int]; problem: Option[string]): SmeltSupplyReceipt =
  ## Accept only measured transfers and retain failed receipt diagnostics for the caller.
  if remaining.isNone:
    return SmeltSupplyReceipt(state: smeltSupplyUnavailable, problem: problem)
  let left = remaining.get()
  if left < 0 or left > wanted:
    return SmeltSupplyReceipt(state: smeltSupplyUnavailable,
      problem: some("the ordinary withdrawal could not be confirmed"))
  if left == wanted: return SmeltSupplyReceipt(state: smeltSupplyEmpty, problem: problem)
  SmeltSupplyReceipt(state: smeltSupplyConfirmed, count: wanted - left)

proc smeltInputReceipt*(available: Option[int]; problem: Option[string]; limit = SmeltBatchCapacity): SmeltSupplyReceipt =
  ## Distinguish a blocked read from a known empty stock and a usable batch.
  if available.isNone: return SmeltSupplyReceipt(state: smeltSupplyUnavailable, problem: problem)
  let count = min(limit, available.get())
  if count <= 0: return SmeltSupplyReceipt(state: smeltSupplyEmpty, problem: problem)
  SmeltSupplyReceipt(state: smeltSupplyConfirmed, count: count)

proc fieldSmeltStockAfterFetch*(available: Option[int]; observationProblem, transferProblem: Option[string]):
    SmeltSupplyReceipt =
  ## Use a fresh usable count even if another source failed to yield its stock.
  if available.isNone or (available.get() == 0 and transferProblem.isSome):
    let problem = if observationProblem.isSome: observationProblem else: transferProblem
    return SmeltSupplyReceipt(state: smeltSupplyUnavailable, problem: problem)
  smeltInputReceipt(available, observationProblem, high(int))

proc fieldWoodFuelNames*(materials: openArray[string]): seq[string] =
  ## Derive supported wood fuels from ordinary observed logs or planks.
  var candidates: HashSet[string]
  for item in materials:
    let species = if item.endsWith("_log"): item[0..^5]
      elif item.endsWith("_planks"): item[0..^8]
      else: ""
    if species in FieldWoodSpecies: candidates.incl(species & "_planks")
  for candidate in candidates: result.add candidate
  result.sort()

proc observedFuelNeeds*(names: openArray[string]; burnTicks: Table[string, int];
    amount, cookingTicks: int): seq[FurnaceFuel] =
  ## Preserve preference order while excluding fuels the game did not report as combustible.
  for name in names:
    let count = requiredFuel(amount, cookingTicks, burnTicks.getOrDefault(name))
    if count.isSome: result.add FurnaceFuel(item: name, count: count.get())

proc prepareMetalBatch*(input, output, fuel: string; amount, fuelCount: int;
    alreadyLoaded: bool): FurnaceBatch =
  ## The same batch receipt starts at either the carried or furnace side of the input transfer.
  result = FurnaceBatch(input: input, output: output, fuel: fuel, fuelCount: fuelCount,
    fuelRemaining: fuelCount)
  if alreadyLoaded: result.remaining = amount
  else: result.inputRemaining = amount
