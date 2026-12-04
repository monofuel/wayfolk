## Reconcile one saved transfer against the current inventory and its observed destination.

import std/options

type
  PendingTransfer* = object
    direction*: string
    count*, beforeHave*, confirmed*, expectedMoved*: Option[int]

  TransferRecovery* = object
    moved*: int
    inspectContainer*: bool
    failure*: string

proc recoverTransfer*(receipt: PendingTransfer, carried: int): TransferRecovery =
  ## A saved confirmation is authoritative. A new inventory delta also needs a live container read.
  if receipt.count.get(0) <= 0 or receipt.direction notin ["deposit", "withdraw"] or
      (receipt.confirmed.isNone and receipt.beforeHave.isNone):
    return TransferRecovery(failure: "the pending transfer has an incomplete receipt")
  let before = receipt.beforeHave.get(carried)
  let delta = if receipt.direction == "deposit": before - carried else: carried - before
  let moved = receipt.confirmed.get(delta)
  if moved < 0 or moved > receipt.count.get() or receipt.expectedMoved.get(moved) != moved:
    return TransferRecovery(failure: "carried items disagree with the pending transfer")
  TransferRecovery(moved: moved, inspectContainer: moved > 0 and receipt.confirmed.isNone)

proc recoveryContainer*(expectedBlock, actualBlock: string, slots: Option[int], hasItems: bool): bool =
  ## Use the actual exposed container facts. A block name alone cannot confirm inventory.
  (expectedBlock == "" or actualBlock == expectedBlock) and actualBlock != "" and slots.get(0) > 0 and hasItems
