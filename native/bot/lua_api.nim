## Flat, readable `bot.*` Lua API exposing Nim primitives and survival skills.

import
  std/[json, math, options, strutils, tables],
  ../[lua53, lua_fields, lua_values],
  ../policy/[actor_safety, actors, game_view, mine_memory],
  ./[blueprints, build_plots, mine_routes, placement, restoration, runner, types, upkeep]

proc reqCoordInt(L: PState, idx: cint, fnSig, paramName: string): int =
  ## Require an integer Minecraft coordinate and name the exact signature on mismatch.
  if L.kind(idx) != TNUMBER:
    raise newException(LuaError, fnSig & ": arg #" & $idx & " (" & paramName & ") must be an integer coordinate")
  try:
    result = L.toInt(idx).int
  except LuaError:
    raise newException(LuaError, fnSig & ": arg #" & $idx & " (" & paramName & ") must be an integer within Minecraft coordinate bounds")

proc reqCoordNum(L: PState, idx: cint, fnSig, paramName: string): float64 =
  ## Require a numeric coordinate and name the exact signature on mismatch.
  if L.kind(idx) != TNUMBER:
    raise newException(LuaError, fnSig & ": arg #" & $idx & " (" & paramName & ") must be a number")
  try:
    result = L.coordinateNumber(idx)
  except LuaError:
    raise newException(LuaError, fnSig & ": arg #" & $idx & " (" & paramName & ") exceeds Minecraft coordinate bounds")

proc reqNonEmptyStr(L: PState, idx: cint, fnSig, paramName: string): string =
  ## Require a non-empty string argument and name the exact signature on mismatch.
  if L.kind(idx) != TSTRING:
    raise newException(LuaError, fnSig & ": arg #" & $idx & " (" & paramName & ") must be a string")
  result = L.toString(idx).strip()
  if result == "":
    raise newException(LuaError, fnSig & ": arg #" & $idx & " (" & paramName & ") cannot be empty")

proc luaBotStop(L: PState): cint {.cdecl.} =
  ## Stop any active Nim task immediately.
  clearTask(cur.task)
  cur.hasSuspendedTask = false
  L.pushbool(true)
  1

proc luaBotGoto(L: PState): cint {.cdecl.} =
  ## bot.goto_pos(x, y, z, [radius], [ascend]) -> start walking to coordinates.
  const Sig = "bot.goto_pos(x, y, z, [radius], [ascend])"
  let x = L.reqCoordNum(1, Sig, "x")
  let y = L.reqCoordNum(2, Sig, "y")
  let z = L.reqCoordNum(3, Sig, "z")
  let r = if L.gettop() >= 4 and L.kind(4) == TNUMBER: L.toNumber(4) else: 1.5
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startGoto(cur.task, cur.lastView, x, y, z, r, recip)
  if L.gettop() >= 5 and L.kind(5) == TBOOLEAN and L.toBool(5):
    let v = cur.lastView
    cur.task.buildingKind = "ascent"
    cur.task.tidyCenter = (floor(v.x).int, floor(v.y + 0.15).int, floor(v.z).int)
    cur.task.tidyRadius = 12
    cur.task.status = "finding a walkable way up"
  L.pushbool(true)
  1

proc luaBotFollow(L: PState): cint {.cdecl.} =
  ## bot.follow(playerName) -> continuously follow the named player.
  let name = L.toString(1).strip()
  if name == "":
    L.pushbool(false)
    return 1
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startFollow(cur.task, cur.lastView, name, recip)
  L.pushbool(true)
  1

proc luaBotHarvestTrees(L: PState): cint {.cdecl.} =
  ## bot.harvest_trees([count], [species], [chestHint]) -> chop natural trees and drop off logs.
  let count = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 8
  let species = if L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: ""
  let chest = if L.gettop() >= 3 and L.kind(3) == TSTRING: L.toString(3) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startHarvest(cur.task, cur.lastView, count, species, chest, recip)
  L.pushbool(true)
  1

proc luaBotBuild(L: PState): cint {.cdecl.} =
  ## bot.build(kindOrCells, [x, y, z | anchor_player]) -> build house, crafting_building, storage_building, or custom cell list.
  let ox = if L.gettop() >= 2 and L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  let oy = if L.gettop() >= 3 and L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  let oz = if L.gettop() >= 4 and L.kind(4) == TNUMBER: some(L.toInt(4).int) else: none(int)
  let anchor = if ox.isNone and L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  if L.kind(1) == TSTRING:
    # Existing designs use the same construction checks, with no site clearing.
    if L.gettop() >= 5 and L.kind(5) == TSTRING and L.toString(5) == "repair":
      let valid = ox.isSome and oy.isSome and oz.isSome and L.gettop() == 8 and
        L.kind(6) == TNUMBER and L.kind(7) == TSTRING and L.kind(8) == TSTRING
      L.pushbool(valid and cur.task.restoreBuilding(cur.lastView,(ox.get(),oy.get(),oz.get()),
        L.toString(1),L.toString(7),L.toString(8),recip,L.toInt(6).int))
      return 1
    startBuilding(cur.task, cur.lastView, L.toString(1), ox, oy, oz, recip, anchorPlayer = anchor)
    if ox.isSome and oy.isSome and oz.isSome and L.gettop() >= 5:
      var f = -1
      if L.kind(5) == TNUMBER:
        f = ((L.toInt(5).int mod 4) + 4) mod 4
      elif L.kind(5) == TSTRING:
        case L.toString(5).toLowerAscii()
        of "north", "n": f = 0
        of "east", "e": f = 1
        of "south", "s": f = 2
        of "west", "w": f = 3
        else: discard
      if f in 1..3 and cur.task.buildPhase != bsVerifyBuild:
        cur.task.buildFacing = f
        cur.task.blueprint = rotateBlueprint(cur.task.blueprint, f)
    L.pushbool(true)
    return 1
  elif L.kind(1) == TTABLE:
    # Allow AI/Lua to pass a custom declarative blueprint: {{dx=0,dy=0,dz=0,item="oak_planks"}, ...}
    var bp = Blueprint(name: "custom")
    var idx = 1
    while L.geti(1, idx) == TTABLE:
      let row = L.gettop()
      let dx = L.intField(row, "dx").get(0)
      let dy = L.intField(row, "dy").get(0)
      let dz = L.intField(row, "dz").get(0)
      let item = L.textField(row, "item")
      if item != "":
        bp.cells.add BlueprintCell(dx: dx, dy: dy, dz: dz, item: item)
        bp.width = max(bp.width, dx + 1)
        bp.height = max(bp.height, dy + 1)
        bp.depth = max(bp.depth, dz + 1)
      L.pop()
      inc idx
    L.pop()
    if bp.cells.len == 0:
      L.pushbool(false)
      return 1
    bp.sortBlueprint()
    startBuilding(cur.task, cur.lastView, "custom", ox, oy, oz, recip, some(bp))
    L.pushbool(true)
    return 1
  L.pushbool(false)
  1

