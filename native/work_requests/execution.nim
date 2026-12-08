## Plan execution metadata for an already accepted request.

import
  std/options,
  ../[request_schedule, work_requests],
  ./building_spec

type
  WorkEntry* = enum
    noWork, recoverFood, runWork

  WorkStart* = object
    entry*: WorkEntry
    resetMineSegment*, returnFromMine*: bool

  WorkOutcome* = object
    status*: string
    reason*: Option[string]
    retryAt*, blockedAt*: Option[int]

  MiningWorkOutcome* = object
    work*: WorkOutcome
    opened*, noProgress*: int

  RequestedBuildingPoint* = object
    x*, y*, z*: float64

  RequestedBuildingAnchor* = object
    x*, y*, z*: float64
    strict*: bool

  RequestedBuildingSpecInput* = object
    text*: string
    target*: Option[RequestedBuildingPoint]

  RequestedBuildingWork* = object
    kind*, buildingId*, roadPhase*: string
    needsSpec*, roadOnly*, strict*: bool
    material*: Option[string]
    anchor*: Option[RequestedBuildingAnchor]
    specInput*: Option[RequestedBuildingSpecInput]

  RequestedBuildingRoad* = object
    phase*, building*: string

  RequestedBuildingAction* = object
    kind*, requestKind*: string
    needsSpec*: bool

  RequestedBuildingOrder* = object
    kind*, locationSource*: string
    target*: RequestedBuildingPoint
    material*: Option[string]
    siteStrict*: bool

  RequestedBuildingOutcome* = object
    work*: WorkOutcome
    phase*: Option[string]
    notice*: string

  RequestedRoadOutcome* = object
    work*: WorkOutcome
    notice*: string

const ConnectingRoad = "connecting road"

proc requestedBuildingAction*(choice: string): Option[RequestedBuildingAction] =
  ## Interpret only the already selected building action, retaining its accepted request kind.
  case choice
  of "build_storage": some(RequestedBuildingAction(kind: "storage", requestKind: "storage_building", needsSpec: true))
  of "build_house": some(RequestedBuildingAction(kind: "house", requestKind: "house_building", needsSpec: true))
  of "build_farm": some(RequestedBuildingAction(kind: "farm", requestKind: "farm_building"))
  else: none(RequestedBuildingAction)

proc requestedBuildingOrder*(action: RequestedBuildingAction; target: RequestTarget;
    locationSource: string; spec: Option[BuildingSpec]): Option[RequestedBuildingOrder] =
  ## Keep the accepted location and explicit material without inventing a house spec for a farm.
  if action.needsSpec and spec.isNone: return
  let constraints = spec.get(BuildingSpec(strict: true))
  let point = RequestedBuildingPoint(x: target.x.float64, y: target.y.float64, z: target.z.float64)
  some(RequestedBuildingOrder(kind: action.requestKind, locationSource: locationSource, target: point,
    material: constraints.material, siteStrict: constraints.strict))

proc acceptedWorkStart*(present: bool, kind, status: string, recoverFoodOnly: bool): WorkStart =
  ## Choose whether to begin work or only settle a held food transfer in idle mode.
  if not present: return
  if recoverFoodOnly: return WorkStart(entry: recoverFood)
  if status in ["done", "parked", "cancelled"]: return
  WorkStart(entry: runWork, resetMineSegment: kind == "mine_ore" and status != "working",
    returnFromMine: kind in ["craft", "iron_pickaxe", "torches", "smelt_iron", "survival", "wood", "pasture", "portal"])

proc acceptedWorkOutcome*(completed: bool, reason: Option[string], tick, retryDelay: int): WorkOutcome =
  ## Record the adapter's actual outcome and retain the job's existing retry interval.
  result.reason = reason
  if completed:
    result.status = "done"
  else:
    result.status = "blocked"
    result.blockedAt = some(tick)
    result.retryAt = some(tick + retryDelay)

