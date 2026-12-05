## Describe the original accepted work from its confirmed gameplay receipts.

import
  std/[options, tables],
  ../[remote_wire, storage_skills],
  ../mining_skills/ore_kinds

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

  RemoteMiningRequest* = object
    kind*, item*, family*, unit*, placeName*, locationSource*: string
    requestedDestination*: Option[string]
    count*, minedBlocks*: int
    autoDiscover*: bool
    `yield`*, stored*: Table[string, int]

  RemoteRequestRetry* = object
    status*, reason*: string
    at*, noProgress*: Option[float]

proc remoteMiningRequest*(item: string, count: int, located: bool, source: string,
    destination: Option[string]): Option[RemoteMiningRequest] =
  ## Admit the same collected drop that the ordinary mining request will deliver.
  let family = item.miningFamily()
  if family == "" or item.miningMeasure() != minedItems: return none(RemoteMiningRequest)
  some(RemoteMiningRequest(kind: "mine_ore", item: item, family: family, unit: $minedItems,
    count: count, autoDiscover: not located, requestedDestination: destination,
    placeName: (if located: "the requested site" else: "a safely reached source"),
    locationSource: (if source != "": source else: "autonomous resource search")))

proc remoteRetryWait*(skill: RemoteSkill, request: RemoteRequestRetry, deadline, tick: float): Option[float] =
  ## Wait only for a resumable segment on the same saved request inside its original deadline.
  if request.status != "blocked" or request.at.isNone or request.at.get() >= deadline: return none(float)
  case skill
  of rsMine:
    if request.reason != "bounded resource work segment ended" or request.noProgress != some(0.0): return
  of rsBuild:
    if request.reason != "some cobblestone is ready at the building site; more exposed stone is still needed": return
  else: return
  some(max(1.0, request.at.get() - tick))

proc remoteDestination(goal: RemoteRequestGoal): string =
  if goal.destination.isSome: return goal.destination.get()
  if goal.category != "": return goal.category
  if goal.skill == rsWood: return "wood"
  let category = stockCategory(goal.item)
  if category == "": "inbox" else: category

proc remoteRequestResult*(goal: RemoteRequestGoal; progress: RemoteRequestProgress;
    partial: bool): RemoteResult =
  ## Credit only the original recipe, collected material or placed cells.
  result.skill = some($goal.skill)
  if not partial: result.reason = progress.error
  case goal.skill
  of rsWood, rsCraft, rsMine:
    result.item = some(goal.item)
    result.count = some(progress.count)
    result.destination = some(remoteDestination(goal))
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