proc luaBotUnfinishedBuilds(L: PState): cint {.cdecl.} =
  ## bot.unfinished_builds() -> array of {site, kind, x, y, z} saved for this actor.
  let items = listUnfinishedPlans(cur.name)
  L.createtable(items.len.cint, 0)
  for i, it in items:
    L.createtable(0, 5)
    L.pushstring(it.site); L.setfield(-2, "site")
    L.pushstring(it.kind); L.setfield(-2, "kind")
    L.pushbool(it.kind.startsWith("ascii:")); L.setfield(-2, "additive")
    L.pushinteger(it.x); L.setfield(-2, "x")
    L.pushinteger(it.y); L.setfield(-2, "y")
    L.pushinteger(it.z); L.setfield(-2, "z")
    L.seti(-2, i + 1)
  1

proc luaBotBuildNear(L: PState): cint {.cdecl.} =
  ## bot.build_near(kind, x, y, z) -> walk near (x,y,z), pick a clean tree-free/road-facing site, and build.
  let kind = L.toString(1)
  let ax = L.toInt(2).int
  let ay = L.toInt(3).int
  let az = L.toInt(4).int
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startBuildNear(cur.task, cur.lastView, kind, ax, ay, az, recip)
  L.pushbool(true)
  1

proc luaBotBuildAscii(L: PState): cint {.cdecl.} =
  ## Build a layered blueprint. A fourth argument of true searches for a clear, additive site.
  if L.kind(1) != TSTRING or L.kind(2) != TTABLE or L.kind(3) != TTABLE:
    L.pushbool(false)
    L.pushstring("usage: bot.build_ascii(name, paletteTable, layersArray, [x, y, z | anchor])")
    return 2
  let name = L.toString(1)
  var palette = initTable[char, string]()
  let palJson = L.toJson(2)
  if palJson.kind == JObject:
    for k, v in palJson.pairs:
      if k.len == 1 and v.kind == JString:
        palette[k[0]] = v.getStr()
  var layers: seq[string]
  let layersJson = L.toJson(3)
  if layersJson.kind == JArray:
    for item in layersJson:
      if item.kind == JString:
        layers.add item.getStr()
  let parsed = parseAsciiBlueprint(name, palette, layers)
  if not parsed.ok:
    L.pushbool(false)
    L.pushstring(parsed.err)
    return 2
  let ox = if L.gettop() >= 4 and L.kind(4) == TNUMBER: some(L.toInt(4).int) else: none(int)
  let oy = if L.gettop() >= 5 and L.kind(5) == TNUMBER: some(L.toInt(5).int) else: none(int)
  let oz = if L.gettop() >= 6 and L.kind(6) == TNUMBER: some(L.toInt(6).int) else: none(int)
  let anchor = if ox.isNone and L.gettop() >= 4 and L.kind(4) == TSTRING: L.toString(4) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let additive = (L.gettop() >= 4 and L.kind(4) == TBOOLEAN and L.toBool(4)) or
    (L.gettop() >= 7 and L.kind(7) == TBOOLEAN and L.toBool(7))
  var blueprint = parsed.bp
  var facing = 0
  if additive:
    try:
      if ox.isSome or oy.isSome or oz.isSome:
        if ox.isNone or oy.isNone or oz.isNone:
          raise newException(ValueError, "Supply all three coordinates for an exact build site.")
        let v = cur.lastView
        let x = ox.get()
        let y = oy.get()
        let z = oz.get()
        let (bx, by, bz) = (floor(v.x).int, floor(v.y).int, floor(v.z).int)
        let signHint = buildOriginSignHint(bx, bz, x, y, z)
        if signHint == "":
          let collision = overlappingBuilding((x, y, z), blueprint.width, blueprint.depth,
            cur.settlementPlots())
          if collision.isSome:
            let hull = collision.get()
            raise newException(ValueError,
              "That footprint is too close to a completed build. Requested X " & $x & ".." &
              $(x + blueprint.width - 1) & ", Z " & $z & ".." & $(z + blueprint.depth - 1) &
              " collides with a completed build at X " & $hull.minX & ".." & $hull.maxX &
              ", Z " & $hull.minZ & ".." & $hull.maxZ &
              ". Choose a clear plot with one block of clearance, or omit coordinates." &
              " (clear origin shifts: X<=" & $(hull.minX - blueprint.width - 1) & " or X>=" & $(hull.maxX + 2) &
              ", Z<=" & $(hull.minZ - blueprint.depth - 1) & " or Z>=" & $(hull.maxZ + 2) & ").")
        for direction in blueprint.authoredEntrances():
          facing = direction
          break
        if x < bx - 24 or x > bx + 25 - blueprint.width or
            z < bz - 24 or z > bz + 25 - blueprint.depth or
            y < max(-62, by - 12) or y > min(320 - blueprint.height, by + 12):
          var boundsHint = ""
          if signHint == "":
            let wx = clamp(x + blueprint.width div 2, bx - 48, bx + 48)
            let wy = clamp(y, by - 12, by + 12)
            let wz = clamp(z + blueprint.depth div 2, bz - 48, bz + 48)
            boundsHint = " Allowed origin X=" & $(bx - 24) & ".." & $(bx + 25 - blueprint.width) &
              ", Y=" & $max(-62, by - 12) & ".." & $min(320 - blueprint.height, by + 12) &
              ", Z=" & $(bz - 24) & ".." & $(bz + 25 - blueprint.depth) & "." &
              " Walk closer first: walk_to (" & $wx & "," & $wy & "," & $wz & ")."
          raise newException(ValueError,
            "The footprint must fit within 24 blocks on X/Z and its floor within 12 on Y. " &
            "Requested (" & $x & "," & $y & "," & $z & ") (" & $blueprint.width & "x" & $blueprint.depth &
            ") from your position (" & $bx & "," & $by & "," & $bz & "). " &
            "Pick coordinates within 24 blocks of your position, walk closer first, or omit x/y/z for automatic plot selection." &
            signHint & boundsHint)
      else:
        blueprint = blueprint.prepareAuthoredBlueprint()
    except ValueError as error:
      L.pushbool(false)
      L.pushstring(error.msg)
      return 2
  startBuilding(cur.task, cur.lastView, blueprint.name, ox, oy, oz, recip, some(blueprint), anchor)
  cur.task.buildAdditive = additive
  if additive and ox.isSome:
    cur.task.buildFacing = facing
    cur.task.buildPhase = bsCheckSiteReach
    cur.task.status = "checking access to " & blueprint.name
  L.pushbool(true)
  L.pushstring("")
  2

