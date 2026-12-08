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

  TransferAdmission* = object
    count*: int
    problem*: string

  TransferHeader* = object
    schema*, count*, beforeHave*: int
    handler*, item*, direction*: string
    slot*, fromSlot*: Option[int]
    requirePlain*, exactMoved*: Option[bool]

  TransferGateAction* = enum transferDelay, transferRefuse, transferReconcile

  TransferGate* = object
    action*: TransferGateAction
    issue*: Option[string]

const ContainerRetryTicks = 600
const ContainerMoveLimit = 64

proc transferAdmission*(direction: string; count: int; registered: bool): TransferAdmission =
  ## Admit the exact registered deposit or withdrawal within the original single-action bound.
  if count <= 0: return
  if direction notin ["deposit", "withdraw"]:
    return TransferAdmission(problem: "invalid container transfer direction")
  if not registered:
    return TransferAdmission(problem: "unregistered container transfer handler")
  TransferAdmission(count: min(ContainerMoveLimit, count))

proc transferHeader*(handler, item, direction: string; count, beforeHave: int;
    slot, fromSlot: Option[int]; requirePlain: Option[bool]; exact: bool): TransferHeader =
  ## Record the slot and original inventory count before submitting the physical transfer.
  TransferHeader(schema: 1, handler: handler, item: item, direction: direction, count: count,
    beforeHave: beforeHave, slot: slot, fromSlot: fromSlot, requirePlain: requirePlain,
    exactMoved: (if exact: some(false) else: none(bool)))

proc transferRetryAt*(tick: int64): int64 =
  ## Preserve the retained transfer's existing retry interval.
  tick + ContainerRetryTicks

proc transferGate*(supported, registered: bool; retryAt: Option[float64]; tick: float64;
    issue: Option[string]): TransferGate =
  ## An existing cooldown wins before any new observation or policy handler is tried.
  if retryAt.isSome and retryAt.get() > tick: return TransferGate(action: transferDelay, issue: issue)
  if not supported or not registered:
    return TransferGate(action: transferRefuse, issue: some("unsupported container transfer receipt"))
  TransferGate(action: transferReconcile)

proc validTransferConfirmation*(moved, requested: int): bool =
  ## A Minecraft receipt cannot credit negative items or more than this action sent.
  moved >= 0 and moved <= requested

proc confirmedStockDifference*(requested, accounted: int): Option[int] =
  ## Split the submitted quantity only when the accounted portion is within the exact action.
  if validTransferConfirmation(accounted, requested): result = some(requested - accounted)

proc recoverTransfer*(receipt: PendingTransfer, carried: int): TransferRecovery =
  ## A saved confirmation is authoritative. A new inventory delta also needs a live container read.
  if receipt.count.get(0) <= 0 or receipt.direction notin ["deposit", "withdraw"] or
      (receipt.confirmed.isNone and receipt.beforeHave.isNone):
    return TransferRecovery(failure: "the pending transfer has an incomplete receipt")
  let before = receipt.beforeHave.get(carried)
  let delta = if receipt.direction == "deposit": before - carried else: carried - before
  let moved = receipt.confirmed.get(delta)
  if not validTransferConfirmation(moved, receipt.count.get()) or receipt.expectedMoved.get(moved) != moved:
    return TransferRecovery(failure: "carried items disagree with the pending transfer")
  TransferRecovery(moved: moved, inspectContainer: moved > 0 and receipt.confirmed.isNone)

proc recoveryContainer*(expectedBlock, actualBlock: string, slots: Option[int], hasItems: bool): bool =
  ## Use the actual exposed container facts. A block name alone cannot confirm inventory.
  (expectedBlock == "" or actualBlock == expectedBlock) and actualBlock != "" and slots.get(0) > 0 and hasItems

proc recoveryContainerIssue*(expectedBlock, actualBlock: string; slots: Option[int]; hasItems, exact: bool;
    expectedId, actualId: Option[string]): string =
  ## Compare the observed physical inventory and, when retained, its exact identity.
  if not recoveryContainer(expectedBlock, actualBlock, slots, hasItems):
    return "the pending transfer's container is unavailable or changed"
  if exact and expectedId.isSome and expectedId != actualId:
    return "the pending container was replaced"
