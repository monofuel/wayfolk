## Plan ordinary ingredient use from observed Minecraft crafting recipes.

import
  std/[algorithm, options, strutils, tables]

type
  IngredientConstraint* = ref object
    item*, tag*: string
    alternatives*: seq[IngredientConstraint]

  RecipeSlot* = object
    constraint*: IngredientConstraint
    candidates*: Option[seq[string]]
    remainders*: Table[string, string]

  CraftRecipe* = object
    id*, kind*: string
    outputCount*: int
    ingredientsComplete*, requiresTable*: bool
    slots*: seq[RecipeSlot]

  Ingredient* = object
    label*: string
    per*: int
    accepted*: Table[string, bool]
    remainders*: Table[string, string]
    unknown*: bool

  MissingIngredient* = object
    label*: string
    count*: int
    accepted*: Table[string, bool]

  CraftPlan* = object
    recipe*: string
    batches*, output_count*: int
    use*: Table[string, int]
    missing*: seq[MissingIngredient]
    remainders*: Table[string, bool]
    table*, incomplete*: bool

  RecipeChoice* = object
    plan*: Option[CraftPlan]
    index*: int
    reason*: string
    permanent*: bool

proc shortId(id: string): string =
  ## Remove only the vanilla namespace, as the Lua observation adapters do.
  if id.startsWith("minecraft:"): id[10..^1] else: id

proc itemLabel(id: string): string =
  ## Use the item path in player-facing recipe ingredient descriptions.
  id.shortId.replace('_', ' ')

proc tagLabel(tag: string): string =
  ## Keep the tag family distinction between items such as ingots and raw materials.
  let path = tag[tag.find(':') + 1..^1]
  let slash = path.rfind('/')
  if slash < 0: return itemLabel(path)
  var family = path[0..<slash].replace('/', '_')
  if family.endsWith("s"): family.setLen(family.len - 1)
  itemLabel(path[slash + 1..^1]) & " " & itemLabel(family)

proc keyOf(constraint: IngredientConstraint): string =
  ## Group equivalent slots independent of the order of alternative constraints.
  if constraint == nil: return ""
  if constraint.item != "": return "item:" & constraint.item.shortId
  if constraint.tag != "": return "tag:" & constraint.tag.shortId
  var keys: seq[string]
  for entry in constraint.alternatives: keys.add keyOf(entry)
  keys.sort()
  "[" & keys.join("|") & "]"

proc labelOf(constraint: IngredientConstraint): string =
  ## Describe the actual fixed item, tag or alternatives in a recipe slot.
  if constraint == nil: return "an unknown ingredient"
  if constraint.item != "": return itemLabel(constraint.item)
  if constraint.tag != "": return "any " & tagLabel(constraint.tag)
  var labels: seq[string]
  for entry in constraint.alternatives: labels.add labelOf(entry)
  labels.sort()
  labels.join(" or ")

proc ingredients*(recipe: CraftRecipe, candidatesSent: bool): seq[Ingredient] =
  ## Group occupied slots and retain exactly which candidates the game confirmed.
  var
    positions: Table[string, int]
    order: seq[Ingredient]
  for slot in recipe.slots:
    if slot.constraint == nil: continue
    let key = keyOf(slot.constraint)
    if positions.hasKey(key):
      inc order[positions[key]].per
      continue
    var part = Ingredient(label: labelOf(slot.constraint), per: 1,
      unknown: candidatesSent and slot.candidates.isNone)
    for id in slot.candidates.get(@[]): part.accepted[id.shortId] = true
    if slot.constraint.item != "": part.accepted[slot.constraint.item.shortId] = true
    for id, rest in slot.remainders:
      part.remainders[id.shortId] = rest.shortId
    positions[key] = order.len
    order.add part
  order.sort(proc(a, b: Ingredient): int = cmp(a.label, b.label))
  order