proc luaBotPlaceSign(L: PState): cint {.cdecl.} =
  ## bot.place_sign(x, y, z, line1, [line2], [line3], [line4]) -> obtain/craft a wooden sign, place it, and write a plaque.
  ## An optional eighth argument "chest" mounts one carried label on the specified chest front.
  const Sig = "bot.place_sign(x, y, z, line1, [line2], [line3], [line4])"
  let pos: BlockPos = (L.reqCoordInt(1, Sig, "x"), L.reqCoordInt(2, Sig, "y"), L.reqCoordInt(3, Sig, "z"))
  var lines: array[4, string]
  for i in 0 .. 3:
    let argIdx = cint(4 + i)
    if L.gettop() >= argIdx and L.kind(argIdx) == TSTRING:
      lines[i] = L.toString(argIdx)
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  if L.gettop() == 8 and L.kind(8) == TSTRING and L.toString(8) == "chest":
    if lines[1] != "" or lines[2] != "" or lines[3] != "":
      raise newException(LuaError, "Chest categories use a single line.")
    L.pushbool(startChestLabel(cur.task, cur.lastView, pos, lines[0], recip))
    return 1
  startPlaceSign(cur.task, cur.lastView, pos, lines, recip)
  L.pushbool(true)
  1

proc luaBotLayRails(L: PState): cint {.cdecl.} =
  ## bot.lay_rails(x1, y1, z1, x2, y2, z2) -> pull/craft rails & powered rails and lay a minecart track.
  const Sig = "bot.lay_rails(x1, y1, z1, x2, y2, z2)"
  let x1 = L.reqCoordInt(1, Sig, "x1")
  let y1 = L.reqCoordInt(2, Sig, "y1")
  let z1 = L.reqCoordInt(3, Sig, "z1")
  let x2 = L.reqCoordInt(4, Sig, "x2")
  let y2 = L.reqCoordInt(5, Sig, "y2")
  let z2 = L.reqCoordInt(6, Sig, "z2")
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startLayRails(cur.task, cur.lastView, x1, y1, z1, x2, y2, z2, recip)
  L.pushbool(true)
  1

proc luaBotBuildDwarvenHall(L: PState): cint {.cdecl.} =
  ## bot.build_dwarven_hall([length], [dir], [x, y, z]) -> carve a vaulted pillared dwarven mining gallery with torches.
  let length = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 12
  let dir = if L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: "east"
  let sp = if L.gettop() >= 5 and L.kind(3) == TNUMBER and L.kind(4) == TNUMBER and L.kind(5) == TNUMBER:
    some((L.toInt(3).int, L.toInt(4).int, L.toInt(5).int))
  else:
    none(BlockPos)
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startDwarvenHall(cur.task, cur.lastView, length, sp, dir, recip)
  L.pushbool(true)
  1

proc luaBotRemodelBuilding(L: PState): cint {.cdecl.} =
  ## bot.remodel_building([x, y, z [, feature] | anchor_player [, feature]]) -> inspect and remodel/balcony/expand an existing building in place (#64).
  let ox = if L.gettop() >= 1 and L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
  let oy = if L.gettop() >= 2 and L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  let oz = if L.gettop() >= 3 and L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  let anchor = if ox.isNone and L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let feature =
    if ox.isSome and L.gettop() >= 4 and L.kind(4) == TSTRING: L.toString(4)
    elif ox.isNone and L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2)
    else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startRemodelBuilding(cur.task, cur.lastView, ox, oy, oz, recip, anchorPlayer = anchor, feature = feature)
  L.pushbool(true)
  1

proc luaBotDemolish(L: PState): cint {.cdecl.} =
  ## bot.demolish(x1, y1, z1, x2, y2, z2) -> dismantle placed building blocks inside a box (never trees).
  let lo: BlockPos = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  let hi: BlockPos = (L.toInt(4).int, L.toInt(5).int, L.toInt(6).int)
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startDemolish(cur.task, cur.lastView, lo, hi, recip)
  L.pushbool(true)
  1

proc luaBotCraft(L: PState): cint {.cdecl.} =
  ## bot.craft(item, [count], [deliver_to]) -> craft an item (pulling from ordinary chests as needed).
  let item = L.toString(1)
  let count = if L.gettop() >= 2 and L.kind(2) == TNUMBER: L.toInt(2).int else: 1
  let deliver = if L.gettop() >= 3 and L.kind(3) == TSTRING: L.toString(3) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startCraft(cur.task, cur.lastView, item, count, deliver, recip)
  L.pushbool(true)
  1

