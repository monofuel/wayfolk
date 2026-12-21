## Survival crop-farming skill in Nim.
## Finds mature wheat/carrots/potatoes/beetroots, harvests them, picks up drops,
## replants right away, stores surplus harvest in an ordinary nearby chest,
## and schedules a periodic background check in SQLite.

import
  std/[json, math, options, strformat, tables, times],
  ./[crop_storage, farm_bounds, farm_terrace, job_store, nav, storage_sites, types]

const
  CropBlockTypes = ["wheat", "carrots", "potatoes", "beetroots", "sugar_cane"]

proc seedForCrop(cropBlock: string): string =
  ## Map a Minecraft crop block ID to its planting item ID.
  case cropBlock
  of "wheat": "wheat_seeds"
  of "carrots": "carrot"
  of "potatoes": "potato"
  of "beetroots": "beetroot_seeds"
  of "sugar_cane": ""
  else: "wheat_seeds"

proc harvestItemForCrop(cropBlock: string): string =
  ## Map a Minecraft crop block ID to its harvested produce item ID.
  case cropBlock
  of "wheat": "wheat"
  of "carrots": "carrot"
  of "potatoes": "potato"
  of "beetroots": "beetroot"
  of "sugar_cane": "sugar_cane"
  else: "wheat"

proc startFarming*(task: var BotTask, view: ActorView, recipient = "", silent = false,
    bed = none(BlockPos)) =
  ## Start a survival crop-harvesting and replanting pass.
  let clearPack = bed.isSome and view.inventory.len >= CropPackHighWater and
    (view.countCarried("wheat_seeds") > CropSeedReserve or view.countCarried("wheat") > 64)
  task = BotTask(
    kind: tkTendCrops,
    status: "checking nearby crops",
    startedTick: view.tick,
    deadlineTick: view.tick + 4800,
    farmPhase: if clearPack: fmFindChestOut elif bed.isSome: fmRim else: fmBed,
    roadCenter: bed.get((0,0,0)),
    farmBed: bed,
    mineScanIdx: 0,
    farmHarvested: 0,
    farmSilent: silent,
    replyRecipient: recipient
  )
  for item in view.inventory:
    task.farmReserve.mgetOrPut(item.item, 0) += item.count

proc finishFarming(task: var BotTask, view: ActorView, depositedChest = false) =
  ## Wrap up a farming pass and schedule the next background crop check in SQLite.
  discard upsertCropWatch(view.name, floor(view.x).int, floor(view.y).int, floor(view.z).int,
    getTime().toUnix() + 300, task.replyRecipient)
  if task.farmBed.isSome and not task.farmChecking and
      task.farmSurveyBlocks.getOrDefault((task.farmBed.get.x,task.farmBed.get.y-1,task.farmBed.get.z)) == "water":
    task.farmChecking = true
    task.farmPhase = fmAudit
    return
  task.finished = true
  task.ok = true
  if task.farmHarvested == 0 and task.farmRestored > 0:
    task.message = &"Restored {task.farmRestored} missing crop cells."
  elif task.farmSilent and task.farmHarvested == 0:
    task.message = ""
  elif task.farmHarvested > 0:
    task.message = &"Harvested {task.farmHarvested} and replanted {task.farmReplanted}."
    if task.farmRestored > 0: task.message.add &" Restored {task.farmRestored} trampled cells."
    if depositedChest: task.message.add &" Stored {task.farmStoredCrops} surplus items."
  elif depositedChest:
    task.message = &"Stored {task.farmStoredCrops} surplus crop items."
  else:
    task.message = "Checked the farm—no crops are ripe yet. I'll keep an eye on them."

proc finishHarvestScan(task: var BotTask, view: ActorView) =
  ## Give a marked farm a storage pass even when its crops are still growing.
  if task.farmHarvested > 0 or (task.farmBed.isSome and
      (view.countCarried("wheat_seeds") > CropSeedReserve or
       view.countCarried("wheat") > 64)):
    task.farmPhase = fmFindChestOut
  else:
    task.finishFarming(view)