proc planCraft*(recipe: CraftRecipe, needed: int, available: Table[string, int],
    output: string, candidatesSent: bool): Option[CraftPlan] =
  ## Plan a fixed recipe without consuming output stock as its own input.
  if recipe.kind != "minecraft:crafting" or not recipe.ingredientsComplete or recipe.outputCount < 1:
    return none(CraftPlan)
  let parts = recipe.ingredients(candidatesSent)
  if parts.len == 0: return none(CraftPlan)
  var plan = CraftPlan(recipe: recipe.id, output_count: recipe.outputCount, table: recipe.requiresTable,
    batches: (needed + recipe.outputCount - 1) div recipe.outputCount)
  for part in parts:
    if part.unknown: plan.incomplete = true
    var
      want = part.per * plan.batches
      candidates: seq[(string, int)]
    for item in part.accepted.keys:
      if item != output:
        let free = available.getOrDefault(item) - plan.use.getOrDefault(item)
        candidates.add (item, free)
    candidates.sort(proc(a, b: (string, int)): int =
      result = cmp(b[1], a[1])
      if result == 0: result = cmp(a[0], b[0]))
    for (item, free) in candidates:
      let amount = min(max(0, free), want)
      if amount <= 0: continue
      plan.use.mgetOrPut(item, 0) += amount
      want -= amount
      if part.remainders.hasKey(item):
        plan.remainders[part.remainders[item]] = true
    if want > 0:
      plan.missing.add MissingIngredient(label: part.label, count: want, accepted: part.accepted)
  some(plan)

proc chooseRecipe*(recipes: openArray[CraftRecipe], needed: int, available: Table[string, int],
    output, preferred: string, candidatesSent, complete, registered: bool): RecipeChoice =
  ## Prefer the retained usable recipe and preserve observed or missing ingredients.
  var order: seq[int]
  for index, recipe in recipes:
    if recipe.id == preferred: order.insert(index)
    else: order.add index
  var
    alternatives: seq[string]
    unreadable: bool
  for index in order:
    let recipe = recipes[index]
    let plan = planCraft(recipe, needed, available, output, candidatesSent)
    if plan.isSome and plan.get().missing.len == 0 and not plan.get().incomplete:
      return RecipeChoice(plan: plan, index: index)
    if result.plan.isNone and plan.isSome:
      result = RecipeChoice(plan: plan, index: index)
    let kind = if recipe.kind == "": "unknown" else: recipe.kind.shortId
    if kind == "crafting": unreadable = unreadable or plan.isNone
    else:
      let label = kind.replace('_', ' ')
      if label notin alternatives: alternatives.add label
  if not complete:
    return RecipeChoice(reason: "has more recipe data than I could read")
  if result.plan.isSome: return
  result.permanent = true
  if not registered: result.reason = "is not an item in this game"
  elif unreadable: result.reason = "has a crafting recipe whose ingredients I cannot read"
  elif alternatives.len > 0:
    let names = if alternatives.len == 1: alternatives[0]
      else: alternatives[0..^2].join(", ") & " and " & alternatives[^1]
    result.reason = "is made by " & names & ", not at a crafting table"
  else: result.reason = "has no fixed crafting recipe in this game"

proc recipeCandidates*(available: Table[string, int], quarry: bool): seq[string] =
  ## Offer real carried materials and ordinary intermediate ingredient probes.
  var
    names: Table[string, bool]
    wood: bool
  for item, count in available:
    if count <= 0: continue
    names[item] = true
    if item.endsWith("_log"):
      let log = if item.startsWith("stripped_"): item[9..^1] else: item
      names[log[0..^5] & "_planks"] = true
      wood = true
    if item.endsWith("_planks"): wood = true
  if wood: names["stick"] = true
  if quarry: names["cobblestone"] = true
  for item in names.keys: result.add item
  result.sort(proc(a, b: string): int =
    result = cmp(available.getOrDefault(b), available.getOrDefault(a))
    if result == 0: result = cmp(a, b))
