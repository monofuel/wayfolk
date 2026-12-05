## Select the next prerequisite of the same accepted crafting output.

import
  std/[options, tables],
  ../crafting_skills

type
  QuarryPreparation* = object
    returned*, exhaustedTrip*, returnedTrip*, pendingCut*: bool

  RecipePreparation* = enum freshRecipe, resumeFieldSmelting, resumeQuarry

  RecipePlanFacts* = object
    incomplete*, missing*, table*: bool

  RequestRecipeStep* = enum
    resumeAcquisition, returnFromAcquisition, unavailableRecipe, uncertainIngredients,
    observeTable, prepareTable, prepareIngredients, executeRecipe

  RecipeTimberNeed* = object
    used*, count*, target*: int

  RecipeInputTarget* = object
    item*: string
    count*, target*: int

  RecipePrerequisite* = object
    label*: string
    work*: Option[RecipeInputTarget]

proc recipePreparation*(fieldSmelting: bool; quarry: Option[QuarryPreparation]): RecipePreparation =
  ## Reconcile the preparation already in progress before planning fresh stock.
  if fieldSmelting: return resumeFieldSmelting
  if quarry.isSome:
    let work = quarry.get()
    if not work.returned and not (work.exhaustedTrip and work.returnedTrip and not work.pendingCut):
      return resumeQuarry
  freshRecipe

proc requestRecipeStep*(plan: Option[RecipePlanFacts]; acquiring, unfinishedStation: bool;
    tableFound: Option[bool]): RequestRecipeStep =
  ## Keep retained input work ahead of a new recipe or workstation action.
  if acquiring:
    if plan.isSome and not plan.get().incomplete and not plan.get().missing:
      return returnFromAcquisition
    return resumeAcquisition
  if plan.isNone: return unavailableRecipe
  let recipe = plan.get()
  if recipe.incomplete: return uncertainIngredients
  if unfinishedStation: return prepareTable
  if recipe.table:
    if tableFound.isNone: return observeTable
    if not tableFound.get(): return prepareTable
  if recipe.missing: prepareIngredients else: executeRecipe

proc retainedRecipeIngredients*(remaining, later: Table[string, int]): Table[string, int] =
  ## Keep both the current ingredient window and confirmed future inputs reserved.
  for item, count in remaining:
    if count > 0: result[item] = count
  for item, count in later:
    if count > 0: result.mgetOrPut(item, 0) += count

proc recipeTimberProjection*(ordinary: Table[string, int], log: string, observed: int): Table[string, int] =
  ## Trial planning can use the selected trunk without crediting it as carried stock.
  result = ordinary
  if log.len > 0 and observed > 0:
    result.mgetOrPut(log, 0) += observed

proc recipeTimberNeed*(carried, projected, remaining: int): RecipeTimberNeed =
  ## A retained recipe needs only the part the ordinary carried quantity cannot cover.
  result.used = max(0, projected - remaining)
  result.count = max(0, result.used - carried)
  result.target = carried + result.count

proc recipePrerequisite*(missing: MissingIngredient, ordinary: Table[string, int]): RecipePrerequisite =
  ## Bind one observed ingredient to an ordinary inventory baseline for the retained parent.
  result.label = missing.label
  var selected: string
  for name, accepted in missing.accepted:
    if accepted and (selected == "" or name < selected): selected = name
  if selected != "" and missing.count > 0:
    result.work = some(RecipeInputTarget(item: selected, count: missing.count,
      target: ordinary.getOrDefault(selected) + missing.count))