proc farmCropReserve(task: BotTask, item: string): int =
  ## Retain seeds and edible crops while treating accumulated wheat stacks as surplus.
  let starting = task.farmReserve.getOrDefault(item)
  case item
  of "wheat_seeds", "beetroot_seeds": CropSeedReserve
  of "wheat": min(starting, 64)
  of "carrot", "potato": max(starting, 8)
  else: starting

proc planFarmDeposit(task: var BotTask, view: ActorView) =
  ## Choose each harvest batch from current stock while retaining planting reserves.
  for item in ["wheat_seeds", "beetroot_seeds", "wheat", "beetroot", "carrot", "potato", "sugar_cane"]:
    let keep = task.farmCropReserve(item)
    let target = cropDestination(task.cropShelves, view, item, task.skippedTrees, view.countCarried(item) - keep)
    if target.isNone: continue
    let (p, count) = target.get()
    task.targetItem = item
    task.targetChest = some(p)
    task.farmDepositCount = count
    task.nav = cropShelfNav(p)
    task.status = &"storing {count} surplus {item}"
    task.farmPhase = fmWalkChestOut
    return
  task.targetChest = none(BlockPos)
  task.finishFarming(view, task.farmStoredCrops > 0)

proc handleFarmReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for crop tending.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.farmPhase
  of fmBed, fmRim:
    try:
      if task.farmPhase == fmBed: task.bedPage(reply)
      else:
        let remembered = task.farmBed.isSome
        task.surveyRim(reply)
        if remembered and task.farmBed.isNone: task.farmPhase = fmBed
    except CatchableError:
      task.finished = true
      task.ok = false
      task.message = "Could not survey the crop bed."
  of fmScan:
    task.candidates.setLen(0)
    task.candidateIdx = 0
    let scanningCane = task.mineScanIdx < CropBlockTypes.len and CropBlockTypes[task.mineScanIdx] == "sugar_cane"
    var allFound: seq[BlockPos]
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          allFound.add (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
    except CatchableError:
      discard
    for p in allFound:
      if p in task.skippedTrees: continue
      if not scanningCane and task.farmBed.isSome and not task.farmBed.get().inPlot(p): continue
      if scanningCane:
        # Harvest only the 2nd stalk from the ground so the base block regrows and top stalk drops too.
        let hasBelow = (p.x, p.y - 1, p.z) in allFound
        let hasBelow2 = (p.x, p.y - 2, p.z) in allFound
        if hasBelow and not hasBelow2:
          task.candidates.add p
      else:
        task.candidates.add p
    if task.candidates.len == 0:
      inc task.mineScanIdx
      if task.mineScanIdx >= CropBlockTypes.len:
        task.finishHarvestScan(view)
    else:
      task.farmPhase = fmInspect

  of fmInspect:
    if task.candidateIdx >= task.candidates.len:
      task.farmPhase = fmScan
      return
    let pos = task.candidates[task.candidateIdx]
    var mature = false
    var blk = ""
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool():
        blk = doc{"block"}.getStr()
        if blk == "sugar_cane":
          mature = true
        else:
          let age = doc{"age"}.getInt(-1)
          let maxAge = doc{"maxAge"}.getInt(-1)
          mature = age >= 0 and maxAge > 0 and age >= maxAge
    except CatchableError:
      discard
    if mature and blk == CropBlockTypes[task.mineScanIdx]:
      task.farmCropPos = some(pos)
      task.farmSeedItem = seedForCrop(blk)
      task.targetItem = harvestItemForCrop(blk)
      task.chopTicks = 0
      task.nav = if task.farmBed.isSome: farmNav(pos, 2.8)
                 else: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 2.8)
      task.status = &"harvesting mature {blk}"
      task.farmPhase = fmWalk
    else:
      task.skippedTrees.add pos
      inc task.candidateIdx
      if task.candidateIdx >= task.candidates.len:
        inc task.mineScanIdx
        if task.mineScanIdx >= CropBlockTypes.len:
          task.finishHarvestScan(view)
        else:
          task.farmPhase = fmScan

  of fmHarvest:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if not ok:
      if task.farmCropPos.isSome: task.skippedTrees.add task.farmCropPos.get()
      inc task.candidateIdx
      task.farmPhase = if task.candidateIdx < task.candidates.len: fmInspect else: fmScan
      return
    inc task.farmHarvested
    task.pickupTicks = 0
    task.farmPhase = fmPickup

  of fmSurveyLevel, fmCheckLevel:
    task.checkTerrace(view, if kind == "region": reply else: "")
  of fmTillLevel:
    let doc = try: parseJson(reply) except ValueError: newJObject()
    if kind == "interact" and doc{"ok"}.getBool() and doc{"block"}.getStr() == "farmland":
      task.farmPhase = fmReplant
    else:
      task.finished = true
      task.message = &"Could not verify tilled soil at {task.farmCropPos.get()}."
  of fmReplant:
    task.farmPhase = fmCheckCrop

  of fmAudit:
    # Compare the initial survey first. Confirm isolated old gaps against
    # neighboring crops on the verified farm instead of extending its footprint.
    let c = task.farmBed.get()
    var current = BotTask(roadCenter:c)
    try:
      if kind == "region": current.surveyRim(reply)
    except ValueError: discard
    if current.farmBed != task.farmBed or
        current.farmSurveyBlocks.getOrDefault((c.x,c.y-1,c.z)) != "water":
      task.finished = true
      task.message = "Could not verify the irrigated bed after harvest."
      return
    # A separate trip to bed or storage can trample wheat between watches.
    # A missing plant can leave the tilled block intact. Require the same
    # evidence of the former plant whether or not the soil needs a hoe.
    var expected = task.farmSurveyBlocks
    for p in task.priorWheat:
      let soil: BlockPos = (p.x,p.y-1,p.z)
      if task.farmSurveyBlocks.getOrDefault(p) == "" and
          task.farmSurveyBlocks.getOrDefault(soil) in ["dirt","grass_block","farmland"]:
        expected[p] = "wheat"
    if view.players.len == 0:
      for x in c.x-3..c.x+3:
        for z in c.z-3..c.z+3:
          let p: BlockPos = (x,c.y,z)
          if current.farmSurveyBlocks.enclosedWheatGap(p): expected[p] = "wheat"
      var flatWheat = 0
      for x in c.x-4..c.x+4:
        for z in c.z-4..c.z+4:
          if current.farmSurveyBlocks.getOrDefault((x,c.y,z)) == "wheat" and
              current.farmSurveyBlocks.getOrDefault((x,c.y-1,z)) == "farmland":
            inc flatWheat
      if flatWheat >= 64:
        for x in c.x-4..c.x+4:
          for z in c.z-4..c.z+4:
            let p: BlockPos = (x,c.y,z)
            if current.farmSurveyBlocks.wornWheatSoil(c,p): expected[p] = "wheat"
    var failedCell = none(BlockPos)
    for p,crop in expected:
      if p.y != c.y or not c.inPlot(p) or crop notin ["wheat","potatoes","carrots","beetroots"]: continue
      if p in task.skippedTrees: continue
      if current.farmSurveyBlocks.getOrDefault(p) == crop: continue
      let soil: BlockPos = (p.x,p.y-1,p.z)
      let substrate = current.farmSurveyBlocks.getOrDefault(soil)
      if view.countCarried(seedForCrop(crop)) == 0:
        task.skippedTrees.add p
        task.finished = true
        task.ok = false
        task.message = &"Out of {seedForCrop(crop)} to replant missing crop at {p}."
        return
      if view.players.len > 0 or task.farmRestored >= 4 or
          current.farmSurveyBlocks.getOrDefault(p) != "" or
          substrate notin ["dirt","grass_block","farmland"] or
          (p notin task.priorWheat and task.farmSurveyBlocks.getOrDefault(soil) != "farmland" and
            not current.farmSurveyBlocks.wornWheatSoil(c,p)) or
          not current.farmSurveyBlocks.plantingSupport(p):
        task.skippedTrees.add p
        if failedCell.isNone: failedCell = some(p)
        continue
      task.farmCropPos = some(p)
      task.mineScanIdx = CropBlockTypes.find(crop)
      task.farmSeedItem = seedForCrop(crop)
      task.nav = plantingNav(p, true)
      task.farmPhase = if view.canReachPlantingCell(p):
          (if substrate == "farmland": fmReplant else: fmTillLevel)
        else: fmReturnCell
      return
    if failedCell.isSome:
      task.finished = true
      task.ok = false
      task.message = &"Crop missing at {failedCell.get()}. Could not safely replant."
      return
    finishFarming(task,view,task.farmStoredCrops>0)
  of fmCheckCrop:
    var replanted = false
    try:
      let crop = parseJson(reply)
      replanted = kind == "inspect" and crop{"ok"}.getBool() and
        crop{"block"}.getStr() == CropBlockTypes[task.mineScanIdx] and
        crop{"age"}.getInt(-1) >= 0 and crop{"age"}.getInt() < crop{"maxAge"}.getInt()
    except CatchableError: discard
    if not replanted:
      task.finished = true
      task.ok = false
      task.message = &"Could not verify replanting at {task.farmCropPos.get()}. Check soil, light and seeds."
      return
    if task.farmChecking:
      inc task.farmRestored
      task.farmPhase = fmAudit
      return
    inc task.farmReplanted
    if task.farmBed.isSome:
      let p = task.farmCropPos.get()
      task.farmSurveyBlocks[p] = CropBlockTypes[task.mineScanIdx]
      task.farmSurveyBlocks[(p.x,p.y-1,p.z)] = "farmland"
    if task.farmCropPos.isSome:
      task.skippedTrees.add task.farmCropPos.get()
    inc task.candidateIdx
    if task.farmHarvested >= 80:
      task.farmPhase = fmFindChestOut
    elif task.candidateIdx < task.candidates.len:
      task.farmPhase = fmInspect
    else:
      inc task.mineScanIdx
      if task.mineScanIdx >= CropBlockTypes.len:
        task.finishHarvestScan(view)
      else:
        task.farmPhase = fmScan

  of fmFindChestOut:
    task.readStorageStock(view, reply)
    task.farmPhase = fmCropLabels

  of fmCropLabels:
    if task.mergeStorage(view, reply, cropsOnly = true) and task.candidates.len > 0:
      task.farmPhase = fmCropInspect
    else:
      task.finishFarming(view)

  of fmCropInspect:
    if not task.inheritPeerLabel(reply):
      task.skippedTrees.add task.candidates[task.candidateIdx]
    inc task.candidateIdx
    if task.candidateIdx >= task.candidates.len:
      task.joinPairs()
      task.cropShelves = verifiedCropShelves(task.chests, view)
      task.farmPhase = fmPlanDeposit

  of fmDepositOut:
    var moved = 0
    try:
      let response = parseJson(reply)
      if response{"ok"}.getBool(): moved = response{"moved"}.getInt()
    except CatchableError: discard
    if moved notin 1..task.farmDepositCount: moved = 0
    if task.targetChest.isSome:
      let p = task.targetChest.get()
      if moved > 0:
        task.farmStoredCrops += moved
        task.cropShelves.recordCropDeposit(p, task.targetItem, moved)
      else:
        task.skippedTrees.add p
    task.farmPhase = fmPlanDeposit

  else:
    discard

