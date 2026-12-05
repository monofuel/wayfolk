## Construct airlock actions from retained gate positions and observed states.

import
  std/[options, strutils],
  ../pasture_skills

type
  PastureGate* = object
    x*, y*, z*: int
    `block`*: string

  GateSwitch* = object
    gates*, closedPeers*: seq[PastureGate]

  GateObservation* = enum gateChanged, gateInPosition, gateNeedsSwitch

  GateAim* = object
    x*, y*, z*: float

proc gateSwitch*(plan: PasturePlan, index: int, opening: bool): Option[GateSwitch] =
  ## Keep either the saved three-cell barrier or its older recorded single gate.
  if index != plan.inner and index != plan.outer: return
  let
    inner = if plan.innerGroup.len > 0: plan.innerGroup else: @[plan.inner]
    outer = if plan.outerGroup.len > 0: plan.outerGroup else: @[plan.outer]
    indices = if index == plan.inner: inner else: outer
    peers = if not opening: @[] elif index == plan.inner: outer else: inner
  proc gates(rows: openArray[int]): seq[PastureGate] =
    ## Never describe a missing index or a non-gate cell as an observed barrier.
    for row in rows:
      if row notin 1..plan.cells.len: return @[]
      let cell = plan.cells[row - 1]
      if not cell.item.endsWith("_fence_gate"): return @[]
      result.add PastureGate(x: cell.x, y: cell.y, z: cell.z, `block`: cell.item)
  let target = gates(indices)
  let closed = gates(peers)
  if target.len != indices.len or closed.len != peers.len: return
  some(GateSwitch(gates: target, closedPeers: closed))

proc gateObservation*(expected, observed: string, state: Option[bool], requested: bool): GateObservation =
  ## Unknown state cannot satisfy an open or closed precondition.
  if observed != expected: return gateChanged
  if state.isSome and state.get() == requested: return gateInPosition
  gateNeedsSwitch

proc gateAims*(gate: PastureGate): seq[GateAim] =
  ## Try the center and four visible gate parts using the normal aiming adapter.
  for (x, z) in [(0.5, 0.5), (0.1, 0.5), (0.9, 0.5), (0.5, 0.1), (0.5, 0.9)]:
    result.add GateAim(x: gate.x.float + x, y: gate.y.float + 0.7, z: gate.z.float + z)
