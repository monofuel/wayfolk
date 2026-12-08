## Geometry and exact placement decisions for observed Nether portals.

import
  std/[math, options, sets, tables],
  ../[crafting_skills, placement_skills, terrain_skills],
  ./[building, survey]

type
  PortalPoint* = object
    x*, y*, z*: int

  PortalPendingPlacement* = object
    kind*: string
    id*, index*, before*: int
    cell*: Option[PortalPoint]

  PortalPlacementRead* = object
    cell*: Option[PortalPoint]
    settled*: bool
    problem*: Option[string]

  PortalFootprint* = object of Footprint
    y0*, y1*: int

  PortalPlan* = object
    x*, y*, z*: int
    footprint*: PortalFootprint
    cells*: seq[BlueprintCell]

  PortalFrame* = object
    x*, y*, z*: int
    axis*: string

  PortalArrival* = object
    frame*: Option[PortalFrame]
    reason*: string

  PortalPose* = object
    x*, y*, z*: float64

  PortalConstruction* = object
    bounds*: PortalFootprint
    frame*: seq[PortalPoint]
    opening*: PortalFrame
    approach*, aim*: PortalPose
    ignition*: PortalPoint

  PortalConstructionCheck* = object
    lit*: bool
    issue*: string

  PortalConstructionOwner* = object
    id*: int
    buildingId*: string
    bottom*: PortalPoint

  AcceptedPortalOwner* = object
    id*: int
    status*: string
    actor*, recipient*, sender*: Option[string]
    exact*: bool
    target*: Option[PortalPose]

  PortalRunRequest* = object
    owner*: AcceptedPortalOwner
    frame*: Option[PortalConstructionOwner]
    framed*, lit*: bool

  PortalRunAction* = enum
    runResolve = "resolveTransfer"
    runReserve = "reserve"
    runSupply = "supply"
    runFrame = "frame"
    runLight = "light"
    runApproach = "approach"
    runVerify = "verify"
    runRegister = "register"

  PortalRunStep* = object
    ordinal*: int
    action*: Option[PortalRunAction]
    approach*: Option[PortalPose]
    problem*, notice*: Option[string]
    done*: bool

  PortalFrameStep* = object
    approaches*: seq[PortalPose]
    baseY*, lift*: int
    bounds*: PortalFootprint

  PortalScaffoldRead* = object
    cell*: Option[PortalPoint]
    clear*: bool

  PortalScaffoldOutcome* = object
    collect*, placed*: bool
    problem*: Option[string]

  PortalFrameApproach* = object
    side*: int
    position*: Option[PortalPose]
    collect*: bool
    problem*: Option[string]

  PortalFrameCheckpoint* = object
    phase*: string
    cell*: int

  PortalFrameAdmission* = object
    step*: Option[PortalFrameStep]
    checkpoint*: PortalFrameCheckpoint

  PortalFrameOutcome* = object
    placed*: bool
    retry*: Option[int]
    problem*: Option[string]

  PortalSiteSearch* = object
    origin*: PortalPose
    range*, x0*, x1*, z0*, z1*: int

  PortalSiteSelection* = object
    ground*: PortalPoint
    search*: Option[PortalSiteSearch]

  PortalSettlementEntry* = object
    id*, purpose*, state*: string
    footprint*: PortalFootprint
    entrance*: PortalPoint
    portalRequest*: int

  PortalSiteReservation* = object
    plan*: PortalPlan
    entry*: PortalSettlementEntry

  PortalPlacementReceipt* = object
    settled*: bool
    used*: Option[int]
    problem*: Option[string]

const PortalPlacementKind = "portal placement"

proc portalPoint(frame: PortalFrame, u, v: int): TerrainCell =
  ## Convert an aperture-relative coordinate into an actual world position.
  if frame.axis == "x": (frame.x + u, frame.y + v, frame.z)
  else: (frame.x, frame.y + v, frame.z + u)

iterator aperture(frame: PortalFrame): TerrainCell =
  ## The opening is exactly two blocks wide and three tall on either axis.
  for u in 0..1:
    for v in 0..2:
      yield frame.portalPoint(u, v)

proc constructionOpening(bottom: TerrainCell): PortalFrame =
  ## New structures keep the original X-axis orientation and bottom-left origin.
  PortalFrame(x: bottom.x + 1, y: bottom.y + 1, z: bottom.z, axis: "x")

proc portalTargetCell*(point: PortalPose): TerrainCell =
  ## Match the same world block when the request names a fractional position.
  (floor(point.x).int, floor(point.y).int, floor(point.z).int)

