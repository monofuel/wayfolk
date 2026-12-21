## Verify whether a nearby hostile can actually interrupt ordinary work.

import
  std/[json, math, tables],
  ./types

type
  ThreatContact* = object
    id*: int
    kind*: string
    x*, y*, z*: float64
    visible*, attacksAtRange*, pursuingAtRange*, defendingOthers*, inWater*, restObstruction*: bool

  ThreatSurvey* = object
    contact*: ThreatContact
    originX*, originY*, originZ*: float64
    expires*: int64

  ThreatWatch* = object
    pending*: int
    nextPoll*: int64
    probing*, reachable*: ThreatSurvey
    blocked*: Table[int, ThreatSurvey]
    engaged*: int

const
  ThreatPollTicks* = 12
  ThreatSurveyTicks* = 36
  FailedEngagementTicks* = 240

proc distance*(contact: ThreatContact, view: ActorView): float64 =
  ## Measure live distance to an observed hostile position.
  dist3(contact.x, contact.y, contact.z, view.x, view.y, view.z)

proc nearby*(survey: ThreatSurvey, view: ActorView): bool =
  ## Keep evidence local to the footing from which it was surveyed.
  survey.contact.id > 0 and view.tick < survey.expires and
    abs(view.y - survey.originY) <= 1.1 and
    dist2(view.x, view.z, survey.originX, survey.originZ) <= 1.5

proc surveyAt*(contact: ThreatContact, x, y, z: float64, expires: int64): ThreatSurvey =
  ## Anchor the observation to the actor's position at query time.
  ThreatSurvey(contact: contact, originX: x, originY: y, originZ: z, expires: expires)

proc contactFrom*(row: JsonNode, view: ActorView, watch: ThreatWatch, clearingBed = false): ThreatContact =
  ## An obstructed bed justifies testing one short route to a same-level hidden monster.
  let
    visible = row{"visible"}.getBool
    kind = row{"type"}.getStr
    ranged = row{"ranged"}.getBool or row{"flying"}.getBool
    pursuing = ranged and row{"targetingMe"}.getBool
    needsBedClearance = not visible and not pursuing and kind != "creeper"
  if not row{"attackable"}.getBool or (needsBedClearance and not clearingBed) or
      row{"x"} == nil or row{"y"} == nil or row{"z"} == nil:
    return
  let contact = ThreatContact(id: row{"id"}.getInt, kind: kind, visible: visible,
    x: row{"x"}.getFloat, y: row{"y"}.getFloat, z: row{"z"}.getFloat,
    attacksAtRange: ranged, pursuingAtRange: pursuing, inWater: row{"inWater"}.getBool,
    defendingOthers: row{"targetingVillager"}.getBool or row{"targetingPlayer"}.getBool,
    restObstruction: needsBedClearance)
  let limit = if needsBedClearance: 8.0 elif pursuing: 15.0
    elif ranged or contact.defendingOthers or kind == "creeper": 12.5 else: 10.0
  if contact.id <= 0 or contact.distance(view) > limit or
      (needsBedClearance and abs(contact.y - view.y) > 1.2) or
      (not ranged and kind != "creeper" and abs(contact.y - view.y) > 2.2):
    return
  let previous = watch.blocked.getOrDefault(contact.id)
  let moved = dist3(previous.contact.x, previous.contact.y, previous.contact.z,
    contact.x, contact.y, contact.z) > 1.5
  if not moved and previous.nearby(view): return
  contact

proc shortThreatRoute*(survey: ThreatSurvey, reply: JsonNode): bool =
  ## Require a complete, short walking route to the hostile's actual level.
  let nodes = reply{"nodes"}
  if not reply{"ok"}.getBool or not reply{"reached"}.getBool or
      nodes == nil or nodes.kind != JArray or nodes.len == 0:
    return false
  var (x, y, z) = (survey.originX, survey.originY, survey.originZ)
  var walked = 0.0
  for node in nodes:
    if node{"x"} == nil or node{"y"} == nil or node{"z"} == nil: return false
    let (nx, ny, nz) = (node{"x"}.getFloat, node{"y"}.getFloat, node{"z"}.getFloat)
    if abs(ny - y) > 1.25 or node{"water"}.getBool: return false
    walked += dist3(x, y, z, nx, ny, nz)
    (x, y, z) = (nx, ny, nz)
  let contact = survey.contact
  let approachAllowance = if contact.pursuingAtRange: 4.5 else: 2.5
  dist2(x, z, contact.x, contact.z) <= 0.9 and abs(y - contact.y) <= 1.1 and
    walked <= dist3(survey.originX, survey.originY, survey.originZ,
      contact.x, contact.y, contact.z) + approachAllowance
