## Building geometry for the ordinary house and settlement shell skills.

import
  std/[math, options, strutils, tables],
  ../[request_schedule, terrain_skills],
  ../observations/queries

type
  Footprint* = object of RootObj
    x0*, z0*, x1*, z1*: int

  BuildingPlan* = object of Footprint
    floorY*, height*, doorX*, doorZ*: int
    planks*, door*, log*: string
    material*: Option[string]

  BlueprintCell* = object
    x*, y*, z*: int
    item*: string
    floor*: Option[bool]

  BuildingStand* = object
    x*, z*, h*: int

  HorizontalBounds* = object
    x0*, z0*, x1*, z1*: float64

  BuildingRequest* = object
    kind*, status*, material*: string
    strict*: bool
    anchor*: Option[TerrainCell]

  BuildingApproach* = object
    x*, z*: float64

  BuildingWorkPlan* = object
    purpose*: string
    approach*: Option[BuildingApproach]

  BuildingAdmission* = object
    problem*, requestedKind*: Option[string]

  BuildingWorkOutcome* = object
    state*, blocker*: Option[string]
    announce*, clearStoneSurvey*: bool

  BuildingVolume* = object of Footprint
    y0*, y1*: int

  BuildingEntry* = object
    id*, purpose*, state*: string
    footprint*: BuildingVolume
    entrance*: BlockPosition

  BuildingDoorway* = object
    approach*: Option[BlockPosition]
    inside*: BlockPosition

  HouseDoorPlacement* = object
    lower*, upper*, inside*, outside*: BlockPosition
    existing*: bool

  BuildingShellMode* = enum shellBuild, shellCheck

  BuildingShellJob* = object
    building*: string

  BuildingShellCheckpoint* = object
    phase*, building*: string

  ShellMaterialWork* = object
    shell*, planks*: string
    needed*: int
    timber*, separatePlanks*, needsDoor*: bool

  ShellJoineryWork* = object
    needed*, keep*: int
    useShellSupply*: bool

proc buildingAnchor*(feet: Feet): TerrainCell =
  ## Use the same block column and floor for planning and repeat detection.
  (floor(feet.x).int, ceil(feet.y).int - 1, floor(feet.z).int)

proc repeatsBuilding*(retained, proposed: BuildingRequest): bool =
  ## Adjacent or elevated requests describe their own physical sites.
  retained.status.requestActive and retained.kind == proposed.kind and
    retained.material == proposed.material and retained.strict == proposed.strict and
    retained.anchor.isSome and retained.anchor == proposed.anchor

proc planBuildingWork*(id, kind: string; anchor, actor: Option[BuildingApproach];
    retained: bool): BuildingWorkPlan =
  ## Preserve the retained building site. Only approach a fresh requested site.
  result.purpose =
    if kind == "house": "requested house"
    elif id == "workshop": "communal workshop"
    elif id == "bulk_store": "bulk building-material store"
    else: "shared storage shed"
  if retained or anchor.isNone: return
  let target = anchor.get()
  if actor.isNone:
    result.approach = anchor
    return
  let position = actor.get()
  let (dx, dz) = (target.x - position.x, target.z - position.z)
  if dx * dx + dz * dz > 16: result.approach = anchor

proc admitBuildingWork*(plan: BuildingPlan; material, kind: Option[string];
    requested: bool): BuildingAdmission =
  ## Never switch the retained plan's material after a request has selected it.
  if material.isSome and plan.material.get(plan.planks) != material.get():
    result.problem = some("the existing building plan uses a different material; its placed work was preserved")
  elif requested:
    result.requestedKind = some(kind.get("storage"))

proc finishBuildingWork*(id, state: string; complete: bool; problem: Option[string]): BuildingWorkOutcome =
  ## Save the actual shell and furniture result without advancing unfinished work.
  if complete:
    result.state = some("complete")
    result.announce = state != "complete"
    result.clearStoneSurvey = id == "bulk_store"
  else:
    result.blocker = problem

proc housePlan*(area: Footprint, floorY: int, wood, entrance: string): BuildingPlan =
  ## Lay out the original floor, three wall layers and a centered door.
  Footprint(result) = area
  result.floorY = floorY
  result.height = 3
  result.planks = wood & "_planks"
  result.door = wood & "_door"
  result.log = wood & "_log"
  let
    middleX = floorDiv(area.x0 + area.x1, 2)
    middleZ = floorDiv(area.z0 + area.z1, 2)
  (result.doorX, result.doorZ) = case entrance
    of "west": (area.x0, middleZ)
    of "east": (area.x1, middleZ)
    of "north": (middleX, area.z0)
    of "south": (middleX, area.z1)
    else: raise newException(ValueError, "a house door needs a side of the footprint")

