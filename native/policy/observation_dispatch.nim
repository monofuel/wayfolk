## Coordinate typed model and developer observations with the Minecraft host.

import
  std/[json, locks, monotimes, sequtils, tables],
  jsony,
  ../[chattools, observations, ownership, policy_state],
  ./[actors, game_view, logging, world_queries]

var
  chatObservations: seq[Observation]
  chatQueryIds: Table[int, tuple[observation: Observation, index: int]]
  devResults: Table[int, string]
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
  let request = ToolRequest(id:devSequence, folk:folkName, name:name, arguments:arguments,
    generation:generation, deadline:getMonoTime().ticks+10_000_000_000)
  let observation = beginObservation(request, folk.memory, observedActor(folk), tickNow)
  if observation.queries.len == 0: devResults[request.id] = finishObservation(observation, tickNow)
  else: chatObservations.add observation
  request.id

proc devInspectResult*(id: int): string =
  ## Consume the completed developer observation when available.
  if devResults.hasKey(id):
    result = devResults[id]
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
  var value = newJObject()
  for name, folk in folkByName:
    var node = newJObject()
    for key in ["requests", "capability_requests", "request_report", "cleanup_blocked"]:
      if folk.memory.hasKey(key): node[key] = folk.memory[key].copy()
    if folk.memory.hasKey("homestead_blocked") and folk.memory["homestead_blocked"].kind == JObject:
      var blockers = newJObject()
      for choice, blocked in folk.memory["homestead_blocked"]:
        if blocked.kind == JObject:
          var detail = newJObject()
          if blocked.hasKey("reason"): detail["reason"] = blocked["reason"].copy()
          blockers[choice] = detail
      node["homestead_blocked"] = blockers
    if folk.lastError != "": node["runtime_failure"] = %folk.lastError
    value[name] = node
  $value

proc observationReply(request: ToolRequest, value: string) =
  ## Deliver the same encoded observation to the developer or conversation.
  if request.id < 0: devResults[request.id] = value
  else: chattools.respond(request, value)

proc processChatTools*() =
  ## Bind actions to their live chat and dispatch bounded world reads.
  for request in chattools.poll():
    if request.generation!=generation or getMonoTime().ticks>=request.deadline: continue
    try:
      if request.folk notin folkByName: raise newException(ValueError,"the bot is no longer in this world")
      let folk=folkByName[request.folk]
      if request.name=="game_action":
        if request.turnKey notin folk.pending or not folk.agentChats.hasKey(request.turnKey):
          raise newException(ValueError,"the original request is no longer pending")
        if not ownership.validUuid(folk.agentChats[request.turnKey].actor):
          raise newException(ValueError,"the requesting player could not be identified")
        folk.actionCalls.add request
        continue
      if world==nil or folk.slot==0: raise newException(ValueError,"a current world snapshot is unavailable")
      let observation=beginObservation(request,folk.memory,observedActor(folk),tickNow)
      if observation.queries.len==0: chattools.respond(request,finishObservation(observation,tickNow))
      else: chatObservations.add observation
    except CatchableError as error:
      log("chat tool failed: " & error.msg & "\n" & error.getStackTrace())
      chattools.respond(request,%*{"ok":false,"complete":false,"error":error.msg})
  var dispatched=0
  var remaining: seq[Observation]
  for observation in chatObservations:
    if observation.request.generation!=generation or getMonoTime().ticks>=observation.request.deadline:
      if observation.request.id < 0:
        devResults[observation.request.id] = $(%*{"ok":false,"error":"observation expired or generation changed","complete":false})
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
      try: observationReply(observation.request,finishObservation(observation,tickNow))
      except CatchableError as error:
        log("chat observation failed: " & error.msg & "\n" & error.getStackTrace())
        observationReply(observation.request,$(%*{"ok":false,"complete":false,"error":error.msg}))
      continue
    while observation.cursor<observation.queries.len and dispatched<4 and worldRequests.len<64:
      let id=nextQueryId
      inc nextQueryId
      let index=observation.cursor
      withLock eventLock:
        let kind = observation.queryKind(index)
        worldRequests.add QueryReq(id:id,folk:observation.request.folk,kind:kind,name: toJson(observation.queries[index]))
        outstanding[id]=observation.request.folk
      chatQueryIds[id]=(observation,index)
      inc observation.cursor
      inc observation.waiting
      inc dispatched
    remaining.add observation
  chatObservations=remaining

proc queryResult*(id: int, folkName, results: string) =
  ## Java's answer to a world query, including exact guarded write outcomes.
  if folkName notin folkByName or outstanding.getOrDefault(id) != folkName:
    return
  outstanding.del(id)
  let folk = folkByName[folkName]
  if id == folk.exactQuery:
    folk.exactAnsweredAt = snapshotSerial
    let receipt = folk.memory["__transfer"]
    # Record terminal evidence independently of the Lua coroutine/event queue.
    # A malformed or unsupported result is uncertainty, not proof of no write.
    var moved = -1
    var reason = "invalid exact food transfer receipt"
    try:
      let reply = fromJson(results, JsonNode)
      if reply{"ok"} == %false and reply{"moved"} == nil:
        moved = 0
        reason = reply{"error"}.getStr("the exact food transfer was refused")
      elif reply{"ok"} == %true and reply{"moved"} == receipt{"count"}:
        moved = receipt["count"].getInt()
    except CatchableError:
      discard
    receipt["exactMoved"] = %moved
    folk.memoryDirty = true
    folk.exactReply = if moved > 0: %*{"ok":true,"moved":moved}
      else: %*{"ok":false,"error":reason[0..<min(reason.len, 256)]}
    return
  if id in chatQueryIds:
    let item=chatQueryIds[id]
    chatQueryIds.del(id)
    try: item.observation.recordAnswer(item.index, results)
    except CatchableError as error:
      log("invalid chat observation: " & error.msg)
      item.observation.recordAnswer(item.index, """{"ok":false,"error":"invalid world observation"}""")
    dec item.observation.waiting
    return
  withLock eventLock:
    folk.events.add Event(kind: ekQuery, queryId: id, results: results)
