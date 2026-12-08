## Determine the materials still needed by a recorded road from actual surfaces.

import
  std/[options, strformat, strutils],
  ../[crafting_skills, placement_skills, terrain_skills],
  ../crafting_skills/materials,
  ../observations/queries,
  ../storage_skills/supply,
  ../terrain_skills/restoration,
  ./[building, placement, road_records, survey]

type
  RoadSurface* = object
    material*, actual*, slabType*: string
    double*, sharedStep*, waterlogged*: bool

  RoadNeed* = object
    slabs*: int
    shovel*: bool
    reason*: string

  RoadMaterialSurvey* = object
    slabs*: int
    shovel*, inspect*: bool
    reason*: string

  RoadMaterialTile* = object
    x*, y*, z*: int
    `block`*: string
    double*, sharedStep*: bool

  RoadMaterialCursor* = object
    ordinal*, slabs*: int
    shovel*, detailed*, failed*: bool
    reason*: Option[string]

  RoadMaterialRead* = object
    x*, y*, z*: int
    detailed*: bool

  RoadMaterialApproach* = object
    needed*: bool
    middle*: Option[SavedRoadTile]

  RoadTileObservation* = object
    surface*, floor*, body*, head*: string

  RoadTileReadPlan* = object
    shared*: bool
    bounds*: seq[int]
    reason*: Option[string]

  RoadTileAction* = enum
    keepRoadTile, recessRoadSlab, completeRoadFullStep, flattenRoadPath, layRoadPlanks, blockedRoadTile

  RoadTileWork* = object
    action*: RoadTileAction
    reason*: string
    followUp*: Option[RoadTileAction]
    placementFloors*: seq[int]

  RoadPlankApproach* = object
    floor*, side*: int
    positions*: seq[BlockPosition]
    position*: BlockPosition

  RoadPlankEdit* = object
    kind*, road*, destination*, material*, original*: string
    x*, y*, z*, before*: int

  RoadPlankSettlement* = object
    placed*, retry*: bool
    problem*: Option[string]

  RoadTimber* = object
    planks*, ingredient*, field*, logField*: string

  RoadSlabWork* = object
    item*: string
    count*: int
    timber*: RoadTimber

  RoadSiteIdentity* = object
    id*, destination*, material*, route*, shoulder*, retained*, layout*: string
    target*: Option[BlockPosition]

  RoadSlabPreparation* = object
    road*: RoadSiteIdentity
    supply*: MaterialSupply
    wanted*: int
    work*: Option[RoadSlabWork]
    problem*: Option[string]

  RoadSlabTimberStep* = object
    units*: int
    timber*: Option[RoadTimber]
    problem*: Option[string]

  RoadSlabHandoff* = object
    craft*: bool
    problem*: Option[string]

  RoadStock* = object
    carried*, stored*, reserved*: int

  RoadSurveyMaterial* = object
    surface*, material*: string
    boardwalk*: bool

  RoadTerrainBand* = object
    low*, high*: int
    material*: string
    boardwalk*: bool

  RoadRecession* = object
    finished*: bool
    raisedMaterial*, tool*: string
    reason*: Option[string]

  RaisedRoadRenovation* = object
    route*, shoulder*, retained*: Option[string]
    `block`*, state*: string
    raised*, recessed*: bool
    progress*: int

  RoadFloorEditKind* = enum
    roadEditGround = "replace road ground"
    roadEditRaised = "remove raised road"
    roadEditSoil = "flattening road soil"
    roadEditLower = "restore lower road floor"

  RoadFloorEdit* = object
    kind*: RoadFloorEditKind
    x*, y*, z*: int
    material*, original*: string
    cover*, slabType*: Option[string]
    spur*: Option[bool]

  RoadFloorObservation* = object
    `block`*: string
    slabType*: Option[string]
    waterlogged*: bool

  RoadRecessAction* = enum
    keepRoadBlock, clearRoadSnow, cutRoadBlock, refillRoadBlock, refuseRoadBlock

  RoadRecessWork* = object
    action*: RoadRecessAction
    edit*: Option[RoadFloorEdit]
    tool*, reason*: string

  RoadFlattenStep* = enum flattenComplete, flattenBlocked, flattenClear, flattenSoil

  RoadFlattenWork* = object
    action*: RoadFlattenStep
    edit*: Option[RoadFloorEdit]

  RoadHalfStepState* = enum halfStepUnknown, halfStepChanged, halfStepBottom, halfStepDouble

  RoadHalfStepReceipt* = enum roadSlabUncertain, roadSlabUnchanged, roadSlabApplied

  RoadHalfStepSettlement* = object
    receipt*: Option[RoadHalfStepReceipt]
    reason*: Option[string]

  RoadHalfStepEdit* = object
    kind*, material*: string
    x*, y*, z*, before*: int

  RoadHalfStepApproach* = object
    distant*: bool
    sides*: seq[BlockPosition]
    aim*: TopUseAim

  RoadFloorReceipt* = enum roadFloorUncertain, roadFloorUnchanged, roadFloorOpening, roadFloorChanged,
    roadFloorComplete

  RoadFloorConflict* = enum floorConflictPending, floorConflictRecorded, floorConflictCleared

  RoadFloorAction* = enum floorWait, floorPreserve, floorContinue, floorRefill, floorComplete

  RoadFloorDecision* = object
    action*: RoadFloorAction
    clearIntent*: bool
    reason*: Option[string]