proc stepFarming*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance crop tending by one game tick.
  if view.tick >= task.deadlineTick:
    if task.farmChecking or task.farmPhase in {fmSurveyLevel, fmLowerLevel, fmCheckLevel, fmTillLevel, fmReplant, fmCheckCrop, fmPickup, fmWalkReplant}:
      task.finished = true
      task.ok = false
      task.message = &"Harvest timed out before replant verification at {task.farmCropPos}."
    else: finishFarming(task, view, task.farmStoredCrops > 0)
    return
  if task.waitingQueryId != 0: return

  # The generic walker may jump on landing or while targeting a higher column.
  # On the marked bed keep feet on the soil until a real rise blocks progress.
  defer:
    if task.farmBed.isSome and not (view.inWater or view.inLava or
        view.inPowderSnow or view.iceOverhead):
      let c = task.farmBed.get()
      if abs(view.x-c.x.float64-0.5) < 5 and abs(view.z-c.z.float64-0.5) < 5 and
          abs(view.y-c.y.float64) < 1.5:
        if not view.blocked or task.nav.targetY <= view.y+0.75: input.jump = false
        input.sprint = false

  case task.farmPhase
  of fmBed, fmRim:
    outQuery = some(task.bedQuery())
  of fmScan:
    # A single player seedling is not a shared farm. Keep the small-garden
    # fallback for an explicit request, never for the recurring crop watch.
    if task.farmBed.isNone and (task.farmSilent or task.replyRecipient.len == 0):
      cancelCropWatch(view.name)
      task.finished = true
      task.message = "No marked crop bed found. Left scattered plants alone."
      return
    if task.mineScanIdx >= CropBlockTypes.len:
      task.finishHarvestScan(view)
      return
    let crop = CropBlockTypes[task.mineScanIdx]
    if task.farmBed.isSome and crop != "sugar_cane":
      # Read the verified bed directly. The nearest discovery page can consist
      # entirely of outlying crops or previously checked immature plants.
      let c = task.farmBed.get()
      task.candidates.setLen(0)
      task.candidateIdx = 0
      for x in c.x-4..c.x+4:
        for z in c.z-4..c.z+4:
          for y in c.y-1..c.y+1:
            let p: BlockPos = (x,y,z)
            if task.farmSurveyBlocks.getOrDefault(p) == crop and p notin task.skippedTrees:
              task.candidates.add p
      if task.candidates.len > 0: task.farmPhase = fmInspect
      else: inc task.mineScanIdx
      return
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: crop, radius: 32))

  of fmInspect:
    if task.candidateIdx >= task.candidates.len:
      task.farmPhase = fmScan
      return
    let c = task.candidates[task.candidateIdx]
    let req = %*{"x": c.x, "y": c.y, "z": c.z}
    outQuery = some(BotQueryReq(kind: "inspect", payload: $req, radius: 0))

  of fmWalk:
    if task.farmCropPos.isNone:
      task.farmPhase = fmScan
      return
    let p = task.farmCropPos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.farmPhase = fmHarvest
    elif task.nav.failed:
      task.skippedTrees.add p
      inc task.candidateIdx
      task.farmPhase = if task.candidateIdx < task.candidates.len: fmInspect else: fmScan

  of fmHarvest:
    let p = task.farmCropPos.get()
    if view.occupiedCrop((p.x,p.y-1,p.z)):
      task.skippedTrees.add p
      inc task.candidateIdx
      task.farmPhase = fmInspect
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    if task.targetItem == "sugar_cane":
      inc task.chopTicks
      if view.hasLook and view.look == p and view.lookBlock == "sugar_cane":
        input.mine = true
      elif task.chopTicks > 3:
        inc task.farmHarvested
        task.pickupTicks = 0
        task.farmPhase = fmPickup
    else:
      let req = %*{"action": "harvest", "x": p.x, "y": p.y, "z": p.z}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of fmPickup:
    inc task.pickupTicks
    let p = task.farmCropPos.get()
    var bestDrop: Option[DropInfo]
    var bestDist = 2.4
    for d in view.drops:
      if d.item != task.targetItem and d.item != task.farmSeedItem: continue
      let dist = dist3(p.x.float64+0.5, p.y.float64, p.z.float64+0.5, d.x, d.y, d.z)
      if dist < bestDist:
        bestDist = dist
        bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 60:
      let d = bestDrop.get()
      # Keep the path reply across ticks. A wall or terrace can push the drop to
      # a block edge, where stopping above it leaves the item out of reach.
      let x = floor(d.x) + 0.5
      let z = floor(d.z) + 0.5
      if task.nav.radius != 0.4 or task.nav.targetX != x or task.nav.targetZ != z or
          abs(task.nav.targetY-d.y) > 0.8:
        task.nav = initNav(x, d.y, z, 0.4)
      discard stepNav(view, task.nav, input, outQuery)
      if view.onGround and not view.blocked and not view.inLava: input.jump = false
      return
    if task.pickupTicks < 4: return
    task.farmPhase = if task.raisedWheat(view): fmSurveyLevel else: fmReplant

  of fmAudit:
    outQuery = some(task.terraceQuery())
  of fmReturnCell:
    if view.players.len > 0 or task.nav.failed:
      task.finished = true
      task.message = &"Could not safely reach {task.farmCropPos} to replant."
    elif task.farmCropPos.isSome and view.canReachPlantingCell(task.farmCropPos.get()):
      task.farmPhase = fmAudit
    else:
      discard stepNav(view,task.nav,input,outQuery)
  of fmWalkReplant:
    if task.farmCropPos.isNone or task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = &"Could not safely reach {task.farmCropPos} to replant."
    elif view.canReachPlantingCell(task.farmCropPos.get()):
      task.farmPhase = if task.raisedWheat(view): fmSurveyLevel else: fmReplant
    else:
      discard stepNav(view, task.nav, input, outQuery)
  of fmSurveyLevel, fmCheckLevel:
    outQuery = some(task.terraceQuery())
  of fmLowerLevel:
    if view.occupiedCrop(task.targetPos) or (view.hasLook and view.look == task.targetPos and
        view.lookBlock != "farmland") or not task.shaveTerrace(view, input) or
        task.roadPhase == rdInspectCol:
      task.farmPhase = fmCheckLevel
  of fmTillLevel:
    let p = task.farmCropPos.get()
    if view.findCarriedHoe() < 0:
      task.finished = true
      task.ok = false
      task.message = &"Need a hoe to till the soil before replanting at {p}."
      return
    if not view.canReachPlantingCell(p):
      task.nav = plantingNav(p, task.farmBed.isSome)
      task.farmPhase = if task.farmChecking: fmReturnCell else: fmWalkReplant
      return
    if view.occupiedCrop(p):
      task.farmPhase = fmCheckCrop
      return
    outQuery = some(BotQueryReq(kind: "interact",
      payload: $(%*{"action":"till","x":p.x,"y":p.y-1,"z":p.z})))

  of fmCheckCrop:
    let p = task.farmCropPos.get()
    outQuery = some(BotQueryReq(kind:"inspect",payload: $(%*{"x":p.x,"y":p.y,"z":p.z})))
  of fmReplant:
    if task.farmCropPos.isSome and task.farmSeedItem != "" and view.countCarried(task.farmSeedItem) <= 0:
      task.farmPhase = fmCheckCrop
      return
    if task.farmCropPos.isNone or task.farmSeedItem == "":
      if task.farmCropPos.isSome:
        task.skippedTrees.add task.farmCropPos.get()
      inc task.candidateIdx
      task.farmPhase = if task.candidateIdx < task.candidates.len: fmInspect else: fmScan
      return
    let p = task.farmCropPos.get()
    if not view.canReachPlantingCell(p):
      task.nav = plantingNav(p, task.farmBed.isSome)
      task.farmPhase = if task.farmChecking: fmReturnCell else: fmWalkReplant
      return
    if view.occupiedCrop((p.x,p.y-1,p.z)):
      task.farmPhase = fmCheckCrop
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.2, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": task.farmSeedItem}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of fmFindChestOut:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}"))

  of fmCropLabels:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}"))

  of fmCropInspect:
    let p = task.candidates[task.candidateIdx]
    outQuery = some(BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z})))

  of fmPlanDeposit:
    task.planFarmDeposit(view)

  of fmWalkChestOut:
    if task.targetChest.isNone:
      finishFarming(task, view, depositedChest = false)
      return
    let cp = task.targetChest.get()
    if task.stepToChest(cp,view,input,outQuery):
      task.farmPhase = fmDepositOut
    elif task.nav.failed:
      task.skippedTrees.add cp
      task.farmPhase = fmPlanDeposit

  of fmDepositOut:
    let cp = task.targetChest.get()
    let excess = view.countCarried(task.targetItem) - task.farmCropReserve(task.targetItem)
    if excess <= 0:
      task.farmPhase = fmPlanDeposit
      return
    task.farmDepositCount = min(excess, task.farmDepositCount)
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": cp.x, "y": cp.y, "z": cp.z,
      "item": "minecraft:" & task.targetItem, "count": task.farmDepositCount
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
