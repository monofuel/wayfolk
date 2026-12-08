## Choose an actual recipe prerequisite from ordinary inventory observations.

import
  std/[algorithm, options, sets, strutils, tables],
  ../crafting_skills,
  ../furnace_skills/[batch, workshop],
  ../mining_skills/ore_kinds,
  ../storage_skills/supply,
  ./[chain_planner, request_plan]

type
  MaterialWork* = object
    item*: string
    count*: int
    smelt*: bool

  MaterialRecipeUnits = object
    count*: Option[int]
    reason*: string

  MaterialRecipeWork* = object
    item*, ingredient*: string
    count*, units*, recipeIndex*: int
    plan*: CraftPlan

  MaterialRecipeDecision* = object
    work*: Option[MaterialRecipeWork]
    problem*: string

  MaterialStockState* = enum
    materialStockReady, materialStockShort, materialStockUnavailable

  MaterialStockReceipt* = object
    state*: MaterialStockState
    remaining*: int
    problem*: Option[string]

  MaterialCraftTarget* = object
    ordinary*: int

  MaterialCraftStep* = object
    item*: string
    outputCount*: int
    future*: Table[string, int]

  PlankRecipeRequest* = object
    item*, ingredient*: string
    count*: int

  PlankContinuation* = object
    recipe*: Option[PlankRecipeRequest]
    problem*: Option[string]

  PlankInputNeed* = object
    units*: Option[int]
    problem*: Option[string]

  PlankHandoff* = object
    craft*: bool
    problem*: Option[string]

proc materialRecipeUnits(observed: RecipeObservation; output, ingredient: string; needed: int;
    registered: bool): MaterialRecipeUnits =
  ## Count a physical recipe's whole batches without crediting other stock or ingredients.
  if not observed.usable:
    return MaterialRecipeUnits(reason: "cannot inspect the building recipe for " & output.itemLabel())
  let choice = chooseRecipe(observed.recipes, needed, initTable[string, int](), output, "", true, true, registered)
  if choice.plan.isNone or choice.plan.get().incomplete:
    return MaterialRecipeUnits(reason: if choice.reason != "": choice.reason else: "cannot plan " & output.itemLabel())
  var units = 0
  for missing in choice.plan.get().missing:
    if not missing.accepted.getOrDefault(ingredient):
      return MaterialRecipeUnits(reason: "the recipe uses different ingredients")
    units += missing.count
  MaterialRecipeUnits(count: some(units))

proc materialRecipeWork*(observed: RecipeObservation; output, ingredient: string; needed: int;
    registered: bool): MaterialRecipeDecision =
  ## Quote and plan the exact recipe against the ordinary quantity reserved for this conversion.
  let units = materialRecipeUnits(observed, output, ingredient, needed, registered)
  if units.count.isNone: return MaterialRecipeDecision(problem: units.reason)
  let
    count = units.count.get()
    choice = chooseRecipe(observed.recipes, needed, {ingredient: count}.toTable, output, "", true, true, registered)
  if choice.plan.isNone or choice.plan.get().incomplete or choice.plan.get().missing.len > 0:
    let problem = if choice.reason != "": choice.reason else: "the building recipe is incomplete"
    return MaterialRecipeDecision(problem: problem)
  MaterialRecipeDecision(work: some(MaterialRecipeWork(item: output, ingredient: ingredient, count: needed,
    units: count, recipeIndex: choice.index, plan: choice.plan.get())))

proc materialStockReceipt*(item: string; remaining: Option[int]; reason: Option[string]): MaterialStockReceipt =
  ## Interpret the physical withdrawal result without treating an unreadable inventory as a shortage.
  if remaining.isNone: return MaterialStockReceipt(state: materialStockUnavailable, problem: reason)
  let count = remaining.get()
  if count <= 0: return MaterialStockReceipt(state: materialStockReady)
  let shortage = "need " & $count & " more ordinary " & item.itemLabel()
  MaterialStockReceipt(state: materialStockShort, remaining: count, problem: some(reason.get(shortage)))

proc plankContinuation*(planks, logs: string; supply: Option[MaterialSupply];
    remaining: Option[int]; failure: Option[string]): PlankContinuation =
  ## Prefer the retained ordinary planks and quote a recipe only for the measured shortfall.
  if supply.isNone or supply.get().item != planks:
    return PlankContinuation(problem: some("the retained plank supply changed"))
  let stock = materialStockReceipt(planks, remaining, failure)
  case stock.state
  of materialStockReady: discard
  of materialStockUnavailable:
    result.problem = some(stock.problem.get("cannot confirm the ordinary plank supply"))
  of materialStockShort:
    result.recipe = some(PlankRecipeRequest(item: planks, ingredient: logs, count: stock.remaining))

proc plankInputNeed*(request: PlankRecipeRequest; recipe: Option[MaterialRecipeWork];
    failure: Option[string]): PlankInputNeed =
  ## Use the exact ingredient count from the observed recipe for these planks.
  if recipe.isNone:
    return PlankInputNeed(problem: some(failure.get("cannot inspect the plank recipe")))
  let work = recipe.get()
  if work.item != request.item or work.ingredient != request.ingredient or work.count != request.count or
      work.units <= 0:
    return PlankInputNeed(problem: some("the observed recipe no longer matches the plank supply"))
  PlankInputNeed(units: some(work.units))

