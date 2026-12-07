## Bind trade currency receipts from the actor's existing saved job.

import
  std/[options, tables],
  ../[lua53, lua_fields, trade_skills],
  ../observations/queries,
  ../storage_skills/physical_chests,
  ../tool_skills/lua_hotbar,
  ./receipts

proc cell(L: PState, index: cint): BlockPosition =
  BlockPosition(x: L.intField(index, "x").get(), y: L.intField(index, "y").get(),
    z: L.intField(index, "z").get())

proc readFunds(L: PState, index: cint): seq[TradeFundsSource] =
  var row = 1
  while L.geti(index, row) == TTABLE:
    let entry = L.gettop()
    var source = TradeFundsSource(count: L.intField(entry, "count").get(),
      storageId: L.optionalTextField(entry, "storageId"))
    discard L.getfield(entry, "target")
    source.target = L.cell(-1)
    L.pop()
    if L.getfield(entry, "peer") == TTABLE: source.peer = some(L.cell(-1))
    L.pop(2)
    result.add source
    inc row
  L.pop()

proc luaSpendTradeFunds(L: PState): cint {.cdecl.} =
  var origins = L.readFunds(1)
  if origins.spendTradeFunds(L.toInt(2).int): L.pushRecord(origins)
  else: L.pushnil()
  1

proc luaConfirmTradeRefund(L: PState): cint {.cdecl.} =
  var origins = L.readFunds(1)
  if origins.confirmTradeRefund(L.toInt(2).int - 1, L.toInt(3).int, L.toInt(4).int):
    L.pushRecord(origins)
  else: L.pushnil()
  1

proc readCounts(L: PState, index: cint): Table[string, int] =
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

proc countField(L: PState, field: cstring): Table[string, int] =
  if L.getfield(1, field) == TTABLE: result = L.readCounts(L.gettop())
  L.pop()

proc luaConfirmTradeDebit(L: PState): cint {.cdecl.} =
  var state = TradeDebitState(acquired: L.intField(1, "acquired").get(-1),
    paid: L.countField("paid"), funds: L.countField("funds"))
  if L.getfield(1, "fundSlots") == TTABLE:
    let index = L.gettop()
    L.pushnil()
    while L.next(index) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
        state.fundSlots[L.toString(-2)] = L.readCounts(L.gettop())
      L.pop()
  L.pop()
  if L.getfield(1, "fundOrigins") == TTABLE: state.origins = some(L.readFunds(L.gettop()))
  L.pop()
  var debits: seq[TradeSlot]
  var row = 1
  while L.geti(2, row) == TTABLE:
    let entry = L.gettop()
    debits.add TradeSlot(item: L.textField(entry, "item"), slot: L.intField(entry, "slot").get(-1),
      count: L.intField(entry, "count").get(0))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(confirmedTradeDebit(state, debits, L.toInt(3).int))
  1

proc luaConfirmCurrencyTransfer(L: PState): cint {.cdecl.} =
  let storedSlot = if L.kind(5) == TNUMBER: some(L.toInt(5).int) else: none(int)
  let beforeSlot = if L.kind(6) == TNUMBER: some(L.toInt(6).int) else: none(int)
  L.pushRecord(confirmedCurrencyTransfer(L.toString(1), L.toInt(2).int, L.toInt(3).int, L.toInt(4).int,
    storedSlot, beforeSlot))
  1

proc luaConfirmTradeFunding(L: PState): cint {.cdecl.} =
  let stock = L.observedTools(false)
  if stock.isNone or L.kind(2) != TTABLE or L.kind(3) != TTABLE:
    L.pushnil()
  else:
    L.pushRecord(confirmedTradeFunding(currencySlots(stock.get()), L.readCounts(2), L.readCounts(3),
      L.toInt(4).int, L.toInt(5).int, L.toBool(6)))
  1

proc currencyChest(L: PState, index: cint): TradeCurrencyChest =
  if L.kind(index) != TTABLE: return
  result.storageId = L.optionalTextField(index, "storageId")
  let field = L.getfield(index, "chestPeer")
  result.peer = L.observedPosition(-1)
  L.pop()
  result.peerKnown = field == TNIL or result.peer.isSome
  result.observed = L.getfield(index, "items") == TTABLE and
    L.textField(index, "block") in ["chest", "trapped_chest"]
  L.pop()

proc luaCurrencySourceIssue(L: PState): cint {.cdecl.} =
  let live = L.currencyChest(1)
  let field = L.getfield(2, "peer")
  let peer = L.observedPosition(-1)
  L.pop()
  let saved = TradeCurrencyChest(peer: peer, peerKnown: field == TNIL or peer.isSome,
    storageId: L.optionalTextField(2, "storageId"))
  L.pushstring(currencySourceIssue(saved, live))
  1

proc luaNextTradeRefund(L: PState): cint {.cdecl.} =
  var origins: Option[seq[TradeFundsSource]]
  if L.kind(2) == TTABLE: origins = some(L.readFunds(2))
  let owned = if L.kind(3) == TTABLE: L.readCounts(3) else: initTable[string, int]()
  L.pushRecord(nextTradeRefund(L.toInt(1).int, origins, owned, L.toInt(4).int, L.toInt(5).int))
  1

proc registerTradeFunds*(L: PState) =
  L.register("nativeSpendTradeFunds", luaSpendTradeFunds)
  L.register("nativeConfirmTradeRefund", luaConfirmTradeRefund)
  L.register("nativeConfirmTradeDebit", luaConfirmTradeDebit)
  L.register("nativeConfirmCurrencyTransfer", luaConfirmCurrencyTransfer)
  L.register("nativeConfirmTradeFunding", luaConfirmTradeFunding)
  L.register("nativeCurrencySourceIssue", luaCurrencySourceIssue)
  L.register("nativeNextTradeRefund", luaNextTradeRefund)