proc portalTargetMatches*(frame: PortalFrame, point: TerrainCell): bool =
  ## Include the aperture and its adjacent frame on the same plane.
  let (x, y, z) = point
  if y notin frame.y - 1..frame.y + 3: return false
  if frame.axis == "x": z == frame.z and x in frame.x - 1..frame.x + 2
  else: x == frame.x and z in frame.z - 1..frame.z + 2

proc portalDiscoveryBounds*(target: TerrainCell): PortalFootprint =
  ## A two-by-three opening and its frame fit on either axis within these offsets.
  let (x, y, z) = target
  PortalFootprint(x0: x - 3, x1: x + 3, y0: y - 4, y1: y + 4, z0: z - 3, z1: z + 3)

proc portalConstruction*(bottom: TerrainCell): PortalConstruction =
  ## Derive the confirmed frame, exact survey, approach, and ignition ray together.
  let frame = bottom.constructionOpening
  result.opening = frame
  result.bounds = PortalFootprint(x0: bottom.x, y0: bottom.y, z0: bottom.z,
    x1: bottom.x + 3, y1: bottom.y + 4, z1: bottom.z)
  for v in -1..3:
    for u in -1..2:
      if v in [-1, 3] or u in [-1, 2]:
        let (x, y, z) = frame.portalPoint(u, v)
        result.frame.add PortalPoint(x: x, y: y, z: z)
  let (x, y, z) = frame.portalPoint(0, -1)
  result.ignition = PortalPoint(x: x, y: y, z: z)
  result.approach = PortalPose(x: x.float64 + 0.5, y: y.float64, z: z.float64 - 1.5)
  result.aim = PortalPose(x: x.float64 + 0.5, y: y.float64 + 0.99, z: z.float64 + 0.5)

proc nextPortalRunStep*(prior, latest: Option[PortalRunRequest]; previous: int;
    successful: bool; problem, notice: Option[string]; dimension: string): PortalRunStep =
  ## Advance only the same accepted work and carry forward its physical result and original notice.
  if previous notin 0..ord(high(PortalRunAction)) + 1:
    return PortalRunStep(problem: some("the portal construction step is unavailable"))
  if previous == 0 and dimension != "minecraft:overworld":
    return PortalRunStep(problem: some(problem.get("portal construction needs the known Overworld worksite")))
  if not successful:
    let failure = if previous == ord(runApproach) + 1:
      some("the lit portal still needs a verified safe approach")
    else: problem
    let carriedNotice = if previous == ord(runSupply) + 1: notice else: none(string)
    return PortalRunStep(problem: failure, notice: carriedNotice)
  if prior.isNone or latest.isNone or prior.get().owner != latest.get().owner:
    return PortalRunStep(problem: some("the portal construction has no matching accepted request"))
  let current = latest.get()
  if prior.get().frame != current.frame:
    return PortalRunStep(problem: some("the accepted portal frame changed during construction"))
  if previous >= ord(runReserve) + 1 and current.frame.isNone:
    return PortalRunStep(problem: some("the retained portal site is unavailable"))
  if previous >= ord(runLight) + 1 and not (current.framed and current.lit):
    return PortalRunStep(problem: some("the confirmed portal no longer matches its settlement reservation"))
  if previous == ord(high(PortalRunAction)) + 1:
    return PortalRunStep(done: true)
  let action = PortalRunAction(previous)
  result = PortalRunStep(action: some(action), ordinal: previous + 1)
  if action == runApproach:
    let bottom = current.frame.get().bottom
    result.approach = some(portalConstruction((bottom.x, bottom.y, bottom.z)).approach)

proc portalAir*(name: string): bool =
  ## Recognize the ordinary empty block states in a portal opening.
  name in ["", "air", "cave_air", "void_air"]

proc checkPortalConstruction*(bottom: TerrainCell, placed: HashSet[TerrainCell],
    observed: Table[TerrainCell, string]): PortalConstructionCheck =
  ## Require every recorded construction debit and classify the latest visible opening.
  for point in bottom.portalConstruction.frame:
    let cell = (point.x, point.y, point.z)
    if cell notin placed or observed.getOrDefault(cell) != "obsidian":
      result.issue = "the confirmed portal frame changed; preserving the site instead of rebuilding an edit"
      return
  var air, lit = 0
  for cell in bottom.constructionOpening.aperture:
    let name = observed.getOrDefault(cell)
    if name.portalAir: inc air
    elif name == "nether_portal": inc lit
  result.lit = lit == 6
  if not result.lit and air != 6:
    result.issue = "the portal opening changed; leaving it untouched"

