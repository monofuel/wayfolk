## Read the successfully observed region and saved footprint at the Lua boundary.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields, terrain_skills],
  ../observations/[queries, wheat_read],
  ../terrain_skills/lua_box,
  ./[discovery, lua_growth_claims, wheat, wheat_growth]

proc readWheatPlot(L: PState, index: cint): Option[WheatPlot] =
  if L.kind(index) != TTABLE: return none(WheatPlot)
  let
    x0 = L.intField(index, "x0")
    x1 = L.intField(index, "x1")
    z0 = L.intField(index, "z0")
    z1 = L.intField(index, "z1")
    floorY = L.intField(index, "floorY")
  if x0.isNone or x1.isNone or z0.isNone or z1.isNone or floorY.isNone: return none(WheatPlot)
  some(WheatPlot(x0: x0.get(), x1: x1.get(), z0: z0.get(), z1: z1.get(), floorY: floorY.get(),
    torchX: L.intField(index, "torchX").get(x0.get() + (x1.get() - x0.get()) div 2),
    torchZ: L.intField(index, "torchZ").get(z0.get() + (z1.get() - z0.get()) div 2)))

proc cropCell(L: PState, index: cint): Option[TerrainCell] =
  let
    x = L.intField(index, "x")
    y = L.intField(index, "y")
    z = L.intField(index, "z")
  if x.isSome and y.isSome and z.isSome:
    let cell: TerrainCell = (x.get(), y.get(), z.get())
    return some(cell)

proc luaObservedCropSoil(L: PState): cint {.cdecl.} =
  let crop = L.cropCell(1)
  var cells: Table[TerrainCell, string]
  if crop.isSome and L.kind(2) == TTABLE:
    var index = 1
    while L.geti(2, index) == TTABLE:
      let cell = L.cropCell(-1)
      if cell.isSome: cells[cell.get()] = L.textField(-1, "block")
      L.pop()
      inc index
    L.pop()
    let soil = observedCropSoil(crop.get(), L.toString(3), cells)
    if soil != "":
      L.pushstring(soil)
      return 1
  L.pushnil()
  1

proc readCropSoils(L: PState): seq[CropSoil] =
  var index = 1
  while L.geti(1, index) == TTABLE:
    let cell = L.cropCell(-1)
    if cell.isSome: result.add CropSoil(position: cell.get(), soil: L.textField(-1, "soil"))
    L.pop()
    inc index
  L.pop()

proc luaObservedWheatRows(L: PState): cint {.cdecl.} =
  let crops = L.readCropSoils()
  var known: seq[WheatPlot]
  var index = 1
  while L.geti(2, index) == TTABLE:
    let plot = L.readWheatPlot(-1)
    if plot.isSome: known.add plot.get()
    L.pop()
    inc index
  L.pop()
  L.pushRecord(observedWheatRows(crops, known, L.toInt(3).int))
  1

proc luaObservedCaneRoots(L: PState): cint {.cdecl.} =
  L.pushRecord(observedCaneRoots(L.readCropSoils()))
  1

proc luaWheatPlotStudy(L: PState): cint {.cdecl.} =
  let plan = L.readWheatPlot(3)
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE or plan.isNone:
    L.pushRecord(WheatPlotStudy())
    return 1
  try:
    L.pushRecord(wheatPlotStudy(L.readBox(1, 2), plan.get()))
  except ValueError:
    L.pushRecord(WheatPlotStudy())
  1

proc luaRequestedWheatPlan(L: PState): cint {.cdecl.} =
  ## Keep the original retained plan for this request, including any extra saved fields.
  let id = L.toString(2)
  let count = L.rawLen(1).int
  for index in countdown(count, 1):
    if L.geti(1, index) == TTABLE and L.optionalTextField(-1, "id") == some(id):
      L.pushbool(true)
      return 2
    L.pop()
  let floor = if L.kind(3) == TTABLE: L.cropCell(3) else: none(TerrainCell)
  if floor.isSome: L.pushRecord(requestedWheatPlot(id, floor.get()))
  else: L.pushnil()
  L.pushbool(false)
  2

