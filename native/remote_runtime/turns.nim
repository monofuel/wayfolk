## Choose the next leg of a controller job without replaying confirmed effects.

import
  std/options,
  ../remote_wire

type
  RemoteLegKind* = enum
    finished, legacy, interpret, adaptive

  RemoteLeg* = object
    kind*: RemoteLegKind
    index*: int

  RemoteCustody* = object
    retainRequest*, pendingAction*, pendingTransfer*, pendingTree*: bool

  RemoteAdvance* = object
    clearRequest*, stop*, yieldAfter*: bool
    blocked*: Option[string]

proc nextRemoteLeg*(cancelled: bool; legacyIndex, legacyCount: int;
    hasScript, hasPending, pendingDone: bool): RemoteLeg =
  ## Preserve old plan checkpoint order and resume a pending call first in adaptive jobs.
  if cancelled: return RemoteLeg(kind: finished)
  if legacyIndex in 1..legacyCount: return RemoteLeg(kind: legacy, index: legacyIndex)
  if not hasScript or pendingDone: return RemoteLeg(kind: finished)
  RemoteLeg(kind: if hasPending: adaptive else: interpret)

proc advanceRemoteLeg*(kind: RemoteLegKind; receipt: RemoteResult; custody: RemoteCustody): RemoteAdvance =
  ## An adaptive script can inspect a failed call only after physical custody is settled.
  case kind
  of legacy:
    if receipt.ok: RemoteAdvance(clearRequest: true)
    else: RemoteAdvance(stop: true, blocked: some(receipt.reason.get("the requested outcome was not confirmed")))
  of adaptive:
    if custody.retainRequest or custody.pendingAction or custody.pendingTransfer or custody.pendingTree:
      RemoteAdvance(stop: true, blocked: some(receipt.reason.get("retained physical custody must be settled before continuing")))
    else: RemoteAdvance(clearRequest: true, yieldAfter: true)
  of finished, interpret:
    RemoteAdvance(stop: true, blocked: some("there is no open skill call to record"))

proc remoteTimeToClean*(cancelled, cleaning: bool; tick, deadline: int64): bool =
  ## The existing expiry and cancellation start one cleanup, even across a reload.
  not cleaning and (cancelled or tick >= deadline)