proc portalFramedReceipt*(owner, current: Option[PortalConstructionOwner]; placed: HashSet[TerrainCell];
    used: Option[int]; observed: Option[Table[TerrainCell, string]]): PortalConstructionCheck =
  ## Finish only the same accepted frame, with observed blocks and exact placement debits.
  if owner.isNone or owner != current:
    return PortalConstructionCheck(issue: "the confirmed portal no longer matches the accepted request")
  if observed.isNone:
    return PortalConstructionCheck(issue: "the portal frame observation is unavailable")
  let point = owner.get().bottom
  let bottom = (point.x, point.y, point.z)
  result = checkPortalConstruction(bottom, placed, observed.get())
  if result.issue.len == 0 and (used != some(placed.len) or placed.len != bottom.portalConstruction.frame.len):
    result.issue = "the portal frame's ordinary obsidian debits are unconfirmed"

proc portalCover*(name: string): bool =
  ## Restrict site clearing to air and the existing removable thin vegetation.
  name.portalAir or name.replaceableSite

proc portalFrameCellIssue*(placed: bool, name: string): string =
  ## Respect confirmed edits and only propose placing in actual removable cover.
  if placed and name != "obsidian": return "a confirmed portal block changed; preserving the edit"
  if not placed and (name == "" or not name.portalCover):
    return "the portal site became occupied before placement"

proc portalFrameStep*(bottom, cell: TerrainCell): PortalFrameStep =
  ## Approach the same visible frame cell from both sides, with the minimum lift.
  for offset in [-1.5, 2.5]:
    result.approaches.add PortalPose(x: cell.x.float64 + 0.5, y: bottom.y.float64,
      z: bottom.z.float64 + offset)
  result.lift = max(0, cell.y - bottom.y - 1)
  result.baseY = bottom.y
  result.bounds = PortalFootprint(x0: cell.x - 2, y0: cell.y - 1, z0: cell.z - 2,
    x1: cell.x + 2, y1: cell.y + 2, z1: cell.z + 2)

proc nextPortalScaffoldRead*(baseY, lift: int; feet: PortalPose;
    previous: Option[PortalPoint]; observed: Option[string]): PortalScaffoldRead =
  ## Inspect the approached column bottom-up and stop on the first unknown or obstruction.
  if lift == 0: return PortalScaffoldRead(clear: true)
  var y = baseY
  if previous.isSome:
    if observed.isNone or not observed.get().portalCover: return
    y = previous.get().y + 1
  if y > baseY + lift + 2: return PortalScaffoldRead(clear: true)
  let column = feet.portalTargetCell
  result.cell = some(PortalPoint(x: column.x, y: y, z: column.z))

proc portalScaffoldOutcome*(lift: int; recovered, placed: bool;
    problem: Option[string]): PortalScaffoldOutcome =
  ## Resolve scaffold custody before proceeding to the next side or frame cell.
  if not recovered:
    return PortalScaffoldOutcome(problem: some("the owned portal scaffold still needs recovery"))
  PortalScaffoldOutcome(collect: lift > 0, placed: placed,
    problem: if placed: none(string) else: problem)

proc nextPortalFrameApproach*(approaches: openArray[PortalPose]; lift, previous: int;
    recovered: Option[bool]; placed: bool; problem: Option[string]): PortalFrameApproach =
  ## Settle attempted scaffold work before advancing to the alternate approach or accepting placement.
  if recovered.isSome:
    let outcome = portalScaffoldOutcome(lift, recovered.get(), placed, problem)
    result.collect = outcome.collect
    result.problem = outcome.problem
    if outcome.placed or outcome.problem.isSome: return
  if previous < 0 or previous >= approaches.len:
    result.problem = some("cannot reach a safe visible face for the portal frame")
  else:
    result.side = previous + 1
    result.position = some(approaches[previous])

proc portalFrameAdmission*(bottom, cell: TerrainCell; index: int; placed: bool;
    observed, failure: Option[string]): tuple[work: Option[PortalFrameAdmission], problem: string] =
  ## Keep the exact recorded order while admitting only the observed, unaltered cell.
  if observed.isNone: return (none(PortalFrameAdmission), failure.get("cannot inspect the portal frame cell"))
  let issue = portalFrameCellIssue(placed, observed.get())
  if issue != "": return (none(PortalFrameAdmission), issue)
  let step = if placed: none(PortalFrameStep) else: some(portalFrameStep(bottom, cell))
  (some(PortalFrameAdmission(step: step,
    checkpoint: PortalFrameCheckpoint(phase: "building the requested portal frame", cell: index))), "")

