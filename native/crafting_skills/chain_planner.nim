## Plan intermediate recipes against the same ordinary-stock ledger as their parent work.

import
  std/[algorithm, options, sets, tables],
  ../crafting_skills

type
  RecipeProbe* = tuple[item: string, candidates: seq[string]]
  RecipeObservation* = object
    usable*: bool
    recipes*: seq[CraftRecipe]
  CraftStep* = object
    item*: string
    plan*: Option[CraftPlan]
    gather*: int
    source*: RecipeProbe
    recipeIndex*: int
  CraftChain* = object
    steps*: seq[CraftStep]
    inventory*: Table[string, int]
  ChainPass* = object
    chain*: Option[CraftChain]
    nextObservation*: Option[RecipeProbe]
    remaining*: int
  RootRecipeChoices* = object
    requested*: int
    alternatives*: seq[CraftRecipe]
  ChainSearch = object
    catalog: Table[RecipeProbe, RecipeObservation]
    gatherStone: bool
    maximumCandidates, remaining: int
    visiting: HashSet[string]
    nextObservation: Option[RecipeProbe]

const
  MaxDepth = 4
  MaxIngredientRounds = 8
  MaxIntermediateSteps = 16

proc futureInputs*(steps: openArray[CraftStep]): Table[string, int] =
  ## Later confirmed outputs supply their next consumer without also reserving old stock.
  for index in countdown(steps.high, 0):
    let step = steps[index]
    if step.plan.isSome:
      let plan = step.plan.get()
      result[step.item] = max(0, result.getOrDefault(step.item) - plan.batches * plan.output_count)
      for item, count in plan.use:
        result.mgetOrPut(item, 0) += count
    else:
      result[step.item] = max(0, result.getOrDefault(step.item) - step.gather)

proc ingredientProbes(candidates: seq[string], accepted: Table[string, bool],
    maximum: int): Option[seq[string]] =
  ## Keep supplied probe order and add only missing recipe-compatible items.
  var
    probes = candidates
    known = candidates.toHashSet()
    extra: seq[string]
  for name in accepted.keys:
    if name notin known: extra.add name
  if extra.len > max(0, maximum - probes.len): return
  extra.sort()
  probes.add extra
  some(probes)

proc tryRecipe(search: var ChainSearch, recipe: CraftRecipe, item: string, needed: int,
    inventory: Table[string, int], candidates: seq[string], depth: int, source: RecipeProbe,
    recipeIndex: int): Option[CraftChain]

proc prepareIngredient(search: var ChainSearch, name: string, count: int,
    inventory: Table[string, int], probes: seq[string], depth: int): Option[CraftChain] =
  ## Request an unobserved recipe before deciding whether its branch is possible.
  let key: RecipeProbe = (name, probes)
  if key notin search.catalog:
    search.nextObservation = some(key)
    return
  let observed = search.catalog[key]
  if not observed.usable: return
  let preferred = chooseRecipe(observed.recipes, count, inventory, name, "", true, true, true)
  if preferred.plan.isSome:
    result = search.tryRecipe(observed.recipes[preferred.index], name,
      preferred.plan.get().batches * preferred.plan.get().output_count,
      inventory, probes, depth, key, preferred.index)
    if result.isSome or search.nextObservation.isSome: return
  for index, choice in observed.recipes:
    if preferred.plan.isSome and choice.id == preferred.plan.get().recipe: continue
    let plan = planCraft(choice, count, inventory, name, true)
    if plan.isNone: continue
    result = search.tryRecipe(choice, name, plan.get().batches * plan.get().output_count,
      inventory, probes, depth, key, index)
    if result.isSome or search.nextObservation.isSome: return

proc tryRecipe(search: var ChainSearch, recipe: CraftRecipe, item: string, needed: int,
    inventory: Table[string, int], candidates: seq[string], depth: int, source: RecipeProbe,
    recipeIndex: int): Option[CraftChain] =
  ## Follow one bounded branch without spending the caller's ordinary inventory.
  if search.remaining <= 0: return
  dec search.remaining
  if depth >= MaxDepth or item in search.visiting: return
  search.visiting.incl item
  defer: search.visiting.excl item
  var chain = CraftChain(inventory: inventory)
  for _ in 0 ..< MaxIngredientRounds:
    let planned = planCraft(recipe, needed, chain.inventory, item, true)
    if planned.isNone or planned.get().incomplete: return
    let plan = planned.get()
    if plan.missing.len == 0:
      for name, spent in plan.use:
        chain.inventory.mgetOrPut(name, 0) -= spent
      chain.inventory.mgetOrPut(item, 0) += plan.batches * plan.output_count
      chain.steps.add CraftStep(item: item, plan: planned, source: source, recipeIndex: recipeIndex)
      return some(chain)
    let missing = plan.missing[0]
    let probes = ingredientProbes(candidates, missing.accepted, search.maximumCandidates)
    if probes.isNone: return
    if search.gatherStone and missing.accepted.getOrDefault("cobblestone") and missing.count <= 8:
      chain.inventory.mgetOrPut("cobblestone", 0) += missing.count
      chain.steps.add CraftStep(item: "cobblestone", gather: missing.count)
      continue
    var advanced = false
    for ingredient in probes.get():
      if not missing.accepted.getOrDefault(ingredient) or ingredient in search.visiting: continue
      let found = search.prepareIngredient(ingredient, missing.count, chain.inventory, probes.get(), depth + 1)
      if search.nextObservation.isSome: return
      if found.isSome and chain.steps.len + found.get().steps.len <= MaxIntermediateSteps:
        chain.steps.add found.get().steps
        chain.inventory = found.get().inventory
        advanced = true
        break
    if not advanced: return

proc planChain*(recipe: CraftRecipe, needed: int, item: string, candidates: seq[string],
    inventory: Table[string, int], catalog: Table[RecipeProbe, RecipeObservation], gatherStone: bool,
    maximumCandidates, remaining, depth: int, visiting: HashSet[string], choices = RootRecipeChoices()): ChainPass =
  ## Re-run read-only decisions as observations arrive without consuming the branch budget twice.
  var search = ChainSearch(catalog: catalog, gatherStone: gatherStone, maximumCandidates: maximumCandidates,
    remaining: remaining, visiting: visiting)
  let root: RecipeProbe = ("", @[])
  result.chain = search.tryRecipe(recipe, item, needed, inventory, candidates, depth, root, 0)
  if result.chain.isNone and search.nextObservation.isNone:
    for index, alternative in choices.alternatives:
      if search.remaining <= 0: break
      if alternative.id == recipe.id: continue
      let plan = planCraft(alternative, choices.requested, inventory, item, true)
      if plan.isNone: continue
      result.chain = search.tryRecipe(alternative, item, plan.get().batches * plan.get().output_count,
        inventory, candidates, depth, root, index + 1)
      if result.chain.isSome or search.nextObservation.isSome: break
  result.remaining = search.remaining
  result.nextObservation = search.nextObservation
