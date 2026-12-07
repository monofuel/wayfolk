## Validate the actual settled offer before applying any carried custody.
import
  std/[options, strutils, tables],
  ../observations/villagers,
  ../[tool_skills, trade_skills],
  ./offers

type
  TradeSlot* = object
    item*: string
    slot*, count*: int

  TradeSettlement* = object
    delivery*: Option[TradeSlot]
    debits*: seq[TradeSlot]
    issue*: string

  TradeDebitState* = object
    acquired*: int
    paid*, funds*: Table[string, int]
    fundSlots*: Table[string, Table[string, int]]
    origins*: Option[seq[TradeFundsSource]]

  TradeDebitPatch* = object
    acquired*: int
    paid*: Table[string, int]
    funds*: Option[Table[string, int]]
    fundSlots*: Option[Table[string, Table[string, int]]]
    origins*: Option[seq[TradeFundsSource]]
    issue*: string

  CurrencyTransferPatch* = object
    balance*: int
    slotCount*: Option[int]
    issue*: string

  TradeFundingPatch* = object
    slots*: Table[string, int]
    recordOrigin*: bool

proc samePayment(did: Option[TradeStack], expected: MerchantStack): bool =
  did.isSome and did.get().item == expected.item and did.get().count.int64 == expected.count

proc tradeSettlement*(plan: MerchantTrade, receipt: TradeReceipt, holding: bool): TradeSettlement =
  ## Return only the exact acquired stack and the actual charged slots in order.
  if receipt.operation != some(plan.operation):
    result.issue = "the trade result belongs to another operation"
    return
  if receipt.cancelled.get(false): return
  if not samePayment(receipt.received, plan.result) or not samePayment(receipt.paid, plan.cost) or
      not samePayment(receipt.paid_b, plan.cost_b) or receipt.uses_before.isNone or
      receipt.uses_after != some(receipt.uses_before.get() + 1) or
      not plan.result.item.startsWith("minecraft:"):
    result.issue = "the observed trade receipt disagrees with its plan"
    return
  if holding:
    result.issue = "the previous trade output is still in custody"
    return
  result.delivery = some(TradeSlot(item: plan.result.item[10 .. ^1],
    slot: plan.output_slot.int, count: plan.result.count.int))
  for index, cost in [plan.cost, plan.cost_b]:
    if cost.count <= 0: continue
    if index >= plan.sources.len or not cost.item.startsWith("minecraft:"):
      return TradeSettlement(issue: "the observed trade receipt disagrees with its plan")
    result.debits.add TradeSlot(item: cost.item[10 .. ^1], slot: plan.sources[index].slot.int, count: cost.count.int)

proc confirmedTradeDebit*(saved: TradeDebitState; debits: openArray[TradeSlot]; received: int): TradeDebitPatch =
  ## Update the payment and refund balances together from one validated merchant receipt.
  if saved.acquired < 0 or received <= 0: return TradeDebitPatch(issue: "the retained trade quantity changed")
  var state = saved
  var usedFunds = false
  for cost in debits:
    if cost.item == "" or cost.slot < 0 or cost.count <= 0:
      return TradeDebitPatch(issue: "the observed trade debit is unavailable")
    state.paid[cost.item] = state.paid.getOrDefault(cost.item) + cost.count
    let slot = $cost.slot
    let tracked = state.fundSlots.getOrDefault(cost.item).getOrDefault(slot)
    let used = min(tracked, cost.count)
    if used <= 0: continue
    if state.funds.getOrDefault(cost.item) < used:
      return TradeDebitPatch(issue: "the owned currency balance changed")
    if state.origins.isSome and not state.origins.get().spendTradeFunds(used):
      return TradeDebitPatch(issue: "the currency source changed")
    state.funds[cost.item] -= used
    state.fundSlots[cost.item][slot] -= used
    usedFunds = true
  result.acquired = state.acquired + received
  result.paid = state.paid
  if usedFunds:
    result.funds = some(state.funds)
    result.fundSlots = some(state.fundSlots)
    result.origins = state.origins

proc currencySlots*(inventory: openArray[ObservedTool]): Table[string, int] =
  ## Read only ordinary emeralds in the actor's actual slots.
  for row in inventory:
    if row.item == "emerald" and row.durability.custom == some(false) and row.count.isSome:
      result[$row.slot] = row.count.get()

proc withdrawnCurrency*(current, before: Table[string, int], expected: int): Option[Table[string, int]] =
  ## Attribute an exact withdrawal to the observed increased slots.
  var gained: Table[string, int]
  var total = 0
  for slot, count in current:
    let added = count - before.getOrDefault(slot)
    if added > 0:
      gained[slot] = added
      total += added
  if total == expected: some(gained) else: none(Table[string, int])

proc confirmedCurrencyTransfer*(direction: string; saved, before, moved: int;
    storedSlot, beforeSlot: Option[int]): CurrencyTransferPatch =
  ## Use absolute confirmed quantities so re-reading one banked transfer cannot debit it twice.
  if before < 0 or moved < 0: return CurrencyTransferPatch(issue: "the currency transfer quantity is unavailable")
  case direction
  of "withdraw":
    let balance = before + moved
    if saved in [before, balance]: return CurrencyTransferPatch(balance: balance)
  of "deposit":
    let balance = before - moved
    if balance >= 0 and saved in [before, balance] and beforeSlot.isSome and storedSlot.isSome:
      let remaining = beforeSlot.get() - moved
      if remaining >= 0 and storedSlot.get() in [beforeSlot.get(), remaining]:
        return CurrencyTransferPatch(balance: balance, slotCount: some(remaining))
  else: discard
  CurrencyTransferPatch(issue: "the confirmed transfer disagrees with the retained currency")

proc confirmedTradeFunding*(stock, before, owned: Table[string, int]; moved, balance: int;
    knownOrigins: bool): Option[TradeFundingPatch] =
  ## Assign the new funds only to slots with the exact measured increase.
  let gained = withdrawnCurrency(stock, before, moved)
  if gained.isNone: return
  var slots = owned
  for slot, count in gained.get():
    slots[slot] = slots.getOrDefault(slot) + count
  some(TradeFundingPatch(slots: slots, recordOrigin: moved > 0 and (knownOrigins or balance == moved)))
