## Retain a bounded material trip across interruption and recorded travel.

import
  ../terrain_skills

type
  ResourceTripState* = object
    exists*, returned*, exhausted*, finishing*, sameJob*: bool

  ResourceTripAction* = enum
    continueSearch, finishRecordedReturn, returnExhausted, returnToOrigin, reenterFrontier

  ResourceTravelLeg* = enum
    parkTrip, resumeTrip, returnMaterials

const ReturnHeightTolerance = 0.2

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

proc resourcePositionNear*(feet, target: Feet, radius: float): bool =
  ## Compare the recorded horizontal and vertical positions without issuing movement.
  let
    dx = feet.x - target.x
    dz = feet.z - target.z
  abs(feet.y - target.y) <= ReturnHeightTolerance and dx * dx + dz * dz <= radius * radius

proc resourceSourceReentry*(returning: bool, harvested, requested: int,
    feet, source: Feet): bool =
  ## Do not interrupt a return or re-enter after collecting the requested count.
  not returning and harvested < requested and not resourcePositionNear(feet, source, 1)