const
  RoadStepObservationRange = 20.0
  RoadTerrainUnavailable* = "road terrain is unavailable"

proc needsRoadStepApproach*(cell: TerrainCell; actor: Feet): bool =
  ## Walk closer when an actual road step is outside the local observation approach.
  let dx = cell.x.float - actor.x
  let dz = cell.z.float - actor.z
  dx * dx + dz * dz > RoadStepObservationRange * RoadStepObservationRange

proc roadFloorReceipt*(name: string): RoadFloorReceipt =
  ## Missing and unrecognized observations keep the pending road work.
  for receipt in RoadFloorReceipt:
    if $receipt == name: return receipt

proc roadFloorConflict*(receipt: RoadFloorReceipt; checking, sameEdit: bool): RoadFloorConflict =
  ## Replace or clear only this observation's conflict, keeping changes and unknowns intact.
  if checking and sameEdit and receipt in {roadFloorUnchanged, roadFloorOpening, roadFloorComplete}:
    floorConflictCleared
  elif not checking and sameEdit and receipt == roadFloorChanged:
    floorConflictRecorded
  else:
    floorConflictPending

proc roadFloorDecision*(kind: RoadFloorEditKind; receipt: RoadFloorReceipt; recovery: bool): RoadFloorDecision =
  ## Keep uncertain intents, preserve a replacement, and refill only an owned observed opening.
  const ChangedFloor = "the road floor changed; preserving the new block"
  const UnknownFloor = "cannot determine what happened at the recorded road floor"
  if receipt == roadFloorChanged:
    let reason = if not recovery and kind == roadEditRaised:
        "the raised road changed; preserving the new block"
      else: ChangedFloor
    return RoadFloorDecision(action: floorPreserve, reason: some(reason))
  if recovery:
    case receipt
    of roadFloorUnchanged, roadFloorComplete: return RoadFloorDecision(action: floorComplete, clearIntent: true)
    of roadFloorOpening: return RoadFloorDecision(action: floorRefill)
    else: return RoadFloorDecision(action: floorWait, reason: some(UnknownFloor))
  case kind
  of roadEditGround:
    case receipt
    of roadFloorOpening: RoadFloorDecision(action: floorRefill)
    of roadFloorUnchanged: RoadFloorDecision(action: floorWait, clearIntent: true,
        reason: some("cannot open the recorded road floor"))
    else: RoadFloorDecision(action: floorWait, reason: some(UnknownFloor))
  of roadEditRaised:
    case receipt
    of roadFloorComplete: RoadFloorDecision(action: floorComplete, clearIntent: true)
    of roadFloorUncertain: RoadFloorDecision(action: floorWait, reason: some("the raised road cut is unavailable"))
    else: RoadFloorDecision(action: floorWait, clearIntent: true, reason: some("cannot remove the recorded raised road tile"))
  of roadEditSoil:
    case receipt
    of roadFloorComplete: RoadFloorDecision(action: floorComplete, clearIntent: true)
    of roadFloorUncertain: RoadFloorDecision(action: floorWait, reason: some("the shovel result is unavailable"))
    else: RoadFloorDecision(action: floorContinue, clearIntent: true)
  of roadEditLower:
    case receipt
    of roadFloorOpening: RoadFloorDecision(action: floorRefill)
    of roadFloorComplete: RoadFloorDecision(action: floorComplete, clearIntent: true)
    of roadFloorUncertain: RoadFloorDecision(action: floorWait, reason: some("the lower road cut is unavailable"))
    else: RoadFloorDecision(action: floorWait, clearIntent: true, reason: some("cannot recover a lower road slab"))

proc roadTileMatches*(tiles: openArray[SavedRoadTile]; cell: TerrainCell; material: string): bool =
  ## Match the position and exact recorded material of a road surface.
  if material == "": return false
  for tile in tiles:
    if (tile.x, tile.y, tile.z) == cell and tile.block == material: return true

proc roadFloorMatches*(tiles: openArray[SavedRoadTile]; cell: TerrainCell; material: string): bool =
  ## Match the retained road cell and proposed slab or path surface together.
  (material == "dirt_path" or material.endsWith("_slab")) and roadTileMatches(tiles, cell, material)

proc roadFloorReceipt*(original, observed: string): RoadFloorReceipt =
  ## Recognize an open planned floor or an unchanged original without adopting another edit.
  if not original.naturalFloor and original != "dirt_path": return roadFloorUncertain
  if observed == original: return roadFloorUnchanged
  if observed == "air": return roadFloorOpening
  if observed != "": roadFloorChanged else: roadFloorUncertain

