## Own the chat worker, saved conversation state and game-thread queues.

import
  std/[locks, monotimes, options, os, sequtils, strutils, tables],
  jsony, openai_leap, openai_leap/tokenstreams,
  chattools, game_actions, memories, modelconfig, modelgate, modelwire, token_broker,
  folks/[exchange, state]

when defined(wayfolkFixtures):
  import std/json

export FolkReply, SpeechChunk, OfferedActions, StorageTurn, ChatState, newHook, dumpHook, parseHook

const
  DefaultReasoning = ""
  HistoryLines = 10
  ChatContextVersion = 3

var
  jobs, idleJobs, interruptedPlayerJobs: Channel[Job]
  results: Channel[FolkReply]
  speechChunks: Channel[SpeechChunk]
  storageTurns: Channel[StorageTurn]
  worker, idleWorker: Thread[WorkerConfig]
  running: bool
  stateLock: Lock
  folks: OrderedTable[string, seq[string]]
  privateHistory: Table[string, seq[string]]
  toolHistory: Table[string, seq[ToolExchange]]
  statuses: Table[string, string]
  gate, idleGate: ModelGate
  generation* = 1

initLock(stateLock)
gate.initialize()
idleGate.initialize()

proc remember(history: var seq[string], line: string) =
  ## Bound conversational history to its existing window.
  history.add line
  if history.len > HistoryLines: history.delete(0)

proc rememberReply(reply: var FolkReply) {.gcsafe.} =
  ## Record completed replies before a queued follow-up starts, once per result.
  if reply.isError or reply.historyRecorded: return
  # Shared history is accessed only under this lock; worker builds useMalloc.
  {.cast(gcsafe).}:
    withLock stateLock:
      if reply.generation != generation or reply.folk notin folks: return
      let line = "<" & reply.folk & "> " & reply.text
      if reply.recipient == "": folks[reply.folk].remember(line)
      else: privateHistory.mgetOrPut(reply.folk & ":" & reply.recipient, @[]).remember(line)
      reply.historyRecorded = true

proc publishReply(reply: FolkReply) =
  ## Keep the result queue and conversation context in the same causal order.
  var value = reply
  value.rememberReply()
  results.send(value)

proc replyInput(job: Job): seq[ConversationItem] {.gcsafe.} =
  ## Add completed replies to queued context without pulling in future human messages.
  let original = job.transcript.messages
  if job.storageKey.startsWith("agent:idle:"): return original
  let prior = original.len - (if job.message != "" and original.len > 0: 1 else: 0)
  result = original[0..<prior]
  {.cast(gcsafe).}:
    withLock stateLock:
      let history = if job.recipient == "": folks.getOrDefault(job.folk)
        else: privateHistory.getOrDefault(job.folk & ":" & job.recipient)
      for line in history:
        let prefix = "<" & job.folk & "> "
        if not line.startsWith(prefix) or line.startsWith(prefix & "I can't finish this chore:") or
            line.startsWith(prefix & "I couldn't interpret that message yet;"): continue
        let text = line[prefix.len..^1]
        if not original.anyIt(it != nil and it.role.get("") == "assistant" and
            it.content.isSome and it.content.get().len > 0 and it.content.get()[0].text.get("") == text):
          result.add message("assistant", text)
  result.add original[prior..<original.len]
  if result.len > HistoryLines + 1:
    result = result[result.len-HistoryLines-1..^1]
  if job.agentActions.available:
    var history: seq[ToolExchange]
    {.cast(gcsafe).}:
      withLock stateLock:
        history = toolHistory.getOrDefault(job.folk & ":" & job.recipient)
    var evidenceAt = 0
    let messages = result
    result = @[]
    for i, entry in messages:
      if i < messages.high and entry != nil and entry.role.get("") == "assistant" and
          entry.content.isSome and entry.content.get().len > 0:
        let text = entry.content.get()[0].text.get("")
        for j in evidenceAt..<history.len:
          let exchange = history[j]
          if exchange.priorAt < job.queuedAt and exchange.reply == text:
            for pair in exchange.pairs.entries:
              if pair.`type` == "function_call_output":
                let history = HistoricalResult(historical: true, result: RawJson(pair.output.get("null")))
                result.add ConversationItem(`type`: pair.`type`, call_id: pair.call_id, output: some(toJson(history)))
              else:
                result.add pair
            evidenceAt = j + 1
            break
      result.add entry