proc inside*(area: Footprint, x, z: int): bool =
  ## Determine whether a cell is strictly inside the walls.
  x > area.x0 and x < area.x1 and z > area.z0 and z < area.z1

proc wallEdge*(area: Footprint, x, z: int): bool =
  ## Distinguish the inclusive wall ring from the interior and outside.
  x in area.x0..area.x1 and z in area.z0..area.z1 and not area.inside(x, z)

proc doorCell*(plan: BuildingPlan, x, y, z: int): bool =
  ## The reserved opening occupies both halves of the door.
  x == plan.doorX and z == plan.doorZ and y in plan.floorY + 1..plan.floorY + 2

proc doorInward*(plan: BuildingPlan): tuple[x, z: int] =
  ## Return the horizontal direction from the edge into the house.
  result.x = if plan.doorX == plan.x0: 1 elif plan.doorX == plan.x1: -1 else: 0
  result.z = if plan.doorZ == plan.z0: 1 elif plan.doorZ == plan.z1: -1 else: 0

proc existingHouseDoor*(lower: string): bool =
  ## Preserve a door already hanging in the opening, including player-chosen materials.
  lower.contains("_door")

proc sameHouseDoor*(plan: BuildingPlan; lower, upper: string): bool =
  ## Require both parts of the exact door material for completion.
  plan.door.len > 0 and lower == plan.door and upper == plan.door

proc houseDoorPlacement*(plan: BuildingPlan; observedLower: string): HouseDoorPlacement =
  ## Keep the original two-block inward and outward waypoints and the saved opening height.
  let inward = plan.doorInward
  HouseDoorPlacement(
    lower: BlockPosition(x: plan.doorX, y: plan.floorY + 1, z: plan.doorZ),
    upper: BlockPosition(x: plan.doorX, y: plan.floorY + 2, z: plan.doorZ),
    inside: BlockPosition(x: plan.doorX + inward.x * 2, y: plan.floorY, z: plan.doorZ + inward.z * 2),
    outside: BlockPosition(x: plan.doorX - inward.x * 2, y: plan.floorY, z: plan.doorZ - inward.z * 2),
    existing: observedLower.existingHouseDoor)

proc buildingEntry*(id, purpose, state: string; plan: BuildingPlan): BuildingEntry =
  ## Derive the original protection and public entrance from the exact chosen shell.
  let inward = plan.doorInward
  result = BuildingEntry(id: id, purpose: purpose, state: state,
    entrance: BlockPosition(x: plan.doorX - inward.x, y: plan.floorY + 1, z: plan.doorZ - inward.z))
  Footprint(result.footprint) = Footprint(plan)
  result.footprint.y0 = plan.floorY
  result.footprint.y1 = plan.floorY + plan.height + 1

proc enterBuilding*(plan: BuildingPlan; entrance: BlockPosition; actor: Feet): BuildingDoorway =
  ## Keep the existing outer waypoint and reflect through the retained door to the inside.
  if not plan.inside(floor(actor.x).int, floor(actor.z).int):
    result.approach = some(entrance)
  result.inside = BlockPosition(x: 2 * plan.doorX - entrance.x, y: plan.floorY + 1,
    z: 2 * plan.doorZ - entrance.z)

proc overlaps*(first, second: HorizontalBounds, margin: float64): bool =
  ## Compare the two recorded footprints using the caller's existing buffer.
  first.x0 <= second.x1 + margin and first.x1 >= second.x0 - margin and
    first.z0 <= second.z1 + margin and first.z1 >= second.z0 - margin

proc shellCells*(plan: BuildingPlan): seq[BlueprintCell] =
  ## Keep floor, walls, and roof in their original bottom-up order.
  let item = "^" & plan.material.get(plan.planks) & "$"
  for x in plan.x0..plan.x1:
    for z in plan.z0..plan.z1:
      result.add BlueprintCell(x: x, y: plan.floorY, z: z, item: item, floor: some(true))
  for y in plan.floorY + 1..plan.floorY + plan.height:
    for x in plan.x0..plan.x1:
      for z in plan.z0..plan.z1:
        if plan.wallEdge(x, z) and not plan.doorCell(x, y, z):
          result.add BlueprintCell(x: x, y: y, z: z, item: item)
  for x in plan.x0..plan.x1:
    for z in plan.z0..plan.z1:
      result.add BlueprintCell(x: x, y: plan.floorY + plan.height + 1, z: z, item: item)