proc roadHalfStepState*(material, actual, slabType: string; waterlogged: bool): RoadHalfStepState =
  ## Distinguish a proven dry slab from an altered or unreadable cell.
  if actual == "": return halfStepUnknown
  if actual == material and material.endsWith("_slab") and not waterlogged:
    if slabType == "bottom": return halfStepBottom
    if slabType == "double": return halfStepDouble
  halfStepChanged

proc roadHalfStepReceipt*(state: RoadHalfStepState; before, carried: Option[int]): RoadHalfStepReceipt =
  ## A current receipt must reconcile both the actual slab and its ordinary material debit.
  ## Older pending edits only identified the exact recorded road cell.
  case state
  of halfStepBottom:
    if before.isNone or before == carried: return roadSlabUnchanged
  of halfStepDouble:
    if before.isNone or (before.get() > 0 and carried == some(before.get() - 1)):
      return roadSlabApplied
  else: discard
  roadSlabUncertain

proc settleRoadHalfStep*(receipt: RoadHalfStepReceipt): RoadHalfStepSettlement =
  ## Retire a receipt only after an unchanged step or an exact material debit.
  if receipt == roadSlabUncertain:
    return RoadHalfStepSettlement(reason: some("the road half-step or its slab debit could not be confirmed"))
  RoadHalfStepSettlement(receipt: some(receipt))

proc completeRoadHalfStep*(receipt: RoadHalfStepReceipt; observationIssue, actionIssue: Option[string]): Option[string] =
  ## A completed placement requires an applied receipt, even when the action returned success.
  if receipt != roadSlabApplied:
    return some(observationIssue.get(actionIssue.get("the road half-step was not confirmed")))

proc roadHalfStepRecovery*(material: string, savedMaterial: Option[string], recordedStep: bool): Option[string] =
  ## Bind the recovery to the agreed half-step and fill only the omitted legacy material.
  if recordedStep and material != "" and savedMaterial.get(material) == material:
    return some(material)

proc roadHalfStepEdit*(tile: RoadMaterialTile; before: int): RoadHalfStepEdit =
  ## Keep the exact slab, cell and baseline together for the interrupted placement.
  RoadHalfStepEdit(kind: "complete road half-step", material: tile.`block`,
    x: tile.x, y: tile.y, z: tile.z, before: before)

proc roadHalfStepApproach*(tile: RoadMaterialTile; actor: Feet): RoadHalfStepApproach =
  ## Approach the recorded bottom slab and aim just below its visible upper face.
  let cell: TerrainCell = (tile.x, tile.y, tile.z)
  result.distant = needsRoadStepApproach(cell, actor)
  result.aim = topUseAim(cell, ordinary = true, height = 0.49)
  for (x, z) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
    result.sides.add BlockPosition(x: tile.x + x, y: tile.y, z: tile.z + z)

proc available(stock: RoadStock): int =
  max(0, stock.carried + stock.stored - stock.reserved)

proc roadSurface*(existing: string, soil: int, hasShovel: bool, fromX, fromZ, toX, toZ: int,
    slabs, planks, logs: RoadStock): string =
  ## Compare usable ordinary materials with the estimated two-lane route length.
  if existing in ["boardwalk", "dirt_path"]: return existing
  if soil == 0 or not hasShovel: return "boardwalk"
  let
    estimatedCells = 2 * max(1, max(abs(fromX - toX), abs(fromZ - toZ)))
    plankCount = planks.available + 4 * logs.available
    slabCount = slabs.available + plankCount div 3 * 6
  if slabCount < estimatedCells: "dirt_path" else: "boardwalk"

proc roadSurveyStockItems*(wood: string; previous: Option[string]; soil: int; hasShovel: bool): seq[string] =
  ## Read ordinary supplies only for a new surface with observed soil and a usable shovel.
  if previous.isNone and soil > 0 and hasShovel:
    @[wood & "_slab", wood & "_planks", wood & "_log"]
  else:
    @[]

proc roadSurveyMaterial*(wood, previous, priorBlock: string; soil: int; hasShovel: bool;
    source, target: TerrainCell; slabs, planks, logs: RoadStock): RoadSurveyMaterial =
  ## Preserve a repair's surface and slab species while choosing new surfaces from ordinary stock.
  result.surface = roadSurface(previous, soil, hasShovel, source.x, source.z, target.x, target.z,
    slabs, planks, logs)
  result.boardwalk = result.surface == "boardwalk"
  result.material = if not result.boardwalk: "dirt_path"
    elif priorBlock.endsWith("_slab"): priorBlock
    else: wood & "_slab"

proc pathSoil*(blockName: string): bool =
  ## Match the soils an ordinary shovel can flatten along the existing plan.
  blockName in ["grass_block", "dirt", "podzol"]

proc roadClearance*(blockName: string): bool =
  ## Keep the existing road markers and blocks that permit walking clearance.
  blockName.replaceableSite or blockName == "wall_torch" or blockName.endsWith("_wall_sign")

