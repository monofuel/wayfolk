## Coordinate typed model/developer observations and Nim bot task queries with Minecraft.

import
  std/[json, locks, monotimes, options, sequtils, tables],
  jsony,
  ../[chattools, game_actions, observations, policy_state],
  ../bot/[runner, storage_sites],
  ../observations/[block_map, outcomes],
  ./[actors, game_view, logging, mine_memory, query_answers, world_queries]

type
  ActorSignals = object
    task, status, error: string

var
  chatObservations: seq[Observation]
  chatQueryIds: Table[int, tuple[observation: Observation, index: int]]
  devResults: Table[int, ReadOutcome]
  devSequence: int

proc resetObservations*() =
  ## Clear in-process observation state after shutdown.
  chatObservations.setLen(0)
  devResults.clear()
  devSequence = 0
  chatQueryIds.clear()

proc discardChatObservations*() =
  ## Drop active chat read queries when reloading or shutting down.
  for id in chatQueryIds.keys: outstanding.del(id)
  withLock eventLock:
    worldRequests.keepItIf(it.id notin chatQueryIds)
  chatQueryIds.clear()
  chatObservations.setLen(0)
  devResults.clear()

proc devInspect*(folkName, name, arguments: string): int =
  ## Queue a developer read observation against the actor's live snapshot.
  if chatObservations.len >= 64: raise newException(ValueError, "observation queue full")
  if folkName notin folkByName or world == nil: raise newException(ValueError, "no current folk snapshot")
  let folk = folkByName[folkName]
  if folk.slot == 0: raise newException(ValueError, "no current folk snapshot")
  dec devSequence
  let request = ToolRequest(id: devSequence, folk: folkName, read: readCall(name, arguments),
    generation: generation, deadline: getMonoTime().ticks + 10_000_000_000)
  if request.read.kind == readBlockMapTool:
    let bot = folk.botGridPos()
    let bounds = resolveBlockMapBounds(request.read.blocks, bot)
    if bounds.fitsLocalSnapshot(bot):
      devResults[request.id] = ReadOutcome(kind: readBlockMap, blocks: folk.snapshotBlockMap(request.read.blocks))
      return request.id
  let plots = if request.read.kind == readBlockMapTool: folk.settlementPlots() else: @[]
  let observation = beginObservation(request, folk.memory, observedActor(folk), tickNow, plots)
  if observation.queries.len == 0: devResults[request.id] = completeObservation(observation, tickNow)
  else: chatObservations.add observation
  request.id

proc devInspectResult*(id: int): string =
  ## Pop one completed developer observation result if ready.
  if devResults.hasKey(id):
    result = toJson(devResults[id])
    devResults.del(id)

proc devInspectCancel*(id: int) =
  ## Cancel an abandoned developer observation and its queued host queries.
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
  ## Expose each active actor's current task, status, and error for DevMcp.
  var signals: OrderedTable[string, ActorSignals]
  for name, folk in folkByName:
    signals[name] = ActorSignals(task: $folk.task.kind, status: folk.task.status, error: folk.lastError)
  toJson(signals)

proc observationReply(request: ToolRequest, value: ReadOutcome) =
  ## Deliver an observation result to either DevMcp or the chat worker.
  if request.id < 0: devResults[request.id] = value
  else: chattools.respond(request, value)

