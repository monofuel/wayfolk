## Size ordinary furnace fuel purchases from observed recipe and burn times.

import
  std/[options, strutils, tables],
  crafting_skills

type SmeltingChoice* = object
  index*: int
  input*: string

type FurnaceFuel* = object
  item*: string
  count*: int

proc chooseSmelting*(recipes: openArray[CraftRecipe]; available: Table[string, int]): Option[SmeltingChoice] =
  ## Prefer a valid observed recipe for the stock actually available, then raw ore.
  var
    best: SmeltingChoice
    bestScore: tuple[count: int, rawOre: bool]
  for index, recipe in recipes:
    if recipe.kind != "minecraft:smelting" or not recipe.ingredientsComplete or
        recipe.outputCount != 1 or recipe.cookingTicks <= 0: continue
    let parts = ingredients(recipe, true)
    if parts.len != 1 or parts[0].unknown: continue
    for item in parts[0].accepted.keys:
      let score = (available.getOrDefault(item), item.startsWith("raw_"))
      if best.input == "" or score > bestScore or (score == bestScore and item < best.input):
        best = SmeltingChoice(index: index, input: item)
        bestScore = score
  if best.input != "": some(best) else: none(SmeltingChoice)

proc requiredFuel*(outputs, cookingTicks, fuelTicks: int): Option[int] =
  ## Return the smallest stack that supplies the recipe's required heat.
  ## A missing or non-burning fuel has no supported quantity.
  if outputs <= 0 or cookingTicks <= 0 or fuelTicks <= 0: return none(int)
  if outputs > high(int) div cookingTicks: return none(int)
  let heat = outputs * cookingTicks
  some(1 + (heat - 1) div fuelTicks)

proc chooseFuel*(preferences: openArray[string]; fuelTicks, available: Table[string, int];
    outputs, cookingTicks: int): Option[FurnaceFuel] =
  ## Use available ordinary fuel first, otherwise retain the existing acquisition preference.
  for item in preferences:
    let count = requiredFuel(outputs, cookingTicks, fuelTicks.getOrDefault(item))
    if count.isSome and available.getOrDefault(item) >= count.get():
      return some(FurnaceFuel(item: item, count: count.get()))
  let item = if preferences.len > 0 and preferences[^1].endsWith("_planks"):
    preferences[^1]
  else:
    "coal"
  let count = requiredFuel(outputs, cookingTicks, fuelTicks.getOrDefault(item))
  if count.isSome: some(FurnaceFuel(item: item, count: count.get())) else: none(FurnaceFuel)

proc remainingHeat*(outputs, cookingTicks, progress, active, stored: int): int =
  ## Count uncovered heat after the live furnace's progress and fuel are accounted for.
  if outputs <= 0 or cookingTicks <= 0: return 0
  if outputs > high(int) div cookingTicks: return high(int)
  result = outputs * cookingTicks
  for covered in [progress, active, stored]:
    result = max(0, result - max(0, covered))
