## Inspect the actual crop, light and soil cells of a retained wheat plot.

import
  std/[options, tables],
  ../[crafting_skills, terrain_skills],
  ../observations/[queries, wheat_read],
  ../structure_skills/survey

type
  WheatPlot* = object
    x0*, x1*, z0*, z1*, floorY*, torchX*, torchZ*: int

  RequestedWheatPlot* = object
    id*, state*: string
    x0*, x1*, z0*, z1*, floorY*: int
    requested*: bool

  RequestedWheatSupplies* = object
    seeds*: int
    torch*: bool
    problem*: string

  RequestedWheatReservation* = object
    phase*, farm*: string

  WheatWorkCell* = object
    x*, z*: int
    soil*, crop*: string
    clearSnow*, till*: bool

  WheatPlotStudy* = object
    cells*, vegetation*: seq[WheatWorkCell]
    plot*: Option[WheatPlot]
    wheat*, missing*: int
    observed*, newSite*, lit*, occupied*: bool
    siteBlocker*: string

  RequestedWheatClearing* = object
    fieldY*: int
    cells*: seq[WheatWorkCell]
    problem*: string

  WheatFieldAction* = enum
    wheatInspectFailed, wheatFetchTorch, wheatPlaceTorch, wheatStartPlanting

  WheatFieldWork* = object
    action*: WheatFieldAction
    problem*: string

  WheatCropCounts* = object
    ok*: bool
    mature*, empty*: int
    error*: Option[string]

  WheatState* = enum
    wheatUnknown, wheatOther, wheatEmpty, wheatGrowing, wheatMature

  WheatCare* = enum
    leaveCrop, harvestCrop, checkSeedbed

  WheatCutResult* = object
    resolved*, collect*: bool
    confirmed*: int

  WheatPlanting* = object
    ready*, clearSnow*, till*: bool

  WheatPlantAction* = enum clearSeedbed, prepareHoe, tillSeedbed, sowWheat

  WheatTopUse* = object
    pattern*, expected*: string
    resultY*: int
    ordinarySeed*: bool

  WheatPlantStep* = object
    action*: WheatPlantAction
    target*: BlockPosition
    top*: Option[WheatTopUse]
    failure*: string

  FarmStockOutput* = object
    item*: string
    count*: int

  WheatHarvestReceipt* = object
    carried*, fresh*, awaiting*: int

const WheatSoils = ["grass_block", "dirt", "farmland"]
const FarmVegetation = ["grass", "fern", "tall_grass", "large_fern", "snow"]

proc requestedWheatPlot*(id: string; floor: TerrainCell): RequestedWheatPlot =
  ## Bind the same three-by-three plot to the accepted block column and soil level.
  RequestedWheatPlot(id: id, state: "reserved", x0: floor.x - 1, x1: floor.x + 1,
    z0: floor.z - 1, z1: floor.z + 1, floorY: floor.y, requested: true)

proc wheatPlotCenter*(plot: WheatPlot): TerrainCell =
  ## Use the actual crop height when returning to a retained requested field.
  (plot.x0 + (plot.x1 - plot.x0) div 2, plot.floorY + 1, plot.z0 + (plot.z1 - plot.z0) div 2)

proc wheatTorchCell*(plot: WheatPlot): BlockPosition =
  ## Preserve the recorded light position, including after the field expands.
  BlockPosition(x: plot.torchX, y: plot.floorY + 1, z: plot.torchZ)

proc wheatFieldWork*(observed, lit, afterSupply: bool): WheatFieldWork =
  ## Use a fresh observation after the torch trip and leave an existing light in place.
  if not observed:
    return WheatFieldWork(action: wheatInspectFailed, problem:
      if afterSupply: "cannot recheck the farm's planting cells" else: "cannot inspect the farm's planting cells")
  if lit: return WheatFieldWork(action: wheatStartPlanting)
  WheatFieldWork(action: if afterSupply: wheatPlaceTorch else: wheatFetchTorch)

proc requestedWheatSupplies*(observed: WheatPlotStudy): RequestedWheatSupplies =
  ## Only the observed remaining plants and light account for a supply trip.
  if not observed.observed: return RequestedWheatSupplies(problem: "cannot inspect the requested field")
  if observed.occupied: return RequestedWheatSupplies(problem: "the requested field changed; preserving its contents")
  RequestedWheatSupplies(seeds: observed.missing, torch: not observed.lit)

proc reserveRequestedWheat*(id: string, study: WheatPlotStudy): tuple[work: Option[RequestedWheatReservation], problem: string] =
  ## Commit the original plot only when its planting and overhead cells were observed.
  if not study.observed: return (none(RequestedWheatReservation), "cannot inspect the requested farm site")
  if not study.newSite: return (none(RequestedWheatReservation), study.siteBlocker)
  (some(RequestedWheatReservation(phase: "reserved requested farm", farm: id)), "")

