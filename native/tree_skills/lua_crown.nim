## Decode the already identified trunk and present its confirmed cells to Lua.

import
  std/[options, sets],
  ../[lua53, lua_fields, lua_values, tree_skills],
  ../terrain_skills/lua_box,
  ./[canopy_pickup, crown, cut_ledger, ground]

proc cellAt*(L: PState, idx: cint): TreeCell =
  ## Read the coordinates of a game block observation.
  TreeCell(x: L.intField(idx, "x").get, y: L.intField(idx, "y").get, z: L.intField(idx, "z").get)

proc pushCell*(L: PState, cell: TreeCell) =
  ## Return a selected block cell to the Lua action adapter.
  L.createtable(0, 3)
  L.pushinteger(cell.x)
  L.setfield(-2, "x")
  L.pushinteger(cell.y)
  L.setfield(-2, "y")
  L.pushinteger(cell.z)
  L.setfield(-2, "z")

proc readCrown*(L: PState, idx: cint, defaultHeight = 1): TreeCrown =
  ## Restore the selected footprint and top from either actor's tree state.
  let idx = L.absIndex(idx)
  result.base = L.cellAt(idx)
  let height = L.intField(idx, "height").get(L.intField(idx, "logs").get(defaultHeight))
  result.top = L.intField(idx, "top").get(result.base.y + height - 1)
  if L.getfield(idx, "cells") == TTABLE:
    let columns = L.absIndex(-1)
    L.pushnil()
    while L.next(columns) != 0:
      result.columns.add TrunkColumn(base: L.cellAt(-1), top: L.intField(-1, "top"))
      L.pop()
  L.pop()

proc recordedCrown(L: PState, index: cint, defaultHeight = 1): TreeCrown =
  ## Preserve the single-column shape of older recorded cuts.
  result = L.readCrown(index, defaultHeight)
  if result.columns.len == 0: result.columns.add TrunkColumn(base: result.base)

proc luaTreeProfile(L: PState): cint {.cdecl.} =
  ## Summarize actual independent column caps from either kind of host observation.
  var tree = L.recordedCrown(1)
  if L.kind(2) == TTABLE:
    let
      survey = L.readBox(2, 3)
      log = L.toString(4)
    if not tree.observeCrown(survey, log):
      L.pushnil()
      return 1
    var profile = tree.profileCrown()
    profile.leafCount = countCrownLeaves(survey, log)
    L.pushRecord(profile)
  else:
    L.pushRecord(tree.profileCrown())
  1

proc luaClientCrownRead(L: PState): cint {.cdecl.} =
  ## Resume the same column scan with axis-aware observations the client has actually received.
  let
    tree = L.recordedCrown(1)
    expected = L.textField(1, "block")
  let scan = clientCrownRead(tree, proc(cell: TreeCell): CrownBlockRead =
    let key = $cell.x & "," & $cell.y & "," & $cell.z
    let kind = L.getfield(2, key.cstring)
    case kind
    of TNIL: result = crownUnrequested
    of TTABLE:
      result = if L.textField(-1, "block") == expected and L.textField(-1, "axis") == "y":
        crownLog
      else: crownEnd
    else: result = crownUnavailable
    L.pop())
  L.pushRecord(scan)
  1

proc luaTreeSpecies(L: PState): cint {.cdecl.} =
  ## Identify a natural log from the observed vanilla block name.
  let species = logSpecies(L.toString(1))
  if species == "": L.pushnil()
  else: L.pushstring(species)
  1

proc luaTreeFoliage(L: PState): cint {.cdecl.} =
  ## Supply leaf names for the client adapter's real block observations.
  L.pushRecord(treeFoliage(L.toString(1)))
  1

proc luaTrunkCells(L: PState): cint {.cdecl.} =
  ## Return every candidate cell in the retained trunk, even after visibility changes.
  let cells = L.recordedCrown(1, 6).trunkCells(L.toBool(2))
  L.createtable(cells.len.cint, 0)
  for index, cell in cells:
    L.pushCell(cell)
    L.seti(-2, index + 1)
  1

