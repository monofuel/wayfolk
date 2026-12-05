## Plan an observed vanilla offer with exact ordinary payment and output slots.

import
  std/[options, strutils, tables],
  jsony,
  ../[tool_skills, wire_fields]

type
  MerchantStack* = object
    item*: string
    count*: int64
    custom*: bool
    damage*, maxDamage*: Option[int64]

  MerchantPayment* = object
    slot*, count_before*: int64

  MerchantTrade* = object
    operation*, uuid*: string
    previous_operation*: Option[string]
    id*, offer*, output_slot*: int64
    cost*, cost_b*, result*: MerchantStack
    sources*: seq[MerchantPayment]

  TradeOfferPlan* = tuple[trade: Option[MerchantTrade], issue: string]

const Vanilla = "minecraft:"

proc dumpHook(text: var string, stack: MerchantStack) =
  ## Keep the observed durability fields on damageable trade stacks only.
  text.dumpPresent(stack)

proc dumpHook*(text: var string, trade: MerchantTrade) =
  ## Use the same JSON fields for purchase and recovery of the retained receipt.
  text.dumpPresent(trade)

proc planTradeOffer*(offer: MerchantTrade, inventory: openArray[ObservedTool],
    expected: string, remaining: float64, limits: Table[string, float64],
    reserved: Table[string, int64]): TradeOfferPlan =
  ## Confirm the specified output and protect held stock before assigning any slots.
  let output = offer.result
  if output.custom or output.item != expected or output.count < 1 or remaining < output.count.float64:
    return (none(MerchantTrade), "this offer does not provide the retained useful output")
  var required, ordinary: Table[string, int64]
  let costs = [offer.cost, offer.cost_b]
  for cost in costs:
    if cost.count notin 0'i64..64'i64:
      return (none(MerchantTrade), "the observed payment is incomplete")
    if cost.count == 0: continue
    if cost.custom or not cost.item.startsWith(Vanilla) or cost.item.len <= Vanilla.len:
      return (none(MerchantTrade), "only observed ordinary payment stock is supported")
    required.mgetOrPut(cost.item[Vanilla.len .. ^1], 0) += cost.count
  var occupied: set[0..35]
  for stack in inventory:
    if stack.slot notin 0..35: continue
    occupied.incl stack.slot
    if stack.item notin required: continue
    if stack.durability.custom.isNone or stack.count.isNone:
      return (none(MerchantTrade), "payment item metadata is unknown")
    if not stack.durability.custom.get():
      ordinary.mgetOrPut(stack.item, 0) += stack.count.get().int64
  for item, count in required:
    if item notin limits or not (count.float64 <= limits[item]):
      return (none(MerchantTrade), "the offer exceeds the retained price limit")
    if ordinary.getOrDefault(item) - count < reserved.getOrDefault(item):
      return (none(MerchantTrade), "the payment would spend supplies reserved for other work")
  var plan = offer
  var used: set[0..35]
  for cost in costs:
    if cost.count == 0: continue
    let item = cost.item[Vanilla.len .. ^1]
    let before = plan.sources.len
    for stack in inventory:
      if stack.slot in 0..35 and stack.slot notin used and stack.item == item and
          stack.durability.custom == some(false) and stack.count.get(0).int64 >= cost.count:
        used.incl stack.slot
        plan.sources.add MerchantPayment(slot: stack.slot.int64, count_before: stack.count.get().int64)
        break
    if plan.sources.len == before:
      return (none(MerchantTrade), "the payment needs a supported plain source slot")
  for slot in 0..35:
    if slot notin occupied:
      plan.output_slot = slot.int64
      return (some(plan), "")
  (none(MerchantTrade), "need one empty carried slot for the purchased output")