proc roadDrySides*(cell: TerrainCell; blockAt: proc(cell: TerrainCell): string): bool =
  ## Keep the road surface and its exposed sides clear of adjacent fluid.
  for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
    for height in 0..1:
      if blockAt((cell.x + dx, cell.y + height, cell.z + dz)) in ["water", "lava"]:
        return false
  true

proc roadRecessibleGround*(cell: TerrainCell; blockAt: proc(cell: TerrainCell): string): bool =
  ## Require observed foundation under at most two falling blocks and dry sides.
  var supported = false
  for depth in 1..3:
    let below = blockAt((cell.x, cell.y - depth, cell.z))
    if below == "" or below.passableBody or below in ["water", "lava"]: return false
    if below notin ["sand", "gravel"]:
      supported = true
      break
  supported and roadDrySides(cell, blockAt)

proc roadRefillAdmission*(cell: TerrainCell, protected, recovering: bool,
    blockAt: proc(cell: TerrainCell): string): RoadFloorDecision =
  ## Admit refills from the same loaded read as the footing. An altered pending
  ## edit needs a detailed receipt before deciding whether to retire it.
  let floor = blockAt(cell)
  if floor == "":
    return RoadFloorDecision(action: floorWait, reason: some("cannot inspect the opened road floor and its support"))
  if floor != "air" and (recovering or floor != "snow"):
    if recovering: return RoadFloorDecision(action: floorContinue)
    return RoadFloorDecision(action: floorWait,
      reason: some("the road opening changed before refill"))
  if protected or not roadRecessibleGround(cell, blockAt):
    return RoadFloorDecision(action: floorWait,
      reason: some("the road opening no longer has safe dry support"))
  RoadFloorDecision(action: floorRefill)

proc roadSoilColumn*(column: RoadColumn; low, high: int;
    blockAt: proc(cell: TerrainCell): string): int =
  ## Count observed path soil with actual room to walk above it.
  let (x, z) = column
  for y in low + 1..high - 2:
    if blockAt((x, y - 1, z)).pathSoil and blockAt((x, y, z)).replaceableSite and
        blockAt((x, y + 1, z)).replaceableSite:
      inc result

proc roadTerrainColumn*(column: RoadColumn; band: RoadTerrainBand; protected, endpoint: bool;
    blockAt, existingAt: proc(cell: TerrainCell): string): seq[tuple[y: int, material: string]] =
  ## Project impediments and possible slab floors for the routing survey, leaving real blocks untouched.
  let (x, z) = column
  if protected:
    for y in band.low..band.high: result.add (y, "bedrock")
    return
  if endpoint: return
  for y in band.low + 1..band.high - 2:
    let
      floor: TerrainCell = (x, y - 1, z)
      support = blockAt(floor)
      body = blockAt((x, y, z))
      head = blockAt((x, y + 1, z))
    if support == "" or support.passableBody or support in ["water", "lava"]: continue
    if (body != "" and not body.passableBody) or (head != "" and not head.passableBody): continue
    if existingAt(floor) != "": continue
    if not (support.naturalFloor and body.roadClearance and head.roadClearance and
        blockAt((x, y + 2, z)).roadClearance):
      for height in y..band.high: result.add (height, "bedrock")
    elif band.boardwalk:
      if roadRecessibleGround(floor, blockAt): result.add (y - 1, band.material)
      else:
        for height in y..band.high: result.add (height, "bedrock")

proc roadGroundTool*(blockName: string): string =
  ## Match the tool used for the observed road floor during preparation and digging.
  if blockName.pathSoil or blockName in ["dirt_path", "gravel", "sand", "snow_block"]:
    "shovel"
  else:
    "pickaxe"

proc roadRaisedMaterial*(surface: string): string =
  ## Recover the original raised boardwalk material from the retained road surface.
  if surface.endsWith("_slab"): surface[0..^6] & "_planks" else: surface

proc needsRoadRecession*(tiles: openArray[SavedRoadTile]): bool =
  ## Mark a recorded road for renovation when its original raised planks remain planned.
  for tile in tiles:
    if tile.`block`.endsWith("_planks"): return true

proc recessedRoadLane(tiles: openArray[SavedRoadTile]): Option[string] =
  ## Lower only the plank cells in this lane, keeping all other positions and materials.
  if not needsRoadRecession(tiles): return
  var route = @tiles
  for tile in route.mitems:
    if tile.`block`.endsWith("_planks"):
      dec tile.y
      tile.`block` = tile.`block`[0..^8] & "_slab"
  some(writeRoadTiles(route))

proc recessedRoadPlan*(route, shoulder, retained: openArray[SavedRoadTile]; material: string): Option[RaisedRoadRenovation] =
  ## Keep each lane distinct while retiring the raised boardwalk layout.
  let
    mainLane = recessedRoadLane(route)
    sideLane = recessedRoadLane(shoulder)
    oldLane = recessedRoadLane(retained)
  if mainLane.isNone and sideLane.isNone and oldLane.isNone: return
  let surface = if material.endsWith("_planks"): material[0..^8] & "_slab" else: material
  some(RaisedRoadRenovation(route: mainLane, shoulder: sideLane, retained: oldLane,
    `block`: surface, state: "renovating", raised: true, recessed: true))

