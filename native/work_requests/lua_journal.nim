## Adapt accepted-request table references without rewriting domain receipts.

import
  std/options,
  ../[lua53, lua_fields, lua_values, request_schedule, work_requests],
  ./[execution, journal]

proc numberAt(L: PState, index: cint): Option[float64] =
  if L.kind(index) == TNUMBER: some(L.toNumber(index)) else: none(float64)

proc optionalNumberField(L: PState, index: cint, name: cstring): Option[float64] =
  discard L.getfield(index, name)
  result = L.numberAt(-1)
  L.pop()

proc truthyField(L: PState, index: cint, name: cstring): bool =
  discard L.getfield(index, name)
  result = L.toBool(-1)
  L.pop()

proc hasPositive(L: PState, index: cint, name: cstring): bool =
  L.optionalNumberField(index, name).get(0) > 0

proc progressed(L: PState, index: cint): bool =
  ## Observe only saved custody and effects, never infer progress from a request alone.
  var foodWorked = false
  if L.getfield(index, "consolidation") == TTABLE:
    foodWorked = L.truthyField(-1, "batch") or L.truthyField(-1, "last") or L.hasPositive(-1, "moved")
  L.pop()
  if foodWorked or L.textField(index, "parkedFrom") == "working" or
      L.hasPositive(index, "delivered") or L.hasPositive(index, "chestConsumed") or
      L.hasPositive(index, "chestFetched") or L.truthyField(index, "buildingId") or
      L.truthyField(index, "structurePlan") or L.truthyField(index, "craftTarget") or
      L.hasPositive(index, "minedBlocks") or L.truthyField(index, "active"):
    return true
  if L.getfield(index, "outputs") == TTABLE:
    let outputs = L.absIndex(-1)
    var row = 1
    while L.geti(outputs, row) == TTABLE:
      result = L.hasPositive(-1, "delivered") or L.truthyField(-1, "craftTarget") or
        L.hasPositive(-1, "carriedAtStop")
      L.pop()
      if result: break
      inc row
    if not result: L.pop()
  L.pop()

proc payloadId(L: PState, index: cint, needsRequest: bool): Option[float64] =
  if L.kind(index) != TTABLE or (needsRequest and L.textField(index, "kind") != "request"):
    return
  if L.getfield(index, "payload") == TTABLE: result = L.optionalNumberField(-1, "id")
  L.pop()

proc luaBindAcceptedRequest(L: PState): cint {.cdecl.} =
  ## Set only known identity fields on the already built operation.
  let hasSource = L.kind(3) == TTABLE
  let
    localRequest = L.toBool(5)
    sender = if hasSource: L.optionalTextField(3, "sender") else: none(string)
    actor = if hasSource: L.optionalTextField(3, "actor") else: none(string)
    recipient = if hasSource: L.optionalTextField(3, "recipient") else: none(string)
    text = if hasSource and not localRequest: L.optionalTextField(3, "text") else: none(string)
    identity = acceptedWorkIdentity(L.toInt(2).int, L.toString(4), sender, actor, recipient, text, localRequest)
  for field, value in identity.fieldPairs:
    when value is Option:
      if value.isSome or field in ["actor", "recipient"]:
        L.pushRecord(value)
        L.setfield(1, field.cstring)
    else:
      L.pushRecord(value)
      L.setfield(1, field.cstring)
  L.pushinteger(identity.id)
  1

proc luaAcceptedRequestQueue(L: PState): cint {.cdecl.} =
  ## Return the existing row references in the scheduler's retained order.
  var
    entries: seq[AcceptedQueueEntry]
    row = 1
  while L.geti(1, row) == TTABLE:
    let status = L.textField(-1, "status")
    entries.add AcceptedQueueEntry(id: L.optionalNumberField(-1, "id"), status: status,
      progressed: status == "parked" and L.progressed(L.absIndex(-1)))
    L.pop()
    inc row
  L.pop()
  let retained = acceptedQueue(entries, [L.payloadId(2, false), L.payloadId(3, true), L.payloadId(4, true)])
  if retained.isNone: return 0
  let indices = retained.get()
  L.createtable(indices.len.cint, 0)
  for next, previous in indices:
    discard L.geti(1, previous + 1)
    L.seti(-2, next + 1)
  1

proc luaCanAcceptRequestCount(L: PState): cint {.cdecl.} =
  ## Check the whole group before any of its requests is queued.
  var
    active: int
    row = 1
  while L.geti(1, row) == TTABLE:
    if requestActive(L.textField(-1, "status")): inc active
    L.pop()
    inc row
  L.pop()
  L.pushbool(acceptsRequestCount(active, L.toInt(2).int))
  1

proc pushRequestRow(L: PState, rows, id: cint): int =
  ## Keep original Lua identity and exact request ID equality.
  result = 1
  while L.geti(rows, result) == TTABLE:
    discard L.getfield(-1, "id")
    let match = L.rawEqual(-1, id) != 0
    L.pop()
    if match: return
    L.pop()
    inc result
  L.pop()
  result = 0