proc luaTrunkBounds(L: PState): cint {.cdecl.} =
  ## Return exact survey bounds for the accepted rooted columns.
  let (low, high) = L.recordedCrown(1).trunkBounds()
  for coordinate in [low.x, low.y, low.z, high.x, high.y, high.z]:
    L.pushinteger(coordinate)
  6

proc luaRemainingTrunk(L: PState): cint {.cdecl.} =
  ## Confirm the still present logs against the selected columns and caps.
  let logs = L.recordedCrown(1).remainingLogs(L.readBox(2, 3), L.toString(4))
  L.createtable(logs.len.cint, 0)
  for index, log in logs:
    L.pushCell(log.cell)
    L.pushstring(log.blockName)
    L.setfield(-2, "block")
    L.seti(-2, index + 1)
  1

proc luaLocalTrunkLogs(L: PState): cint {.cdecl.} =
  ## Bind the local observations and temporary block keys used by the climbing skill.
  var
    observed: seq[TreeHit]
    supports: HashSet[string]
    index = 1
  while L.geti(1, index) == TTABLE:
    observed.add TreeHit(cell: L.cellAt(-1), blockName: L.textField(-1, "block"))
    L.pop()
    inc index
  L.pop()
  L.pushnil()
  while L.next(5) != 0:
    if L.toBool(-1): supports.incl L.toString(-2)
    L.pop()
  let base = TreeCell(x: L.toInt(2).int, y: L.toInt(3).int, z: L.toInt(4).int)
  let logs = localTrunkLogs(observed, base, supports)
  L.createtable(logs.len.cint, 0)
  for i, log in logs:
    L.pushCell(log.cell)
    L.seti(-2, i + 1)
  1

proc luaDropFootprint(L: PState): cint {.cdecl.} =
  ## Expose the interaction footprint used by the tree pickup search.
  L.pushRecord(dropFootprint(L.toNumber(1), L.toNumber(2)))
  1

proc luaTrunkState(L: PState): cint {.cdecl.} =
  ## An unavailable trunk observation cannot settle a retained cut.
  if L.kind(1) != TTABLE: return 0
  let left = L.rawLen(1).int
  let original = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  L.pushRecord(trunkState(left, original))
  L.pushinteger(left)
  2

proc luaForestryCutResolution(L: PState): cint {.cdecl.} =
  let left = if L.kind(2) == TTABLE: some(L.rawLen(2).int) else: none(int)
  let blocker = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  L.pushRecord(forestryCutResolution(left, L.intField(1, "trunkLogs"), L.cellAt(1),
    L.toBool(4), L.boolField(1, "hand"), blocker))
  1

proc luaPrepareForestryCut(L: PState): cint {.cdecl.} =
  ## Preserve the originally selected species and complete ordered trunk footprint.
  let
    base = L.cellAt(1)
    height = L.intField(1, "height").get(1)
  var tree = RootedTree(x: base.x, y: base.y, z: base.z, species: L.textField(1, "species"),
    height: height, top: L.intField(1, "top").get(base.y + height - 1))
  if L.getfield(1, "cells") == TTABLE:
    let rows = L.gettop()
    var index = 1
    while L.geti(rows, index) == TTABLE:
      let cell = L.cellAt(-1)
      tree.cells.add ObservedTrunk(x: cell.x, y: cell.y, z: cell.z,
        top: L.intField(-1, "top").get(tree.top))
      L.pop()
      inc index
    L.pop()
  L.pop()
  let hand = if L.kind(8) == TBOOLEAN: some(L.toBool(8)) else: none(bool)
  L.pushRecord(prepareForestryCut(tree, L.toString(2), L.toString(3), L.toInt(4).int,
    L.toInt(5).int, L.toInt(6).int, L.toInt(7).int, hand))
  1