proc luaWheatPlotCenter(L: PState): cint {.cdecl.} =
  ## Keep return coordinates bound to the original plot.
  let plot = L.readWheatPlot(1)
  if plot.isSome:
    let point = wheatPlotCenter(plot.get())
    L.pushRecord(BlockPosition(x: point.x, y: point.y, z: point.z))
  else:
    L.pushnil()
  1

proc luaWheatTorchCell(L: PState): cint {.cdecl.} =
  ## Expose the existing light column at the plot's crop height.
  let plot = L.readWheatPlot(1)
  if plot.isSome: L.pushRecord(wheatTorchCell(plot.get()))
  else: L.pushnil()
  1

proc luaWheatFieldWork(L: PState): cint {.cdecl.} =
  ## Decide from the actor's actual initial or post-supply survey.
  let observed = L.kind(1) == TTABLE and L.boolField(1, "observed")
  L.pushRecord(wheatFieldWork(observed, observed and L.boolField(1, "lit"), L.toBool(2)))
  1

proc readRequestedWheatStudy(L: PState, row: cint): WheatPlotStudy =
  if L.kind(row) != TTABLE: return
  result = WheatPlotStudy(observed: L.boolField(row, "observed"), occupied: L.boolField(row, "occupied"),
    newSite: L.boolField(row, "newSite"), siteBlocker: L.textField(row, "siteBlocker"),
    missing: L.intField(row, "missing").get(1), lit: L.boolField(row, "lit"))
  discard L.getfield(row, "plot")
  result.plot = L.readWheatPlot(-1)
  L.pop()

proc luaReserveRequestedWheat(L: PState): cint {.cdecl.} =
  ## Append only the actual newly observed plot and preserve other saved entries.
  let id = L.textField(2, "id")
  let reservation = reserveRequestedWheat(id, L.readRequestedWheatStudy(3))
  if reservation.work.isNone:
    L.pushnil()
    L.pushRecord(reservation.problem)
    return 2
  let count = L.rawLen(1).int
  for index in 1..count:
    let sameId = L.geti(1, index) == TTABLE and L.textField(-1, "id") == id
    L.pop()
    if sameId:
      L.pushnil()
      L.pushstring("the requested farm already has a retained plot")
      return 2
  L.pushvalue(2)
  L.seti(1, count + 1)
  L.pushRecord(reservation.work)
  1

proc luaRequestedWheatSupplies(L: PState): cint {.cdecl.} =
  L.pushRecord(requestedWheatSupplies(L.readRequestedWheatStudy(1)))
  1

proc luaRequestedWheatClearing(L: PState): cint {.cdecl.} =
  ## Reuse the post-travel observation and its exact original clearing cells.
  let plot = L.readWheatPlot(1)
  if plot.isNone:
    L.pushRecord(RequestedWheatClearing(problem: "cannot inspect the requested field"))
    return 1
  var study = L.readRequestedWheatStudy(2)
  if not study.observed or L.getfield(2, "vegetation") != TTABLE:
    study.observed = false
  else:
    let rows = L.gettop()
    var index = 1
    while L.geti(rows, index) == TTABLE:
      let x = L.intField(-1, "x")
      let z = L.intField(-1, "z")
      let crop = L.textField(-1, "crop")
      if x.isSome and z.isSome and crop != "":
        study.vegetation.add WheatWorkCell(x: x.get(), z: z.get(), crop: crop)
      else:
        study.observed = false
      L.pop()
      inc index
    L.pop(2)
  L.pushRecord(requestedWheatClearing(plot.get(), study))
  1

proc luaCompleteRequestedWheat(L: PState): cint {.cdecl.} =
  ## Settle the exact latest retained plot, preserving its other fields.
  let id = L.optionalTextField(2, "id")
  let plan = L.readWheatPlot(2)
  var matched = 0
  if id.isSome and plan.isSome and requestedWheatFinished(L.readRequestedWheatStudy(3), plan.get()):
    for index in 1..L.rawLen(1).int:
      if L.geti(1, index) == TTABLE and L.optionalTextField(-1, "id") == id:
        if matched != 0 or L.readWheatPlot(-1) != plan:
          L.pushbool(false)
          return 1
        matched = index
      L.pop()
  if matched != 0:
    discard L.geti(1, matched)
    L.pushstring("complete")
    L.setfield(-2, "state")
    L.pop()
    L.pushstring("complete")
    L.setfield(2, "state")
  L.pushbool(matched != 0)
  1