proc luaBotSmelt(L: PState): cint {.cdecl.} =
  ## bot.smelt(item, [count]) -> smelt an item in a nearby furnace (harvesting wood for charcoal if needed).
  let item = L.toString(1)
  let count = if L.gettop() >= 2 and L.kind(2) == TNUMBER: L.toInt(2).int else: 8
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startSmelt(cur.task, cur.lastView, item, count, recip)
  L.pushbool(true)
  1

proc luaBotMineResource(L: PState): cint {.cdecl.} =
  ## Safely mine natural blocks. An optional third true keeps the haul for building.
  let item = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: "cobblestone"
  let count = if L.gettop() >= 2 and L.kind(2) == TNUMBER: L.toInt(2).int else: 16
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startMiningResource(cur.task, cur.lastView, item, count, recip)
  cur.task.mineCargo.retain = L.kind(3) == TBOOLEAN and L.toBool(3)
  L.pushbool(true)
  1

proc luaBotTendCrops(L: PState): cint {.cdecl.} =
  ## bot.tend_crops() -> harvest mature crops nearby, replant, and store surplus.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startFarming(cur.task, cur.lastView, recip, bed = cur.observedFarmBed())
  L.pushbool(true)
  1

proc supplyPosition(L: PState, first: cint): Option[BlockPos] =
  ## Only explicit job coordinates select standalone stock. Validate before starting.
  if L.gettop() < first: return none(BlockPos)
  const sig = "supply chest (x, y, z)"
  some((L.reqCoordInt(first,sig,"x"), L.reqCoordInt(first+1,sig,"y"),
        L.reqCoordInt(first+2,sig,"z")))

proc luaBotEnchantGear(L: PState): cint {.cdecl.} =
  ## bot.enchant_gear([target], [deliver_to], [supply_x, y, z]) -> build/use enchanting table, enchant gear, equip or deliver.
  let target = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: "gear"
  let deliver = if L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let source = L.supplyPosition(3)
  startEnchanting(cur.task, cur.lastView, target, deliver, recip)
  cur.task.supplyAt = source
  L.pushbool(true)
  1

proc luaBotQueue(L: PState): cint {.cdecl.} =
  ## bot.queue(actionTable, [summary]) -> push a task onto the persistent SQLite FIFO queue.
  if L.kind(1) != TTABLE:
    L.pushbool(false)
    return 1
  let payload = $L.toJson(1)
  let summary = if L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: payload
  let id = enqueueTask(cur.name, summary, payload)
  L.pushbool(id > 0)
  1

proc luaBotQueued(L: PState): cint {.cdecl.} =
  ## bot.queued() -> array of {id, summary, payload} in FIFO order from SQLite.
  let rows = listQueuedTasks(cur.name)
  L.createtable(rows.len.cint, 0)
  for i, row in rows:
    L.createtable(0, 3)
    L.pushinteger(row.id)
    L.setfield(-2, "id")
    L.pushstring(row.summary)
    L.setfield(-2, "summary")
    L.pushstring(row.payload)
    L.setfield(-2, "payload")
    L.seti(-2, i + 1)
  1

proc luaBotCancelAll(L: PState): cint {.cdecl.} =
  ## bot.cancel_all() -> stop active task, clear FIFO queue, and cancel background jobs.
  clearTask(cur.task)
  cur.hasSuspendedTask = false
  clearActiveTask(cur.name)
  clearQueuedTasks(cur.name)
  cancelAsyncJobs(cur.name)
  L.pushbool(true)
  1

proc luaBotMineBlock(L: PState): cint {.cdecl.} =
  ## bot.mine_block(x, y, z, [protectStructures]) -> walk to and mine one block.
  const Sig = "bot.mine_block(x, y, z)"
  let pos: BlockPos = (L.reqCoordInt(1, Sig, "x"), L.reqCoordInt(2, Sig, "y"), L.reqCoordInt(3, Sig, "z"))
  let protect = L.gettop() >= 4 and L.toBool(4)
  if protect:
    let existing = cur.localBlockAt(pos)
    if isProtectedBreakTarget(existing) or
        (cur.lastView.nearStructure and existing in ["cobblestone", "cobbled_deepslate"]):
      L.pushbool(false)
      L.pushstring("Refused to break protected block " & existing & " at (" & $pos.x & "," & $pos.y & "," & $pos.z & ").")
      return 2
    # Hard base-hull no-dig guard for autonomous surface terrain digging (#87).
    if not cur.inChat and cur.observedHull().isSome and
        cur.observedHull().get().contains(pos.x, pos.z) and
        pos.y <= int(floor(cur.lastView.y)):
      const surfaceSoil = ["grass_block", "dirt", "coarse_dirt", "rooted_dirt", "podzol",
        "mycelium", "stone", "andesite", "granite", "diorite", "sand", "gravel", "clay",
        "snow_block"]
      if existing in surfaceSoil:
        var nearSign = false
        let ms = cur.memory{"basePlan", "mineSign"}
        if ms != nil and ms.kind == JArray and ms.len == 3:
          let mx = ms[0].getInt()
          let mz = ms[2].getInt()
          if max(abs(pos.x - mx), abs(pos.z - mz)) <= 3: nearSign = true
        if not nearSign:
          L.pushbool(false)
          L.pushstring("Refused ad-hoc surface digging inside the base hull at (" &
            $pos.x & "," & $pos.y & "," & $pos.z & ").")
          return 2
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startMineBlock(cur.task, cur.lastView, pos, recip, protectStructures = protect)
  L.pushbool(true)
  1