proc roadRecession*(tile: RoadMaterialTile, raised: bool, blockAt: proc(cell: TerrainCell): string): RoadRecession =
  ## Plan from the original tile's observed clearance and dry footing.
  let
    cell: TerrainCell = (tile.x, tile.y, tile.z)
    floor = blockAt(cell)
    above = blockAt((tile.x, tile.y + 1, tile.z))
    slab = tile.`block`
    old = roadRaisedMaterial(slab)
  if floor == "" or above == "":
    return RoadRecession(reason: some("cannot inspect the road floor and its clearance"))
  if floor == slab and above.roadClearance and above != "snow":
    return RoadRecession(finished: true)
  if raised and above == old: result.raisedMaterial = old
  if not above.roadClearance and result.raisedMaterial == "":
    result.reason = some(&"road has an unexpected {above} above {tile.x},{tile.y},{tile.z}")
  elif not roadRecessibleGround(cell, blockAt):
    result.reason = some("road replacement needs dry support and no adjacent fluid")
  elif floor notin [slab, "air", "snow"]:
    result.tool = floor.roadGroundTool()

proc raisedRoadWork*(tile: RoadMaterialTile; original, above: string): RoadRecessWork =
  ## Resume the raised-road cut only if the same plank is still observed.
  if above == "":
    return RoadRecessWork(action: refuseRoadBlock, reason: "the raised road observation is unavailable")
  if original != "":
    if above == original:
      let edit = RoadFloorEdit(kind: roadEditRaised, x: tile.x, y: tile.y + 1, z: tile.z,
        material: tile.`block`, original: original)
      return RoadRecessWork(action: cutRoadBlock, edit: some(edit), tool: "axe")
  if (if original == "": not above.roadClearance else: not above.replaceableSite):
    return RoadRecessWork(action: refuseRoadBlock, reason: "the raised road changed; preserving the new block")
  if above == "snow": RoadRecessWork(action: clearRoadSnow)
  else: RoadRecessWork(action: keepRoadBlock)

proc recessedRoadGroundWork*(tile: RoadMaterialTile, observed: string): RoadRecessWork =
  ## Identify the authorized floor cut or refill from the fresh ground observation.
  if observed == "":
    return RoadRecessWork(action: refuseRoadBlock, reason: "the road floor observation is unavailable")
  if observed == tile.`block`: return RoadRecessWork(action: keepRoadBlock)
  if observed in ["air", "snow"]: return RoadRecessWork(action: refillRoadBlock)
  if not observed.naturalFloor and observed != "dirt_path":
    return RoadRecessWork(action: refuseRoadBlock, reason: "road replacement would remove an unexpected block")
  let edit = RoadFloorEdit(kind: roadEditGround, x: tile.x, y: tile.y, z: tile.z,
    material: tile.`block`, original: observed)
  RoadRecessWork(action: cutRoadBlock, edit: some(edit), tool: observed.roadGroundTool())

proc roadRaisedReceipt*(surface, original, observed: string): RoadFloorReceipt =
  ## Continue after the actual cut, or retry only the expected old road plank.
  if not surface.endsWith("_slab") or observed == "": return roadFloorUncertain
  let plank = roadRaisedMaterial(surface)
  if original != "" and original != plank: return roadFloorUncertain
  if observed == "air": return roadFloorComplete
  if observed == plank: return roadFloorUnchanged
  roadFloorChanged

proc roadFlattenStep*(floor, cover: string): RoadFlattenStep =
  ## Only observed path soil and replaceable cover permit flattening or clearing.
  if floor == "" or cover == "": return flattenBlocked
  if floor == "dirt_path": return flattenComplete
  if not floor.pathSoil or not cover.replaceableSite: return flattenBlocked
  if cover == "air": flattenSoil else: flattenClear

proc roadSoilWork*(tile: RoadMaterialTile; floor, cover: string): RoadFlattenWork =
  ## Record both original blocks before clearing the cover or using the shovel.
  result.action = roadFlattenStep(floor, cover)
  if result.action in {flattenClear, flattenSoil}:
    result.edit = some(RoadFloorEdit(kind: roadEditSoil, x: tile.x, y: tile.y, z: tile.z,
      material: "dirt_path", original: floor, cover: some(cover)))

proc roadSoilReceipt*(original, originalCover, observed, cover: string): RoadFloorReceipt =
  ## Accept a completed path or an unchanged surface, including cover already cleared by the original pass.
  if observed == "dirt_path": return roadFloorComplete
  if observed == "" or cover == "" or not original.pathSoil: return roadFloorUncertain
  if observed == original and (cover == "air" or cover == originalCover and cover.replaceableSite):
    return roadFloorUnchanged
  roadFloorChanged

