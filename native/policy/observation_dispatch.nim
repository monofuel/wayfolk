## Coordinate typed model and developer observations with the Minecraft host.

import
  std/[json, locks, monotimes, options, sequtils, tables],
  jsony,
  ../[chattools, game_actions, observations, ownership, policy_state],
  ../observations/[developer_signals, outcomes],
  ./[actors, exact_transfer_reply, game_view, logging, query_answers, world_queries]

var
  chatObservations: seq[Observation]
  chatQueryIds: Table[int, tuple[observation: Observation, index: int]]
  devResults: Table[int, ReadOutcome]
  devSequence: int

proc resetObservations*() =
  ## Clear in-process reads after a policy shutdown.
  chatObservations.setLen(0)
  devResults.clear()
  devSequence = 0
  chatQueryIds.clear()

proc discardChatObservations*() =
  ## Drop only read queries whose chat worker has finished or been disposed.
  for id in chatQueryIds.keys: outstanding.del(id)
  withLock eventLock:
    worldRequests.keepItIf(it.id notin chatQueryIds)
  chatQueryIds.clear()
  chatObservations.setLen(0)
  devResults.clear()

proc devInspect*(folkName, name, arguments: string): int =
  ## Submit a read against the actor's current world snapshot.
  if chatObservations.len >= 64: raise newException(ValueError, "observation queue full")
  if folkName notin folkByName or world == nil: raise newException(ValueError, "no current folk snapshot")
  let folk = folkByName[folkName]
  if folk.slot == 0: raise newException(ValueError, "no current folk snapshot")
  dec devSequence
  let request = ToolRequest(id:devSequence, folk:folkName, read:readCall(name, arguments),
    generation:generation, deadline:getMonoTime().ticks+10_000_000_000)
  let observation = beginObservation(request, folk.memory, observedActor(folk), tickNow)
  if observation.queries.len == 0: devResults[request.id] = completeObservation(observation, tickNow)
  else: chatObservations.add observation
  request.id

proc devInspectResult*(id: int): string =
  ## Consume the completed developer observation when available.
  if devResults.hasKey(id):
    result = toJson(devResults[id])
    devResults.del(id)

proc devInspectCancel*(id: int) =
  ## Drop one abandoned developer observation and its outstanding reads.
  devResults.del(id)
  var ids: seq[int]
  for queryId, item in chatQueryIds:
    if item.observation.request.id == id: ids.add queryId
  for queryId in ids:
    chatQueryIds.del(queryId)
    outstanding.del(queryId)
  withLock eventLock: worldRequests.keepItIf(it.id notin ids)
  chatObservations.keepItIf(it.request.id != id)

proc devSignals*(): string =
  ## Expose the policy's current job and blocker evidence to the developer adapter.
  var signals: OrderedTable[string, ActorSignals]
  for name, folk in folkByName:
    signals[name] = snapshotSignals(folk.memory, folk.lastError)
  toJson(signals)

proc observationReply(request: ToolRequest, value: ReadOutcome) =
  ## Encode at the developer boundary or keep the observation typed for chat.
  if request.id < 0: devResults[request.id] = value
  else: chattools.respond(request, value)

proc processChatTools*() =
  ## Bind actions to their live chat and dispatch bounded world reads.
  for request in chattools.poll():
    if request.generation!=generation or getMonoTime().ticks>=request.deadline: continue
    try:
      if request.folk notin folkByName: raise newException(ValueError,"the bot is no longer in this world")
      let folk=folkByName[request.folk]
      if request.action.isSome:
        if request.turnKey notin folk.pending or not folk.agentChats.hasKey(request.turnKey):
          raise newException(ValueError,"the original request is no longer pending")
        if not ownership.validUuid(folk.agentChats[request.turnKey].actor):
          raise newException(ValueError,"the requesting player could not be identified")
        folk.actionCalls.add request
        continue
      if world==nil or folk.slot==0: raise newException(ValueError,"a current world snapshot is unavailable")
      let observation=beginObservation(request,folk.memory,observedActor(folk),tickNow)
      if observation.queries.len==0: observationReply(request, completeObservation(observation, tickNow))
      else: chatObservations.add observation
    except CatchableError as error:
      log("chat tool failed: " & error.msg & "\n" & error.getStackTrace())
      if request.action.isSome:
        chattools.respond(request, ActionReceipt(error: some(error.msg), complete: some(false)))
      else:
        observationReply(request, failedRead(error.msg))
  var dispatched=0
  var remaining: seq[Observation]
  for observation in chatObservations:
    if observation.request.generation!=generation or getMonoTime().ticks>=observation.request.deadline:
      if observation.request.id < 0:
        devResults[observation.request.id] = failedRead("observation expired or generation changed")
      var discardIds: seq[int]
      for id,item in chatQueryIds:
        if item.observation==observation: discardIds.add id
      for id in discardIds:
        chatQueryIds.del(id)
        outstanding.del(id)
      withLock eventLock:
        worldRequests.keepItIf(it.id notin discardIds)
      continue
    if observation.cursor==observation.queries.len and observation.waiting==0:
      try: observationReply(observation.request, completeObservation(observation, tickNow))
      except CatchableError as error:
        log("chat observation failed: " & error.msg & "\n" & error.getStackTrace())
        observationReply(observation.request, failedRead(error.msg))
      continue
    while observation.cursor<observation.queries.len and dispatched<4 and worldRequests.len<64:
      let id=nextQueryId
      inc nextQueryId
      let index=observation.cursor
      withLock eventLock:
        let kind = observation.queryKind(index)
        worldRequests.add QueryReq(id: id, folk: observation.request.folk, kind: kind,
          payload: QueryPayload(shape: observationRead, observation: observation.queries[index]),
          radius: observation.queries[index].radius())
        outstanding[id] = AwaitedQuery(folk: observation.request.folk)
      chatQueryIds[id]=(observation,index)
      inc observation.cursor
      inc observation.waiting
      inc dispatched
    remaining.add observation
  chatObservations=remaining

proc queryResult*(id: int, folkName, results: string) =
  ## Java's answer to a world query, including exact guarded write outcomes.
  let awaiting = outstanding.getOrDefault(id)
  if folkName notin folkByName or awaiting.folk != folkName:
    return
  outstanding.del(id)
  let folk = folkByName[folkName]
  if id == folk.exactQuery:
    folk.exactAnsweredAt = snapshotSerial
    let receipt = folk.memory["__transfer"]
    # Record terminal evidence independently of the Lua coroutine/event queue.
    # A malformed or unsupported result is uncertainty, not proof of no write.
    let expected = receipt{"count"}.getInt()
    let evidence = interpretExactTransfer(results, expected)
    receipt["exactMoved"] = %evidence.settledCount
    folk.memoryDirty = true
    folk.exactReply = evidence.reply
    return
  if id in chatQueryIds:
    let item=chatQueryIds[id]
    chatQueryIds.del(id)
    try: item.observation.recordAnswer(item.index, results)
    except CatchableError as error:
      log("invalid chat observation: " & error.msg)
      item.observation.recordInvalidAnswer(item.index)
    dec item.observation.waiting
    return
  let reply =
    try: decodeWorldReply(results, awaiting.response)
    except ValueError as error:
      log(folkName & ": invalid world observation: " & error.msg)
      WorldReply(kind: wrLegacy, legacy: "error: invalid world observation")
  withLock eventLock:
    folk.events.add Event(kind: ekQuery, queryId: id, queryResult: reply)