proc plankInputProblem*(ingredient: string; supply: Option[MaterialSupply]; remaining: Option[int];
    failure: Option[string]): Option[string] =
  ## Authorize conversion only after the matching ordinary timber withdrawal settles in full.
  if supply.isNone or supply.get().item != ingredient: return some("the retained timber supply changed")
  let stock = materialStockReceipt(ingredient, remaining, failure)
  if stock.state != materialStockReady:
    result = some(stock.problem.get("cannot confirm the ordinary timber supply"))

proc plankHandoff*(supply: Option[MaterialSupply]; wanted: int; carried, reserved, quoted: Option[int]):
    PlankHandoff =
  ## Recheck the actual plank balance before spending logs or handing stock back to the caller.
  if supply.isNone: return PlankHandoff(problem: some("the retained plank supply changed"))
  let held = supply.get()
  if reserved.isNone or not materialReservationCurrent(some(held.reserved), reserved.get()):
    return PlankHandoff(problem: some("the plank reserve changed"))
  let remaining = if carried.isSome: materialShortfall(wanted, carried.get(), held.held) else: none(int)
  let stock = materialStockReceipt(held.item, remaining, none(string))
  case stock.state
  of materialStockReady: PlankHandoff()
  of materialStockUnavailable: PlankHandoff(problem: some("cannot confirm the ordinary plank supply"))
  of materialStockShort:
    if quoted.isNone: return PlankHandoff(problem: stock.problem)
    if quoted.get() != stock.remaining:
      return PlankHandoff(problem: some("the ordinary plank shortfall changed before crafting"))
    PlankHandoff(craft: true)

proc ordinaryMaterialTarget*(needed: int; observed: Option[int]): Option[MaterialCraftTarget] =
  ## Count new ordinary output from the actual observed starting amount.
  if observed.isSome: result = some(MaterialCraftTarget(ordinary: observed.get() + needed))

proc materialCraftTarget*(needed: int; ingredient, retainedIngredient: string;
    observed: Option[int]): Option[MaterialCraftTarget] =
  ## Set the ordinary output target for the same retained ingredient and requested count.
  if ingredient == retainedIngredient: result = ordinaryMaterialTarget(needed, observed)

proc materialCraftSteps*(steps: openArray[CraftStep]): Option[seq[MaterialCraftStep]] =
  ## Admit a complete ordinary crafting chain before the actor performs any of its steps.
  var work: seq[MaterialCraftStep]
  for index, step in steps:
    if step.plan.isNone: return
    let
      plan = step.plan.get()
      future = if index < steps.high: futureInputs(steps.toOpenArray(index + 1, steps.high))
        else: initTable[string, int]()
    work.add MaterialCraftStep(item: step.item, outputCount: plan.batches * plan.output_count, future: future)
  some(work)

proc materialProbes*(ordinary: Table[string, int], observed: seq[string], acquire: bool): seq[string] =
  ## Add supported recipe probes without crediting them as carried or stored.
  result = observed
  var named = observed.toHashSet()
  for (input, output) in MetalRecipes:
    if (acquire or ordinary.getOrDefault(input) > 0) and output notin named:
      result.add output
      named.incl output
  if acquire:
    var minerals: seq[string]
    for (item, _) in MiningKinds:
      if item notin named: minerals.add item
    minerals.sort()
    result.add minerals

proc recipeMetalInputs*(part: MissingIngredient): seq[string] =
  ## Ask the actor to count only inputs that could make an accepted ingredient.
  for (input, output) in MetalRecipes:
    if part.accepted.getOrDefault(output): result.add input

proc recipeMineralInput*(part: MissingIngredient, quarry: bool): string =
  ## Choose a stable supported extraction candidate from the recipe observation.
  if quarry and part.accepted.getOrDefault("cobblestone"): result = "cobblestone"
  for item, accepted in part.accepted:
    if accepted and item.miningFamily().len > 0 and (result == "" or item < result):
      result = item

proc recipeMaterialWork*(part: MissingIngredient, ordinary: Table[string, int],
    pendingOutput: string): Option[MaterialWork] =
  ## Reuse ordinary smeltable inputs before committing the retained recipe to a trip.
  if part.count < 1: return
  var
    quantities: Table[string, int]
    raw: string
  for (input, output) in MetalRecipes:
    if not part.accepted.getOrDefault(output): continue
    let count = ordinary.getOrDefault(input)
    if count > 0 or pendingOutput == output: quantities.mgetOrPut(output, 0) += count
    if input.startsWith("raw_") and (raw == "" or input < raw): raw = input
  var ingot: string
  for item, count in quantities:
    if ingot == "" or count > quantities[ingot] or (count == quantities[ingot] and item < ingot):
      ingot = item
  if ingot != "":
    return some(MaterialWork(item: ingot, count: min(SmeltBatchCapacity, part.count), smelt: true))
  let item = if raw != "": raw else: recipeMineralInput(part, false)
  if item != "": some(MaterialWork(item: item, count: part.count)) else: none(MaterialWork)

proc toolMetalBatch*(part: MissingIngredient, ordinary: Table[string, int]): Option[RecipeInputTarget] =
  ## Prepare a full ordinary input batch for the existing tool request.
  if part.count notin 1..SmeltBatchCapacity: return
  var
    raw: string
    ingot: string
  for (input, output) in MetalRecipes:
    if part.accepted.getOrDefault(output) and ordinary.getOrDefault(input) >= part.count and
        (raw == "" or input < raw):
      raw = input
      ingot = output
  if ingot != "":
    some(RecipeInputTarget(item: ingot, count: part.count, target: ordinary.getOrDefault(ingot) + part.count))
  else: none(RecipeInputTarget)