proc roadRestorationReceipt*(original, shape, actual, actualShape: string; wet: bool): RoadFloorReceipt =
  ## Reconcile the retired material, its opening, or dirt already restoring that cell.
  if original == "" or actual == "": return roadFloorUncertain
  let slab = original.endsWith("_slab")
  if slab and shape notin ["bottom", "top", "double"]: return roadFloorUncertain
  if actual == "dirt": return roadFloorComplete
  if actual == "air": return roadFloorOpening
  if actual == original and (not slab or actualShape == shape and not wet): return roadFloorUnchanged
  roadFloorChanged

proc lowerRoadCut*(tile: RoadMaterialTile; observed: RoadFloorObservation; spur: bool): Option[RoadFloorEdit] =
  ## Keep the grade or spur identity and exact observed dry slab shape in the pending cut.
  let shape = observed.slabType.get("")
  if roadRestorationReceipt(tile.`block`, shape, observed.`block`, shape, observed.waterlogged) != roadFloorUnchanged:
    return
  some(RoadFloorEdit(kind: roadEditLower, x: tile.x, y: tile.y, z: tile.z,
    original: tile.`block`, material: "dirt", slabType: observed.slabType, spur: some(spur)))

proc roadFloorEditKind*(name: string): Option[RoadFloorEditKind] =
  ## Interpret the existing journal names without treating an unknown edit as owned.
  for kind in RoadFloorEditKind:
    if $kind == name: return some(kind)

proc roadFloorEditMaterial*(kind: RoadFloorEditKind; saved: Option[string]; road: string): string =
  ## Older shovel and raised-road journals may omit the intended road material.
  case kind
  of roadEditSoil: "dirt_path"
  of roadEditRaised: saved.get(road)
  else: saved.get("")

proc roadFloorNeedsCover*(kind: RoadFloorEditKind, material: string): bool =
  ## Shovel recovery needs the current cover as well as the floor.
  kind == roadEditSoil or (kind == roadEditGround and material == "dirt_path")

proc roadFloorRefillReceipt*(edit: RoadFloorEdit): Option[ExcavationReceipt] =
  ## Keep the opened cell, replacement and original lower-slab reclaim together.
  let lower = edit.kind == roadEditLower
  if edit.material == "" or (lower and (edit.material != "dirt" or edit.original == "")): return
  some(ExcavationReceipt(x: edit.x, y: edit.y, z: edit.z, replacement: some(edit.material),
    reclaim: if lower: some(edit.original) else: none(string)))

proc observedRoadFloorReceipt*(edit: RoadFloorEdit; observed: RoadFloorObservation; cover: string): RoadFloorReceipt =
  ## Classify the observation using the original edit and its own completion condition.
  if observed.`block` == "": return roadFloorUncertain
  case edit.kind
  of roadEditLower:
    roadRestorationReceipt(edit.original, edit.slabType.get(""), observed.`block`,
      observed.slabType.get(""), observed.waterlogged)
  of roadEditRaised:
    roadRaisedReceipt(edit.material, edit.original, observed.`block`)
  of roadEditGround, roadEditSoil:
    if edit.kind.roadFloorNeedsCover(edit.material):
      roadSoilReceipt(edit.original, edit.cover.get(""), observed.`block`, cover)
    elif observed.`block` == edit.material: roadFloorComplete
    else: roadFloorReceipt(edit.original, observed.`block`)

proc roadNeed*(planned: RoadSurface, material: string): RoadNeed =
  ## Keep actual placed slabs and report conflicts before digging any terrain.
  if planned.sharedStep:
    if roadHalfStepState(planned.material, planned.actual, planned.slabType,
        planned.waterlogged) == halfStepDouble: return
    return RoadNeed(reason: "a shared road step changed; preserving its surface")
  if planned.actual == planned.material:
    if not planned.double: return
    if planned.slabType == "bottom":
      if not planned.waterlogged: return RoadNeed(slabs: 1)
    elif planned.slabType == "double" and not planned.waterlogged:
      return
    return RoadNeed(reason: "a planned half-step has changed")
  if planned.material == "dirt_path":
    if planned.actual.pathSoil: return RoadNeed(shovel: true)
    return RoadNeed(reason: "planned path soil has changed")
  if planned.material == material and material.endsWith("_slab"):
    if planned.actual.replaceableSite or planned.actual.naturalFloor or planned.actual == "dirt_path":
      return RoadNeed(slabs: if planned.double: 2 else: 1)
    return RoadNeed(reason: "planned road cell is occupied")
  RoadNeed(reason: "existing road or natural support has changed")

proc roadMaterialSurvey*(previous: RoadMaterialSurvey, surface: RoadSurface,
    material: string, detailed: bool): RoadMaterialSurvey =
  ## A region read does not distinguish slab halves. Observe those before counting.
  result = previous
  result.inspect = false
  if previous.reason != "": return
  if (surface.double or surface.sharedStep) and surface.actual == surface.material and not detailed:
    result.inspect = true
    return
  let demand = roadNeed(surface, material)
  result.reason = demand.reason
  result.slabs += demand.slabs
  result.shovel = result.shovel or demand.shovel