proc luaOpeningTrunkCount(L: PState): cint {.cdecl.} =
  ## Bind only extant, currently observed trunk blocks.
  let count = if L.kind(1) == TTABLE: some(L.rawLen(1).int) else: none(int)
  L.pushRecord(openingTrunkCount(count))
  1

proc luaForestryTally(L: PState): cint {.cdecl.} =
  ## Project a confirmed delta into the current and cumulative forestry totals.
  L.pushRecord(forestryTally(L.toString(1), L.toString(2), L.toInt(3, 0).int,
    L.toInt(4, 0).int, L.toInt(5, 0).int, L.toInt(6).int))
  1

proc luaRetainedCutRead(L: PState): cint {.cdecl.} =
  let seen = if L.kind(2) == TTABLE: L.optionalTextField(2, "block") else: none(string)
  let axis = if L.kind(2) == TTABLE: L.textField(2, "axis") else: ""
  L.pushRecord(retainedCutRead(L.toString(1), seen, axis, L.toBool(3)))
  1

proc luaTreePickupCount(L: PState): cint {.cdecl.} =
  L.pushRecord(treePickupCount(L.toInt(1).int, L.toInt(2).int))
  1

proc treeDrops(L: PState, list: cint): seq[TreeDrop] =
  ## Decode only the actually observed positions and species.
  if L.kind(list) != TTABLE: return
  var i = 1
  while L.geti(list, i) == TTABLE:
    let index = L.absIndex(-1)
    result.add TreeDrop(x: L.numberField(index, "x"), y: L.numberField(index, "y"),
      z: L.numberField(index, "z"), item: L.textField(index, "item"))
    L.pop()
    inc i
  L.pop()

proc luaTreePickupState(L: PState): cint {.cdecl.} =
  ## Distinguish confirmed inventory from a visible drop and an unreadable retained pickup.
  let carried = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  L.pushRecord(treePickupState(L.toString(1), L.intField(2, "pickupBefore"), carried,
    L.intField(2, "trunkLogs"), L.treeDrops(4), L.toBool(5)))
  1

proc luaCanopySupports(L: PState): cint {.cdecl.} =
  ## Project actual observed drops onto possible support blocks for either adapter.
  let
    complete = L.toBool(5)
    drops = if complete: L.treeDrops(4) else: @[]
  L.pushRecord(canopySupports(L.recordedCrown(1), L.toString(2), L.toNumber(3), drops, complete))
  1

proc registerCrown*(L: PState) =
  ## Expose the same measured trunk profile and cut scope to both actor adapters.
  L.register("nativeTreeProfile", luaTreeProfile)
  L.register("nativeClientCrownRead", luaClientCrownRead)
  L.register("nativeTreeSpecies", luaTreeSpecies)
  L.register("nativeTreeFoliage", luaTreeFoliage)
  L.register("nativeTrunkCells", luaTrunkCells)
  L.register("nativeTrunkBounds", luaTrunkBounds)
  L.register("nativeRemainingTrunk", luaRemainingTrunk)
  L.register("nativeLocalTrunkLogs", luaLocalTrunkLogs)
  L.register("nativeTreeDropFootprint", luaDropFootprint)
  L.register("nativeTrunkState", luaTrunkState)
  L.register("nativeForestryCutResolution", luaForestryCutResolution)
  L.register("nativePrepareForestryCut", luaPrepareForestryCut)
  L.register("nativeOpeningTrunkCount", luaOpeningTrunkCount)
  L.register("nativeForestryTally", luaForestryTally)
  L.register("nativeRetainedCutRead", luaRetainedCutRead)
  L.register("nativeTreePickupCount", luaTreePickupCount)
  L.register("nativeTreePickupState", luaTreePickupState)
  L.register("nativeCanopySupports", luaCanopySupports)
