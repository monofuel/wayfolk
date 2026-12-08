## Rank usable vanilla chest placements around an already observed room.

import
  std/[algorithm, math, options, sets, strutils, tables],
  ../[crafting_skills, placement_skills, terrain_skills],
  ../structure_skills/survey,
  ./furnishing

type
  ChestCell* = object
    x*, y*, z*: int

  ChestCandidate* = object
    cells*: seq[ChestCell]
    stand*: Feet
    score: float64

  PlannedChestCell* = object
    x*, y*, z*: int
    stand*: Feet

  FarmBed* = object
    x0*, x1*, z0*, z1*, floorY*: int

  ChestRoom* = object
    blocks*: Table[TerrainCell, string]
    anchor*: Feet
    roads*, entrances*: seq[TerrainCell]
    farms*: seq[FarmBed]

  ChestSurvey* = object
    candidates*: seq[ChestCandidate]
    missingTable*: bool

  CapacityChestStand* = tuple[x, y, z: Option[int]]

  CapacityChestPlan* = object
    category*, building*, floor*, overflowFrom*, phase*: string
    x*, y*, z*: Option[int]
    raised*, labelsComplete*: bool
    schema*, target*, beforeTotal*, beforeOrdinary*, attempts*: Option[int]
    stand*: CapacityChestStand

  CapacitySiteChange* = enum
    capacitySiteUnchanged, capacitySiteRetry, capacitySiteRelease, capacitySiteCooldown

const
  Directions = [(1, 0), (0, 1), (-1, 0), (0, -1)]
  StorageSiteAttempts = 3

proc requestedChestDeficit*(requested, placed, initial, carried: int): int =
  ## Acquire the remaining ordinary parts, leaving the actor's baseline intact.
  max(0, requested - placed - max(0, carried - initial))

proc requestedChestPlacement*(blockName: string, empty: bool, slots, index: int,
    before, carried: int64): WorkstationPlacement =
  ## A physical single or joined chest and its ordinary debit confirm one cell.
  let resultState = workstationPlacement("chest", blockName, before, carried)
  let expectedSlots = if index mod 2 == 0: 54 else: 27
  if resultState == wpConfirmed and (not empty or slots != expectedSlots): wpUnknown
  else: resultState

proc capacityChestFloor*(target, total, ordinary: int; reserved = 0; currentReserve = 0): int =
  ## The furnishing target includes custom stacks, which cannot cover ordinary holds.
  max(0, target - 1 - (total - ordinary)) + max(0, currentReserve - reserved)

proc capacityChestKey*(plan: CapacityChestPlan): string =
  ## Keep the saved furnishing batch key for this exact expansion cell.
  if plan.x.isNone or plan.y.isNone or plan.z.isNone: return
  "capacity " & plan.category & "@" & $plan.x.get() & "," & $plan.y.get() & "," & $plan.z.get()

proc capacityChestReserve*(reserved, requested, workshop, balancing: int): int =
  ## Exclude the expansion's own chest while keeping other outstanding work.
  max([0, reserved - 1, requested, workshop, balancing])

proc capacityChestCanPlace*(plan: CapacityChestPlan, stock: FixtureStock, reserved, currentReserve: int): string =
  ## The same placement must still have both observed inventory counts.
  if plan.beforeTotal != some(stock.total) or plan.beforeOrdinary != some(stock.ordinary):
    return "the expansion chest inventory changed before placement"
  if currentReserve > reserved:
    return "another chest reservation changed"

proc capacityChestStarted*(plan: var CapacityChestPlan, stand: CapacityChestStand, stock: FixtureStock): bool =
  ## The action can only start with the original planned chest and fresh counts.
  if plan.phase != "planned" or plan.target.isNone or stock.total < plan.target.get() or stock.ordinary < 1:
    return false
  plan.schema = some(1)
  plan.phase = "placing"
  plan.stand = stand
  plan.beforeTotal = some(stock.total)
  plan.beforeOrdinary = some(stock.ordinary)
  true

proc capacityChestSettled*(plan: var CapacityChestPlan, outcome: WorkstationPlacement): bool =
  ## Confirm a chest or reopen an untouched plan without losing other fields.
  case outcome
  of wpConfirmed:
    plan.phase = "placed"
    plan.attempts = none(int)
  of wpUnchanged:
    plan.phase = "planned"
  of wpUnknown:
    return false
  plan.beforeTotal = none(int)
  plan.beforeOrdinary = none(int)
  true

proc changeCapacitySite*(current, expected: CapacityChestPlan, failedAttempt: bool):
    tuple[change: CapacitySiteChange, attempts: int] =
  ## Release or retry only the same unplaced site, preserving completed or ambiguous placements.
  if current.phase != "planned" or current != expected: return (capacitySiteUnchanged, 0)
  if not failedAttempt: return (capacitySiteRelease, 0)
  let attempts = current.attempts.get(0)
  if attempts >= StorageSiteAttempts - 1: return (capacitySiteCooldown, StorageSiteAttempts)
  (capacitySiteRetry, attempts + 1)

proc capacityChestReceipt*(blockName: string, empty: bool, slots: int,
    beforeTotal, currentTotal: int64, beforeOrdinary: Option[int], currentOrdinary: int): WorkstationPlacement =
  ## A new receipt needs the same single container and both exact inventory deltas.
  let exact = requestedChestPlacement(blockName, empty, slots, 1, beforeTotal, currentTotal)
  if exact == wpConfirmed and (beforeOrdinary.isNone or beforeOrdinary.get() - 1 == currentOrdinary):
    return wpConfirmed
  if blockName.replaceableSite and currentTotal == beforeTotal and
      (beforeOrdinary.isNone or beforeOrdinary.get() == currentOrdinary):
    return wpUnchanged
  wpUnknown