proc roadMaterialRead*(cursor: RoadMaterialCursor; tile: RoadMaterialTile): RoadMaterialRead =
  ## Address the current retained tile using its next required level of observation.
  RoadMaterialRead(x: tile.x, y: tile.y, z: tile.z, detailed: cursor.detailed)

proc advanceRoadMaterialCursor*(cursor: var RoadMaterialCursor; surface: RoadSurface;
    material: string; replied: bool; issue: Option[string]) =
  ## Count each observed tile once and stop on the original read or surface failure.
  if cursor.failed: return
  if cursor.detailed and not replied:
    cursor.failed = true
    cursor.reason = issue
    return
  if surface.actual == "":
    cursor.failed = true
    cursor.reason = some(RoadTerrainUnavailable)
    return
  let demand = roadMaterialSurvey(RoadMaterialSurvey(slabs: cursor.slabs, shovel: cursor.shovel),
    surface, material, cursor.detailed)
  cursor.slabs = demand.slabs
  cursor.shovel = demand.shovel
  if demand.reason != "":
    cursor.failed = true
    cursor.reason = some(demand.reason)
    return
  cursor.detailed = demand.inspect
  if not cursor.detailed: inc cursor.ordinal

proc roadMaterialApproach*(tiles: openArray[RoadMaterialTile]; route: openArray[SavedRoadTile];
    actor: Feet): RoadMaterialApproach =
  ## Survey distant steps from the middle of the same recorded lane.
  for tile in tiles:
    if not tile.double and not tile.sharedStep: continue
    if needsRoadStepApproach((tile.x, tile.y, tile.z), actor):
      result.needed = true
      if route.len > 0: result.middle = some(route[(route.len - 1) div 2])
      return

proc roadTileReadPlan*(tile: RoadMaterialTile; protected: bool): RoadTileReadPlan =
  ## Admit the original column before reading a shared tile or surveying an editable site.
  if protected:
    return RoadTileReadPlan(reason: some("road now intersects a protected building or farm"))
  if tile.sharedStep: return RoadTileReadPlan(shared: true)
  RoadTileReadPlan(bounds: @[tile.x - 2, tile.y - 3, tile.z - 2, tile.x + 2, tile.y + 3, tile.z + 2])

proc roadPlankFloors(tile: RoadMaterialTile): seq[int] =
  ## Retain the original lower then higher supported placement stance.
  @[tile.y, tile.y + 1]

proc roadTileWork*(tile: RoadMaterialTile, observed: RoadTileObservation): RoadTileWork =
  ## Choose the original surface action after a successful site scan.
  if tile.sharedStep: return RoadTileWork(action: keepRoadTile)
  let material = tile.`block`
  if material.endsWith("_slab"):
    result.action = recessRoadSlab
    if tile.double: result.followUp = some(completeRoadFullStep)
    return
  if material == observed.surface: return RoadTileWork(action: keepRoadTile)
  let headroom = observed.body.replaceableSite and observed.head.replaceableSite
  if material == "dirt_path":
    if observed.surface.pathSoil and headroom: return RoadTileWork(action: flattenRoadPath)
    return RoadTileWork(action: blockedRoadTile, reason: "path soil or headroom has changed")
  if material.endsWith("_planks"):
    if observed.surface.replaceableSite and observed.floor.naturalFloor and headroom:
      return RoadTileWork(action: layRoadPlanks, placementFloors: tile.roadPlankFloors())
    return RoadTileWork(action: blockedRoadTile, reason: "road ground or headroom has changed")
  RoadTileWork(action: blockedRoadTile, reason: "road support has changed")

proc nextRoadPlankApproach*(tile: RoadMaterialTile; actor: Feet; prior: RoadPlankApproach;
    observed: proc(cell: TerrainCell): string): Option[RoadPlankApproach] =
  ## Keep the side order within each floor and rank the next floor from the actor's current position.
  var cursor = prior
  let floors = tile.roadPlankFloors()
  if cursor.floor notin 0..floors.len or cursor.side notin 0..cursor.positions.len: return
  while cursor.side >= cursor.positions.len:
    if cursor.floor >= floors.len: return
    let feetY = floors[cursor.floor]
    inc cursor.floor
    cursor.side = 0
    cursor.positions.setLen(0)
    for (x, y, z) in sideAccessStances((tile.x, feetY, tile.z), actor, furniture, observed):
      cursor.positions.add BlockPosition(x: x, y: y, z: z)
  cursor.position = cursor.positions[cursor.side]
  inc cursor.side
  some(cursor)

proc matchesRoadPlank*(tile: RoadMaterialTile; cells: openArray[SavedRoadTile]): bool =
  ## Match the exact original block, height and lane cell in the retained road.
  if tile.sharedStep or not tile.`block`.endsWith("_planks"): return false
  for cell in cells:
    if (cell.x, cell.y, cell.z, cell.`block`) == (tile.x, tile.y, tile.z, tile.`block`) and
        not cell.double.get(false): return true