proc luaWheatGrowthScope(L: PState): cint {.cdecl.} =
  let plan = L.readWheatPlot(1)
  if plan.isNone: L.pushnil()
  else: L.pushRecord(growthScope(plan.get()))
  1

proc luaWheatGrowthKey(L: PState): cint {.cdecl.} =
  let plot = L.readWheatPlot(1)
  if plot.isNone: L.pushnil()
  else: L.pushstring(growthKey(plot.get()))
  1

proc luaWheatGrowthRetry(L: PState): cint {.cdecl.} =
  let plot = L.readWheatPlot(1)
  if plot.isNone:
    L.pushRecord(WheatGrowthRetry())
    return 1
  var plots: seq[WheatPlot]
  var index = 1
  while L.geti(2, index) == TTABLE:
    let observed = L.readWheatPlot(-1)
    if observed.isSome: plots.add observed.get()
    L.pop()
    inc index
  L.pop()
  let target = L.toInt(3).int
  let tick = L.toInt(4).int
  let blocked = if L.kind(5) == TTABLE: L.textField(5, "farm") else: ""
  let previous = if L.kind(5) == TTABLE: L.intField(5, "tick").get(tick) else: tick
  L.pushRecord(growthRetry(plot.get(), plots, target, tick, blocked, previous))
  1

proc luaWheatGrowthWork(L: PState): cint {.cdecl.} =
  L.pushRecord(growthWork(L.toString(1), L.toString(2), L.toString(3), L.toBool(4)))
  1

proc luaReserveWheatGrowth(L: PState): cint {.cdecl.} =
  ## Preserve unrelated farm memory while applying the chosen physical bounds.
  let plot = L.readWheatPlot(1).get()
  var chosen = WheatGrowth(x0: L.intField(2, "x0").get(), x1: L.intField(2, "x1").get(),
    z0: L.intField(2, "z0").get(), z1: L.intField(2, "z1").get(), wet: L.intField(2, "wet").get(0),
    separate: L.boolField(2, "separate"), irrigated: L.boolField(2, "irrigated"))
  let cells = L.getfield(2, "cells")
  if cells == TTABLE:
    let list = L.gettop()
    var index = 1
    while L.geti(list, index) == TTABLE:
      chosen.cells.add WheatGrowthCell(x: L.intField(-1, "x").get(), z: L.intField(-1, "z").get())
      L.pop()
      inc index
    L.pop()
  L.pop()
  let update = reserveWheatGrowth(plot, chosen)
  if update.plot.isNone:
    for (field, value) in [("x0", chosen.x0), ("x1", chosen.x1), ("z0", chosen.z0), ("z1", chosen.z1)]:
      L.pushinteger(value)
      L.setfield(1, field.cstring)
    if L.toBool(3):
      L.pushinteger(plot.torchX)
      L.setfield(1, "torchX")
      L.pushinteger(plot.torchZ)
      L.setfield(1, "torchZ")
  L.pushRecord(update)
  1

proc luaCompleteWheatGrowth(L: PState): cint {.cdecl.} =
  let state = wheatGrowthCompletion(L.toInt(3).int)
  if state.isSome:
    let extra = L.optionalTextField(1, "extra")
    L.pushRecord(state)
    L.setfield(1, "state")
    if extra.isSome:
      var index = 1
      while L.geti(2, index) == TTABLE:
        let plot = L.gettop()
        if L.optionalTextField(plot, "id") == extra:
          L.pushRecord(state)
          L.setfield(plot, "state")
        L.pop()
        inc index
      L.pop()
  L.pushbool(state.isSome)
  1