proc luaBotPlaceBlock(L: PState): cint {.cdecl.} =
  ## bot.place_block(x, y, z, item) -> walk near and place a carried block.
  const Sig = "bot.place_block(x, y, z, item)"
  let pos: BlockPos = (L.reqCoordInt(1, Sig, "x"), L.reqCoordInt(2, Sig, "y"), L.reqCoordInt(3, Sig, "z"))
  var item = L.reqNonEmptyStr(4, Sig, "item").toLowerAscii()
  if item.startsWith("minecraft:"): item = item[10..^1]
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  # An explicit "double" requests an in-place slab merge, never an ordinary placement.
  let join = L.gettop() == 5 and L.kind(5) == TSTRING and L.toString(5) == "double"
  if join and not item.endsWith("_slab"):
    raise newException(LuaError, "A double slab requires a slab item.")
  if not join:
    let existing = cur.localBlockAt(pos)
    if isProtectedPlacementTarget(existing):
      L.pushbool(false)
      L.pushstring("Refused to replace protected block " & existing & " at (" & $pos.x & "," & $pos.y & "," & $pos.z & ").")
      return 2
  startPlaceBlock(cur.task, cur.lastView, pos, item, recip)
  cur.task.joinSlab = join
  L.pushbool(true)
  1

proc luaBotUseItemAt(L: PState): cint {.cdecl.} =
  ## bot.use_item_at(x, y, z, item, [safeFreeForm]) -> walk within reach, aim at block, and use held item (or bare hand).
  const Sig = "bot.use_item_at(x, y, z, item)"
  let pos: BlockPos = (L.reqCoordInt(1, Sig, "x"), L.reqCoordInt(2, Sig, "y"), L.reqCoordInt(3, Sig, "z"))
  var item = if L.gettop() >= 4 and L.kind(4) == TSTRING: L.toString(4).strip().toLowerAscii() else: "hand"
  if item.startsWith("minecraft:"): item = item[10..^1]
  if item.len == 0: item = "hand"
  let safeFree = L.gettop() >= 5 and L.toBool(5)
  if safeFree:
    if isHazardousUseItem(item):
      L.pushbool(false)
      L.pushstring("Refused hazardous item " & item & " for free-form use_held.")
      return 2
    if item == "hand":
      let existing = cur.localBlockAt(pos)
      if existing.len > 0 and not isSafeInteractBlock(existing):
        L.pushbool(false)
        L.pushstring("Block " & existing & " at (" & $pos.x & "," & $pos.y & "," & $pos.z & ") is not a safe interactive block.")
        return 2
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startUseHeld(cur.task, cur.lastView, pos, item, recip)
  L.pushbool(true)
  1

proc luaBotLightPortal(L: PState): cint {.cdecl.} =
  ## bot.light_portal([x, y, z]) -> locate the nearest Nether portal obsidian frame and ignite it with flint_and_steel.
  let pos: BlockPos = if L.gettop() >= 3 and L.kind(1) == TNUMBER and L.kind(2) == TNUMBER and L.kind(3) == TNUMBER:
    (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  else:
    (0, -999, 0)
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startLightPortal(cur.task, cur.lastView, pos, recip)
  L.pushbool(true)
  1

proc luaBotVisitNether(L: PState): cint {.cdecl.} =
  ## bot.visit_nether() -> enter the nearest lit Nether portal, step clear safely, and return to the overworld.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startVisitNether(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotBreedAnimals(L: PState): cint {.cdecl.} =
  ## bot.breed_animals([species], [supply_x, y, z]) -> feed eligible livestock pairs below the population cap and shear sheep.
  let species = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let source = L.supplyPosition(2)
  startLivestockCare(cur.task, cur.lastView, species, none(BlockPos), recip)
  cur.task.supplyAt = source
  L.pushbool(true)
  1

proc luaBotHerdAnimals(L: PState): cint {.cdecl.} =
  ## bot.herd_animals(x, y, z, [species]) -> lure nearby cows, sheep, or chickens into the pasture at (x, y, z).
  let pos: BlockPos = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  let species = if L.gettop() >= 4 and L.kind(4) == TSTRING: L.toString(4) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startLivestockCare(cur.task, cur.lastView, species, some(pos), recip)
  L.pushbool(true)
  1

proc luaBotBuildRoad(L: PState): cint {.cdecl.} =
  ## bot.build_road(x1, z1, x2, z2) -> build a 2-wide connecting road using shovel paths or cobblestone.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startBuildRoad(cur.task, cur.lastView, L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int, recip)
  L.pushbool(true)
  1

proc luaBotBuildFarm(L: PState): cint {.cdecl.} =
  ## bot.build_farm(x, y, z[, preferExisting]) -> locate the shared bed first for idle work.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startBuildFarm(cur.task, cur.lastView, L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, recip,
    preferExisting = L.gettop() >= 4 and L.kind(4) == TBOOLEAN and L.toBool(4))
  L.pushbool(true)
  1

proc luaBotBaseUpkeep(L: PState): cint {.cdecl.} =
  ## Routine upkeep uses existing storage. Only an explicit expansion may create a new bay.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let expand = L.gettop() == 1 and L.kind(1) == TSTRING and L.toString(1) == "expand"
  startBaseUpkeep(cur.task, cur.lastView, recip, expand)
  L.pushbool(true)
  1

proc luaBotTradeVillager(L: PState): cint {.cdecl.} =
  ## bot.trade_villager([item], [count], [supply_x, y, z]) -> inspect nearby villager offers and complete legitimate trades.
  let item = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let count = if L.gettop() >= 2 and L.kind(2) == TNUMBER: L.toInt(2).int else: 1
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let source = L.supplyPosition(3)
  startTrading(cur.task, cur.lastView, item, count, recip)
  cur.task.supplyAt = source
  L.pushbool(true)
  1

proc luaBotGoFishing(L: PState): cint {.cdecl.} =
  ## bot.go_fishing([count]) -> cast a fishing rod in open water, reel bites, and store caught fish.
  let count = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 3
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startFishing(cur.task, cur.lastView, count, recip)
  L.pushbool(true)
  1

proc luaBotSailBoat(L: PState): cint {.cdecl.} =
  ## bot.sail_boat(x, z) -> place and board a boat to cross water toward (x, z) and dismount safely.
  let dx = L.coordinateNumber(1)
  let dz = L.coordinateNumber(2)
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startSailBoat(cur.task, cur.lastView, dx, dz, recip)
  L.pushbool(true)
  1