proc roadPlankAdmission*(tile: RoadMaterialTile; observed: RoadTileObservation;
    matches, protected: bool): Option[string] =
  ## Refuse a changed route, protected column or supporting terrain before issuing a placement.
  if not matches: return some("the plank no longer matches the retained road tile")
  if protected: return some("road now intersects a protected building or farm")
  let work = roadTileWork(tile, observed)
  if work.action != layRoadPlanks:
    return some(if work.reason.len > 0: work.reason else: "the road tile changed before placement")

proc roadPlankEdit*(tile: RoadMaterialTile; road, destination, original: string; before: int): RoadPlankEdit =
  ## Retain the exact cell, ordinary count and replacement block before the vanilla use.
  RoadPlankEdit(kind: "lay road plank", road: road, destination: destination, material: tile.`block`,
    x: tile.x, y: tile.y, z: tile.z, original: original, before: before)

proc settleRoadPlank*(edit: RoadPlankEdit; observed: string; carried: Option[int]): RoadPlankSettlement =
  ## Require an observed placed plank and one ordinary debit, or allow retry after a settled no-op.
  if carried.isSome:
    const Air = ["air", "cave_air", "void_air"]
    let unchanged = observed.len > 0 and (observed == edit.original or (observed in Air and edit.original in Air))
    let actual = if unchanged: "air" elif observed == edit.material: observed else: ""
    case workstationPlacement(edit.material, actual, edit.before, carried.get())
    of wpConfirmed: return RoadPlankSettlement(placed: true)
    of wpUnchanged: return RoadPlankSettlement(retry: true)
    of wpUnknown: discard
  RoadPlankSettlement(problem: some("the road plank placement or its ordinary debit could not be confirmed"))

proc roadSlabWork*(material: string, shortfall: int): Option[RoadSlabWork] =
  ## Plan only the slabs left after ordinary withdrawal, using this road's retained timber receipts.
  if shortfall <= 0: return
  let planks = if material.endsWith("_slab"): material[0..^6] & "_planks" else: material
  let log = if planks.endsWith("_planks"): planks[0..^8] & "_log" else: planks
  let timber = RoadTimber(planks: planks, ingredient: log, field: "slabPlanks", logField: "slabLogs")
  some(RoadSlabWork(item: material, count: shortfall, timber: timber))

proc prepareRoadSlabSupply*(road: RoadSiteIdentity; supply: Option[MaterialSupply]; wanted: int;
    missing: Option[int]; failure: Option[string]): RoadSlabPreparation =
  ## Admit timber work only for the settled shortfall in this road's original slab supply.
  if supply.isNone or supply.get().item != road.material:
    return RoadSlabPreparation(problem: some("the retained road slab supply changed"))
  let stock = materialStockReceipt(road.material, missing, failure)
  result = RoadSlabPreparation(road: road, supply: supply.get(), wanted: wanted)
  case stock.state
  of materialStockUnavailable:
    result.problem = some(stock.problem.get("cannot confirm the ordinary road slab supply"))
  of materialStockShort:
    result.work = roadSlabWork(road.material, stock.remaining)
  of materialStockReady: discard

proc roadSlabTimberStep*(work: RoadSlabWork; recipe: Option[MaterialRecipeWork];
    failure: Option[string]): RoadSlabTimberStep =
  ## Pass the exact observed plank units to the original timber receipts.
  if recipe.isNone:
    return RoadSlabTimberStep(problem: some(failure.get("cannot inspect the road slab recipe")))
  let chosen = recipe.get()
  if chosen.item != work.item or chosen.ingredient != work.timber.planks or chosen.count != work.count or
      chosen.units <= 0:
    return RoadSlabTimberStep(problem: some("the observed recipe no longer matches the road slab supply"))
  RoadSlabTimberStep(units: chosen.units, timber: some(work.timber))

proc roadSlabHandoff*(plan: RoadSlabPreparation; current: RoadSiteIdentity; supply: Option[MaterialSupply];
    carried, reserved: Option[int]; beforeCraft: bool): RoadSlabHandoff =
  ## Use fresh ordinary stock only for the same road, layout and retained supply.
  if current != plan.road or supply != some(plan.supply):
    return RoadSlabHandoff(problem: some("the retained road slab supply changed"))
  if reserved.isNone or not materialReservationCurrent(some(plan.supply.reserved), reserved.get()):
    return RoadSlabHandoff(problem: some("the road slab reserve changed"))
  let missing = if carried.isSome: materialShortfall(plan.wanted, carried.get(), plan.supply.held) else: none(int)
  let stock = materialStockReceipt(plan.supply.item, missing, none(string))
  case stock.state
  of materialStockUnavailable:
    RoadSlabHandoff(problem: some("cannot confirm the ordinary road slab supply"))
  of materialStockReady: RoadSlabHandoff()
  of materialStockShort:
    if not beforeCraft: return RoadSlabHandoff(problem: stock.problem)
    if plan.work.isNone or plan.work.get().count != stock.remaining:
      return RoadSlabHandoff(problem: some("the ordinary road slab shortfall changed before crafting"))
    RoadSlabHandoff(craft: true)
