## Adapt retained roads and observed blocks without making world edits.

import
  std/options,
  ../[lua53, lua_fields],
  ../terrain_skills/lua_box,
  ./[road_lighting, road_records]

proc readPost(L: PState, index: cint): RoadPost =
  RoadPost(x: L.intField(index, "x").get(), y: L.intField(index, "y").get(), z: L.intField(index, "z").get())

proc luaPendingLighting(L: PState): cint {.cdecl.} =
  var roads: seq[LightingRoad]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
      roads.add LightingRoad(id: L.toString(-2), state: L.textField(-1, "state"),
        width: L.intField(-1, "width").get(0), lit: L.boolField(-1, "lit"))
    L.pop()
  L.pushRecord(pendingLighting(roads))
  1

proc luaRoadLightAnchors(L: PState): cint {.cdecl.} =
  var nodes: seq[SavedRoadTile]
  var row = 1
  while L.geti(1, row) == TTABLE:
    let post = L.readPost(-1)
    nodes.add SavedRoadTile(x: post.x, y: post.y, z: post.z)
    L.pop()
    inc row
  L.pop()
  L.pushRecord(roadLightAnchors(nodes))
  1

proc luaExistingLightPost(L: PState): cint {.cdecl.} =
  var posts: seq[RoadPost]
  var row = 1
  while L.geti(2, row) == TTABLE:
    posts.add L.readPost(-1)
    L.pop()
    inc row
  L.pop()
  L.pushRecord(existingLightPost(L.readPost(1), posts))
  1

proc luaRoadLightSites(L: PState): cint {.cdecl.} =
  try:
    L.pushRecord(roadLightSites(L.readBox(1, 2), L.readPost(3)))
  except ValueError:
    L.pushRecord(newSeq[RoadPost]())
  1

proc luaRoadLightNeeds(L: PState): cint {.cdecl.} =
  var observed: seq[RoadPostRead]
  var row = 1
  while L.geti(1, row) == TTABLE:
    observed.add RoadPostRead(plannedFence: L.textField(-1, "plannedFence"), fence: L.textField(-1, "fence"),
      lamp: L.textField(-1, "lamp"))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(roadLightNeeds(observed))
  1

proc luaRoadPostTarget(L: PState): cint {.cdecl.} =
  ## Decode an actual saved post without inventing a location for a missing entry.
  if L.kind(1) != TTABLE:
    L.pushnil()
    return 1
  let (x, y, z) = (L.intField(1, "x"), L.intField(1, "y"), L.intField(1, "z"))
  if x.isNone or y.isNone or z.isNone: L.pushnil()
  else: L.pushRecord(roadPostTarget(RoadPost(x: x.get(), y: y.get(), z: z.get()), L.toString(2), L.toString(3)))
  1

proc luaRoadPostReceipt(L: PState): cint {.cdecl.} =
  ## Apply the shared exact placement receipt to the retained roadside target.
  let after = if L.kind(3) == TNUMBER: L.toInt(3).int else: -1
  let observed = if L.kind(2) == TTABLE: L.textField(2, "block") else: ""
  L.pushRecord(roadPostReceipt(L.textField(1, "item"), L.textField(1, "replaced"),
    observed, L.intField(1, "before").get(-1), after))
  1

proc registerRoadLighting*(L: PState) =
  L.register("nativePendingLighting", luaPendingLighting)
  L.register("nativeRoadLightAnchors", luaRoadLightAnchors)
  L.register("nativeExistingLightPost", luaExistingLightPost)
  L.register("nativeRoadLightSites", luaRoadLightSites)
  L.register("nativeRoadLightNeeds", luaRoadLightNeeds)
  L.register("nativeRoadPostTarget", luaRoadPostTarget)
  L.register("nativeRoadPostReceipt", luaRoadPostReceipt)