proc processChatTools*() =
  ## Dispatch pending LLM tool calls and step active world observations.
  for request in chattools.poll():
    if request.generation != generation or getMonoTime().ticks >= request.deadline: continue
    try:
      if request.folk notin folkByName: raise newException(ValueError, "the bot is no longer in this world")
      let folk = folkByName[request.folk]
      if request.action.isSome:
        if request.turnKey notin folk.pending or not folk.agentChats.hasKey(request.turnKey):
          raise newException(ValueError, "the original request is no longer pending")
        folk.actionCalls.add request
        continue
      if world == nil or folk.slot == 0: raise newException(ValueError, "a current world snapshot is unavailable")
      if request.read.kind == readBlockMapTool:
        let bot = folk.botGridPos()
        let bounds = resolveBlockMapBounds(request.read.blocks, bot)
        if bounds.fitsLocalSnapshot(bot):
          observationReply(request, ReadOutcome(kind: readBlockMap, blocks: folk.snapshotBlockMap(request.read.blocks)))
          continue
      let plots = if request.read.kind == readBlockMapTool: folk.settlementPlots() else: @[]
      let observation = beginObservation(request, folk.memory, observedActor(folk), tickNow, plots)
      if observation.queries.len == 0: observationReply(request, completeObservation(observation, tickNow))
      else: chatObservations.add observation
    except CatchableError as error:
      log("chat tool failed: " & error.msg)
      if request.action.isSome:
        chattools.respond(request, ActionReceipt(error: some(error.msg), complete: some(false)))
      else:
        observationReply(request, failedRead(error.msg))

  var dispatched = 0
  var remaining: seq[Observation]
  for observation in chatObservations:
    if observation.request.generation != generation or getMonoTime().ticks >= observation.request.deadline:
      if observation.request.id < 0:
        devResults[observation.request.id] = failedRead("observation expired or generation changed")
      var discardIds: seq[int]
      for id, item in chatQueryIds:
        if item.observation == observation: discardIds.add id
      for id in discardIds:
        chatQueryIds.del(id)
        outstanding.del(id)
      withLock eventLock:
        worldRequests.keepItIf(it.id notin discardIds)
      continue
    if observation.cursor == observation.queries.len and observation.waiting == 0:
      try: observationReply(observation.request, completeObservation(observation, tickNow))
      except CatchableError as error:
        log("chat observation failed: " & error.msg)
        observationReply(observation.request, failedRead(error.msg))
      continue
    while observation.cursor < observation.queries.len and dispatched < 4 and worldRequests.len < 64:
      let id = nextQueryId
      inc nextQueryId
      let index = observation.cursor
      withLock eventLock:
        let kind = observation.queryKind(index)
        worldRequests.add QueryReq(id: id, folk: observation.request.folk, kind: kind,
          payload: QueryPayload(shape: observationRead, observation: observation.queries[index]),
          radius: observation.queries[index].radius())
        outstanding[id] = AwaitedQuery(folk: observation.request.folk)
      chatQueryIds[id] = (observation, index)
      inc observation.cursor
      inc observation.waiting
      inc dispatched
    remaining.add observation
  chatObservations = remaining

proc observeBase*(folk: Folk) =
  ## Read resident doors at most once a minute, independently of active jobs.
  let view = folk.lastView
  if view.nonOverworld or folk.memory{"__remote"}.getBool: return
  # A survey from a distant mine would join unrelated buildings to home.
  # Keep the last home survey active throughout the trip.
  let home = folk.memory{"idle","home"}
  if home.isNil or home.kind != JObject: return
  if folk.task.kind == tkBuild and folk.task.buildHome.isNone:
    # Resume and repair jobs do not necessarily originate in the Lua builder.
    for k in ["x","y","z"]:
      if home{k}.isNil or home[k].kind != JInt: return
    folk.task.buildHome = some((home["x"].getInt,home["y"].getInt,home["z"].getInt))
  if view.tick < folk.nextHullScan: return
  if abs(view.x-home{"x"}.getInt.float64) > 32 or
      abs(view.z-home{"z"}.getInt.float64) > 32: return
  folk.hullPage = 0
  folk.hullQuery = enqueueBotQuery(folk.name,"findBlocks","*_door")
  folk.nextHullScan = view.tick + 1200

