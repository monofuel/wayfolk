## Reconcile ordinary trade payment with the loaded chest that supplied it.

import
  std/[algorithm, options, parseutils, tables],
  observations/queries

type
  TradeFundsSource* = object
    target*: BlockPosition
    peer*: Option[BlockPosition]
    storageId*: Option[string]
    count*: int

  TradeCurrencyChest* = object
    observed*, peerKnown*: bool
    peer*: Option[BlockPosition]
    storageId*: Option[string]

  TradeRefundStep* = object
    complete*: bool
    issue*: string
    origin*, slot*, count*, balance*, slotBefore*, originBefore*: int

proc currencySourceIssue*(saved, live: TradeCurrencyChest): string =
  ## Match the observed physical chest before touching the retained funds.
  if not live.observed: return "the currency source chest is unavailable"
  if not saved.peerKnown or not live.peerKnown or saved.peer != live.peer:
    return "the currency source chest connection changed"
  if saved.storageId.isSome:
    if live.storageId.isNone: return "the currency source chest could not be confirmed"
    if saved.storageId != live.storageId: return "the currency source chest was replaced"

proc nextTradeRefund*(balance: int; origins: Option[seq[TradeFundsSource]];
    owned: Table[string, int]; afterOrigin, afterSlot: int): TradeRefundStep =
  ## Try each owned slot once at each original source, in withdrawal order.
  if balance == 0: return TradeRefundStep(complete: true)
  if balance < 0: return TradeRefundStep(issue: "the retained emerald balance is invalid")
  if origins.isNone:
    return TradeRefundStep(issue: "the earlier withdrawal has no recorded source chest; unspent emeralds are retained")
  var slots: seq[int]
  for slot, count in owned:
    if count <= 0: continue
    var number: int
    if slot.parseInt(number) == slot.len and number >= 0 and $number == slot: slots.add number
  slots.sort()
  let sources = origins.get()
  for index in max(0, afterOrigin - 1)..<sources.len:
    let source = sources[index]
    if source.count <= 0: continue
    let origin = index + 1
    for slot in slots:
      if origin == afterOrigin and slot <= afterSlot: continue
      let slotBefore = owned[$slot]
      return TradeRefundStep(origin: origin, slot: slot, count: min(balance, min(source.count, slotBefore)),
        balance: balance, slotBefore: slotBefore, originBefore: source.count)
  TradeRefundStep(issue: "the original currency chests could not accept all unspent emeralds")

proc spendTradeFunds*(origins: var seq[TradeFundsSource], debit: int): bool =
  ## Attribute ordinary currency spent to its recorded sources in withdrawal order.
  var total = 0
  for source in origins: total += source.count
  if debit < 0 or debit > total: return false
  var remaining = debit
  for source in origins.mitems:
    let used = min(remaining, source.count)
    source.count -= used
    remaining -= used
    if remaining == 0: break
  true

proc confirmTradeRefund*(origins: var seq[TradeFundsSource], index, before, moved: int): bool =
  ## Reconcile the physical deposit once, including a receipt read after a reload.
  if index < 0 or index >= origins.len or moved < 0 or before < moved: return false
  let remaining = before - moved
  if origins[index].count notin [before, remaining]: return false
  origins[index].count = remaining
  true