proc rememberAgentTools*(folk, recipient: string, evidence: ToolExchangeMessages, answer: string, queuedAt: int64) =
  ## Keep a bounded and complete group alongside the actual game-thread reply.
  let pairs = evidence.entries
  if pairs.len == 0 or pairs[^1].`type` != "function_call_output" or toJson(pairs).len > 24_000: return
  let line = cleanReply(answer)
  if line.len==0: return
  {.cast(gcsafe).}:
    withLock stateLock:
      if folk notin folks: return
      let route=folk & ":" & recipient
      var history=toolHistory.getOrDefault(route)
      history.add ToolExchange(priorAt:queuedAt,reply:line,pairs:evidence)
      if history.len>2: history.delete(0)
      toolHistory[route]=history

proc playerTurnPending(): bool {.gcsafe, raises: [].} =
  ## Give an admitted player turn first use of the shared inference route.
  withLock gate.lock:
    result = gate.active or interruptedPlayerJobs.peek() > 0 or jobs.peek() > 0

proc runWorker(cfg: WorkerConfig, gate: var ModelGate, jobs: var Channel[Job], idle: bool) =
  ## Process current-generation turns and memory loads on the worker thread.
  try:
    var activeKey = cfg.apiKey
    var activeKeyGen = 0
    if tokenBrokerEnabled():
      try:
        (activeKey, activeKeyGen) = currentBrokerApiKey(cfg.apiKey)
      except CatchableError as err:
        stderr.writeLine("Wayfolk token broker initial fetch deferred: " & err.msg)
    var api = openModelConnection(cfg.baseUrl, activeKey)
    defer: api.close()
    withLock gate.lock:
      gate.ready = true
    let workerGate = addr gate
    let shouldCancel: CancelModelRequest = proc(): bool {.closure, gcsafe, raises: [].} =
      workerGate[].interruptRequested() or (idle and playerTurnPending())
    while true:
      var job: Job
      var received, stopping, loading: bool
      var loadPath: string
      let playerTurn = idle and playerTurnPending()
      withLock gate.lock:
        stopping = gate.stopping
        if not stopping and not gate.paused and not playerTurn:
          let item = if not idle and interruptedPlayerJobs.peek() > 0:
            interruptedPlayerJobs.tryRecv()
          else:
            jobs.tryRecv()
          received = item.dataAvailable
          if received:
            job = item.msg
            received = job.generation == gate.generation
            gate.active = received
            gate.interrupted = false
          elif not idle:
            (loading, loadPath) = memories.nextLoad()
            gate.active = loading
      if stopping:
        break
      if loading:
        try: memories.service(cfg.memoryDir, loadPath)
        finally:
          withLock gate.lock: gate.active = false
        continue
      if not received:
        sleep(5)
        continue
      var
        trace: string
        toolEvidence: ToolExchangeMessages
        selectedAction: Option[GameAction]
        memoryWriteAttempted: bool
        alreadySpoken: bool
      let streamVoice = job.recipient != "" and job.storageKey == "" and not job.captureAction
      let folkName = job.folk
      let recipientId = job.recipient
      let jobGen = job.generation
      let onSpeechChunk: proc(chunk: string) {.closure, gcsafe.} =
        if streamVoice:
          proc(chunk: string) {.closure, gcsafe.} =
            if chunk.strip.len > 0:
              {.cast(gcsafe).}:
                speechChunks.send(SpeechChunk(folk: folkName, recipient: recipientId,
                  text: chunk, generation: jobGen))
        else:
          nil
      try:
        if tokenBrokerEnabled():
          let (freshKey, freshGen) = currentBrokerApiKey(cfg.apiKey)
          if freshGen != activeKeyGen or freshKey != activeKey:
            api.close()
            activeKey = freshKey
            activeKeyGen = freshGen
            api = openModelConnection(cfg.baseUrl, activeKey)
        var text: string
        try:
          text = api.ask(cfg, job, replyInput, trace, toolEvidence, selectedAction,
            memoryWriteAttempted, alreadySpoken, onSpeechChunk, shouldCancel)
        except ModelCancelledError:
          raise
        except CatchableError as firstErr:
          if tokenBrokerEnabled() and isUnauthorizedModelError(firstErr.msg) and
              not alreadySpoken and not memoryWriteAttempted and not shouldCancel():
            let (refreshed, nextKey, nextGen) = refreshBrokerApiKeyOnUnauthorized(activeKeyGen)
            if refreshed and nextKey.len > 0:
              api.close()
              activeKey = nextKey
              activeKeyGen = nextGen
              api = openModelConnection(cfg.baseUrl, activeKey)
              trace = ""
              toolEvidence = default(ToolExchangeMessages)
              selectedAction = none(GameAction)
              memoryWriteAttempted = false
              alreadySpoken = false
              text = api.ask(cfg, job, replyInput, trace, toolEvidence, selectedAction,
                memoryWriteAttempted, alreadySpoken, onSpeechChunk, shouldCancel)
            else:
              raise
          else:
            raise
        if job.storageKey != "":
          let reply = if job.captureAction and text == "": default(SavedAgentReply) else: agentReply(text)
          storageTurns.send(StorageTurn(folk:job.folk,key:job.storageKey,details:reply,
            generation:job.generation,evidence:toolEvidence,queuedAt:job.queuedAt,
            selectedAction:selectedAction,memoryWriteAttempted:memoryWriteAttempted))
        else:
          let reply = cleanReply(text)
          if reply.len > 0:
            publishReply(FolkReply(folk: job.folk, text: reply, trace: trace, generation: job.generation,
              recipient: job.recipient, alreadySpoken: alreadySpoken))
      except ModelCancelledError:
        if idle:
          storageTurns.send(StorageTurn(folk: job.folk, key: job.storageKey,
            details: agentReply("interrupted: model yielded to other work"), generation: job.generation,
            queuedAt: job.queuedAt, failed: true))
        else:
          withLock gate.lock:
            if not gate.stopping and job.generation == gate.generation:
              interruptedPlayerJobs.send(job)
      except CatchableError as e:
        if job.storageKey != "":
          let lowErr = e.msg.toLowerAscii()
          let detail = if job.captureAction:
              if e of ModelIdleError or "timeout" in lowErr or "deadline" in lowErr:
                agentReply("timeout: " & e.msg)
              else:
                agentReply("error: " & e.msg)
            elif e of ModelIdleError:
              agentReply("I couldn't get a reply from the model in time.")
            else: default(SavedAgentReply)
          storageTurns.send(StorageTurn(folk:job.folk,key:job.storageKey,details:detail,generation:job.generation,
            failed:true,memoryWriteAttempted:memoryWriteAttempted))
          continue
        publishReply(FolkReply(folk: job.folk, text: e.msg, trace:trace, isError: true, generation: job.generation, recipient:job.recipient))
        let fallback="I couldn't answer just now. Try me again in a moment."
        if trace!="":
          let path=cfg.dumpDir / trace
          try: writeChatDump(path,readFile(path) & "\n## Chat text\n\n" & fallback & "\n")
          except CatchableError: discard
        publishReply(FolkReply(folk:job.folk,text:fallback,trace:trace,generation:job.generation,recipient:job.recipient))
      finally:
        withLock gate.lock:
          gate.active = false
  except Exception as e:
    gate.markFailed(e.msg)
  finally:
    withLock gate.lock:
      gate.active = false

