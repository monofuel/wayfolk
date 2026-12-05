## Shared exact observations for temporary dirt edits beside trees.

import
  std/[algorithm, math, options],
  ../[crafting_skills, terrain_skills],
  ../mining_skills/observed_block,
  ./planting

type
  ScaffoldReceipt* = enum
    srUnknown = "unknown"
    srUnchanged = "unchanged"
    srBorrowed = "borrowed"
    srPlaced = "placed"
    srRestored = "restored"

  ScaffoldPoint* = object
    cell*: TerrainCell
    blockName*: string

  ScaffoldFooting* = object
    hit*: ScaffoldPoint
    face*: int

  ScaffoldEntry* = object
    key*: string
    height*: int

  ScaffoldDrop* = object
    item*: string
    x*, z*: float64

  DirtEvidence* = enum
    deClear = "clear"
    deLoose = "loose"
    deUnknown = "unknown"

  DirtCutRead* = enum dirtPickupPending, dirtReadyToBreak, dirtCutBlocked

proc dirtUnderfoot*(cut: TerrainCell, actor: Feet): bool =
  ## Soil directly below the actor cannot become their next source block.
  cut.x == floor(actor.x).int and cut.z == floor(actor.z).int and cut.y.float64 < actor.y

proc dirtReturnSupport*(cut: TerrainCell, stand: Feet): bool =
  ## A temporary climb needs to preserve the exact saved return footing.
  cut.x == floor(stand.x).int and cut.z == floor(stand.z).int and cut.y.float64 == stand.y - 1.0

proc dirtStanceReached*(stand, actor: Feet, grounded: bool): bool =
  ## A retained approach counts only when the actor again stands at its current height.
  let (dx, dz) = (stand.x + 0.5 - actor.x, stand.z + 0.5 - actor.z)
  grounded and abs(actor.y - stand.y) < 0.2 and dx * dx + dz * dz < 0.09

proc dirtCutRead*(seen: BreakObservation, expected: string, attempted, protected: bool): DirtCutRead =
  ## Resume pickup from an attempted cut without accepting a changed or protected block.
  if attempted and seen.blockName == "air": dirtPickupPending
  elif not protected and seen.ordinarySoilCut(expected): dirtReadyToBreak
  else: dirtCutBlocked

proc dryScaffoldCell(seen: BreakObservation): bool =
  seen.fluidAdjacent == some(false) and seen.fallingAbove == some(false)

proc scaffoldSupport*(seen: BreakObservation, naturalRoots: bool): bool =
  ## Require observed dry footing in the existing allowed soil family.
  seen.dryScaffoldCell and (if naturalRoots: seen.blockName.rootSoil else: seen.blockName.scaffoldSoil)

proc scaffoldShaftCell*(seen: BreakObservation, offset: int, selectedCrown: bool): bool =
  ## Allow only air or overhead foliage verified as part of the selected tree.
  seen.dryScaffoldCell and (seen.blockName == "air" or (offset >= 2 and selectedCrown))

proc dirtEvidence*(drops: openArray[ScaffoldDrop], complete: bool,
    near: Option[tuple[x, z: float64]]): DirtEvidence =
  ## A real loose item can establish a conflict even if the other drops were truncated.
  for drop in drops:
    if drop.item != "dirt": continue
    if near.isNone: return deLoose
    let
      (x, z) = near.get()
      dx = drop.x - x
      dz = drop.z - z
    if dx * dx + dz * dz <= 9: return deLoose
  if complete: deClear else: deUnknown

proc scaffoldReceipt*(kind, observed: string, before, carried: int64): ScaffoldReceipt =
  ## Credit an exact known dirt edit and leave conflicting observations unresolved.
  case kind
  of "tree soil borrow":
    case observed
    of "air": srBorrowed
    of "dirt": srUnchanged
    else: srUnknown
  of "tree dirt placement", "tree soil return":
    case workstationPlacement("dirt", observed, before, carried)
    of wpConfirmed:
      if kind == "tree dirt placement": srPlaced else: srRestored
    of wpUnchanged: srUnchanged
    of wpUnknown: srUnknown
  else: srUnknown

proc dirtPickupConfirmed*(before, carried: int64): bool =
  ## A single confirmed ordinary cut should add exactly one dirt item.
  before >= 0 and carried > before and carried - before == 1

proc scaffoldFooting*(intent: ScaffoldPoint, aim: ScaffoldFooting, target: TerrainCell,
    expectedSupport: string): bool =
  ## Bind the placement to the original feet cell and the top face of its footing.
  intent.cell == target and intent.blockName == "dirt" and aim.face == 1 and
    aim.hit.cell == (target.x, target.y - 1, target.z) and
    (expectedSupport == "" or aim.hit.blockName == expectedSupport)

proc scaffoldOrder*(entries: var seq[ScaffoldEntry]) =
  ## Clear owned blocks from the highest down, keeping ties deterministic.
  entries.sort(proc(a, b: ScaffoldEntry): int =
    ## Compare the observed height before the retained physical key.
    result = cmp(b.height, a.height)
    if result == 0: result = cmp(a.key, b.key))