proc recordDoors(folk: Folk, results: string) =
  ## Follow the bounded rotating lookup so distant doors survive the first page.
  folk.hullQuery = 0
  if folk.lastView.nonOverworld: return
  try:
    let
      doc = parseJson(results)
      rows = doc{"rows"}
    folk.includeDoors(rows)
    if rows.isNil or rows.kind != JArray or rows.len != 16 or not doc{"truncated"}.getBool or
        folk.hullPage >= 5: return
    let
      p = rows[rows.len-1]
      cursor = $p{"x"}.getInt & "," & $p{"y"}.getInt & "," & $p{"z"}.getInt
    inc folk.hullPage
    folk.hullQuery = enqueueBotQuery(folk.name,"findBlocks", $(%*{"pattern":"*_door","after":cursor}))
  except JsonParsingError:
    log("Door survey unavailable. Kept the previous base boundary.")

proc supplyReply(folk: Folk, id: int, pending: AwaitedQuery, reply: string) =
  ## Hold the task at its supply step while matching available stacks to the
  ## confirmed room. A failed survey leaves only carried materials available.
  template complete(value: string) =
    if pending.stockCaller == 0:
      folk.task.handleTaskReply(folk.lastView,id,value)
    else:
      let answer = decodeWorldReply(value, wrIngredients)
      withLock eventLock:
        folk.events.add Event(kind: ekQuery, queryId: pending.stockCaller, queryResult: answer)
  template follow(nextId: int) =
    if pending.stockCaller == 0:
      folk.task.waitingQueryId = nextId
    else:
      outstanding[nextId].stockCaller = pending.stockCaller
  if pending.stockCaller == 0 and folk.task.supplyAt.isSome:
    folk.task.handleTaskReply(folk.lastView,id,
      sharedIngredients(reply,"","",folk.lastView,folk.task.supplyAt))
    return
  var room: BotTask
  if pending.destinations.len > 0 or pending.supplyRows.len > 0:
    var rows = pending.supplyRows
    var i = pending.supplyIndex
    if rows.len == 0:
      rows = supplyRows(pending.destinations,reply,folk.lastView)
    elif rows[i].supplyPeer(reply): inc i
    else: rows.delete(i)
    if i < rows.len:
      let p = rows[i].pos
      let next = enqueueBotQuery(folk.name,"inspect", $(%*{"x":p.x,"y":p.y,"z":p.z}))
      if next > 0:
        outstanding[next].stock = pending.stock
        outstanding[next].supplyRows = rows
        outstanding[next].supplyIndex = i
        follow(next)
        return
      rows.setLen(i)
    complete(ingredientsFor(pending.stock,rows))
    return
  let first = pending.stock.len == 0
  if reply.len > 0 and (first or room.locateInbox(reply)):
    let q = if first: BotQueryReq(kind:"chestDestinations",payload:"{}")
            else: storageScan(room.targetPos)
    let next = enqueueBotQuery(folk.name,q.kind,q.payload)
    if next > 0:
      outstanding[next].stock = if first: reply else: pending.stock
      if not first: outstanding[next].destinations = reply
      follow(next)
      return
  complete(sharedIngredients(pending.stock,reply,"",folk.lastView))

proc queryResult*(id: int, folkName, results: string) =
  ## Route Java's world-query reply to either Nim's bot task, an LLM observation, or Lua.
  let awaiting = outstanding.getOrDefault(id)
  if folkName notin folkByName or awaiting.folk != folkName:
    return
  outstanding.del(id)
  let folk = folkByName[folkName]
  if id == folk.hullQuery and id != 0:
    folk.recordDoors(results)
    return
  if awaiting.stockCaller != 0 or awaiting.response == wrIngredients:
    var supply = awaiting
    if supply.stockCaller == 0: supply.stockCaller = id
    folk.supplyReply(id,supply,results)
    return
  if awaiting.forBotTask:
    if id != folk.task.waitingQueryId: return
    # Upkeep already verifies physical pairs and the aisle before sorting.
    if folk.task.waitingQueryKind == "craftIngredients" and folk.task.kind notin {tkBaseUpkeep, tkBuild}:
      folk.supplyReply(id,awaiting,results)
      return
    handleTaskReply(folk.task, folk.lastView, id, results)
    return
  if id in chatQueryIds:
    let item = chatQueryIds[id]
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