proc workerLoop(cfg: WorkerConfig) {.thread.} =
  runWorker(cfg, gate, jobs, false)

proc idleLoop(cfg: WorkerConfig) {.thread.} =
  ## One silent suggestion at a time. No player turn waits behind this HTTP call.
  runWorker(cfg, idleGate, idleJobs, true)

proc enqueue(job: Job) =
  if job.storageKey.startsWith("agent:idle:"): idleJobs.send(job)
  else:
    jobs.send(job)
    idleGate.interruptActive()

proc start*(dumpDir="chat-dumps",memoryDir="") =
  ## Start the chat worker with the configured endpoint, model and dump directory.
  if running:
    return
  let baseUrl=llmBaseUrl()
  let model=llmModel()
  let timeout = requestTimeout(if model.routedModel:RoutedTimeoutSeconds else:30)
  jobs.open()
  idleJobs.open()
  interruptedPlayerJobs.open()
  results.open()
  speechChunks.open()
  storageTurns.open()
  chattools.start()
  gate.reset()
  idleGate.reset()
  let cfg: WorkerConfig = (
    baseUrl: baseUrl,
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: model,
    reasoning: getEnv("WAYFOLK_LLM_REASONING", DefaultReasoning),
    dumpDir:getEnv("WAYFOLK_CHAT_DUMP_DIR",dumpDir),memoryDir:memoryDir,timeout: timeout
  )
  memories.start(memoryDir)
  try:
    createThread(idleWorker, idleLoop, cfg)
    createThread(worker, workerLoop, cfg)
  except Exception:
    if idleWorker.running():
      idleGate.stop()
      joinThread(idleWorker)
    memories.shutdown()
    chattools.shutdown()
    jobs.close()
    idleJobs.close()
    interruptedPlayerJobs.close()
    interruptedPlayerJobs = default(Channel[Job])
    idleJobs = default(Channel[Job])
    results.close()
    speechChunks.close()
    storageTurns.close()
    jobs = default(Channel[Job])
    results = default(Channel[FolkReply])
    speechChunks = default(Channel[SpeechChunk])
    storageTurns = default(Channel[StorageTurn])
    raise
  running = true