proc luaBotDefend(L: PState): cint {.cdecl.} =
  ## bot.defend() -> engage manageable nearby hostile mobs or tactically retreat when low on health/outnumbered.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  if cur.task.kind notin [tkNone, tkCombat, tkDeathRecovery, tkHuntMobs, tkExtinguish] and
      not cur.task.finished and not cur.hasSuspendedTask:
    cur.suspendedTask = cur.task
    cur.suspendedTask.waitingQueryId = 0
    cur.suspendedTask.waitingQueryKind = ""
    cur.suspendedTask.nav.waitingPath = false
    cur.hasSuspendedTask = true
    cur.suspendedAtTick = tickNow
  startCombat(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotRecoverDeath(L: PState): cint {.cdecl.} =
  ## bot.recover_death() -> return to the recorded death location, collect dropped gear, re-equip armor, and clear marker.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startDeathRecovery(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotSalvageDrops(L: PState): cint {.cdecl.} =
  ## bot.salvage_drops([repair_crater]) -> keep pickups on hand unless explicitly recovering a blast site.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let repairCrater = if L.gettop() >= 1 and L.kind(1) == TBOOLEAN: L.toBool(1) else: false
  if cur.task.kind notin [tkNone, tkCombat, tkDeathRecovery, tkSalvageDrops, tkExtinguish] and
      not cur.task.finished and not cur.hasSuspendedTask:
    cur.suspendedTask = cur.task
    cur.suspendedTask.waitingQueryId = 0
    cur.suspendedTask.waitingQueryKind = ""
    cur.suspendedTask.nav.waitingPath = false
    cur.hasSuspendedTask = true
    cur.suspendedAtTick = tickNow
  startSalvageDrops(cur.task, cur.lastView, recip, repairCrater)
  cur.task.salvagePostCombat = cur.lastCombatEndTick > 0 and tickNow - cur.lastCombatEndTick in 0..120
  L.pushbool(true)
  1

proc luaBotSleepBed(L: PState): cint {.cdecl.} =
  ## bot.sleep_bed() -> find a nearby Overworld bed, walk to it, and sleep (never in Nether/End).
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startSleep(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotScoutNether(L: PState): cint {.cdecl.} =
  ## bot.scout_nether([dirX], [dirZ], [maxSteps]) -> scout for Nether Fortresses while sneak-bridging gaps/lava.
  let dx = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 1
  let dz = if L.gettop() >= 2 and L.kind(2) == TNUMBER: L.toInt(2).int else: 0
  let steps = if L.gettop() >= 3 and L.kind(3) == TNUMBER: L.toInt(3).int else: 8
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startNetherScout(cur.task, cur.lastView, dx, dz, steps, recip)
  L.pushbool(true)
  1

proc luaBotBarterPiglins(L: PState): cint {.cdecl.} =
  ## bot.barter_piglins([count]) -> equip gold armor, toss gold_ingot to neutral Piglins, collect drops.
  let count = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 4
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startBarterPiglins(cur.task, cur.lastView, count, recip)
  L.pushbool(true)
  1

proc luaBotHuntBlazes(L: PState): cint {.cdecl.} =
  ## bot.hunt_blazes([count]) -> drink Fire Resistance if carried, fight Blazes with shield/bow, collect blaze_rod.
  let count = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 6
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startHuntMobs(cur.task, cur.lastView, "blaze", count, recip)
  L.pushbool(true)
  1

proc luaBotHuntEndermen(L: PState): cint {.cdecl.} =
  ## bot.hunt_endermen([count]) -> engage Endermen and collect ender_pearl drops.
  let count = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 12
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startHuntMobs(cur.task, cur.lastView, "enderman", count, recip)
  L.pushbool(true)
  1

proc luaBotOpenEndPortal(L: PState): cint {.cdecl.} =
  ## bot.open_end_portal() -> break Silverfish spawner & fill empty End Portal frames, or triangulate Stronghold via Eyes of Ender.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startOpenEndPortal(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotEatFood(L: PState): cint {.cdecl.} =
  ## bot.eat_food([prefer]) -> eat the best carried safe food item (or preferred food like "golden_apple").
  let pref = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startEatFood(cur.task, cur.lastView, pref, recip)
  L.pushbool(true)
  1

proc luaBotTidyBase(L: PState): cint {.cdecl.} =
  ## Survey yard damage or isolate foundation and underground lighting work.
  let r = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 12
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let mode = if L.gettop() >= 2: L.reqNonEmptyStr(2, "bot.tidy_base(radius, mode)", "mode") else: "yard"
  var placed: Table[BlockPos, string]
  if mode == "reclaim":
    # One survey only. Require exact historical placement evidence for every member.
    const sig = "bot.tidy_base(radius, reclaim, x,y,z,railKind, ...)"
    if L.gettop() notin [6.cint,10,14,18,22]: raise newException(LuaError, sig)
    var i = 3.cint
    while i < L.gettop():
      let p: BlockPos = (L.reqCoordInt(i,sig,"x"),L.reqCoordInt(i+1,sig,"y"),L.reqCoordInt(i+2,sig,"z"))
      let item = L.reqNonEmptyStr(i+3,sig,"railKind")
      if item notin ["rail","powered_rail"] or p in placed: raise newException(LuaError, sig)
      placed[p] = item
      inc i,4
  elif mode notin ["yard","surface","foundations","audit","breach","rails","gates","cavity"]: raise newException(LuaError, "Unknown survey mode")
  startTidyBase(cur.task, cur.lastView, r, recip)
  if mode != "yard": cur.task.buildingKind = mode
  if mode == "gates":
    cur.task.roadPhase = rdGateScan
    cur.task.status = "surveying nearby fence gateways"
  cur.task.placedRails = move(placed)
  L.pushbool(true)
  1

proc luaBotVillageRoad(L: PState): cint {.cdecl.} =
  ## bot.village_road([x], [z]) -> locate nearest village (or use x, z) and build a lit connecting road with cobble water bridges.
  let vx = if L.gettop() >= 1 and L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
  let vz = if L.gettop() >= 2 and L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startVillageRoad(cur.task, cur.lastView, vx, vz, recip)
  L.pushbool(true)
  1

proc luaBotUpgradeNetherite(L: PState): cint {.cdecl.} =
  ## bot.upgrade_netherite([item]) -> upgrade diamond armor or tool to Netherite at a nearby Smithing Table (preserving enchants).
  let item = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startUpgradeNetherite(cur.task, cur.lastView, item, recip)
  L.pushbool(true)
  1

proc luaBotJoinParty(L: PState): cint {.cdecl.} =
  ## bot.join_party(leader, [role], [goal], [ore]) -> join a player's RPG party with role (vanguard/scout/quartermaster/buddy) & goal (escort/mine_assist/explore/point_assist).
  let leader = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let role = if L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: "buddy"
  let goal = if L.gettop() >= 3 and L.kind(3) == TSTRING: L.toString(3) else: "escort"
  let ore = if L.gettop() >= 4 and L.kind(4) == TSTRING: L.toString(4) else: ""
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startParty(cur.task, cur.lastView, leader, role, goal, ore, recip)
  L.pushbool(true)
  1

proc luaBotLeaveParty(L: PState): cint {.cdecl.} =
  ## bot.leave_party() -> disband/leave the active RPG party.
  clearTask(cur.task)
  L.pushbool(true)
  1

proc luaBotPartyPoint(L: PState): cint {.cdecl.} =
  ## bot.party_point(leader, [verb], [item]) -> act on the block `leader` is currently looking at ('dig', 'torch', 'place').
  let leader = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let verb = if L.gettop() >= 2 and L.kind(2) == TSTRING: L.toString(2) else: "dig"
  let item = if L.gettop() >= 3 and L.kind(3) == TSTRING: L.toString(3) else: "cobblestone"
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let req = %*{"action": "party_point", "leader": leader, "verb": verb, "item": item}
  let (ok, _) = dispatchActionJson(cur.task, cur.lastView, $req, recip)
  L.pushbool(ok)
  1

proc luaBotExtinguish(L: PState): cint {.cdecl.} =
  ## bot.extinguish() -> jump into nearby water, pour a carried water bucket, or eat/drink Fire Resistance when on fire.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  if cur.task.kind != tkExtinguish:
    cur.suspendCurrentTask("to put out fire")
  startExtinguish(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotLightBase(L: PState): cint {.cdecl.} =
  ## bot.light_base([radius]) -> scan blockLight==0 dark spots around base and place torches (also counts open doors).
  let r = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 12
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startLightBase(cur.task, cur.lastView, r, recip)
  L.pushbool(true)
  1

proc luaBotNearStructure(L: PState): cint {.cdecl.} =
  ## bot.near_structure() -> true when player base structures (chests, planks, beds, doors) are within 4 blocks.
  L.pushbool(cur.lastView.nearStructure)
  1

proc luaBotEscapePit(L: PState): cint {.cdecl.} =
  ## bot.escape_pit() -> carve a 1-block natural stair step out of a >=2-block pit and climb onto the ledge.
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startEscapePit(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotDropItem(L: PState): cint {.cdecl.} =
  ## bot.drop_item(item, [count]) -> toss carried items cleanly to share or free inventory slots.
  var item = L.toString(1).strip().toLowerAscii()
  if item.startsWith("minecraft:"): item = item[10..^1]
  let count = if L.gettop() >= 2 and L.kind(2) == TNUMBER: max(1, L.toInt(2).int) else: 64
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startDropItem(cur.task, cur.lastView, item, count, recip)
  L.pushbool(true)
  1

proc luaBotChestPut(L: PState): cint {.cdecl.} =
  ## bot.chest_put(x, y, z, item, [count]) -> deposit items into an ordinary chest.
  const Sig = "bot.chest_put(x, y, z, item, [count])"
  let pos: BlockPos = (L.reqCoordInt(1, Sig, "x"), L.reqCoordInt(2, Sig, "y"), L.reqCoordInt(3, Sig, "z"))
  let item = L.reqNonEmptyStr(4, Sig, "item")
  let count = if L.gettop() >= 5 and L.kind(5) == TNUMBER: L.toInt(5).int else: 64
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startChestTransfer(cur.task, cur.lastView, pos, item, count, true, recip)
  L.pushbool(true)
  1

proc luaBotChestTake(L: PState): cint {.cdecl.} =
  ## bot.chest_take(x, y, z, item, [count]) -> withdraw items from an ordinary chest.
  const Sig = "bot.chest_take(x, y, z, item, [count])"
  let pos: BlockPos = (L.reqCoordInt(1, Sig, "x"), L.reqCoordInt(2, Sig, "y"), L.reqCoordInt(3, Sig, "z"))
  let item = L.reqNonEmptyStr(4, Sig, "item")
  let count = if L.gettop() >= 5 and L.kind(5) == TNUMBER: L.toInt(5).int else: 64
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startChestTransfer(cur.task, cur.lastView, pos, item, count, false, recip)
  L.pushbool(true)
  1

proc luaBotTask(L: PState): cint {.cdecl.} =
  ## bot.task() -> {kind, status, active, ok, message, suspended} describing the current Nim task.
  L.createtable(0, 6)
  L.pushstring($cur.task.kind)
  L.setfield(-2, "kind")
  L.pushstring(cur.task.status)
  L.setfield(-2, "status")
  L.pushbool(cur.task.kind != tkNone and not cur.task.finished)
  L.setfield(-2, "active")
  L.pushbool(cur.task.ok)
  L.setfield(-2, "ok")
  L.pushstring(cur.task.message)
  L.setfield(-2, "message")
  L.pushbool(cur.hasSuspendedTask)
  L.setfield(-2, "suspended")
  1

proc luaBotJobs(L: PState): cint {.cdecl.} =
  ## bot.jobs() -> array of active background async jobs (e.g. burning furnaces) from SQLite.
  let rows = listActiveAsyncJobs(cur.name)
  L.createtable(rows.len.cint, 0)
  for i, job in rows:
    L.createtable(0, 8)
    L.pushinteger(job.id)
    L.setfield(-2, "id")
    L.pushstring(job.kind)
    L.setfield(-2, "kind")
    L.pushstring(job.outputItem)
    L.setfield(-2, "output")
    L.pushinteger(job.loadedCount)
    L.setfield(-2, "loaded")
    L.pushinteger(job.collectedCount)
    L.setfield(-2, "collected")
    L.pushinteger(job.x)
    L.setfield(-2, "x")
    L.pushinteger(job.y)
    L.setfield(-2, "y")
    L.pushinteger(job.z)
    L.setfield(-2, "z")
    L.seti(-2, i + 1)
  1

proc luaBotCount(L: PState): cint {.cdecl.} =
  ## bot.count(itemOrPattern) -> count matching items in carried inventory.
  L.pushinteger(cur.lastView.countCarried(L.toString(1)))
  1

proc luaBotRunAction(L: PState): cint {.cdecl.} =
  ## bot.run_action(actionTable) -> dispatch the unified JSON action handler.
  if L.kind(1) != TTABLE:
    L.pushbool(false)
    L.pushstring("action must be a table")
    return 2
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  let (ok, msg) = dispatchActionJson(cur.task, cur.lastView, $L.toJson(1), recip)
  L.pushbool(ok)
  L.pushstring(msg)
  2

proc luaBotEscapeUnderground(L: PState): cint {.cdecl.} =
  ## bot.escape_underground() -> surveyed safe survival underground escape (#131).
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startUndergroundEscape(cur.task, cur.lastView, recip)
  L.pushbool(true)
  1

proc luaBotCrouch(L: PState): cint {.cdecl.} =
  ## bot.crouch([ticks]) -> actually crouch/sneak in-game for `ticks` (default 100 = 5s; 0 stands up) (#62).
  let ticks = if L.gettop() >= 1 and L.kind(1) == TNUMBER: L.toInt(1).int else: 100
  let recip = if cur.inChat: cur.activeChat.recipient else: ""
  startCrouch(cur.task, cur.lastView, ticks, recip)
  L.pushbool(true)
  1

proc registerBotApi*(L: PState) =
  ## Register the clean `bot` table for reflexive Lua policies and AI scripting.
  L.createtable(0, 22)
  L.setFn("stop", luaBotStop)
  L.setFn("escape_underground", luaBotEscapeUnderground)
  L.setFn("crouch", luaBotCrouch)
  L.setFn("goto_pos", luaBotGoto)
  L.setFn("follow", luaBotFollow)
  L.setFn("harvest_trees", luaBotHarvestTrees)
  L.setFn("build", luaBotBuild)
  L.setFn("build_near", luaBotBuildNear)
  L.setFn("unfinished_builds", luaBotUnfinishedBuilds)
  L.setFn("build_ascii", luaBotBuildAscii)
  L.setFn("place_sign", luaBotPlaceSign)
  L.setFn("lay_rails", luaBotLayRails)
  L.setFn("build_dwarven_hall", luaBotBuildDwarvenHall)
  L.setFn("remodel_building", luaBotRemodelBuilding)
  L.setFn("demolish", luaBotDemolish)
  L.setFn("craft", luaBotCraft)
  L.setFn("smelt", luaBotSmelt)
  L.setFn("mine_resource", luaBotMineResource)
  L.setFn("tend_crops", luaBotTendCrops)
  L.setFn("enchant_gear", luaBotEnchantGear)
  L.setFn("queue", luaBotQueue)
  L.setFn("queued", luaBotQueued)
  L.setFn("cancel_all", luaBotCancelAll)
  L.setFn("mine_block", luaBotMineBlock)
  L.setFn("place_block", luaBotPlaceBlock)
  L.setFn("use_item_at", luaBotUseItemAt)
  L.setFn("light_portal", luaBotLightPortal)
  L.setFn("visit_nether", luaBotVisitNether)
  L.setFn("breed_animals", luaBotBreedAnimals)
  L.setFn("herd_animals", luaBotHerdAnimals)
  L.setFn("build_road", luaBotBuildRoad)
  L.setFn("build_farm", luaBotBuildFarm)
  L.setFn("base_upkeep", luaBotBaseUpkeep)
  L.setFn("trade_villager", luaBotTradeVillager)
  L.setFn("go_fishing", luaBotGoFishing)
  L.setFn("sail_boat", luaBotSailBoat)
  L.setFn("defend", luaBotDefend)
  L.setFn("recover_death", luaBotRecoverDeath)
  L.setFn("salvage_drops", luaBotSalvageDrops)
  L.setFn("sleep_bed", luaBotSleepBed)
  L.setFn("scout_nether", luaBotScoutNether)
  L.setFn("barter_piglins", luaBotBarterPiglins)
  L.setFn("hunt_blazes", luaBotHuntBlazes)
  L.setFn("hunt_endermen", luaBotHuntEndermen)
  L.setFn("open_end_portal", luaBotOpenEndPortal)
  L.setFn("eat_food", luaBotEatFood)
  L.setFn("tidy_base", luaBotTidyBase)
  L.setFn("village_road", luaBotVillageRoad)
  L.setFn("upgrade_netherite", luaBotUpgradeNetherite)
  L.setFn("join_party", luaBotJoinParty)
  L.setFn("leave_party", luaBotLeaveParty)
  L.setFn("party_point", luaBotPartyPoint)
  L.setFn("extinguish", luaBotExtinguish)
  L.setFn("light_base", luaBotLightBase)
  L.setFn("near_structure", luaBotNearStructure)
  L.setFn("escape_pit", luaBotEscapePit)
  L.setFn("drop_item", luaBotDropItem)
  L.setFn("chest_put", luaBotChestPut)
  L.setFn("chest_take", luaBotChestTake)
  L.setFn("task", luaBotTask)
  L.setFn("jobs", luaBotJobs)
  L.setFn("count", luaBotCount)
  L.setFn("run_action", luaBotRunAction)
  L.setglobal("bot")
