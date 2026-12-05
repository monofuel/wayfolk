## Validate the actual settled offer before applying any carried custody.
import
  std/[options, strutils, tables],
  ../observations/villagers,
  ../tool_skills,
  ./offers

type
  TradeSlot* = object
    item*: string
    slot*, count*: int

  TradeSettlement* = object
    delivery*: Option[TradeSlot]
    debits*: seq[TradeSlot]
    issue*: string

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