proc requestQuiescence*() =
  ## Pause admissions and interrupt active HTTP requests before checkpointing.
  gate.pause()
  idleGate.pause()

proc workerReady*(): bool =
  ## Report whether the worker has opened its model connection.
  not running or (gate.ready() and idleGate.ready())

proc workerFault*(): string =
  ## Read the worker's recorded terminal error, if any.
  result = gate.failureMessage()
  if result == "": result = idleGate.failureMessage()

proc setGeneration*(value: int) =
  ## Bind subsequent turns and results to the selected runtime generation.
  withLock gate.lock:
    generation = value
    gate.generation = value
  withLock idleGate.lock: idleGate.generation = value

proc quiescent*(): bool =
  ## Report whether the worker has settled for a checkpoint.
  not running or (gate.quiet() and idleGate.quiet())

proc resume*() =
  ## Allow the worker to pick up queued turns again.
  gate.resume()
  idleGate.resume()

proc requestStop*() =
  ## Interrupt active streams and let each worker exit on its own thread.
  if running:
    gate.stop()
    idleGate.stop()

proc stopped*(): bool =
  ## Report whether it is safe to join and dispose of the worker.
  not running or (not worker.running() and not idleWorker.running())

proc shutdown*() =
  ## Disposes a stopped worker; never waits for network IO.
  if not running:
    return
  requestQuiescence()
  requestStop()
  if not stopped():
    raise newException(ValueError, "worker shutdown is still pending")
  joinThread(worker)
  joinThread(idleWorker)
  chattools.shutdown()
  memories.shutdown()
  while jobs.tryRecv().dataAvailable:
    discard
  while idleJobs.tryRecv().dataAvailable: discard
  while interruptedPlayerJobs.tryRecv().dataAvailable: discard
  while results.tryRecv().dataAvailable:
    discard
  while speechChunks.tryRecv().dataAvailable:
    discard
  while storageTurns.tryRecv().dataAvailable:
    discard
  jobs.close()
  idleJobs.close()
  idleJobs = default(Channel[Job])
  interruptedPlayerJobs.close()
  interruptedPlayerJobs = default(Channel[Job])
  results.close()
  speechChunks.close()
  storageTurns.close()
  jobs = default(Channel[Job])
  results = default(Channel[FolkReply])
  speechChunks = default(Channel[SpeechChunk])
  storageTurns = default(Channel[StorageTurn])
  withLock stateLock:
    folks = default(OrderedTable[string, seq[string]])
    privateHistory = default(Table[string, seq[string]])
    toolHistory = default(Table[string, seq[ToolExchange]])
    statuses = default(Table[string, string])
  running = false

proc addFolk*(name: string) =
  ## Begin retaining conversation history for this actor.
  withLock stateLock:
    if name notin folks:
      folks[name] = @[]

proc removeFolk*(name: string) =
  ## Remove the actor from the active public conversation roster.
  withLock stateLock:
    folks.del(name)
    statuses.del(name)

proc setStatus*(name, status: string) =
  ## Store the latest activity description for future conversation turns.
  withLock stateLock:
    statuses[name] = status

proc onChat*(sender, text: string) =
  ## A human said something. Every folk hears it; the policy decides whether
  ## and how to answer (see `reply`).
  let line = "<" & sender & "> " & text
  withLock stateLock:
    for name, history in folks.mpairs:
      history.remember(line)

