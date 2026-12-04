## Interpret actual host evidence for exact container transfers.

import
  std/options,
  jsony,
  ../lua53

type
  TransferCount = object
    present: bool
    count: int

  HostTransferReply = object
    ok: Option[bool]
    moved: TransferCount
    error: Option[string]

  ExactTransferReply* = ref object
    case ok*: bool
    of true: moved*: int
    of false: error*: string

  ExactTransferEvidence* = object
    settledCount*: int
    reply*: ExactTransferReply

proc parseHook(text: string, offset: var int, moved: var TransferCount) =
  ## Treat an explicit null as malformed evidence, even on a refused response.
  text.parseHook(offset, moved.count)
  moved.present = true

proc interpretExactTransfer*(encoded: string, requested: int): ExactTransferEvidence =
  ## Confirm only a matching quantity or an explicit refusal without a moved field.
  var count = -1
  var reason = "invalid exact food transfer receipt"
  try:
    let reply = fromJson(encoded, HostTransferReply)
    if reply.ok == some(false) and not reply.moved.present:
      count = 0
      reason = reply.error.get("the exact food transfer was refused")
    elif reply.ok == some(true) and reply.moved.present and requested > 0 and reply.moved.count == requested:
      count = requested
  except CatchableError:
    discard
  result.settledCount = count
  result.reply = if count > 0: ExactTransferReply(ok: true, moved: count)
    else: ExactTransferReply(ok: false, error: reason[0..<min(reason.len, 256)])

proc pushExactTransfer*(L: PState, reply: ExactTransferReply) =
  ## Expose just the acknowledged effect or reason to the waiting Lua action.
  L.createtable(0, 2)
  L.pushbool(reply.ok)
  L.setfield(-2, "ok")
  if reply.ok:
    L.pushinteger(reply.moved)
    L.setfield(-2, "moved")
  else:
    L.pushstring(reply.error)
    L.setfield(-2, "error")
