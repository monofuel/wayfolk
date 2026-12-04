## Plan ordinary ingredient use from observed Minecraft crafting recipes.

import
  std/[algorithm, options, strutils, tables],
  game_actions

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
    outputCount*, cookingTicks*: int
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

  RequestedOutputs* = object
    items*: seq[RequestedItem]
    unknown*, excessive*: seq[string]

  WorkstationPlacement* = enum
    wpUnknown, wpConfirmed, wpUnchanged

  TorchFuelBatch* = object
    item*: string
    batches*: int

  TorchFuelPlan* = object
    fuels*: seq[TorchFuelBatch]
    missing*: int

proc torchBatches*(target, carried: int): int =
  ## A vanilla torch recipe yields four per fuel and stick.
  let deficit = max(0, target - carried)
  deficit div 4 + ord(deficit mod 4 != 0)

proc torchFuelPlan*(batches, coal, charcoal: int): TorchFuelPlan =
  ## Allocate known ordinary fuel to the two separate recipes.
  result.missing = max(0, batches)
  for (item, count) in [("coal", coal), ("charcoal", charcoal)]:
    let use = min(result.missing, max(0, count))
    if use > 0:
      result.fuels.add TorchFuelBatch(item: item, batches: use)
      result.missing -= use

proc workstationPlacement*(item, observedBlock: string, before, carried: int64): WorkstationPlacement =
  ## Reconcile the same issued placement from both the block and ordinary item count.
  if item.len == 0 or before <= 0 or carried < 0: return wpUnknown
  if observedBlock == item and carried == before - 1: return wpConfirmed
  if observedBlock == "air" and carried == before: return wpUnchanged
  wpUnknown

proc shortId(id: string): string =
  ## Remove only the vanilla namespace, as the Lua observation adapters do.
  if id.startsWith("minecraft:"): id[10..^1] else: id

proc itemLabel*(id: string): string =
  ## Use the item path in player-facing recipe ingredient descriptions.
  id.shortId.replace('_', ' ')

proc quantityLabel*(id: string, count: int): string =
  ## Describe the actual output quantity using ordinary Minecraft item names.
  let label = itemLabel(id)
  if label == "shears":
    if count == 1: return "a pair of shears"
    return $count & " pairs of shears"
  if count == 1:
    let article = if label.len > 0 and label[0] in {'a', 'e', 'i', 'o', 'u'}: "an " else: "a "
    return article & label
  let plural = if label.endsWith("shelf"): label[0..^2] & "ves"
    elif label.endsWith("s") or label.endsWith("x") or label.endsWith("ch") or label.endsWith("sh"): label & "es"
    else: label & "s"
  $count & " " & plural

proc canonicalCraftItem*(name: string, registry: Table[string, int32]): string =
  ## Prefer the exact item ID, accepting a plural only when its stem is unambiguous.
  let id = name.shortId
  if id == "double_chest" or id in registry: return id
  var stems: seq[string]
  if id.endsWith("s"): stems.add id[0..^2]
  if id.endsWith("es"): stems.add id[0..^3]
  if id.endsWith("ies"): stems.add id[0..^4] & "y"
  if id.endsWith("ves"): stems.add id[0..^4] & "f"
  for stem in stems:
    if stem == "double_chest" or stem in registry:
      if result != "" and result != stem: return ""
      result = stem

proc requestedCraftOutputs*(entries: openArray[RequestedItem], malformed: bool,
    registry: Table[string, int32], maximumOutputs: int): RequestedOutputs =
  ## Validate real item IDs and combine repeated outputs while preserving their order.
  if malformed: result.unknown.add "an unreadable item"
  var positions: Table[string, int]
  for entry in entries:
    var
      item = canonicalCraftItem(entry.item, registry)
      count = entry.count
    if item == "": item = entry.item.shortId
    if item == "double_chest" and count > 0:
      # Two normal chests form a double chest in Minecraft.
      item = "chest"
      count = if count <= MaxRequestedCount div 2: count * 2 else: MaxRequestedCount + 1
    if item.len == 0 or not item.allCharsInSet({'a'..'z', '0'..'9', '_'}) or
        item == "air" or item notin registry or count < 1:
      result.unknown.add(if item == "": "an unreadable item" else: item.itemLabel)
    elif count > MaxRequestedCount:
      result.excessive.add item.itemLabel
    elif item in positions:
      let index = positions[item]
      result.items[index].count += count
      if result.items[index].count > MaxRequestedCount:
        result.excessive.add item.itemLabel
    elif result.items.len < maximumOutputs:
      positions[item] = result.items.len
      result.items.add RequestedItem(item: item, count: count)
    else:
      result.unknown.add item.itemLabel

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