proc onPrivateChat*(folk, recipient, sender, text: string) =
  ## Retain a whisper only in the addressed bot's conversation with that player.
  withLock stateLock:
    if folk notin folks: return
    let key=folk & ":" & recipient
    privateHistory.mgetOrPut(key,@[]).remember("<" & sender & "> " & text)

proc restoreConversation*(folk, recipient: string, lines: seq[string]) =
  ## A standalone controller restores the confirmed history for this route.
  let bounded = lines[max(0, lines.len-HistoryLines)..<lines.len]
  withLock stateLock:
    if recipient == "": folks[folk] = bounded
    else: privateHistory[folk & ":" & recipient] = bounded

proc reply*(name, hint: string, message = "", includeStatus = true, requireObservation = false,
    recipient = "", actor = "", memoryAccess = "", speaker = "", displayName = "", speakerAt = "",
    memoryOnly = false, referenceOnly = false, storageKey = "", agentActions = OfferedActions(), canEditMemory = false,
    captureAction = false, actionSlots = 16) =
  ## Answer a specific human message with optional verified activity context.
  ## `memoryOnly` offers only the memory tools to callers without world access.
  ## `referenceOnly` offers the generic Minecraft reference, not world or memory tools.
  ## `speakerAt` is the server-captured speaker snapshot used by memory tools.
  ## `captureAction` returns the validated tool call for another actor adapter to execute.
  if not running:
    return
  if jobs.peek() >= 64: raise newException(ValueError, "chat queue is full")
  let idle = storageKey.startsWith("agent:idle:")
  if idle:
    if not captureAction: raise newException(ValueError, "idle suggestions require capture")
    withLock gate.lock:
      if gate.active or jobs.peek() > 0: raise newException(ValueError, "chat busy")
    withLock idleGate.lock:
      if idleGate.active or idleJobs.peek() > 0: raise newException(ValueError, "idle suggestion pending")
  let fault = workerFault()
  if fault != "": raise newException(ValueError, fault)
  var job: Job
  withLock stateLock:
    if name notin folks:
      return
    var
      context = ChatContext(player: if displayName != "": displayName else: name,
        activity: if includeStatus: statuses.getOrDefault(name) else: "",
        detail: hint, referenceOnly: referenceOnly, memoryOnly: memoryOnly)
      history: seq[string]
    let source = if idle: @[] elif recipient == "": folks[name] else: privateHistory.getOrDefault(name & ":" & recipient)
    if recipient != "":
      context.recipient = speaker
      if context.recipient == "":
        for i in countdown(source.high, 0):
          let at = source[i].find("> ")
          if at > 1 and not source[i].startsWith("<" & name & "> "):
            context.recipient = source[i][1..<at]
            break
    for line in source:
      if not line.startsWith("<" & name & "> I can't finish this chore:") and
          not line.startsWith("<" & name & "> I couldn't interpret that message yet;"):
        history.add line
    var
      target=history.len
      recentReplies=0
      recentQuestion=false
      input: seq[ConversationItem]
    for i in countdown(history.high,0):
      let line=history[i]
      if line.startsWith("<" & name & "> "):
        if recentReplies<3 and '?' in line: recentQuestion=true
        inc recentReplies
      elif message!="" and line.endsWith("> " & message) and target==history.len:
        target=i
    for i in 0..<target:
      let
        line = history[i]
        own = line.startsWith("<" & name & "> ")
        at = line.find("> ")
        text = if at >= 0: line[at+2..^1] else: line
      input.add modelwire.message(if own: "assistant" else: "user", text)
    if message != "":
      input.add modelwire.message("user", message)
    job = Job(kind: jkChat, folk: name, systemPrompt: ChatPrompt, context: context,
      generation: generation, recipient:recipient,actor:actor,memoryAccess:memoryAccess,source:speaker,message:message,speakerAt:speakerAt,
      memoryOnly:memoryOnly,
      referenceOnly:referenceOnly,
      storageKey:storageKey,
      agentActions:agentActions,
      captureAction:captureAction, actionSlots:actionSlots,
      canEditMemory:canEditMemory,
      allowQuestions:includeStatus or not recentQuestion, requireObservation:requireObservation,queuedAt:getMonoTime().ticks,
      transcript: ChatTranscript(messages: input))
  enqueue(job)