proc miningWorkOutcome*(completed: bool, reason: Option[string], tick: int,
    started, observed: MiningAttemptProgress, noProgress: int): MiningWorkOutcome =
  ## Reuse the accepted-work outcome, preserving the mining-specific progress and retry cadence.
  if completed:
    result.work = acceptedWorkOutcome(true, none(string), tick, 0)
  else:
    let retry = miningRetry(started, observed, noProgress)
    result.work = acceptedWorkOutcome(false, reason, tick, retry.delay)
    result.opened = retry.opened
    result.noProgress = retry.noProgress

proc requestedBuildingWork*(kind, buildingId, phase: string, id: int, strict: Option[bool];
    target = none(RequestTarget), material = none(string), sourceText = "",
    locationSource = ""): Option[RequestedBuildingWork] =
  ## Resume the retained building and road without selecting a different site.
  let building = case kind
    of "house_building": "house"
    of "storage_building": "storage"
    of "farm_building": "farm"
    else: return
  let
    prefix = if building == "storage": "store" else: building
    retainedId = if buildingId == "": "requested_" & prefix & "_" & $id else: buildingId
    roadOnly = phase == ConnectingRoad
  var work = RequestedBuildingWork(kind: building, buildingId: retainedId, roadPhase: ConnectingRoad,
    needsSpec: building != "farm" and not roadOnly and strict.isNone, roadOnly: roadOnly,
    strict: strict.get(true), material: material)
  if work.needsSpec:
    work.specInput = some(RequestedBuildingSpecInput(text: sourceText))
  if target.isSome and not roadOnly and building != "farm":
    let point = target.get()
    work.anchor = some(RequestedBuildingAnchor(x: point.x.float64, y: point.y.float64, z: point.z.float64,
      strict: work.strict))
    if work.needsSpec and locationSource == "explicit coordinates":
      work.specInput.get().target = some(RequestedBuildingPoint(x: point.x.float64, y: point.y.float64, z: point.z.float64))
  some(work)

proc requestedBuildingRoad*(work: RequestedBuildingWork; shellReady: bool): Option[RequestedBuildingRoad] =
  ## Continue the retained building's road only after the building is ready or the road phase was already saved.
  if shellReady or work.roadOnly:
    result = some(RequestedBuildingRoad(phase: "connecting the requested " & work.kind, building: work.buildingId))

proc requestedBuildingOutcome*(kind: string, roadFinished: bool, blocker: Option[string],
    endpoint: Option[RequestTarget], tick: int): RequestedBuildingOutcome =
  ## A finished shell or plot does not complete the request by itself.
  if roadFinished and endpoint.isSome:
    let cell = endpoint.get()
    result.work = acceptedWorkOutcome(true, none(string), tick, 600)
    result.phase = some("complete")
    result.notice = "the " & kind & " and its road are ready at " & $cell.x & ", " & $cell.y & ", " & $cell.z & "."
  else:
    let fallback = if roadFinished: "the finished road has no recorded building endpoint"
      else: "the " & kind & " is unfinished"
    let reason = blocker.get(fallback)
    result.work = acceptedWorkOutcome(false, some(reason), tick, 600)
    result.notice = "The " & kind & " request is unfinished: " & reason & ". I'll keep its progress and retry."

proc requestedRoadOutcome*(finished: bool; blocker, purpose: Option[string]; tick: int): RequestedRoadOutcome =
  ## Settle an actual road result using the existing retry cadence and player-facing notice.
  if finished:
    result.work = acceptedWorkOutcome(true, none(string), tick, 600)
    result.notice = "The road to " & purpose.get("the farm") & " is ready."
  else:
    let reason = blocker.get("the road is unfinished")
    result.work = acceptedWorkOutcome(false, some(reason), tick, 600)
    result.notice = "The road is unfinished: " & reason & ". I'll keep its progress and retry."
