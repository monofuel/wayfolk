## Present settled vanilla merchant receipts to the existing durable job.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ../observations/villagers,
  ../policy/query_payloads,
  ../tool_skills/lua_hotbar,
  ./receipts

proc observedPayment(L: PState, key: cstring): Option[TradeStack] =
  ## Missing transfer facts cannot stand in for an empty observed payment.
  let kind = L.getfield(2, key)
  defer: L.pop()
  if kind != TTABLE: return
  let row = L.absIndex(-1)
  let item = L.textField(row, "item")
  let count = L.optionalInt(row, "count")
  if item.len > 0 and count.isSome:
    result = some(TradeStack(item: item, count: count.get().int))

proc uses(L: PState, key: cstring): Option[int] =
  let count = L.optionalInt(2, key)
  if count.isSome: some(count.get().int) else: none(int)

proc luaTradeSettlement(L: PState): cint {.cdecl.} =
  let before = L.gettop()
  try:
    let plan = L.readMerchantTrade()
    let receipt = TradeReceipt(operation: L.optionalTextField(2, "operation"),
      cancelled: L.optionalBool(2, "cancelled"), received: L.observedPayment("received"),
      paid: L.observedPayment("paid"), paid_b: L.observedPayment("paid_b"),
      uses_before: L.uses("uses_before"), uses_after: L.uses("uses_after"))
    L.pushRecord(tradeSettlement(plan, receipt, L.toBool(3)))
  except ValueError:
    L.settop(before)
    L.pushRecord(TradeSettlement(issue: "the observed trade receipt disagrees with its plan"))
  1

proc luaCurrencySlots(L: PState): cint {.cdecl.} =
  let inventory = L.observedTools(false)
  if inventory.isSome: L.pushRecord(currencySlots(inventory.get()))
  else: L.pushnil()
  1

proc luaWithdrawnCurrency(L: PState): cint {.cdecl.} =
  let inventory = L.observedTools(false)
  if inventory.isNone or L.kind(2) != TTABLE or L.kind(3) != TNUMBER:
    L.pushnil()
    return 1
  var baseline: Table[string, int]
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      baseline[L.toString(-2)] = L.toInt(-1).int
    L.pop()
  L.pushRecord(withdrawnCurrency(currencySlots(inventory.get()), baseline, L.toInt(3).int))
  1

proc registerTradeReceipts*(L: PState) =
  L.register("nativeTradeSettlement", luaTradeSettlement)
  L.register("nativeCurrencySlots", luaCurrencySlots)
  L.register("nativeWithdrawnCurrency", luaWithdrawnCurrency)
