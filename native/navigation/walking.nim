## Plan confirmed Minecraft path legs without moving the actor.

import
  std/[math, options],
  ../terrain_skills, recorded_routes

type
  WalkNode* = object
    x*, y*, z*: float64
    water*: Option[bool]
    gateY*: Option[int]

  WalkAxis* = enum
    waNone = "none"
    waX = "x"
    waZ = "z"

  WalkCourseNode* = object
    node*: WalkNode
    axis*: WalkAxis
    last*: int

  WalkCourse* = object
    course*: seq[WalkCourseNode]
    issue*: string

  WalkLeg* = object
    node*: WalkNode
    gate*: Option[WalkNode]
    walk*: bool
    next*: int

const
  CrossTrackTolerance = 0.2
  WalkNodeTolerance = 0.18
  LocalPathSpan = 40.0
  IntermediateLengths = [0.8, 0.6, 0.4]
  IntermediateSides = [0.0, 0.2, -0.2]

proc walkingDistance(x, z: float64, at: Feet): float64 =
  ## Measure horizontal distance from the actor's current feet.
  let
    dx = x - at.x
    dz = z - at.z
  sqrt(dx * dx + dz * dz)

proc walkWaypoints*(x, z: float64, at: Feet, client = false): seq[WalkNode] =
  ## Try reachable forward and offset legs for the same faraway destination.
  let span = if client: RecordedLocalSpan else: LocalPathSpan
  if abs(x - at.x) <= span and abs(z - at.z) <= span: return
  let
    distance = walkingDistance(x, z, at)
    dx = (x - at.x) / distance
    dz = (z - at.z) / distance
  for length in IntermediateLengths:
    for side in IntermediateSides:
      result.add WalkNode(x: at.x + (dx * length - dz * side) * span,
        z: at.z + (dz * length + dx * side) * span)

proc usesWalkSupport*(at: Feet, avoid: TerrainCell): bool =
  ## Identify exactly when the actor or a path node stands on a protected support.
  (floor(at.x).int, floor(at.y + 0.05).int - 1, floor(at.z).int) == avoid

proc walkingCourse*(nodes: openArray[WalkNode], avoid: Option[TerrainCell]): WalkCourse =
  ## Precompute straight runs of equivalent nodes and keep bends, gates and rises separate.
  result.course.setLen(nodes.len)
  for i in countdown(nodes.high, 0):
    let
      node = nodes[i]
      pos = Feet(x: node.x, y: node.y, z: node.z)
    if avoid.isSome and pos.usesWalkSupport(avoid.get()):
      return WalkCourse(issue: "the path uses the designated support")
    var run = WalkCourseNode(node: node, last: i + 1)
    if i < nodes.high and node.gateY.isNone and (i == 0 or nodes[i - 1].gateY.isNone):
      let
        next = nodes[i + 1]
        dx = next.x - node.x
        dz = next.z - node.z
      let cardinal = (abs(dx) == 1 and dz == 0) or (dx == 0 and abs(dz) == 1)
      if cardinal and next.gateY.isNone and next.y == node.y and next.water == node.water:
        run.axis = if dx == 0: waZ else: waX
        run.last = i + 2
        if i + 2 <= nodes.high and result.course[i + 1].axis == run.axis:
          let after = nodes[i + 2]
          if after.x - next.x == dx and after.z - next.z == dz:
            run.last = result.course[i + 1].last
    result.course[i] = run

proc walkingLegEnd*(row: WalkCourseNode, index: int, actor: Feet): int =
  ## Merge a straight run only if the actor actually starts on its centre line and level.
  if abs(actor.y - row.node.y) <= CrossTrackTolerance:
    case row.axis
    of waX:
      if abs(actor.z - row.node.z) <= CrossTrackTolerance: return row.last
    of waZ:
      if abs(actor.x - row.node.x) <= CrossTrackTolerance: return row.last
    of waNone: discard
  index

proc walkingLeg*(node: WalkNode, previous: Option[WalkNode], last: int, actor: Feet): WalkLeg =
  ## Retain the gate consumed by this leg and decide whether the actor still needs to move.
  result.node = node
  result.next = last + 1
  if node.gateY.isSome: result.gate = some(node)
  elif previous.isSome and previous.get().gateY.isSome: result.gate = previous
  result.walk = walkingDistance(node.x, node.z, actor) > WalkNodeTolerance or
    abs(actor.y - node.y) > CrossTrackTolerance