proc blueprintSolid*(blocks: Table[TerrainCell, string], cell: TerrainCell): bool =
  ## Match the actual sparse site behavior of the placement adapter.
  let name = blocks.getOrDefault(cell)
  name != "" and not name.passableBody

proc shellStands*(survey: ObservedBox, plan: BuildingPlan): seq[BuildingStand] =
  ## Enumerate the original ground and owned-pillar positions around the shell.
  for h in 0..2:
    for x in plan.x0 - 1..plan.x1 + 1:
      for z in plan.z0 - 1..plan.z1 + 1:
        if plan.wallEdge(x, z) or not survey.blocks.blueprintSolid((x, plan.floorY, z)): continue
        var free = true
        for y in plan.floorY + 1..plan.floorY + 2 + h:
          if survey.blocks.blueprintSolid((x, y, z)) and not (y <= plan.floorY + h and
              survey.blocks.getOrDefault((x, y, z)) == "dirt"):
            free = false
            break
        if free: result.add BuildingStand(x: x, z: z, h: h)

proc missingShellBlocks*(survey: ObservedBox, plan: BuildingPlan): int =
  ## Count physical gaps without treating an existing solid block as a placement.
  for cell in plan.shellCells:
    if not survey.blocks.blueprintSolid((cell.x, cell.y, cell.z)): inc result

proc naturalFloor*(name: string): bool =
  ## Identify the ground types already supported by the settlement survey.
  name in ["grass_block", "dirt", "stone", "sand", "gravel", "podzol", "snow_block"]

proc shellComplete*(survey: ObservedBox, plan: BuildingPlan): bool =
  ## Confirm the physical shell, accepted material and both observed door halves.
  let material = plan.material.get(plan.planks)
  for cell in plan.shellCells:
    let actual = survey.blocks.getOrDefault((cell.x, cell.y, cell.z))
    if actual == "": return false
    if cell.floor.get(false):
      if not actual.naturalFloor: return false
    elif actual != material: return false
  sameHouseDoor(plan,
    survey.blocks.getOrDefault((plan.doorX, plan.floorY + 1, plan.doorZ)),
    survey.blocks.getOrDefault((plan.doorX, plan.floorY + 2, plan.doorZ)))

proc buildingShellMode*(state: string): BuildingShellMode =
  ## A retained shell or complete building must be checked without rebuilding it.
  if state in ["shell", "complete"]: shellCheck else: shellBuild

proc stageBuildingShell*(id, state: string): Option[BuildingShellJob] =
  ## Record work only after the actor reached the original reserved building.
  if id != "" and state.buildingShellMode == shellBuild:
    result = some(BuildingShellJob(building: id))

proc buildingShellDoorSupply*(observed: string, hasSupply: bool): bool =
  ## Keep the ordinary material receipt when the lower door half still needs placement.
  hasSupply and not observed.endsWith("_door")

proc finishBuildingShell*(id, state: string, plan: BuildingPlan,
    observed: ObservedBox): Option[BuildingShellCheckpoint] =
  ## Release material staging only after a fresh read of the exact shell and door.
  if id != "" and state == "building" and observed.shellComplete(plan):
    result = some(BuildingShellCheckpoint(phase: "building shell finished", building: id))

proc shellMaterialWork*(observed: ObservedBox, plan: BuildingPlan): ShellMaterialWork =
  ## Retain the actual shell material and read the planned lower door cell.
  let material = plan.material.get(plan.planks)
  let timber = material.endsWith("_planks")
  let door = observed.blocks.getOrDefault((plan.doorX, plan.floorY + 1, plan.doorZ))
  ShellMaterialWork(shell: material, planks: plan.planks, needed: observed.missingShellBlocks(plan),
    timber: timber, separatePlanks: timber and material != plan.planks,
    needsDoor: buildingShellDoorSupply(door, true))

proc shellJoineryWork*(shell: ShellMaterialWork; doorUnits, dirt: int): ShellJoineryWork =
  ## Preserve ordinary planks needed for both the shell and its original scaffold.
  result.useShellSupply = shell.shell == shell.planks
  let retained = if result.useShellSupply: shell.needed else: 0
  let scaffold = if dirt < 3: 3 else: 0
  result.keep = retained + scaffold
  result.needed = result.keep + doorUnits
