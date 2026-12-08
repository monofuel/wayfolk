## Retain a bounded material trip across interruption and recorded travel.

import
  ../terrain_skills,
  ./ore_kinds

type
  ResourceWorkStep* = object
    item*: string
    count*: int64
    patterns*: seq[string]

  ResourceTripState* = object
    exists*, returned*, exhausted*, finishing*, sameJob*: bool

  ResourceTripAction* = enum
    continueSearch, finishRecordedReturn, returnExhausted, returnToOrigin, reenterFrontier

  ResourceTravelLeg* = enum
    parkTrip, resumeTrip, returnMaterials

const
  ResourceBatchSize = 8'i64
  ReturnHeightTolerance = 0.2
  SourceReentryDistanceSquared = 1.0
  CutStanceDistanceSquared = 0.01

proc resourceWorkStep*(item: string, requested: int64, previous = 0'i64): ResourceWorkStep =
  ## Extend the same material target by an ordinary bounded batch.
  ResourceWorkStep(item: item, count: previous + min(ResourceBatchSize, requested), patterns: resourcePatterns(item))

proc resourceTripAction*(state: ResourceTripState): ResourceTripAction =
  ## Resume only the action warranted by the previous return and active job.
  if not state.exists: return continueSearch
  if state.returned and state.finishing: return finishRecordedReturn
  if state.exhausted: return returnExhausted
  if not state.returned or state.sameJob: return returnToOrigin
  reenterFrontier

proc permitsResourceTravel*(state: ResourceTripState, leg: ResourceTravelLeg): bool =
  ## Keep a parked search, its re-entry and the final material return distinct.
  case leg
  of parkTrip: state.exists
  of resumeTrip: state.exists and state.returned and not state.exhausted and not state.finishing
  of returnMaterials: state.finishing and not state.exists

proc withinResourcePosition(feet, target: Feet, distanceSquared: float): bool =
  ## Compare the recorded horizontal and vertical positions without issuing movement.
  let
    dx = feet.x - target.x
    dz = feet.z - target.z
  abs(feet.y - target.y) <= ReturnHeightTolerance and dx * dx + dz * dz <= distanceSquared

proc resourcePositionNear*(feet, target: Feet, radius: float): bool =
  ## Compare an observed position with the supplied return radius.
  withinResourcePosition(feet, target, radius * radius)

proc resourceApproachReached*(feet, target: Feet, precise: bool): bool =
  ## Retain the original source-return and exact-cut stance tolerances.
  let distanceSquared = if precise: CutStanceDistanceSquared else: SourceReentryDistanceSquared
  withinResourcePosition(feet, target, distanceSquared)

proc resourceSourceReentry*(returning: bool, harvested, requested: int,
    feet, source: Feet): bool =
  ## Do not interrupt a return or re-enter after collecting the requested count.
  not returning and harvested < requested and not resourceApproachReached(feet, source, false)