proc requestedWheatClearing*(plot: WheatPlot, study: WheatPlotStudy): RequestedWheatClearing =
  ## Use the same observed crop height and leave a changed plot alone after gathering supplies.
  result.problem = study.requestedWheatSupplies.problem
  if result.problem != "": return
  result.fieldY = plot.floorY + 1
  result.cells = study.vegetation

proc requestedWheatFinished*(observed: WheatPlotStudy, plot: WheatPlot): bool =
  ## Confirm the exact retained plot is planted and lit.
  observed.observed and observed.plot == some(plot) and not observed.occupied and
    observed.missing == 0 and observed.lit

proc farmSoil*(name: string): bool =
  name in WheatSoils

proc wheatState*(cell: WheatCellRead): WheatState =
  ## Use the same maturity rules for the count-only read and live crop work.
  case cell.`block`
  of "wheat":
    if cell.age.isNone or cell.maxAge.isNone: wheatUnknown
    elif cell.age.get() == cell.maxAge.get(): wheatMature
    else: wheatGrowing
  of "air", "snow": wheatEmpty
  of "": wheatUnknown
  else: wheatOther

proc wheatCare*(cell: WheatCellRead, harvest, hasStorageBlocker: bool): WheatCare =
  ## Decide from the exact current crop without treating unknown maturity as empty.
  case cell.wheatState
  of wheatEmpty: checkSeedbed
  of wheatMature:
    if harvest and not hasStorageBlocker: harvestCrop else: leaveCrop
  else: leaveCrop

proc settleWheatCut*(reported: Option[int]; after: WheatCellRead): WheatCutResult =
  ## Use the confirmed count, or recover the current crop without attributing an unconfirmed cut.
  let count = reported.get(0)
  if count > 0: return WheatCutResult(resolved: true, collect: true, confirmed: count)
  case after.wheatState
  of wheatEmpty: WheatCutResult(resolved: true, collect: true)
  of wheatGrowing, wheatOther: WheatCutResult(resolved: true)
  else: WheatCutResult()

proc wheatPlanting*(crop, soil: string): WheatPlanting =
  ## Preserve occupied cells and sow only into physically suitable soil.
  if crop notin ["air", "snow"] or not soil.farmSoil: return
  WheatPlanting(ready: true, clearSnow: crop == "snow", till: soil != "farmland")

proc wheatPlantSteps*(floor: BlockPosition; seedbed: WheatPlanting; supplyHoe, expansion: bool): seq[WheatPlantStep] =
  ## Keep snow removal, hoeing and ordinary sowing on the same observed block column.
  if not seedbed.ready: return
  let cropY = floor.y + 1
  if seedbed.clearSnow:
    result.add WheatPlantStep(action: clearSeedbed, target: BlockPosition(x: floor.x, y: cropY, z: floor.z),
      failure: if expansion: "cannot clear snow from the farm extension" else: "cannot plant through snow")
  if seedbed.till:
    if supplyHoe:
      result.add WheatPlantStep(action: prepareHoe, target: floor, failure: "cannot prepare farm soil")
    result.add WheatPlantStep(action: tillSeedbed, target: floor,
      top: some(WheatTopUse(pattern: "_hoe$", expected: "farmland", resultY: floor.y)),
      failure: if expansion: "cannot till the farm extension" else: "cannot prepare farm soil")
  result.add WheatPlantStep(action: sowWheat, target: floor,
    top: some(WheatTopUse(pattern: "^wheat_seeds$", expected: "wheat", resultY: cropY, ordinarySeed: true)),
    failure: if expansion: "cannot plant the farm extension" else: "cannot replant farm cell")

proc nextWheatCell*(plot: WheatPlot; previous: Option[TerrainCell]): Option[TerrainCell] =
  ## Visit the original plot one column at a time, preserving its x-then-z order.
  if plot.x0 > plot.x1 or plot.z0 > plot.z1: return
  var next: TerrainCell = (plot.x0, plot.floorY + 1, plot.z0)
  if previous.isSome:
    let current = previous.get()
    if current.y != next.y or current.x notin plot.x0..plot.x1 or current.z notin plot.z0..plot.z1:
      return
    next = current
    if next.z < plot.z1: inc next.z
    elif next.x < plot.x1:
      inc next.x
      next.z = plot.z0
    else:
      return
  some(next)

proc combineWheatCounts*(accumulated, observed: WheatCropCounts): WheatCropCounts =
  ## Merge only completely observed windows of the original plot.
  if not accumulated.ok: return accumulated
  if not observed.ok: return observed
  WheatCropCounts(ok: true, mature: accumulated.mature + observed.mature,
    empty: accumulated.empty + observed.empty)

