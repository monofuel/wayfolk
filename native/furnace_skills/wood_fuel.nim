## Prepare ordinary wood fuel from observed supplies and the game's live recipe.

import
  std/[options, sets, strutils, tables],
  ../crafting_skills,
  ../crafting_skills/chain_planner,
  ../storage_skills/recipe_budget,
  ./batch

type
  WoodFuelFetch* = object
    count*: int
    problem*: Option[string]

  WoodFuelConversion* = object
    logs*: Option[int]
    plan*: Option[CraftPlan]
    recipeIndex*, outputCount*: int
    problem*: string

const
  WoodFuelFetchPasses = 8
  FieldWoodSpecies = [
    "acacia", "bamboo", "birch", "cherry", "dark_oak", "jungle", "mangrove", "oak", "spruce"]
  LargerFuelBatch = "wood fuel needs a larger material batch"

proc woodFuelSpecies(item: string): string =
  ## Match the existing log and plank families before looking up their recipes.
  if item.endsWith("_log"): item[0..^5]
  elif item.endsWith("_planks"): item[0..^8]
  else: ""

proc fieldWoodFuelNames*(carried: openArray[CarriedStockEntry]; loaded: Table[string, int]): seq[string] =
  ## Offer sorted families positively observed in ordinary carried or loaded stock.
  var candidates: HashSet[string]
  for slot in carried:
    if slot.ordinary == some(true) and slot.count > 0:
      candidates.incl(woodFuelSpecies(slot.item))
  for item, count in loaded:
    if count > 0: candidates.incl(woodFuelSpecies(item))
  for species in FieldWoodSpecies:
    if species in candidates: result.add(species & "_planks")

proc woodFuelLog*(fuel: string): string =
  ## Identify the observed plank recipe's matching log input.
  if fuel.endsWith("_planks"): fuel[0..^8] & "_log" else: fuel

proc woodFuelFetch*(wanted, available, attempts: int): WoodFuelFetch =
  ## Request the remaining ordinary quantity within the existing material and retry bounds.
  if wanted > SmeltBatchCapacity:
    return WoodFuelFetch(problem: some(LargerFuelBatch))
  if attempts < WoodFuelFetchPasses:
    result.count = max(0, wanted - available)

proc woodFuelFetchProgress*(available, refreshed: int; ordinary, refreshedOrdinary: Option[int]): bool =
  ## Credit transfers that increased ordinary held stock even while the reserve consumes the gain.
  refreshed > available or refreshedOrdinary.get(-1) > ordinary.get(0)

proc woodFuelConversion*(observed: RecipeObservation; registered: bool; fuel: string;
    wanted, available, logs: int; afterFetch: bool; fetchProblem: Option[string]): WoodFuelConversion =
  ## Find the exact missing log quantity, or an executable plan after observing the withdrawal.
  if not observed.usable:
    return WoodFuelConversion(problem: fetchProblem.get("cannot inspect the wood fuel recipe"))
  let
    logItem = woodFuelLog(fuel)
    choice = chooseRecipe(observed.recipes, wanted - available, {logItem: logs}.toTable, fuel, "",
      true, true, registered)
  if afterFetch:
    if choice.plan.isNone or choice.plan.get().incomplete or choice.plan.get().missing.len > 0:
      let reason = if choice.reason != "": choice.reason else: "need ordinary unreserved wood or coal for smelting"
      return WoodFuelConversion(problem: fetchProblem.get(reason))
    let plan = choice.plan.get()
    if plan.use.getOrDefault(logItem) > SmeltBatchCapacity:
      return WoodFuelConversion(problem: LargerFuelBatch)
    return WoodFuelConversion(plan: choice.plan, recipeIndex: choice.index,
      outputCount: plan.batches * plan.output_count)
  if choice.plan.isNone or choice.plan.get().incomplete:
    let reason = if choice.reason != "": choice.reason else: "cannot plan ordinary wood fuel"
    return WoodFuelConversion(problem: reason)
  var target = logs
  for part in choice.plan.get().missing:
    if not part.accepted.getOrDefault(logItem):
      return WoodFuelConversion(problem: "need different ordinary ingredients for wood fuel")
    target += part.count
  WoodFuelConversion(logs: some(target))