proc luaWheatGrowth(L: PState): cint {.cdecl.} =
  let plan = L.readWheatPlot(3)
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE or plan.isNone:
    L.pushRecord(WheatGrowth(reason: "cannot survey around the farm"))
    return 1
  var claimed: HashSet[WheatPosition]
  if L.kind(4) == TTABLE:
    var index = 1
    while L.geti(4, index) == TTABLE:
      let
        x = L.intField(-1, "x")
        z = L.intField(-1, "z")
      L.pop()
      if x.isNone or z.isNone:
        L.pushRecord(WheatGrowth(reason: "cannot read the occupied farm surroundings"))
        return 1
      claimed.incl (x.get(), z.get())
      inc index
    L.pop()
  try:
    L.pushRecord(wheatGrowth(L.readBox(1, 2), plan.get(), L.toInt(5).int, L.toBool(6), claimed,
      L.numberField(7, "x"), L.numberField(7, "z")))
  except ValueError:
    L.pushRecord(WheatGrowth(reason: "cannot survey around the farm"))
  1

proc luaFarmGrowthBudget(L: PState): cint {.cdecl.} =
  L.pushinteger(farmGrowthBudget(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc readWheatCell(L: PState, index: cint): WheatCellRead =
  if L.kind(index) == TTABLE:
    WheatCellRead(`block`: L.textField(index, "block"),
      age: L.intField(index, "age"), maxAge: L.intField(index, "maxAge"))
  else: WheatCellRead()

proc luaWheatState(L: PState): cint {.cdecl.} =
  L.pushRecord(wheatState(L.readWheatCell(1)))
  1

proc luaWheatCare(L: PState): cint {.cdecl.} =
  ## Select the action from the real crop snapshot and current storage decision.
  L.pushRecord(wheatCare(L.readWheatCell(1), L.toBool(2), L.toBool(3)))
  1

proc luaSettleWheatCut(L: PState): cint {.cdecl.} =
  let reported = if L.kind(1) == TTABLE: L.intField(1, "harvested") else: none(int)
  L.pushRecord(settleWheatCut(reported, L.readWheatCell(2)))
  1

proc luaWheatPlanting(L: PState): cint {.cdecl.} =
  ## Combine the observed crop cover and its exact supporting soil.
  let soil = if L.kind(2) == TTABLE: L.textField(2, "block") else: ""
  L.pushRecord(wheatPlanting(L.textField(1, "block"), soil))
  1

proc luaFarmStockOutputs(L: PState): cint {.cdecl.} =
  ## Select actual surplus wheat and seeds while retaining the supplied floors.
  L.pushRecord(farmStockOutputs(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc readWheatHarvest(L: PState, index: cint): Option[WheatHarvestReceipt] =
  ## Older checkpoints have no observed wheat receipt.
  if L.kind(index) != TTABLE: return
  let
    carried = L.intField(index, "carried")
    fresh = L.intField(index, "fresh").get(0)
    awaiting = L.intField(index, "awaiting").get(0)
  if carried.isNone or fresh < 0 or awaiting < 0 or fresh > carried.get(): return
  some(WheatHarvestReceipt(carried: carried.get(), fresh: fresh, awaiting: awaiting))

proc luaObserveWheatHarvest(L: PState): cint {.cdecl.} =
  ## Record a fresh ordinary inventory observation after a possible pickup or deposit.
  L.pushRecord(observeWheatHarvest(L.readWheatHarvest(1), L.toInt(2).int, L.toBool(3)))
  1

proc luaRecordWheatCut(L: PState): cint {.cdecl.} =
  ## Record the actual action result before yielding for physical drops.
  let saved = L.readWheatHarvest(1)
  if saved.isNone: return 0
  L.pushRecord(recordWheatCut(saved.get(), L.toInt(2).int))
  1

proc luaFarmWheatStorageFloor(L: PState): cint {.cdecl.} =
  L.pushinteger(farmWheatStorageFloor(L.readWheatHarvest(1), L.toInt(2).int, L.toInt(3).int))
  1

proc luaWheatPlantSteps(L: PState): cint {.cdecl.} =
  ## Bind an eligible seedbed from the current crop or plot study to its soil position.
  if L.kind(4) != TTABLE:
    L.createtable(0, 0)
    return 1
  let
    floor = BlockPosition(x: L.toInt(1).int, y: L.toInt(2).int, z: L.toInt(3).int)
    seedbed = WheatPlanting(ready: not L.provenFalse(4, "ready"),
      clearSnow: L.boolField(4, "clearSnow"), till: L.boolField(4, "till"))
  L.pushRecord(wheatPlantSteps(floor, seedbed, L.toBool(5), L.toBool(6)))
  1

proc readWheatCounts(L: PState, row: cint): WheatCropCounts =
  ## Read the Native query result previously issued for one loaded plot window.
  WheatCropCounts(ok: L.boolField(row, "ok"), mature: L.intField(row, "mature").get(0),
    empty: L.intField(row, "empty").get(0), error: L.optionalTextField(row, "error"))

proc luaCombineWheatCounts(L: PState): cint {.cdecl.} =
  ## Keep the crop totals in a typed receipt across the block-query yields.
  L.pushRecord(combineWheatCounts(L.readWheatCounts(1), L.readWheatCounts(2)))
  1

proc luaNextWheatCell(L: PState): cint {.cdecl.} =
  ## Keep the coordinate cursor bound to the same accepted plot.
  let plot = L.readWheatPlot(1)
  let previous = if L.kind(2) == TTABLE: L.cropCell(2) else: none(TerrainCell)
  if plot.isNone or (L.kind(2) == TTABLE and previous.isNone):
    L.pushnil()
    return 1
  let current = nextWheatCell(plot.get(), previous)
  if current.isSome:
    let point = current.get()
    L.pushRecord(BlockPosition(x: point.x, y: point.y, z: point.z))
  else:
    L.pushnil()
  1

proc registerWheat*(L: PState) =
  L.registerFarmGrowthClaims()
  L.register("nativeObservedCropSoil", luaObservedCropSoil)
  L.register("nativeObservedWheatRows", luaObservedWheatRows)
  L.register("nativeObservedCaneRoots", luaObservedCaneRoots)
  L.register("nativeWheatPlotStudy", luaWheatPlotStudy)
  L.register("nativeRequestedWheatPlan", luaRequestedWheatPlan)
  L.register("nativeWheatPlotCenter", luaWheatPlotCenter)
  L.register("nativeWheatTorchCell", luaWheatTorchCell)
  L.register("nativeWheatFieldWork", luaWheatFieldWork)
  L.register("nativeRequestedWheatSupplies", luaRequestedWheatSupplies)
  L.register("nativeReserveRequestedWheat", luaReserveRequestedWheat)
  L.register("nativeRequestedWheatClearing", luaRequestedWheatClearing)
  L.register("nativeCompleteRequestedWheat", luaCompleteRequestedWheat)
  L.register("nativeWheatGrowthScope", luaWheatGrowthScope)
  L.register("nativeWheatGrowthKey", luaWheatGrowthKey)
  L.register("nativeWheatGrowthRetry", luaWheatGrowthRetry)
  L.register("nativeWheatGrowthWork", luaWheatGrowthWork)
  L.register("nativeReserveWheatGrowth", luaReserveWheatGrowth)
  L.register("nativeCompleteWheatGrowth", luaCompleteWheatGrowth)
  L.register("nativeWheatGrowth", luaWheatGrowth)
  L.register("nativeFarmGrowthBudget", luaFarmGrowthBudget)
  L.register("nativeWheatState", luaWheatState)
  L.register("nativeWheatCare", luaWheatCare)
  L.register("nativeSettleWheatCut", luaSettleWheatCut)
  L.register("nativeWheatPlanting", luaWheatPlanting)
  L.register("nativeWheatPlantSteps", luaWheatPlantSteps)
  L.register("nativeCombineWheatCounts", luaCombineWheatCounts)
  L.register("nativeNextWheatCell", luaNextWheatCell)
  L.register("nativeFarmStockOutputs", luaFarmStockOutputs)
  L.register("nativeObserveWheatHarvest", luaObserveWheatHarvest)
  L.register("nativeRecordWheatCut", luaRecordWheatCut)
  L.register("nativeFarmWheatStorageFloor", luaFarmWheatStorageFloor)
