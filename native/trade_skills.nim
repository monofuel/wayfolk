## Reconcile ordinary trade payment with the loaded chest that supplied it.

import
  std/options,
  observations/queries

type
  TradeFundsSource* = object
    target*: BlockPosition
    peer*: Option[BlockPosition]
    count*: int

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