proc readRetry(L: PState, index: cint): AcceptedRetry =
  AcceptedRetry(status: L.textField(index, "status"), retryAt: L.optionalNumberField(index, "retryAt"),
    retryClock: L.optionalNumberField(index, "retryClock"), retryClockTick: L.optionalNumberField(index, "retryClockTick"))

proc luaReadAcceptedRequest(L: PState): cint {.cdecl.} =
  if L.pushRequestRow(1, 2) == 0: return 0
  1

proc resetWorkCounter(L: PState, field, counter: cstring) =
  ## Renew only a per-run counter in an existing mining checkpoint.
  if L.getfield(1, field) == TTABLE:
    L.pushinteger(0)
    L.setfield(-2, counter)
  L.pop()

proc luaBeginAcceptedWork(L: PState): cint {.cdecl.} =
  ## Start the existing row without altering its payload, custody or wall deadline.
  let present = L.kind(1) == TTABLE
  let start = if present:
      acceptedWorkStart(true, L.textField(1, "kind"), L.textField(1, "status"), L.toBool(2))
    else: acceptedWorkStart(false, "", "", false)
  if start.entry == runWork:
    if start.resetMineSegment:
      L.resetWorkCounter("explore", "workHops")
      L.resetWorkCounter("prospect", "work")
    L.pushstring("working")
    L.setfield(1, "status")
    for field in ["error".cstring, "retryAt", "blockedAt"]:
      L.pushnil()
      L.setfield(1, field)
  L.pushRecord(start)
  1

proc applyWorkOutcome(L: PState, outcome: WorkOutcome) =
  ## Apply only terminal or retry metadata before the existing save callback.
  L.pushRecord(outcome.status)
  L.setfield(1, "status")
  L.pushRecord(outcome.reason)
  L.setfield(1, "error")
  if outcome.retryAt.isSome:
    L.pushRecord(outcome.retryAt)
    L.setfield(1, "retryAt")
    L.pushRecord(outcome.blockedAt)
    L.setfield(1, "blockedAt")

proc luaFinishAcceptedWork(L: PState): cint {.cdecl.} =
  let reason = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  L.applyWorkOutcome(acceptedWorkOutcome(L.toBool(2), reason, L.toInt(4).int, L.toInt(5).int))

proc luaRequestedBuildingWork(L: PState): cint {.cdecl.} =
  ## Load only the existing request's building identity and phase.
  let kind = L.textField(1, "kind")
  if kind notin ["storage_building", "house_building", "farm_building"]: return 0
  let strict = if L.getfield(1, "siteStrict") == TBOOLEAN: some(L.toBool(-1)) else: none(bool)
  L.pop()
  L.pushRecord(requestedBuildingWork(kind, L.textField(1, "buildingId"),
    L.textField(1, "phase"), L.intField(1, "id").get(0), strict))
  1

proc buildingEndpoint(L: PState, index: cint): Option[RequestTarget] =
  if L.kind(index) != TTABLE: return
  let
    x = L.optionalNumberField(index, "x")
    y = L.optionalNumberField(index, "y")
    z = L.optionalNumberField(index, "z")
  if x.isSome and y.isSome and z.isSome:
    result = some(RequestTarget(x: RequestCoordinate(x.get()), y: RequestCoordinate(y.get()),
      z: RequestCoordinate(z.get())))

proc luaFinishRequestedBuilding(L: PState): cint {.cdecl.} =
  ## Keep an incomplete road tied to its original structure and blocked request.
  let blocker = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  let outcome = requestedBuildingOutcome(L.toString(2), L.toBool(3), blocker,
    L.buildingEndpoint(5), L.toInt(6).int)
  L.applyWorkOutcome(outcome.work)
  if outcome.phase.isSome:
    L.pushRecord(outcome.phase)
    L.setfield(1, "phase")
  let changed = outcome.notice != L.textField(1, "notice")
  L.pushRecord(outcome.notice)
  L.setfield(1, "notice")
  L.pushRecord(changed)
  1

