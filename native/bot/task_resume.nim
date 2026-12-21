## Restore a suspended Nim BotTask cleanly after combat, fire escape, or salvage interruption.

import
  std/options,
  ./[crop_storage, farm_bounds, mine_routes, nav, types]

proc prepareResumedTask*(task: var BotTask, elapsedTicks: int64) =
  ## Restore a suspended task cleanly after combat, fire escape, or loot salvage:
  ## extend deadlineTick by the true elapsed interruption plus return buffer, clear stale nav/async flags,
  ## and snap any in-place interaction phase back to walking/re-checking its target without losing progress.
  task.waitingQueryId = 0
  task.waitingQueryKind = ""
  task.supplyStash = SupplyStash()
  let ext = max(0'i64, elapsedTicks) + 240'i64
  if task.deadlineTick < int64.high - ext:
    task.deadlineTick += ext
  task.nav.waitingPath = false
  task.nav.completePath = false
  task.nav.waypoints.setLen(0)
  task.nav.waypointIdx = 0
  task.nav.stuckTicks = 0
  task.nav.repathAt = 0
  task.nav.failed = false
  task.chopTicks = 0

  case task.kind
  of tkSalvageDrops:
    task.pickupTicks = min(task.pickupTicks, 20)
    task.nav = NavState()
    task.clearCells.setLen(0)

  of tkMineResource, tkDwarvenHall:
    task.nav = NavState()
    if task.kind == tkMineResource:
      task.skippedTrees.setLen(0)
      if task.minePhase in [mnWalk, mnMine, mnInspect, mnPickup]:
        task.minePhase = mnScan
      elif task.minePhase in [mnShaftDig, mnShaftStep]:
        task.minePhase = mnShaftCheck
      elif task.minePhase == mnWalkShaft:
        if task.mineWaypoints.len > 0 or task.mineSign.isSome:
          let p = if task.mineWaypoints.len > 0: task.mineWaypoints[0] else: task.mineSign.get()
          task.nav = initNav(p.x.float + 0.5, p.y.float, p.z.float + 0.5,
            if task.mineWaypoints.len > 0: 0.4 else: 2.5)
        else:
          task.minePhase = mnPickShaft
      elif task.minePhase == mnReturnSurface and task.mineWaypoints.len > 0:
        task.nextReturnStep()
      elif task.minePhase == mnStowCargo:
        task.minePhase = mnWalkToStow

  of tkBuild:
    task.pickupTicks = 0
    if task.buildPhase == bsPlaceBlock:
      task.buildPhase = bsPlaceWalk
      if task.placeIdx >= 0 and task.placeIdx < task.blueprint.cells.len:
        let c = task.blueprint.cells[task.placeIdx]
        task.nav = initNav((task.origin.x + c.dx).float64 + 0.5, (task.origin.y + c.dy).float64,
          (task.origin.z + c.dz).float64 + 0.5, 3.6)
    elif task.buildPhase == bsClearMine:
      task.buildPhase = bsClearWalk
      if task.clearIdx >= 0 and task.clearIdx < task.clearCells.len:
        let p = task.clearCells[task.clearIdx]
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.6)
    elif task.buildPhase == bsWithdraw:
      task.buildPhase = bsWalkChest
    elif task.buildPhase == bsCraftMissing and task.tablePos.isSome:
      task.buildPhase = bsWalkTable

  of tkBuildRoad, tkTidyBase:
    task.pickupTicks = 0
    if task.roadPhase in [rdWalkCell, rdInspectCol, rdPlaceDirt, rdTillGround, rdPlantSeed, rdFlattenPath, rdPlaceCobble, rdPlaceTorch]:
      task.roadPhase = rdWalkCell
      if task.roadIdx >= 0 and task.roadIdx < task.roadCells.len:
        let p = task.roadCells[task.roadIdx]
        let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
        task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.4)
    elif task.roadPhase in [rdWalkCenter, rdDigCenter, rdCutBasin, rdBedSupport, rdPourWater]:
      let c = task.roadCenter
      task.roadPhase = rdWalkCenter
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
    elif task.roadPhase in [rdWalkWater, rdScoopWater]:
      task.roadPhase = rdFindWater
    elif task.roadPhase in [rdWalkGrass, rdBreakGrass]:
      task.roadPhase = rdScanGrass
    elif task.roadPhase in [rdFarmTorchWalk, rdFarmTorchPlace]:
      if task.farmTorchIdx >= 0 and task.farmTorchIdx < task.farmTorchCells.len:
        let tp = task.farmTorchCells[task.farmTorchIdx]
        task.roadPhase = rdFarmTorchWalk
        task.nav = initNav(tp.x.float64 + 0.5, (tp.y + 1).float64, tp.z.float64 + 0.5, 3.2)
    elif task.roadPhase == rdWithdraw:
      task.roadPhase = rdWalkChest
    elif task.roadPhase == rdTidyFill:
      task.roadPhase = rdTidySupport

  of tkFishing:
    task.fishCastActive = false
    task.pickupTicks = 0
    if task.fishPhase in [fiCast, fiWaitBite, fiReel, fiSweepDrops]:
      if task.fishShorePos != (0, 0, 0):
        task.fishPhase = fiWalkShore
        task.nav = initNav(task.fishShorePos.x.float64 + 0.5, task.fishShorePos.y.float64,
          task.fishShorePos.z.float64 + 0.5, 1.2)
      else:
        task.fishPhase = fiFindWater

  of tkSailBoat:
    task.boatStallTicks = 0
    task.boatSailTicks = 0
    task.placeRetries = 0
    if task.boatPhase in [btSail, btDismount, btBoardBoat]:
      task.boatPhase = btFindBoat
    elif task.boatPhase == btWithdraw:
      task.boatPhase = btWalkChest
    elif task.fishPhase == fiWithdraw:
      task.fishPhase = fiWalkChest
    elif task.fishPhase == fiCraftRod and task.tablePos.isSome:
      task.fishPhase = fiWalkTable
    elif task.fishPhase == fiDepositOut:
      task.fishPhase = fiWalkChestOut

  of tkHarvestTrees:
    task.pickupTicks = 0
    task.skippedTrees.setLen(0)
    if task.forestPhase in [fsWalk, fsChop, fsPickup, fsCheckReplant, fsReplant]:
      task.forestPhase = fsScan
    elif task.forestPhase == fsDeposit:
      task.forestPhase = fsWalkChest

  of tkTendCrops:
    task.pickupTicks = 0
    if task.farmPhase in [fmPickup, fmReplant, fmWalkReplant, fmReturnCell, fmTillLevel] and
        task.farmCropPos.isSome and task.farmSeedItem != "":
      let p = task.farmCropPos.get()
      task.nav = plantingNav(p, task.farmBed.isSome)
      task.farmPhase = if task.farmChecking: fmReturnCell else: fmWalkReplant
    elif task.farmPhase in [fmWalk, fmInspect, fmHarvest, fmPickup, fmReplant]:
      task.farmPhase = fmScan
    elif task.farmPhase in [fmCropLabels, fmCropInspect, fmPlanDeposit, fmWalkChestOut, fmDepositOut]:
      task.farmPhase = fmFindChestOut

  of tkSmelt:
    if task.smeltPhase in [smInspectFurnace, smClearOutput, smLoadInput, smLoadFuel, smCollect]:
      if task.furnacePos.isSome:
        let fp = task.furnacePos.get()
        task.smeltPhase = smWalkFurnace
        task.nav = initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.2)
      else:
        task.smeltPhase = smFindFurnace
    elif task.smeltPhase == smWithdraw:
      task.smeltPhase = smWalkChest
    elif task.smeltPhase == smDepositOut:
      task.smeltPhase = smWalkChestOut

  of tkCraft:
    if task.craftPhase == cfWithdraw:
      task.craftPhase = cfWalkChest
    elif task.craftPhase == cfCraft and task.tablePos.isSome:
      task.craftPhase = cfWalkTable
    elif task.craftPhase == cfDepositOut:
      task.craftPhase = cfWalkChestOut
    elif task.craftPhase == cfDrop:
      task.craftPhase = cfWalkPlayer

  of tkTendLivestock:
    task.pickupTicks = 0
    if task.livestockPhase in [lvWalkAnimal, lvInteractAnimal, lvPickupDrops]:
      task.livestockPhase = lvScan
    elif task.livestockPhase == lvWithdraw:
      task.livestockPhase = lvWalkChest
    elif task.livestockPhase == lvDepositOut:
      task.livestockPhase = lvWalkChestOut

  of tkBaseUpkeep:
    if task.upkeepPhase == ukTakeDropoff:
      task.upkeepPhase = ukWalkDropoff
    elif task.upkeepPhase == ukDepositSort:
      task.upkeepPhase = if task.targetChest.isNone and task.upkeepSortItem.isCropDeposit:
        ukRefreshStock else: ukWalkSortChest
    elif task.upkeepPhase == ukWithdrawSign:
      task.upkeepPhase = ukWalkWithdrawSign
    elif task.upkeepPhase in [ukPlaceSign, ukWriteSign]:
      task.upkeepPhase = ukWalkLabel
    elif task.upkeepPhase == ukCraftSign:
      if task.upkeepCraftPurpose == "bread" or (task.upkeepCropExpansion and
          task.upkeepCraftPurpose in ["storage chest", "storage sign"]):
        task.craftQueue.setLen(0)
        if task.upkeepCraftPurpose != "bread": task.upkeepBayChecked = true
        task.upkeepPhase = ukRefreshStock
      else:
        task.upkeepPhase = ukWalkTable

  else:
    task.pickupTicks = 0
