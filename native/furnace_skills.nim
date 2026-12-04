## Size ordinary furnace fuel purchases from observed recipe and burn times.

import std/options

proc requiredFuel*(outputs, cookingTicks, fuelTicks: int): Option[int] =
  ## Return the smallest stack that supplies the recipe's required heat.
  ## A missing or non-burning fuel has no supported quantity.
  if outputs <= 0 or cookingTicks <= 0 or fuelTicks <= 0: return none(int)
  if outputs > high(int) div cookingTicks: return none(int)
  let heat = outputs * cookingTicks
  some(1 + (heat - 1) div fuelTicks)

proc remainingHeat*(outputs, cookingTicks, progress, active, stored: int): int =
  ## Count uncovered heat after the live furnace's progress and fuel are accounted for.
  if outputs <= 0 or cookingTicks <= 0: return 0
  if outputs > high(int) div cookingTicks: return high(int)
  result = outputs * cookingTicks
  for covered in [progress, active, stored]:
    result = max(0, result - max(0, covered))
