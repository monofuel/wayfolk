## Bind the observations and saved request holds for ordinary furnishing.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ../policy/query_payloads,
  ../tool_skills/lua_hotbar,
  ./furnishing

proc receipt(L: PState, row: cint): Option[FurnishStock] =
  ## Read the durable original observation when present.
  if L.kind(row) != TTABLE: return
  some(FurnishStock(key: L.textField(row, "key"), item: L.textField(row, "item"),
    sig: L.textField(row, "sig"), all: L.requiredInt(row, "all").int,
    plain: L.requiredInt(row, "plain").int, left: L.requiredInt(row, "left").int,
    ordinaryHeld: L.intField(row, "ordinaryHeld"), reserve: L.intField(row, "reserve")))

proc readMarks(L: PState, rows: cint, item: string): seq[FixtureMark] =
  ## Read only currently actionable output and ordinary placement commitments.
  var row = 1
  while L.geti(rows, row) == TTABLE:
    let request = L.absIndex(-1)
    if L.textField(request, "status") in ["queued", "working", "blocked"]:
      if item == "chest" and L.textField(request, "kind") == "place_chests":
        let baseline = L.optionalInt(request, "chestBaseline")
        if baseline.isSome:
          result.add FixtureMark(baseline: baseline.get().int,
            owed: int(L.requiredInt(request, "count") - L.optionalInt(request, "chestConsumed").get(0)),
            ordinaryBaseline: some(L.optionalInt(request, "chestPlainBaseline").get(0).int))
      if L.getfield(request, "outputs") == TTABLE:
        let outputs = L.absIndex(-1)
        var i = 1
        while L.geti(outputs, i) == TTABLE:
          let output = L.absIndex(-1)
          if L.textField(output, "item") == item:
            let target = L.optionalInt(output, "craftTarget")
            discard L.getfield(output, "unsupported")
            let unsupported = L.toBool(-1)
            L.pop()
            if target.isSome and not unsupported:
              let delivered = L.optionalInt(output, "delivered").get(0)
              let count = L.requiredInt(output, "count")
              if delivered < count:
                result.add FixtureMark(baseline: int(target.get() - count + L.optionalInt(output, "planDelivered").get(0)),
                  owed: int(count - delivered))
          L.pop()
          inc i
        L.pop()
      L.pop()
    L.pop()
    inc row
  L.pop()

proc luaFixtureStock(L: PState): cint {.cdecl.} =
  let inventory = L.observedTools(false)
  if inventory.isSome: L.pushRecord(fixtureStock(inventory.get(), L.toString(2)))
  else: L.pushnil()
  1

proc luaFurnishPlan(L: PState): cint {.cdecl.} =
  let top = L.gettop()
  let item = L.toString(4)
  try:
    let stock = FixtureStock(ordinary: L.toInt(6).int, total: L.toInt(7).int)
    L.pushRecord(furnishPlan(L.receipt(2), L.toString(3), item, L.toInt(5).int,
      stock, L.readMarks(1, item), L.toInt(8).int))
  except ValueError:
    L.settop(top)
    L.pushnil()
  1

proc luaFurnishTarget(L: PState): cint {.cdecl.} =
  ## Keep the earlier target calculation available to mounted Lua callers.
  let stock = FixtureStock(total: L.toInt(2).int, ordinary: L.toInt(6).int)
  let budget = furnishTarget(L.toInt(1).int, stock, L.toInt(3).int, L.toInt(4).int, L.toInt(5).int)
  L.pushinteger(budget.target)
  L.pushinteger(budget.held)
  2

proc luaSettleFurnishStock(L: PState): cint {.cdecl.} =
  ## Update only the balance fields and leave other saved receipt fields in place.
  let stock = FixtureStock(ordinary: L.toInt(3).int, total: L.toInt(4).int)
  let settled = settleFurnishStock(L.receipt(1), L.receipt(2), stock, L.toInt(5).int,
    L.toInt(6).int, L.toInt(7).int, L.toInt(8).int, L.toInt(9).int)
  if settled.problem != "":
    L.pushnil()
    L.pushstring(settled.problem)
    return 2
  L.pushinteger(settled.held)
  L.setfield(1, "ordinaryHeld")
  L.pushinteger(L.toInt(10))
  L.setfield(1, "reserve")
  L.pushinteger(settled.target)
  1

proc luaFinishFurnishStock(L: PState): cint {.cdecl.} =
  ## Match the owner of a zero-demand fixture receipt.
  L.pushbool(finishFurnishStock(L.receipt(1), L.toString(2), L.toString(3)))
  1

proc luaFurnishPlacementFloor(L: PState): cint {.cdecl.} =
  ## Refuse a different receipt before the final ordinary placement.
  L.pushRecord(furnishPlacementFloor(L.receipt(1), L.receipt(2),
    L.toString(3), L.toString(4), L.toInt(5).int))
  1

proc luaFurnishPlacementLeft(L: PState): cint {.cdecl.} =
  ## Update the actual current receipt without re-encoding its other fields.
  let left = furnishPlacementLeft(L.receipt(1), L.receipt(2), L.toString(3), L.toString(4))
  if left.isSome:
    L.pushinteger(left.get())
    L.setfield(1, "left")
  L.pushRecord(left)
  1

proc luaCapacityFurnishAvailable(L: PState): cint {.cdecl.} =
  L.pushbool(capacityFurnishAvailable(L.receipt(1), L.toString(2)))
  1

proc luaCapacityFurnishReady(L: PState): cint {.cdecl.} =
  let stock = FixtureStock(total: L.toInt(4).int, ordinary: L.toInt(5).int)
  let target = L.intField(6, "chestTarget")
  L.pushbool(capacityFurnishReady(L.receipt(1), L.receipt(2), L.toString(3), stock, target))
  1

proc registerFurnishing*(L: PState) =
  L.register("nativeFixtureStock", luaFixtureStock)
  L.register("nativeFurnishPlan", luaFurnishPlan)
  L.register("nativeFurnishTarget", luaFurnishTarget)
  L.register("nativeSettleFurnishStock", luaSettleFurnishStock)
  L.register("nativeFinishFurnishStock", luaFinishFurnishStock)
  L.register("nativeFurnishPlacementFloor", luaFurnishPlacementFloor)
  L.register("nativeFurnishPlacementLeft", luaFurnishPlacementLeft)
  L.register("nativeCapacityFurnishAvailable", luaCapacityFurnishAvailable)
  L.register("nativeCapacityFurnishReady", luaCapacityFurnishReady)
