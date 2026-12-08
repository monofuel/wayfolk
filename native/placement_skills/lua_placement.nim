## Adapt observed placement rays and actual game hits for both actor runtimes.

import
  std/options,
  ../[lua53, lua_fields, placement_skills, terrain_skills],
  ../structure_skills/survey

type AimPoint = object
  x, y, z: float

proc point(L: PState; start: cint): PlacementPoint =
  [L.toNumber(start), L.toNumber(start + 1), L.toNumber(start + 2)]

proc position(L: PState; start: cint): TerrainCell =
  (L.toInt(start).int, L.toInt(start + 1).int, L.toInt(start + 2).int)

proc observedSolidCells*(L: PState): SolidCell =
  ## Look up each relevant cell without copying the actor's sparse site.
  result = proc(cell: TerrainCell): bool =
    let key = $cell.x & "," & $cell.y & "," & $cell.z
    if L.getfield(1, key.cstring) == TSTRING:
      result = not L.toString(-1).passableBody()
    L.pop()

proc luaPlacementFrom(L: PState): cint {.cdecl.} =
  let chosen = placementFace(L.observedSolidCells(), L.point(2), L.position(5),
    L.toNumber(8), L.toInt(9).int, L.toBool(10), L.toBool(11))
  if chosen.isNone: return 0
  let face = chosen.get()
  for axis in [face.cell.x, face.cell.y, face.cell.z, face.face]: L.pushinteger(axis)
  for axis in face.aim: L.pushnumber(axis)
  L.pushinteger(face.order)
  8

proc luaPlacementRayClear(L: PState): cint {.cdecl.} =
  ## Keep the per-ray read available to the previous live bundle during hot reload.
  L.pushbool(rayClear(L.observedSolidCells(), L.point(2), L.point(5), L.position(8), L.toNumber(11)))
  1

proc luaPlacementAims(L: PState): cint {.cdecl.} =
  let support = PlacementFace(aim: L.point(5), cell: L.position(8), face: L.toInt(11).int)
  var points: seq[AimPoint]
  for aim in placementAims(L.observedSolidCells(), L.point(2), support, L.toNumber(12)):
    points.add AimPoint(x: aim[0], y: aim[1], z: aim[2])
  L.pushRecord(points)
  1

proc luaPlacementHit(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE:
    L.pushbool(false)
    return 1
  let
    x = L.intField(1, "x")
    y = L.intField(1, "y")
    z = L.intField(1, "z")
  L.pushbool(x.isSome and y.isSome and z.isSome and placementHit(L.position(2), L.position(5),
    (x.get(), y.get(), z.get()), L.toInt(8).int, L.intField(1, "face").get(-1),
    L.textField(1, "block").replaceableSite))
  1

proc luaTopUseAim(L: PState): cint {.cdecl.} =
  ## Return the aim and finite slot attempt count for this physical use.
  L.pushRecord(topUseAim(L.position(1), L.toBool(4)))
  1

proc luaTopUseHit(L: PState): cint {.cdecl.} =
  ## Check the actual observed ray before the actor uses a selected item.
  if L.kind(1) != TTABLE:
    L.pushbool(false)
    return 1
  let
    x = L.intField(1, "x")
    y = L.intField(1, "y")
    z = L.intField(1, "z")
    original = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  L.pushbool(x.isSome and y.isSome and z.isSome and topUseHit(L.position(2), (x.get(), y.get(), z.get()),
    L.intField(1, "face").get(-1), L.textField(1, "block"), original))
  1

proc luaOrdinaryTopUseOutcome(L: PState): cint {.cdecl.} =
  ## Interpret only the reported ordinary placement result and reason.
  let reported = if L.kind(1) == TTABLE: some(L.textField(1, "block")) else: none(string)
  L.pushRecord(ordinaryTopUseOutcome(reported, L.toString(2), L.toString(3)))
  1

proc luaOrdinaryPlacementNeedsSlotRefresh(L: PState): cint {.cdecl.} =
  ## Retry only a reported ordinary-stack refusal.
  L.pushbool(ordinaryPlacementNeedsSlotRefresh(L.toBool(1), L.toString(2)))
  1

proc luaPlacementReadOffset(L: PState): cint {.cdecl.} =
  ## Use the current feet for offsets after the actor has yielded.
  let offset = placementReadOffset(L.point(1), L.position(4))
  L.pushinteger(offset.x)
  L.pushinteger(offset.y)
  L.pushinteger(offset.z)
  3

proc luaBodyOverlaps(L: PState): cint {.cdecl.} =
  ## Check the real current actor bounds against the intended placement cell.
  L.pushbool(bodyOverlaps(L.point(1), L.position(4)))
  1

proc luaSnowPlacementProbe(L: PState): cint {.cdecl.} =
  ## Bind the probe to the current approach and the observed snow cell.
  L.pushRecord(snowPlacementProbe(L.point(1), L.position(4)))
  1

proc luaSnowRayContinues(L: PState): cint {.cdecl.} =
  ## Check where the actual ray landed after aiming through the snow cell.
  if L.kind(2) != TTABLE:
    L.pushbool(false)
    return 1
  let
    probe = SnowPlacementProbe(axis: L.intField(1, "axis").get(),
      target: L.intField(1, "target").get(), behind: L.intField(1, "behind").get())
    observed = if probe.axis == 0: L.intField(2, "x") else: L.intField(2, "z")
  L.pushbool(observed.isSome and probe.snowRayContinues(observed.get()))
  1

proc registerPlacement*(L: PState) =
  ## Use the same geometry for server bots and the client.
  L.register("nativePlacementFrom", luaPlacementFrom)
  L.register("nativePlacementRayClear", luaPlacementRayClear)
  L.register("nativePlacementAims", luaPlacementAims)
  L.register("nativePlacementHit", luaPlacementHit)
  L.register("nativeTopUseAim", luaTopUseAim)
  L.register("nativeTopUseHit", luaTopUseHit)
  L.register("nativeOrdinaryTopUseOutcome", luaOrdinaryTopUseOutcome)
  L.register("nativeOrdinaryPlacementNeedsSlotRefresh", luaOrdinaryPlacementNeedsSlotRefresh)
  L.register("nativePlacementReadOffset", luaPlacementReadOffset)
  L.register("nativeSnowPlacementProbe", luaSnowPlacementProbe)
  L.register("nativeSnowRayContinues", luaSnowRayContinues)
  L.register("bodyOverlaps", luaBodyOverlaps)
