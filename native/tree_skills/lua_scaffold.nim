## Adapt retained dirt placement records and actual aim observations.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../mining_skills/lua_observed_block,
  ./scaffold

proc readPoint(L: PState, index: cint): Option[ScaffoldPoint] =
  ## Preserve missing positions as unknown rather than assuming a world cell.
  if L.kind(index) != TTABLE: return
  let
    x = L.intField(index, "x")
    y = L.intField(index, "y")
    z = L.intField(index, "z")
  if x.isSome and y.isSome and z.isSome:
    result = some(ScaffoldPoint(cell: (x.get(), y.get(), z.get()), blockName: L.textField(index, "block")))

proc luaScaffoldReceipt(L: PState): cint {.cdecl.} =
  ## Record exactly the same confirmed world edit for either actor's scaffold.
  var receipt = scaffoldReceipt(L.toString(1), L.toString(2), L.toInt(3, -1), L.toInt(4, -1))
  if L.kind(5) == TTABLE and receipt in {srBorrowed, srPlaced, srRestored}:
    let point = L.readPoint(6)
    let field = if receipt == srPlaced: "owned".cstring else: "borrowed".cstring
    if point.isNone or L.getfield(5, field) != TTABLE:
      receipt = srUnknown
    else:
      let (x, y, z) = point.get().cell
      let key = $x & "," & $y & "," & $z
      if receipt == srRestored: L.pushnil()
      else: L.pushvalue(6)
      L.setfield(-2, key.cstring)
  L.pushstring($receipt)
  1

proc luaScaffoldDirtEvidence(L: PState): cint {.cdecl.} =
  ## Read the actual loose item observations and optional center for a candidate cut.
  var
    drops: seq[ScaffoldDrop]
    index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    drops.add ScaffoldDrop(item: L.textField(row, "item"), x: L.numberField(row, "x"), z: L.numberField(row, "z"))
    L.pop()
    inc index
  L.pop()
  var near: Option[tuple[x, z: float64]]
  if L.kind(3) == TTABLE: near = some((x: L.numberField(3, "x"), z: L.numberField(3, "z")))
  let complete = L.kind(2) == TBOOLEAN and L.toBool(2)
  L.pushstring($dirtEvidence(drops, complete, near))
  1

proc luaScaffoldFooting(L: PState): cint {.cdecl.} =
  ## Compare bridge aim and issued intent to the actor's specific placement.
  let
    intent = L.readPoint(1)
    hit = L.readPoint(2)
    target = (L.toInt(3).int, L.toInt(4).int, L.toInt(5).int)
  let safe = intent.isSome and hit.isSome and scaffoldFooting(intent.get(),
    ScaffoldFooting(hit: hit.get(), face: L.intField(2, "face").get(-1)), target, L.toString(6))
  L.pushbool(safe)
  1

proc luaScaffoldOrder(L: PState): cint {.cdecl.} =
  ## Return only the ordered keys of already recorded owned blocks.
  var entries: seq[ScaffoldEntry]
  L.pushnil()
  while L.next(1) != 0:
    let cell = L.readPoint(L.absIndex(-1))
    if cell.isSome: entries.add ScaffoldEntry(key: L.toString(-2), height: cell.get().cell.y)
    L.pop()
  scaffoldOrder(entries)
  L.createtable(entries.len.cint, 0)
  for index, entry in entries:
    L.pushstring(entry.key)
    L.seti(-2, index + 1)
  1

proc luaDirtPickupConfirmed(L: PState): cint {.cdecl.} =
  L.pushbool(dirtPickupConfirmed(L.toInt(1, -1), L.toInt(2, -1)))
  1

proc feet(L: PState, index: cint): Feet =
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaDirtUnderfoot(L: PState): cint {.cdecl.} =
  let cut = L.readPoint(1)
  L.pushbool(cut.isSome and dirtUnderfoot(cut.get().cell, L.feet(2)))
  1

proc luaDirtReturnSupport(L: PState): cint {.cdecl.} =
  let cut = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  L.pushbool(L.kind(4) == TTABLE and dirtReturnSupport(cut, L.feet(4)))
  1

proc luaDirtStanceReached(L: PState): cint {.cdecl.} =
  L.pushbool(L.kind(1) == TTABLE and dirtStanceReached(L.feet(1), L.feet(2), L.boolField(2, "onGround")))
  1

proc luaDirtCutRead(L: PState): cint {.cdecl.} =
  L.pushRecord(dirtCutRead(L.readBreakObservation(2), L.textField(1, "block"), L.boolField(1, "attempted"),
    L.toBool(3)))
  1

proc luaScaffoldSupport(L: PState): cint {.cdecl.} =
  L.pushbool(scaffoldSupport(L.readBreakObservation(1), L.toBool(2)))
  1

proc luaScaffoldShaftCell(L: PState): cint {.cdecl.} =
  L.pushbool(scaffoldShaftCell(L.readBreakObservation(1), L.toInt(2).int, L.toBool(3)))
  1

proc registerScaffold*(L: PState) =
  ## Bind ordinary dirt observations for both the server and player client adapters.
  L.register("nativeScaffoldReceipt", luaScaffoldReceipt)
  L.register("nativeScaffoldDirtEvidence", luaScaffoldDirtEvidence)
  L.register("nativeScaffoldFooting", luaScaffoldFooting)
  L.register("nativeScaffoldOrder", luaScaffoldOrder)
  L.register("nativeDirtPickupConfirmed", luaDirtPickupConfirmed)
  L.register("nativeDirtUnderfoot", luaDirtUnderfoot)
  L.register("nativeDirtReturnSupport", luaDirtReturnSupport)
  L.register("nativeDirtStanceReached", luaDirtStanceReached)
  L.register("nativeDirtCutRead", luaDirtCutRead)
  L.register("nativeScaffoldSupport", luaScaffoldSupport)
  L.register("nativeScaffoldShaftCell", luaScaffoldShaftCell)
