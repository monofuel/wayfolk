## Describe the original accepted work from its confirmed gameplay receipts.

import
  std/options,
  ../remote_wire

type
  RemoteRequestGoal* = object
    skill*: RemoteSkill
    item*, shape*, material*, category*: string
    count*: int
    destination*: Option[string]

  RemoteRequestProgress* = object
    done*: bool
    count*, placed*: int
    needed*: Option[int]
    error*, unsupported*: Option[string]

proc remoteRequestResult*(goal: RemoteRequestGoal; progress: RemoteRequestProgress;
    partial: bool): RemoteResult =
  ## Credit only the original recipe, collected material or placed cells.
  result.skill = some($goal.skill)
  if not partial: result.reason = progress.error
  case goal.skill
  of rsWood, rsCraft, rsMine:
    result.item = some(goal.item)
    result.count = some(progress.count)
    result.destination = some(goal.destination.get(goal.category))
    let quantityMet = if goal.skill == rsMine: progress.count >= goal.count else: progress.count == goal.count
    result.ok = not partial and progress.done and quantityMet
    if not partial and not result.ok and result.reason.isNone:
      case goal.skill
      of rsCraft: result.reason = progress.unsupported
      of rsMine: result.reason = some("the mined drops were not confirmed in storage")
      else: discard
  of rsBuild:
    result.shape = some(goal.shape)
    result.material = some(goal.material)
    result.placed = some(progress.placed)
    result.needed = progress.needed
    result.ok = not partial and progress.done
    if not partial and not result.ok and result.reason.isNone:
      result.reason = some("the structure was not confirmed")
  of rsWalk, rsSay, rsObserve:
    raise newException(ValueError, "this remote skill does not run a saved gameplay request")
