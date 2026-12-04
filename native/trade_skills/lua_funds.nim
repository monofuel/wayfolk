## Bind trade currency receipts from the actor's existing saved job.

import
  std/options,
  ../[lua53, lua_fields, trade_skills],
  ../observations/queries

proc cell(L: PState, index: cint): BlockPosition =
  BlockPosition(x: L.intField(index, "x").get(), y: L.intField(index, "y").get(),
    z: L.intField(index, "z").get())

proc readFunds(L: PState): seq[TradeFundsSource] =
  var row = 1
  while L.geti(1, row) == TTABLE:
    let entry = L.gettop()
    var source = TradeFundsSource(count: L.intField(entry, "count").get())
    discard L.getfield(entry, "target")
    source.target = L.cell(-1)
    L.pop()
    if L.getfield(entry, "peer") == TTABLE: source.peer = some(L.cell(-1))
    L.pop(2)
    result.add source
    inc row
  L.pop()

proc luaSpendTradeFunds(L: PState): cint {.cdecl.} =
  var origins = L.readFunds()
  if origins.spendTradeFunds(L.toInt(2).int): L.pushRecord(origins)
  else: L.pushnil()
  1

proc luaConfirmTradeRefund(L: PState): cint {.cdecl.} =
  var origins = L.readFunds()
  if origins.confirmTradeRefund(L.toInt(2).int - 1, L.toInt(3).int, L.toInt(4).int):
    L.pushRecord(origins)
  else: L.pushnil()
  1

proc registerTradeFunds*(L: PState) =
  L.register("nativeSpendTradeFunds", luaSpendTradeFunds)
  L.register("nativeConfirmTradeRefund", luaConfirmTradeRefund)