proc luaCommitAcceptedRequest(L: PState): cint {.cdecl.} =
  ## Set only lifecycle metadata and keep the executor's most recent tool receipt.
  let current = L.readRetry(2)
  let ordered = L.truthyField(2, "completionOrder")
  var orders: seq[int]
  if current.status == "done" and not ordered:
    var row = 1
    while L.geti(1, row) == TTABLE:
      orders.add L.intField(-1, "completionOrder").get(0)
      L.pop()
      inc row
    L.pop()
  let commit = acceptedCommit(current.status, L.truthyField(2, "finishedAt"), ordered,
    L.toInt(5).int, orders)
  if commit.finishNow:
    L.pushinteger(L.toInt(3))
    L.setfield(2, "finishedAt")
  if commit.clearFailure:
    for field in ["error".cstring, "notice", "retryAt", "blockedAt"]:
      L.pushnil()
      L.setfield(2, field)
  if commit.sequence.isSome:
    L.pushRecord(commit.sequence)
    L.setfield(2, "completionOrder")

  discard L.getfield(2, "id")
  let row = L.pushRequestRow(1, L.absIndex(-1))
  if row > 0:
    let previous = L.readRetry(-1)
    discard L.getfield(-1, "toolPreparation")
    L.setfield(2, "toolPreparation")
    let binding = bindAcceptedRetry(previous, current, L.toBool(6), L.toNumber(3), L.numberAt(4))
    L.pushRecord(binding.retryClock)
    L.setfield(2, "retryClock")
    L.pushRecord(binding.retryClockTick)
    L.setfield(2, "retryClockTick")
    L.pushvalue(2)
    L.seti(1, row)
    L.pop()
  L.pop()
  L.pushRecord(commit.sequence)
  1

proc deliveryFailure(L: PState, reason: string): cint =
  L.pushbool(false)
  L.pushstring(reason)
  2

proc ensureDeliveryTable(L: PState, parent: cint, field: cstring): cint =
  ## Leave the original ledger table on the stack, creating it for old rows only.
  if L.getfield(parent, field) == TNIL:
    L.pop()
    L.createtable(0, 0)
    L.pushvalue(-1)
    L.setfield(parent, field)
  L.absIndex(-1)

proc luaApplyRequestDelivery(L: PState): cint {.cdecl.} =
  ## Keep the saved request, output and target identities while applying confirmed counts.
  if L.kind(1) != TTABLE:
    return L.deliveryFailure("the pending delivery has no remembered request")
  if L.textField(2, "direction") != "deposit":
    return L.deliveryFailure("the pending delivery was not a deposit")
  let
    item = L.textField(2, "item")
    ledger = deliveryLedger(L.textField(2, "handler"), L.textField(1, "kind"), item)
  if ledger.isNone: return L.deliveryFailure("delivery item disagrees with request")
  if L.getfield(2, "payload") != TTABLE:
    return L.deliveryFailure("the pending delivery has no saved receipt")
  let
    payload = L.absIndex(-1)
    moved = L.toInt(3).int
    bucket = ledger.get()
    baselineField = if bucket in {dlCraftOutput, dlItemRequest}: "delivered".cstring else: "stored".cstring
    total = confirmedDeliveryTotal(L.intField(payload, baselineField), moved)
  if total.isNone: return L.deliveryFailure("the pending delivery has no saved quantity")

  var output = 1.cint
  case bucket
  of dlCraftOutput:
    if L.getfield(1, "outputs") != TTABLE or
        L.geti(-1, L.intField(payload, "output").get(0)) != TTABLE or L.textField(-1, "item") != item:
      return L.deliveryFailure("delivery item disagrees with request")
    output = L.absIndex(-1)
  of dlTimber:
    if L.getfield(1, "wood") != TTABLE or L.getfield(-1, "stored") != TTABLE:
      return L.deliveryFailure("wood transfer does not match the request")
    output = L.absIndex(-1)
  of dlMining:
    if L.textField(payload, "item") != item:
      return L.deliveryFailure("the pending mining delivery has no remembered request")
    output = L.ensureDeliveryTable(1, "stored")
  of dlItemRequest: discard

  L.pushRecord(total.get())
  L.setfield(output, if bucket in {dlTimber, dlMining}: item.cstring else: "delivered".cstring)
  if moved > 0:
    discard L.getfield(2, "target")
    case bucket
    of dlMining:
      let target = L.absIndex(-1)
      let destinations = L.ensureDeliveryTable(1, "destinations")
      L.createtable(0, 3)
      for field in ["x".cstring, "y", "z"]:
        discard L.getfield(target, field)
        L.setfield(-2, field)
      L.setfield(destinations, item.cstring)
    of dlTimber: L.setfield(1, "destination")
    of dlCraftOutput, dlItemRequest: L.setfield(output, "destination")
  L.pushbool(true)
  1

proc registerAcceptedJournal*(L: PState) =
  L.register("nativeBindAcceptedRequest", luaBindAcceptedRequest)
  L.register("nativeAcceptedRequestQueue", luaAcceptedRequestQueue)
  L.register("nativeCanAcceptRequestCount", luaCanAcceptRequestCount)
  L.register("nativeReadAcceptedRequest", luaReadAcceptedRequest)
  L.register("nativeBeginAcceptedWork", luaBeginAcceptedWork)
  L.register("nativeFinishAcceptedWork", luaFinishAcceptedWork)
  L.register("nativeRequestedBuildingWork", luaRequestedBuildingWork)
  L.register("nativeFinishRequestedBuilding", luaFinishRequestedBuilding)
  L.register("nativeCommitAcceptedRequest", luaCommitAcceptedRequest)
  L.register("nativeApplyRequestDelivery", luaApplyRequestDelivery)
