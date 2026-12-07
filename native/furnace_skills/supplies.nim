## Prepare an ordinary metal batch using observed ingredient stock and recipe heat.

import
  std/[algorithm, options, sets, strutils, tables],
  ../furnace_skills,
  ./[batch, workshop]

const FieldWoodSpecies = [
  "acacia", "bamboo", "birch", "cherry", "dark_oak", "jungle", "mangrove", "oak", "spruce"]

proc metalRecipeInputs*(output: string): seq[string] =
  ## Keep stable input order across field and workshop recipes for the requested output.
  for (input, resultItem) in MetalRecipes:
    if output == "" or output == resultItem: result.add input
  result.sort()

proc smeltSupplyNeed*(wanted, carried, stored, retained, ordinary: int): int =
  ## Withdraw only the deficit and any missing floor, leaving other reserved stock intact.
  if carried >= wanted or stored <= 0: return
  let floor = max(0, retained - ordinary)
  if stored > floor:
    result = min(stored, wanted - carried + floor)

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
