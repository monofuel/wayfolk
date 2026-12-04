## Project Minecraft recipe details into counts and optional crafting layouts.

import
  std/[options, sets, strutils, tables],
  jsony,
  ../wire_fields

type
  ConstraintKind* = enum
    ckItem, ckTag, ckAlternatives, ckSerializer

  # JSON ingredient alternatives form a tree. Grouping may share leaves without a back-reference.
  Constraint* {.acyclic.} = ref object
    case kind*: ConstraintKind
    of ckItem, ckTag: identifier*: string
    of ckAlternatives: alternatives*: seq[Constraint]
    of ckSerializer: data*: RawJson

  ConstraintHeader = object
    item, tag, `type`: Option[string]
    extension: bool

  RecipeIngredient {.acyclic.} = ref object
    constraint: Constraint
    example_items, candidates: Option[seq[string]]
    examples_only, examples_truncated: Option[bool]
    remainders: Option[Table[string, string]]
    count: Option[int]
    symbol: Option[string]

  RecipeDetail = object
    id, `type`, output_nbt: Option[string]
    output_count, width, height, cooking_ticks: Option[int]
    requires_crafting_table, ingredients_complete: Option[bool]
    slots, ingredients: Option[seq[RecipeIngredient]]
    pattern: Option[seq[Option[int]]]
    layout_rows: Option[seq[seq[Constraint]]]
    layout_symbols: Option[seq[string]]

  RecipeRead* = object
    ok*: bool
    complete, remainders_reported, registered_item, building_block: Option[bool]
    item, source, scope, minecraft_version, error: Option[string]
    fuels: Option[Table[string, int]]
    recipes: Option[seq[RecipeDetail]]
    observed_at_tick: Option[int64]
    layout_requested, ingredient_counts_per_operation: Option[bool]

proc renameHook(header: var ConstraintHeader, key: var string) =
  ## Preserve unknown serializer fields even when they accompany an item or tag.
  if key notin ["item", "tag", "type"]:
    header.extension = true
    key = ""

proc parseHook(input: string, offset: var int, value: var Constraint) =
  ## Decode vanilla constraints and retain an opaque Forge serializer payload.
  input.eatSpace(offset)
  if offset >= input.len: raise newException(ValueError, "missing ingredient constraint")
  if input[offset] == '[':
    var alternatives: seq[Constraint]
    input.parseHook(offset, alternatives)
    value = Constraint(kind: ckAlternatives, alternatives: alternatives)
  elif input[offset] == '{':
    let beginning = offset
    var header: ConstraintHeader
    input.parseHook(offset, header)
    if not header.extension and header.`type`.isNone and header.item.isSome and header.tag.isNone:
      value = Constraint(kind: ckItem, identifier: header.item.get())
    elif not header.extension and header.`type`.isNone and header.tag.isSome and header.item.isNone:
      value = Constraint(kind: ckTag, identifier: header.tag.get())
    else:
      offset = beginning
      var payload: RawJson
      input.parseHook(offset, payload)
      value = Constraint(kind: ckSerializer, data: payload)
  else:
    var payload: RawJson
    input.parseHook(offset, payload)
    if string(payload) != "null": value = Constraint(kind: ckSerializer, data: payload)

proc dumpHook(text: var string, header: ConstraintHeader) =
  ## Emit just the named item or tag field.
  text.dumpPresent((item: header.item, tag: header.tag))

proc dumpHook(text: var string, constraint: Constraint) {.gcsafe.} =
  ## Keep empty cells null and serialize each constraint in Minecraft's vocabulary.
  if constraint == nil:
    text.add "null"
    return
  case constraint.kind
  of ckItem: text.dumpHook(ConstraintHeader(item: some(constraint.identifier)))
  of ckTag: text.dumpHook(ConstraintHeader(tag: some(constraint.identifier)))
  of ckAlternatives: text.dumpHook(constraint.alternatives)
  of ckSerializer: text.dumpHook(constraint.data)

proc dumpHook(text: var string, ingredient: RecipeIngredient) =
  ## Keep the slot details Minecraft supplied and any count and symbol derived here.
  if ingredient == nil: text.add "null"
  else: text.dumpPresent(ingredient[])

proc dumpHook(text: var string, recipe: RecipeDetail) =
  ## Omit the internal slots and layout fields that were not requested.
  text.dumpPresent(recipe)

