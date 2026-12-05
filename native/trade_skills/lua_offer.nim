## Bind one observed offer and carried inventory to the typed trade planner.

import
  std/[options, strutils, tables],
  offers,
  ../[lua53, lua_fields],
  ../policy/query_payloads,
  ../tool_skills/lua_hotbar

proc failure(L: PState, issue: string): cint =
  L.pushnil()
  L.pushstring(issue)
  2

proc luaPrepareTrade(L: PState): cint {.cdecl.} =
  const incomplete = "need current trader, stock, useful output and a bounded price plan"
  for table in [1.cint, 2, 3, 4, 5, 7]:
    if L.kind(table) != TTABLE: return L.failure(incomplete)
  if L.kind(6) != TSTRING: return L.failure(incomplete)
  let operation = L.toString(6)
  let uuid = L.textField(1, "uuid")
  if operation.len notin 1..128 or uuid.len == 0 or not L.provenFalse(2, "out_of_stock"):
    return L.failure(incomplete)
  var offer = MerchantTrade(uuid: uuid, operation: operation)
  try:
    offer.id = L.requiredInt(1, "id")
    offer.offer = L.requiredInt(2, "index")
  except ValueError:
    return L.failure(incomplete)
  discard L.getfield(3, "items")
  let inventory = L.observedTools(false, -1)
  L.pop()
  if inventory.isNone: return L.failure(incomplete)
  try:
    offer.cost = L.merchantStack(2, "cost")
    offer.cost_b = L.merchantStack(2, "cost_b")
  except ValueError:
    return L.failure("the observed payment is incomplete")
  if offer.cost.count < 1: return L.failure(incomplete)
  try:
    offer.result = L.merchantStack(2, "result")
  except ValueError:
    return L.failure("this offer does not provide the retained useful output")
  var limits: Table[string, float64]
  var reserved: Table[string, int64]
  for cost in [offer.cost, offer.cost_b]:
    if cost.count <= 0 or not cost.item.startsWith("minecraft:"): continue
    let item = cost.item[10 .. ^1]
    if L.getfield(5, item.cstring) == TNUMBER: limits[item] = L.toNumber(-1)
    L.pop()
    reserved[item] = L.intField(7, item.cstring).get(0).int64
  let plan = planTradeOffer(offer, inventory.get(), L.textField(4, "item"),
    L.numberField(4, "count"), limits, reserved)
  if plan.trade.isNone: return L.failure(plan.issue)
  L.pushRecord(plan.trade.get())
  1

proc registerTradeOffer*(L: PState) =
  L.register("nativePrepareTrade", luaPrepareTrade)