proc portalFrameOutcome*(placed: bool; attempt: int; reason: Option[string]): PortalFrameOutcome =
  ## Only a settled no-op with the ordinary-stack refusal may use the second attempt.
  if placed: return PortalFrameOutcome(placed: true)
  if not ordinaryPlacementNeedsSlotRefresh(placed, reason.get("")):
    return PortalFrameOutcome(problem: reason)
  if attempt < 2: return PortalFrameOutcome(retry: some(attempt + 1))
  PortalFrameOutcome(problem: some("the ordinary obsidian changed before placement"))

proc portalGround*(name: string): bool =
  ## Recognize the supported, non-falling terrain of an ordinary new site.
  name in ["grass_block", "dirt", "stone", "cobblestone", "deepslate", "podzol"]

proc portalFootprint*(site: TerrainCell): PortalFootprint =
  ## Reserve the original area for the frame, its approaches and overhead room.
  PortalFootprint(x0: site.x - 2, x1: site.x + 5, y0: site.y, y1: site.y + 6,
    z0: site.z - 3, z1: site.z + 3)

proc portalSiteSelection*(target: PortalPose, exact: bool): PortalSiteSelection =
  ## Keep the accepted location and the original neighboring-site search policy.
  result.ground = PortalPoint(x: floor(target.x).int, y: floor(target.y).int - 1, z: floor(target.z).int)
  if not exact:
    let relative = portalFootprint((0, 0, 0))
    result.search = some(PortalSiteSearch(origin: target, range: 48,
      x0: relative.x0, x1: relative.x1, z0: relative.z0, z1: relative.z1))

proc portalPlan*(site: TerrainCell, observed: Table[TerrainCell, string]): Option[PortalPlan] =
  ## Verify the whole scanned site and return the full fourteen-block frame.
  let footprint = portalFootprint(site)
  for x in footprint.x0..footprint.x1:
    for z in footprint.z0..footprint.z1:
      if not observed.getOrDefault((x, site.y, z)).portalGround: return
      for y in site.y + 1..footprint.y1:
        if not observed.getOrDefault((x, y, z)).portalCover: return
  var plan = PortalPlan(x: site.x, y: site.y + 1, z: site.z, footprint: footprint)
  for point in portalConstruction((plan.x, plan.y, plan.z)).frame:
    plan.cells.add BlueprintCell(x: point.x, y: point.y, z: point.z, item: "obsidian")
  some(plan)

proc portalSettlementEntry*(id: int, bottom: TerrainCell): PortalSettlementEntry =
  ## Recover the original owned reservation from the accepted frame origin.
  PortalSettlementEntry(id: "portal_" & $id, purpose: "shared Nether portal", state: "planned",
    footprint: portalFootprint((bottom.x, bottom.y - 1, bottom.z)),
    entrance: PortalPoint(x: bottom.x + 1, y: bottom.y, z: bottom.z - 2), portalRequest: id)

proc portalSiteReservation*(id: int; target: PortalPose; exact: bool; site: TerrainCell;
    observed: Table[TerrainCell, string]): Option[PortalSiteReservation] =
  ## Bind the observed frame and its settlement entry to the same accepted request.
  if exact:
    let ground = portalSiteSelection(target, true).ground
    if site != (ground.x, ground.y, ground.z): return
  let plan = portalPlan(site, observed)
  if plan.isNone: return
  let frame = plan.get()
  some(PortalSiteReservation(plan: frame, entry: portalSettlementEntry(id, (frame.x, frame.y, frame.z))))

proc portalPendingPlacement*(id, index, before: int; cell: PortalPoint): PortalPendingPlacement =
  ## Keep the legacy receipt fields and record the coordinates of newly issued placements.
  PortalPendingPlacement(kind: PortalPlacementKind, id: id, index: index, before: before, cell: some(cell))

proc portalPlacementRead*(pending: PortalPendingPlacement; requestId, jobOwner: Option[int];
    cell: Option[PortalPoint]; placed: bool): PortalPlacementRead =
  ## Admit only the accepted frame cell, including legacy receipts keyed by request and index.
  if pending.kind != PortalPlacementKind or pending.id <= 0 or pending.index <= 0 or
      requestId != some(pending.id) or jobOwner != none(int) and jobOwner != requestId or
      cell.isNone or pending.cell.isSome and pending.cell != cell:
    return PortalPlacementRead(problem: some("the portal placement has no matching accepted request and frame cell"))
  PortalPlacementRead(cell: cell, settled: placed)