proc storagePlannerRunning*(): bool =
  ## Local policy can enqueue storage turns only while its chat worker exists.
  running

proc pollStorageTurns*(): seq[StorageTurn] =
  ## Return validated plans to the game thread, never directly to public chat.
  if not running: return
  for _ in 0..<4:
    let item = storageTurns.tryRecv()
    if not item.dataAvailable: break
    if item.msg.generation == generation: result.add item.msg

proc pendingSpeechChunks*(): int =
  ## Count incremental spoken clauses waiting for the voice service.
  if not running:
    return 0
  speechChunks.peek()

proc takeSpeechChunk*(): SpeechChunk =
  ## Return the next streamed spoken clause, discarding retired generations.
  result = speechChunks.recv()
  if result.generation != generation:
    result = SpeechChunk()

proc pendingReplies*(): int =
  ## Cheap enough to call every tick.
  if not running:
    return 0
  results.peek()

proc takeReply*(): FolkReply =
  ## Returns the next finished reply and records it in that folk's history.
  ## Only call after `pendingReplies() > 0`.
  result = results.recv()
  if result.generation != generation:
    result.isError = true
    result.text = "discarded reply from retired generation"
  result.rememberReply()

proc say*(folk, text: string, recipient = "") =
  ## Posts a chat line as the folk, through the same queue as LLM replies.
  let line = cleanReply(text)
  if running and line.len > 0:
    publishReply(FolkReply(folk: folk, text: line, generation: generation, recipient:recipient))

proc checkpoint*(): ChatState =
  ## Snapshot history and all queues after the worker has settled.
  if not quiescent():
    raise newException(ValueError, "chat worker is not quiescent")
  var state = ChatState(contextVersion: ChatContextVersion, history: folks, privateHistory: privateHistory,
    toolHistory: toolHistory, statuses: statuses)
  while true:
    let item = jobs.tryRecv()
    if not item.dataAvailable: break
    state.jobs.add item.msg
  while true:
    let item = idleJobs.tryRecv()
    if not item.dataAvailable: break
    state.jobs.add item.msg
  for job in state.jobs: enqueue(job)
  let interrupted = interruptedPlayerJobs.tryRecv()
  if interrupted.dataAvailable:
    state.jobs.insert(interrupted.msg, 0)
    interruptedPlayerJobs.send(interrupted.msg)
  while true:
    let item = results.tryRecv()
    if not item.dataAvailable: break
    state.results.add item.msg
  for item in state.results: results.send(item)
  while true:
    let item = storageTurns.tryRecv()
    if not item.dataAvailable: break
    state.storageTurns.add item.msg
  for item in state.storageTurns: storageTurns.send(item)
  state

when defined(wayfolkFixtures):
  proc exportState*(): JsonNode =
    ## Provide standalone fixtures with a JSON view of their saved checkpoint.
    fromJson(toJson(checkpoint()), JsonNode)

proc restore*(state: ChatState) =
  ## Restore conversation history and rebind queued work to this generation.
  folks = state.history
  privateHistory = state.privateHistory
  toolHistory = state.toolHistory
  if state.contextVersion < ChatContextVersion:
    for name,history in folks.mpairs:
      var human: seq[string]
      for line in history:
        if not line.startsWith("<" & name & "> "): human.add line
      history=human
  statuses = state.statuses
  for job in state.jobs:
    if job.storageKey.startsWith("storage_plan:"): continue
    var job = job
    job.generation = generation
    enqueue(job)
  for reply in state.results:
    var reply = reply
    reply.generation = generation
    publishReply(reply)
  for turn in state.storageTurns:
    var turn = turn
    turn.generation = generation
    storageTurns.send(turn)

when defined(wayfolkFixtures):
  proc importState*(node: JsonNode) =
    ## Restore the legacy JSON fixture through the production typed checkpoint.
    if node{"history"}.isNil or node["history"].kind!=JObject or node{"statuses"}.isNil or
        node["statuses"].kind!=JObject or node{"jobs"}.isNil or node["jobs"].kind!=JArray or
        node{"results"}.isNil or node["results"].kind!=JArray:
      raise newException(ValueError,"invalid chat checkpoint")
    restore(fromJson($node, ChatState))