proc dumpHook*(text: var string, read: RecipeRead) =
  ## Preserve absent optional adapter fields on the way to the consumer.
  text.dumpPresent(read)

proc same(a, b: Constraint): bool =
  ## Group repeated constraints without confusing an example with a fixed ingredient.
  if a == nil or b == nil: return a == nil and b == nil
  if a.kind != b.kind: return false
  case a.kind
  of ckItem, ckTag: a.identifier == b.identifier
  of ckSerializer: string(a.data) == string(b.data)
  of ckAlternatives:
    if a.alternatives.len != b.alternatives.len: return false
    for index, entry in a.alternatives:
      if not same(entry, b.alternatives[index]): return false
    true

proc symbolFor(ingredient: RecipeIngredient, used: var HashSet[char]): char =
  ## Prefer the initial of the item's last name component, then an unused letter.
  let constraint = ingredient.constraint
  let examples = ingredient.example_items.get(@[])
  let name = if constraint != nil and constraint.kind == ckItem: constraint.identifier
    elif examples.len > 0: examples[0]
    else: ""
  let suffix = name.split(':')[^1].split('_')[^1]
  result = if suffix.len > 0: suffix[0].toUpperAscii else: '?'
  if result notin {'A'..'Z'} or result in used:
    result = '?'
    for candidate in 'A'..'Z':
      if candidate notin used:
        result = candidate
        break
  used.incl result

proc displayRecipe(recipe: var RecipeDetail, includeLayout: bool) =
  ## Count occupied slots and add a shaped grid only when its contents are known.
  if recipe.slots.isNone: raise newException(ValueError, "recipe ingredients are unavailable")
  let slots = recipe.slots.get()
  var
    ingredients: seq[RecipeIngredient]
    pattern: seq[Option[int]]
  for slot in slots:
    if slot == nil:
      pattern.add none(int)
      continue
    var index = 0
    while index < ingredients.len and not same(ingredients[index].constraint, slot.constraint):
      inc index
    if index == ingredients.len:
      var grouped: RecipeIngredient
      new grouped
      grouped[] = slot[]
      grouped.count = some(0)
      ingredients.add grouped
    ingredients[index].count = some(ingredients[index].count.get() + 1)
    pattern.add some(index)
  recipe.slots = none(seq[RecipeIngredient])
  recipe.ingredients = some(ingredients)
  if not includeLayout:
    recipe.width = none(int)
    recipe.height = none(int)
    return
  if recipe.width.isSome: recipe.pattern = some(pattern)
  let (width, height) = (recipe.width.get(0), recipe.height.get(0))
  if not recipe.ingredients_complete.get(false) or width <= 0 or height <= 0 or
      width > pattern.len or height > pattern.len or width * height != pattern.len:
    return
  var used: HashSet[char]
  for ingredient in ingredients: ingredient.symbol = some($symbolFor(ingredient, used))
  var
    rows: seq[seq[Constraint]]
    symbols: seq[string]
  for row in 0..<height:
    var
      cells: seq[Constraint]
      line: string
    for column in 0..<width:
      let index = row * width + column
      let slot = slots[index]
      cells.add(if slot == nil: nil else: slot.constraint)
      line.add(if pattern[index].isNone: "." else: ingredients[pattern[index].get()].symbol.get())
    rows.add cells
    symbols.add line
  recipe.layout_rows = some(rows)
  if '?' notin used: recipe.layout_symbols = some(symbols)

proc recipeAnswer*(read: RecipeRead, includeLayout: bool, tick: int64): RecipeRead =
  ## Return the explicit ingredient counts and any requested table layout.
  if not read.ok:
    return RecipeRead(complete: some(false), error: some("recipe data is unavailable"))
  if read.recipes.isNone: raise newException(ValueError, "invalid recipe observation")
  var view = read
  view.observed_at_tick = some(tick)
  view.layout_requested = some(includeLayout)
  view.ingredient_counts_per_operation = some(true)
  for recipe in view.recipes.get().mitems: recipe.displayRecipe(includeLayout)
  view

proc decodeRecipeRead*(encoded: string): RecipeRead =
  ## Decode a recipe reply when it arrives from Minecraft.
  fromJson(encoded, RecipeRead)
