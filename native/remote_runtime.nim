## Decisions for the existing remote job checkpoint and its observed results.

import
  std/[math, options],
  remote_wire

type
  RemoteCheckpoint* = object
    id*, lease*, state*: string

  RemoteWork* = object
    currentTask*, foregroundCheckpoint*, pendingTransfer*, backgroundJob*, pendingTree*, retainedRequests*: bool

  RemoteControlDecision* = object
    start*, cancel*: bool
    failure*: string

  RemoteCompletion* = object
    state*: string
    blocked*: Option[string]

proc remoteDecision*(current: Option[RemoteCheckpoint], work: RemoteWork, op, lease, id: string): RemoteControlDecision =
  ## Honor the existing retained work and controller session before acting on a job.
  if op == "submit":
    if (current.isSome and current.get().state == "running") or work.currentTask or work.foregroundCheckpoint or
        work.pendingTransfer or work.backgroundJob or work.pendingTree or work.retainedRequests:
      return RemoteControlDecision(failure: "this bot has retained work or custody; resolve it before starting another job")
    return RemoteControlDecision(start: true)
  if current.isNone or current.get().id != id or current.get().lease != lease:
    return RemoteControlDecision(failure: "this job has no active execution checkpoint")
  RemoteControlDecision(cancel: op == "cancel" and current.get().state == "running")

proc remoteCompletion*(ok, cancelled, pendingTree: bool, detail: string, blocked: Option[string]): RemoteCompletion =
  ## Preserve the original terminal cause, including physical work left after cancellation.
  if not ok: return RemoteCompletion(state: "blocked", blocked: some(detail.substr(0, 399)))
  if cancelled:
    return RemoteCompletion(state: "cancelled",
      blocked: if pendingTree: some("an unfinished tree is retained for operator recovery") else: blocked)
  RemoteCompletion(state: if blocked.isSome: "blocked" else: "done", blocked: blocked)

proc remoteWalkResult*(target, actual: RemotePosition, reached, grounded: bool, failure: Option[string]): RemoteResult =
  ## Confirm the requested physical arrival before recording a successful walk.
  let arrived = reached and grounded and hypot(actual.x - target.x, actual.z - target.z) <= 0.7 and
      abs(actual.y - target.y) <= 0.6
  RemoteResult(skill: some("walk_to"), ok: arrived,
    reason: if arrived: none(string) else: some(failure.get("I couldn't reach the requested position safely")))
