## Rank a visible natural access face and recheck it against current terrain.

import
  std/[math, options, sets],
  ../[mining_skills, terrain_skills],
  ../navigation/passage_search,
  ./[access, ore_kinds]

type
  VisibleAccessFace* = object
    x*, y*, z*: int
    `block`*, key*: string
    aimY*, score*: float

  VisibleAccessActor* = object
    feet*: Feet
    grounded*: bool
    eyeHeight*, reach*: float

  VisibleAccessSurvey* = object
    face*: Option[VisibleAccessFace]
    pauseTicks*: int

const
  VisibleAccessRadius = 3
  VisibleAccessBatch = 8
  GroundTolerance = 0.2
  ReachMargin = 0.3
  FaceAimHeights = [0.5, 0.1, 0.9]

proc standCell(actor: VisibleAccessActor): TerrainCell =
  ## Keep the standing layer distinct from the actor's precise eye position.
  (floor(actor.feet.x).int, floor(actor.feet.y + 0.5).int, floor(actor.feet.z).int)

proc isStone(name: string): bool =
  ## Restrict new access cuts to the existing set of natural stone blocks.
  accessFaceKind(name, false) == stoneAccess

proc stableMineBlock(name: string): bool =
  ## Recognize natural support and intact ore beside the access face.
  name.isStone() or name == "bedrock" or name.miningBlockName()

proc openCell(name: string): bool =
  ## Require known Minecraft air, including its cave and void variants.
  accessFaceKind(name, false) == openAccess

proc accessDistance(actor: VisibleAccessActor, face: VisibleAccessFace): float =
  ## Measure the actor's actual eye-to-aim distance.
  let
    dx = face.x.float + 0.5 - actor.feet.x
    dy = face.aimY - (actor.feet.y + actor.eyeHeight)
    dz = face.z.float + 0.5 - actor.feet.z
  sqrt(dx * dx + dy * dy + dz * dz)

proc visibleAccessSafe*(actor: VisibleAccessActor, face: VisibleAccessFace, domain: PassageDomain,
    blockAt: auto): bool =
  ## Confirm support, space, block identity and neighboring hazards from one actual observation.
  let (x, y, z) = actor.standCell()
  if not actor.grounded or abs(actor.feet.y - y.float) > GroundTolerance or
      face.y notin y..y + 1 or not face.block.isStone(): return false
  let centeredFace = Feet(x: face.x.float + 0.5, y: face.y.float, z: face.z.float + 0.5)
  if not domain.contains(centeredFace) or not domain.contains(actor.feet) or
      actor.accessDistance(face) > actor.reach - ReachMargin: return false
  if not blockAt((x, y, z)).openCell() or not blockAt((x, y + 1, z)).openCell() or
      not blockAt((x, y - 1, z)).stableMineBlock(): return false
  let present = blockAt((face.x, face.y, face.z))
  if present != face.block and not present.openCell(): return false
  for (dx, dy, dz) in Neighbours:
    let beside = blockAt((face.x + dx, face.y + dy, face.z + dz))
    if not beside.openCell() and not beside.stableMineBlock(): return false
    for level in 0..1:
      let body = blockAt((x + dx, y + dy + level, z + dz))
      if body.len == 0 or body.hazardous(): return false
  true

proc visibleAccessSurvey*(bounds: ObservedBox, actor: VisibleAccessActor, domain: PassageDomain,
    attempted: HashSet[string], blockAt, protectedColumn: auto): VisibleAccessSurvey =
  ## Keep the nearest safe visible face in the bounded observation and preserve scan pauses.
  let (fx, fy, fz) = actor.standCell()
  if protectedColumn(fx, fz): return
  let eye = Feet(x: actor.feet.x, y: actor.feet.y + actor.eyeHeight, z: actor.feet.z)
  var checked = 0
  for x in fx - VisibleAccessRadius..fx + VisibleAccessRadius:
    for y in fy..fy + 1:
      for z in fz - VisibleAccessRadius..fz + VisibleAccessRadius:
        let
          cell: TerrainCell = (x, y, z)
          name = blockAt(cell)
        if not name.isStone(): continue
        let key = passageKey(cell)
        if key in attempted or protectedColumn(x, z): continue
        inc checked
        for height in FaceAimHeights:
          var face = VisibleAccessFace(x: x, y: y, z: z, `block`: name, key: key, aimY: y.float + height)
          if not actor.visibleAccessSafe(face, domain, blockAt) or
              not bounds.miningRayClear(eye, cell, height, blockAt): continue
          face.score = actor.accessDistance(face)
          if result.face.isNone or (face.score, face.key) < (result.face.get().score, result.face.get().key):
            result.face = some(face)
          break
  result.pauseTicks = checked div VisibleAccessBatch