proc cropCounts*(observed: WheatPlotRead): WheatCropCounts =
  ## Preserve an unavailable plot or unknown maturity rather than acting on a partial count.
  if not observed.ok or observed.cells.isNone:
    return WheatCropCounts(error: observed.error)
  let cells = observed.cells.get()
  if cells.len == 0:
    return WheatCropCounts(error: some("Minecraft returned no crop observations"))
  for cell in cells:
    case wheatState(cell)
    of wheatMature: inc result.mature
    of wheatEmpty: inc result.empty
    of wheatUnknown: return WheatCropCounts(error: some("Minecraft did not report a complete crop observation"))
    else: discard
  result.ok = true

proc observeWheatHarvest*(receipt: Option[WheatHarvestReceipt], carried: int,
    collectionEnded: bool): WheatHarvestReceipt =
  ## Credit only observed arrivals backed by confirmed crop breaks. Treat
  ## removals as spent harvest first so a later deposit cannot reuse credit.
  result = receipt.get(WheatHarvestReceipt(carried: carried))
  let change = carried - result.carried
  if change > 0:
    let collected = min(change, result.awaiting)
    result.fresh += collected
    result.awaiting -= collected
  elif change < 0:
    result.fresh = max(0, result.fresh + change)
    result.awaiting = 0
  if collectionEnded: result.awaiting = 0
  result.carried = carried

proc recordWheatCut*(receipt: WheatHarvestReceipt, harvested: int): WheatHarvestReceipt =
  ## Retain the successful crop action until its ordinary pickup is observed.
  result = receipt
  result.awaiting += max(0, harvested)

proc farmWheatStorageFloor*(receipt: Option[WheatHarvestReceipt], physical, planned: int): int =
  ## Use confirmed fresh wheat for storage and respect all physical holds.
  if receipt.isNone or receipt.get().fresh == 0: return max(physical, planned)
  let existing = receipt.get().carried - receipt.get().fresh
  max(physical, min(planned, existing))

proc farmStockOutputs*(wheat, seeds, heldWheat, heldSeeds: int): seq[FarmStockOutput] =
  ## Retain ordinary stock committed to another task and the farm's working seeds.
  let
    availableWheat = max(0, wheat - heldWheat)
    availableSeeds = max(0, seeds - max(8, heldSeeds))
  if availableWheat > 0: result.add FarmStockOutput(item: "wheat", count: availableWheat)
  if availableSeeds > 0: result.add FarmStockOutput(item: "wheat_seeds", count: availableSeeds)

proc siteBlocker(x, y, z: int, soil, crop, above: string): string =
  ## Describe the first physical conflict using only the observed cell.
  if not soil.farmSoil:
    let found = if soil == "": "air" else: soil.itemLabel
    return "the ground at " & $x & ", " & $y & ", " & $z & " is " & found & " and cannot support wheat"
  if not crop.replaceableSite:
    return crop.itemLabel & " occupies the planting cell at " & $x & ", " & $(y + 1) & ", " & $z
  if not above.replaceableSite:
    return above.itemLabel & " blocks the space above the crop at " & $x & ", " & $(y + 2) & ", " & $z

proc wheatPlotStudy*(box: ObservedBox, plot: WheatPlot): WheatPlotStudy =
  ## Keep observed wheat and torch separate from work needed at the original footprint.
  if plot.x0 > plot.x1 or plot.z0 > plot.z1 or plot.x0 < box.low.x or plot.x1 > box.high.x or
      plot.z0 < box.low.z or plot.z1 > box.high.z or
      plot.floorY < box.low.y or plot.floorY + 2 > box.high.y:
    return
  result.observed = true
  result.plot = some(plot)
  result.newSite = true
  for x in plot.x0..plot.x1:
    for z in plot.z0..plot.z1:
      let
        soil = box.blocks.getOrDefault((x, plot.floorY, z))
        crop = box.blocks.getOrDefault((x, plot.floorY + 1, z))
        above = box.blocks.getOrDefault((x, plot.floorY + 2, z))
        cell = WheatWorkCell(x: x, z: z, soil: soil, crop: crop)
      if result.newSite:
        result.siteBlocker = siteBlocker(x, plot.floorY, z, soil, crop, above)
        result.newSite = result.siteBlocker == ""
      if crop in FarmVegetation:
        result.vegetation.add cell
      elif crop notin ["", "air", "wheat", "torch"]:
        result.occupied = true
      if x == plot.torchX and z == plot.torchZ:
        result.lit = crop == "torch"
        if crop == "wheat": result.occupied = true
      elif crop == "wheat":
        inc result.wheat
      else:
        inc result.missing
        let planting = wheatPlanting(if crop == "": "air" else: crop, soil)
        if planting.ready:
          result.cells.add WheatWorkCell(x: x, z: z, soil: soil, crop: crop,
            clearSnow: planting.clearSnow, till: planting.till)
        elif not soil.farmSoil or crop == "torch":
          result.occupied = true
