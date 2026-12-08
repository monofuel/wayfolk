## Present observed blocks and existing building plans to the expansion geometry.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../structure_skills/building,
  ../terrain_skills/lua_box,
  ./[chest_places, expansion]

proc knownCell(L: PState, index: cint): Option[ChestCell] =
  ## Ignore an incomplete cell without using the world origin as a substitute.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome:
    return some(ChestCell(x: x.get(), y: y.get(), z: z.get()))

proc cell(L: PState, index: cint): ChestCell =
  ## Read an exact coordinate from the placement planner.
  L.knownCell(index).get()

proc addFixture(fixtures: var seq[ExpansionFurniture], cell: Option[ChestCell], item: string) =
  ## Add only known furniture geometry to existing reservations.
  if cell.isSome:
    let p = cell.get()
    fixtures.add ExpansionFurniture(x: p.x, y: p.y, z: p.z, item: item)

proc addFurniture(L: PState, rows: cint, fixtures: var seq[ExpansionFurniture]) =
  ## Read the existing furniture list in order before inspecting or extending it.
  if L.kind(rows) != TTABLE: return
  let list = L.absIndex(rows)
  var row = 1
  while L.geti(list, row) == TTABLE:
    fixtures.addFixture(L.knownCell(-1), L.textField(-1, "item"))
    L.pop()
    inc row
  L.pop()

proc luaStorageExpansionReservations(L: PState): cint {.cdecl.} =
  ## Protect planned furniture, workstations and both halves of the drop-off.
  var fixtures: seq[ExpansionFurniture]
  if L.kind(1) == TTABLE:
    L.pushnil()
    while L.next(1) != 0:
      if L.kind(-1) == TTABLE:
        discard L.getfield(-1, "furniture")
        L.addFurniture(-1, fixtures)
        L.pop()
      L.pop()
  fixtures.addFixture(L.knownCell(2), "crafting_table")
  fixtures.addFixture(L.knownCell(3), "furnace")
  let dropOff = L.knownCell(4)
  fixtures.addFixture(dropOff, "chest")
  if dropOff.isSome:
    let otherX = L.intField(4, "x2")
    if otherX.isSome:
      let p = dropOff.get()
      fixtures.addFixture(some(ChestCell(x: otherX.get(), y: p.y, z: p.z)), "chest")
  L.pushRecord(expansionReservations(fixtures))
  1

proc observedSupport(L: PState, row: cint): bool =
  ## Require an actually observed lower chest inventory.
  if L.kind(row) != TTABLE: return false
  let hasItems = L.getfield(row, "items") == TTABLE
  L.pop()
  expansionSupport(L.textField(row, "block"), L.intField(row, "containerSlots").get(0), hasItems)

proc luaStorageExpansionSupport(L: PState): cint {.cdecl.} =
  ## Recheck the same single chest beneath a retained upper plan.
  L.pushbool(L.observedSupport(1))
  1

proc luaStorageExpansionPlan(L: PState): cint {.cdecl.} =
  ## Return the existing saved placement fields for one verified candidate.
  if L.kind(1) != TTABLE:
    L.pushnil()
    return 1
  var site = ExpansionSite(floor: L.textField(1, "floor"), raised: L.boolField(1, "raised"))
  discard L.getfield(1, "cell")
  let target = L.knownCell(-1)
  L.pop()
  discard L.getfield(1, "stand")
  let stand = L.knownCell(-1)
  L.pop()
  if target.isNone or stand.isNone:
    L.pushnil()
    return 1
  site.cell = target.get()
  site.stand = stand.get()
  let labeled = if L.kind(7) == TBOOLEAN: some(L.toBool(7)) else: none(bool)
  L.pushRecord(expansionPlan(site, L.toString(2), L.toString(3), L.toString(5), L.toString(6),
    L.observedSupport(4), labeled))
  1

proc luaAdoptStorageExpansionFurniture(L: PState): cint {.cdecl.} =
  ## Append the confirmed chest record without replacing any existing furniture.
  var added = false
  let target = L.knownCell(2)
  if L.kind(1) == TTABLE and target.isSome and L.textField(2, "phase") == "placed":
    var fixtures: seq[ExpansionFurniture]
    L.addFurniture(1, fixtures)
    let fixture = placedExpansionFurniture(fixtures, target.get(), L.textField(2, "category"))
    if fixture.isSome:
      L.pushRecord(fixture.get())
      L.seti(1, L.rawLen(1).int + 1)
      added = true
  L.pushbool(added)
  1

proc room(L: PState): ExpansionRoom =
  ## Decode a room and its protected furniture from the observed scan.
  let plan = BuildingPlan(x0: L.intField(2, "x0").get(), x1: L.intField(2, "x1").get(),
    z0: L.intField(2, "z0").get(), z1: L.intField(2, "z1").get(),
    floorY: L.intField(2, "floorY").get(), doorX: L.intField(2, "doorX").get(),
    doorZ: L.intField(2, "doorZ").get())
  ExpansionRoom(plan: plan, blocks: L.readSparseCells(1), furniture: L.readSparseCells(3))

proc luaExpansionSites(L: PState): cint {.cdecl.} =
  ## Rank the eligible lower and upper storage cells.
  var
    cells: seq[ChestCell]
    row = 1
  while L.geti(4, row) == TTABLE:
    cells.add L.cell(-1)
    L.pop()
    inc row
  L.pop()
  let feet = Feet(x: L.numberField(5, "x"), y: L.numberField(5, "y"), z: L.numberField(5, "z"))
  L.pushRecord(L.room().expansionSites(cells, feet))
  1

proc luaExpansionStance(L: PState): cint {.cdecl.} =
  ## Recheck a saved chest placement without moving or spending anything.
  var prefer = none(ChestCell)
  if L.kind(6) == TTABLE: prefer = some(L.cell(6))
  let target = L.cell(4)
  let checked = L.room().expansionStance(target, L.toString(5), prefer, L.toInt(7).int)
  L.pushRecord(checked.stand)
  L.pushRecord(checked.reason)
  2

proc registerChestExpansion*(L: PState) =
  ## Share the same observed storage geometry between planning and rechecking.
  L.register("nativeStorageExpansionSites", luaExpansionSites)
  L.register("nativeStorageExpansionStance", luaExpansionStance)
  L.register("nativeStorageExpansionReservations", luaStorageExpansionReservations)
  L.register("nativeStorageExpansionSupport", luaStorageExpansionSupport)
  L.register("nativeStorageExpansionPlan", luaStorageExpansionPlan)
  L.register("nativeAdoptStorageExpansionFurniture", luaAdoptStorageExpansionFurniture)