proc availableChestGroup*(selected: openArray[PlannedChestCell], candidate: ChestCandidate,
    requested: int): seq[PlannedChestCell] =
  ## Leave each chosen chest and each verified approach usable after every placement.
  let remaining = requested - selected.len
  if remaining <= 0 or candidate.cells.len != min(2, remaining): return
  let (standX, standZ) = (floor(candidate.stand.x).int, floor(candidate.stand.z).int)
  for chosen in selected:
    if abs(standX - chosen.x) + abs(standZ - chosen.z) <= 1: return
    let (oldX, oldZ) = (floor(chosen.stand.x).int, floor(chosen.stand.z).int)
    for cell in candidate.cells:
      if abs(cell.x - chosen.x) + abs(cell.z - chosen.z) <= 1 or (cell.x == oldX and cell.z == oldZ):
        return
  for cell in candidate.cells:
    result.add PlannedChestCell(x: cell.x, y: cell.y, z: cell.z, stand: candidate.stand)

proc usableFloor(name: string): bool =
  ## The existing layout requires a full block under chest and player cells.
  name.len > 0 and not name.passableBody and not name.endsWith("_slab") and not name.endsWith("_stairs")

proc squaredDistance(x, z: int, point: Feet): float64 =
  ## Keep the accepted position, including where in its cell the player stood.
  let dx = x.float + 0.5 - point.x
  let dz = z.float + 0.5 - point.z
  dx * dx + dz * dz

proc chestSites*(room: ChestRoom, count: int, nearTable: bool, eyeHeight, reach: float64): ChestSurvey =
  ## Plan chest groups with headroom, conserved access and actual placement rays.
  let (x0, y, z0) = (floor(room.anchor.x).int, floor(room.anchor.y).int, floor(room.anchor.z).int)
  var reference = room.anchor
  if nearTable:
    var best = Inf
    for x in x0 - 4..x0 + 4:
      for z in z0 - 4..z0 + 4:
        let score = squaredDistance(x, z, room.anchor)
        if score < best and room.blocks.getOrDefault((x, y, z)) == "crafting_table":
          best = score
          reference = Feet(x: x.float + 0.5, y: y.float, z: z.float + 0.5)
    if best == Inf: return ChestSurvey(missingTable: true)
  var protected: HashSet[(int, int)]
  for (x, floorY, z) in room.roads:
    if abs(floorY + 1 - y) <= 1: protected.incl (x, z)
  for (x, doorY, z) in room.entrances:
    if abs(doorY - y) <= 1:
      for dx in -1..1:
        for dz in -1..1:
          protected.incl (x + dx, z + dz)
  for farm in room.farms:
    if farm.floorY + 1 != y: continue
    for x in max(farm.x0, x0 - 4)..min(farm.x1, x0 + 5):
      for z in max(farm.z0, z0 - 4)..min(farm.z1, z0 + 5):
        protected.incl (x, z)
  proc empty(x, height, z: int): bool =
    ## Air is sparse inside the successfully scanned room.
    room.blocks.getOrDefault((x, height, z)) in ["", "air"]
  proc safe(x, z: int): bool =
    ## Check the chest cell, lid and vanilla neighbours before planning.
    if (x, z) in protected or not empty(x, y, z) or not empty(x, y + 1, z) or
        squaredDistance(x, z, room.anchor) < 2.25 or
        not room.blocks.getOrDefault((x, y - 1, z)).usableFloor: return false
    for (dx, dz) in Directions:
      if room.blocks.getOrDefault((x + dx, y, z + dz)) in ["chest", "trapped_chest", "water", "lava"]:
        return false
    true
  proc solid(cell: TerrainCell): bool =
    ## Match the shared placement ray's sparse site solidity.
    let name = room.blocks.getOrDefault(cell)
    name != "" and not name.passableBody
  proc discover(paired: bool): seq[ChestCandidate] =
    for x in x0 - 4..x0 + 4:
      for z in z0 - 4..z0 + 4:
        for i in 0..1:
          let (dx, dz) = Directions[i]
          if not safe(x, z) or (paired and not safe(x + dx, z + dz)): continue
          for face in [1, -1]:
            let
              sx = x.float + 0.5 + (if paired: dx.float * 0.5 else: 0.0) - (dz * face * 2).float
              sz = z.float + 0.5 + (if paired: dz.float * 0.5 else: 0.0) + (dx * face * 2).float
              fx = floor(sx).int
              fz = floor(sz).int
              eye = [sx, y.float + eyeHeight, sz]
            if not room.blocks.getOrDefault((fx, y - 1, fz)).usableFloor or
                not empty(fx, y, fz) or not empty(fx, y + 1, fz) or
                placementFace(solid, eye, (x, y, z), reach, 0, visible = true, belowOnly = true).isNone or
                (paired and placementFace(solid, eye, (x + dx, y, z + dz), reach, 0,
                  visible = true, belowOnly = true).isNone): continue
            var candidate = ChestCandidate(cells: @[ChestCell(x: x, y: y, z: z)],
              stand: Feet(x: sx, y: y.float, z: sz), score: squaredDistance(x, z, reference))
            if paired: candidate.cells.add ChestCell(x: x + dx, y: y, z: z + dz)
            result.add candidate
    result.sort(proc(a, b: ChestCandidate): int = cmp(a.score, b.score))
  if count > 1: result.candidates = discover(true)
  if count mod 2 == 1: result.candidates.add discover(false)
