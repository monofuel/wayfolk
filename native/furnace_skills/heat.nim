## Choose the next furnace input from the observed heat and actual slots.

import
  std/options,
  ../furnace_skills,
  ./batch

type
  FurnaceHeat* = object
    cookingTicks*, progress*, activeTicks*, storedTicks*: int
    inputPresent*: bool
    fuel*, output*: Option[FurnaceStack]

  MetalFuelStep* = enum fuelCovered, addFuel, waitForFuel, unusableFuel

  CharcoalFuel* = object
    needed*: int
    slotItem*: string
    canLoad*: bool

proc workshopHeatSufficient*(heat: FurnaceHeat, amount: int): bool =
  ## An empty input slot has no partial recipe progress to credit.
  let progress = if heat.inputPresent: heat.progress else: 0
  remainingHeat(amount, heat.cookingTicks, progress, heat.activeTicks, heat.storedTicks) == 0

proc metalFuelStep*(heat: FurnaceHeat, amount: int, fuel, output: string): MetalFuelStep =
  ## Wait for a different burning fuel or keep the owned batch at a genuine obstruction.
  if heat.workshopHeatSufficient(amount): return fuelCovered
  if heat.fuel.isNone or heat.fuel.get().item == fuel: return addFuel
  if heat.output.isSome:
    let current = heat.output.get()
    if current.ordinary and current.item == output and current.count >= amount: return fuelCovered
  if heat.activeTicks <= 0 and heat.storedTicks <= 0: unusableFuel else: waitForFuel

proc charcoalFuel*(heat: FurnaceHeat, count: int, started: bool): CharcoalFuel =
  ## Keep existing heat and only size the uncovered part of the charcoal batch.
  let completed = if started and heat.output.isSome and heat.output.get().item == "charcoal":
      min(count, heat.output.get().count)
    else: 0
  let progress = if started: heat.progress else: 0
  let uncovered = remainingHeat(count - completed, heat.cookingTicks, progress, heat.activeTicks, heat.storedTicks)
  result.needed = requiredFuel(uncovered, 1, 100).get(0)
  if heat.fuel.isSome: result.slotItem = heat.fuel.get().item
  result.canLoad = result.slotItem in ["", "stick"]