proc portalPlacementReceipt*(placed: bool, used: Option[int], observed: string,
    before, carried: int): PortalPlacementReceipt =
  ## Reuse exact ordinary material debit while honoring the original site-cover rule.
  if placed: return PortalPlacementReceipt(settled: true)
  let blockName = if observed.len > 0 and observed.portalCover: "air" else: observed
  case workstationPlacement("obsidian", blockName, before, carried)
  of wpConfirmed:
    if used.isSome: result = PortalPlacementReceipt(settled: true, used: some(used.get() + 1))
  of wpUnchanged: result.settled = true
  of wpUnknown: discard

proc settlePortalPlacement*(read: PortalPlacementRead; cell: Option[PortalPoint];
    used: Option[int]; observed: Option[string]; before: int; carried: Option[int];
    failure: Option[string]): PortalPlacementReceipt =
  ## Apply the measured one-block debit only to the cell inspected for this pending action.
  if read.problem.isSome: return PortalPlacementReceipt(problem: read.problem)
  if cell.isNone or cell != read.cell:
    return PortalPlacementReceipt(problem: some("the accepted portal frame cell changed during observation"))
  if read.settled: return PortalPlacementReceipt(settled: true)
  if observed.isNone or carried.isNone:
    return PortalPlacementReceipt(problem: some(failure.get("portal placement observation unavailable")))
  result = portalPlacementReceipt(false, used, observed.get(), before, carried.get())
  if not result.settled:
    result.problem = some("the portal placement changed before confirmation; retaining its receipt without placing another block")

proc insidePortal*(frame: PortalFrame, at: TerrainCell): bool =
  ## Restrict a portal touch to its own two-by-three opening.
  for cell in frame.aperture:
    if cell == at: return true

proc portalFrameIssue*(frame: PortalFrame, observed: Table[TerrainCell, string]): string =
  ## Verify the lit opening and its actual base, roof and side columns.
  for cell in frame.aperture:
    if observed.getOrDefault(cell) != "nether_portal":
      return "the observed portal is no longer lit"
  for u in 0..1:
    for v in [-1, 3]:
      if observed.getOrDefault(frame.portalPoint(u, v)) != "obsidian":
        return "the observed portal frame changed"
  for u in [-1, 2]:
    for v in 0..2:
      if observed.getOrDefault(frame.portalPoint(u, v)) != "obsidian":
        return "the observed portal side changed"

proc exactObservedPortal*(target: TerrainCell, observed: Table[TerrainCell, string]): PortalArrival =
  ## Require a complete lit frame matching the requested block, on either real axis.
  for cell, blockName in observed:
    if blockName != "nether_portal": continue
    for axis in ["x", "z"]:
      let frame = PortalFrame(x: cell.x, y: cell.y, z: cell.z, axis: axis)
      if not frame.portalTargetMatches(target) or frame.portalFrameIssue(observed) != "": continue
      if result.frame.isSome:
        return PortalArrival(reason: "two lit portals share the requested frame block; specify an opening")
      result.frame = some(frame)

proc arrivalPortal*(cells: openArray[TerrainCell]): PortalArrival =
  ## Describe only a single, fully observed opening with six distinct cells.
  result.reason = "need one fully observed six-cell arrival portal"
  if cells.len != 6: return
  var
    low = cells[0]
    high = cells[0]
    unique: HashSet[TerrainCell]
  for cell in cells:
    unique.incl cell
    low = (min(low.x, cell.x), min(low.y, cell.y), min(low.z, cell.z))
    high = (max(high.x, cell.x), max(high.y, cell.y), max(high.z, cell.z))
  if unique.len != 6 or high.y - low.y != 2: return
  let axis = if high.x - low.x == 1 and high.z == low.z: "x"
    elif high.z - low.z == 1 and high.x == low.x: "z"
    else: ""
  if axis == "":
    result.reason = "the arrival portal orientation is ambiguous"
    return
  result.frame = some(PortalFrame(x: low.x, y: low.y, z: low.z, axis: axis))
  result.reason = ""

proc portalExits*(frame: PortalFrame, observed: ObservedBox): seq[PortalPoint] =
  ## Try actual supported positions on both sides and at both plausible elevations.
  let exits = if frame.axis == "x":
      [(frame.x, frame.z - 1), (frame.x, frame.z + 1), (frame.x + 1, frame.z - 1), (frame.x + 1, frame.z + 1)]
    else:
      [(frame.x - 1, frame.z), (frame.x + 1, frame.z), (frame.x - 1, frame.z + 1), (frame.x + 1, frame.z + 1)]
  for (x, z) in exits:
    for y in [frame.y, frame.y - 1]:
      if observedStanding(observed, (x, y, z), proc(cell: TerrainCell): string =
          observed.blocks.getOrDefault(cell)):
        result.add PortalPoint(x: x, y: y, z: z)
