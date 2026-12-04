import
  std/[json, locks, monotimes, options, os, sequtils, strutils, tables],
  jsony, openai_leap, openai_leap/tokenstreams,
  chattools, decide, memories, minecraftfacts, modelconfig, modelgate, modelwire

type
  ChatContext = object
    player, activity, recipient, detail: string
    referenceOnly, memoryOnly: bool

  JobKind = enum
    jkChat, jkStop

  Job = object
    kind: JobKind
    folk: string
    systemPrompt: string
    context: ChatContext
    transcript: string
    allowQuestions: bool
    requireObservation: bool
    ## Only memory tools are offered and executed; no world observation exists.
    memoryOnly: bool
    ## Only the bundled game reference is available; no world tools or memory.
    referenceOnly: bool
    generation: int
    recipient: string
    actor, memoryAccess, source, message: string
    canEditMemory: bool
    captureAction: bool
    actionSlots: int
    speakerAt: string
    storageKey: string
    agentActions: string
    ## Monotonic nanoseconds when the reply was queued; zero when unknown.
    queuedAt: int64

  WorkerConfig = tuple[baseUrl, apiKey, model, reasoning, dumpDir, memoryDir: string, timeout: int]

  FolkReply* = object
    folk*: string
    text*: string
    trace*: string
    isError*: bool
    generation*: int
    recipient*: string
    historyRecorded*: bool

  StorageTurn* = object
    folk*, key*, details*, evidence*: string
    queuedAt*: int64
    generation*: int
    selectedAction*: Option[GameAction]
    failed*, memoryWriteAttempted*: bool

  ToolExchangeMessages = object
    entries: seq[ConversationItem]

  ToolExchange = object
    priorAt: int64
    reply: string
    pairs: ToolExchangeMessages

  ChatState* = object
    contextVersion: int
    history: OrderedTable[string, seq[string]]
    privateHistory: Table[string, seq[string]]
    toolHistory: Table[string, seq[ToolExchange]]
    statuses: Table[string, string]
    jobs: seq[Job]
    results: seq[FolkReply]
    storageTurns: seq[StorageTurn]

  ChatToolCall = object
    name, callId, arguments: string

const
  ChatPrompt = staticRead("prompts/conversation.md")
  DefaultReasoning = ""
  HistoryLines = 20
  MaxReplyLen = 256
  MaxReplyTokens = 256
  ChatContextVersion = 3
  MaxToolRounds = 4
  MaxToolCalls = 8

proc newHook(job: var Job) =
  # Snapshots written before the question budget allowed questions by default.
  job.allowQuestions = true
  job.actionSlots = 16

proc dumpHook(text: var string, messages: ToolExchangeMessages) =
  ## Keep the checkpoint's original JSON string field for older runtimes.
  text.dumpHook(toJson(messages.entries))

proc parseHook(text: string, offset: var int, messages: var ToolExchangeMessages) =
  var encoded: string
  parseHook(text, offset, encoded)
  messages.entries = fromJson(encoded, seq[ConversationItem])

var
  jobs: Channel[Job]
  results: Channel[FolkReply]
  storageTurns: Channel[StorageTurn]
  worker: Thread[WorkerConfig]
  running: bool
  stateLock: Lock
  folks: OrderedTable[string, seq[string]]
  privateHistory: Table[string, seq[string]]
  toolHistory: Table[string, seq[ToolExchange]]
  statuses: Table[string, string]
  gate: ModelGate
  generation* = 1

initLock(stateLock)
gate.initialize()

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
  let original = fromJson(job.transcript, seq[ConversationItem])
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
  if job.agentActions != "":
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

proc cleanReply(text: string): string =
  ## Join reply lines and bound the length, ending an overlong reply at its
  ## last complete sentence and never inside a UTF-8 character.
  for line in text.splitLines:
    let line = line.strip
    if line.len > 0:
      if result.len > 0:
        result.add ' '
      result.add line
  if result.len > MaxReplyLen:
    var cut = MaxReplyLen
    for i in countdown(MaxReplyLen - 1, MaxReplyLen div 2):
      if result[i] in {'.', '!', '?'} and result[i + 1] == ' ':
        cut = i + 1
        break
    while cut > 0 and (result[cut].uint8 and 0xC0) == 0x80: dec cut
    result.setLen(cut)

proc rememberAgentTools*(folk, recipient, encoded, answer: string, queuedAt: int64) =
  ## Keep a bounded and complete group alongside the actual game-thread reply.
  if encoded.len==0 or encoded.len>24_000: return
  let pairs = fromJson(encoded, seq[ConversationItem])
  if pairs.len == 0 or pairs[^1].`type` != "function_call_output": return
  let line = cleanReply(answer)
  if line.len==0: return
  {.cast(gcsafe).}:
    withLock stateLock:
      if folk notin folks: return
      let route=folk & ":" & recipient
      var history=toolHistory.getOrDefault(route)
      history.add ToolExchange(priorAt:queuedAt,reply:line,pairs:ToolExchangeMessages(entries:pairs))
      if history.len>4: history.delete(0)
      toolHistory[route]=history

proc withoutFollowupQuestions(text: string): string =
  ## Retain statements when a casual reply has already used its question budget.
  var start=0
  for i,c in text:
    if c in {'.','!','?'}:
      if c!='?':
        if result.len>0: result.add ' '
        result.add text[start..i].strip
      start=i+1
  if start<text.len:
    if result.len>0: result.add ' '
    result.add text[start..^1].strip

proc writeChatDump(path, content: string) =
  ## Write debugging exchanges atomically without disrupting the chat worker.
  try:
    createDir(path.parentDir)
    writeFile(path & ".tmp",content)
    moveFile(path & ".tmp",path)
  except CatchableError as error:
    stderr.writeLine("Wayfolk chat dump failed: " & error.msg & "\n" & error.getStackTrace())

proc workState(observation: JsonNode): JsonNode =
  ## Compare work identity and receipts without treating walking ticks as new work.
  result=newJObject()
  for key in ["mode","job","chore","requests"]:
    if observation.hasKey(key): result[key]=observation[key].copy()
  let pending=newJArray()
  if observation.hasKey("pending_interpretations"):
    for chat in observation["pending_interpretations"]:
      let entry=newJObject()
      for key in ["key","phase","accepted","automatic_retry"]:
        if chat.hasKey(key): entry[key]=chat[key].copy()
      pending.add entry
  result["pending_interpretations"]=pending

proc gameActionTool(actions: OrderedTable[string, string], itemSlots: int): FunctionTool =
  ## Advertise only actions the current game adapter can execute.
  var names, descriptions: seq[string]
  for name, description in actions:
    names.add name
    descriptions.add name & ": " & description
  functionTool("game_action",
    "Carry out the player's requested gameplay outcome, including work asked for politely as a question. For crafting, gathering and building, submit the original output, quantity and any specified destination directly. The game looks up recipes and acquires needed materials during the work. Send one action on its own. The receipt reports acceptance, completion, a clarification or a game blocker. " & descriptions.join(". "),
    [("action", RawJson("""{"type":"string","enum":""" & toJson(names) & "}")),
     ("name", RawJson("""{"type":"string","maxLength":64,"description":"Name explicitly supplied for the action, such as a named place."}""")),
     ("items", RawJson("""{"type":"array","maxItems":""" & $itemSlots & ""","items":{"type":"object","additionalProperties":false,"required":["item","count"],"properties":{"item":{"type":"string"},"count":{"type":"integer","minimum":1,"maximum":""" & $MaxRequestedCount & "}}}}")),
     ("structure", RawJson("""{"type":"object","additionalProperties":false,"required":["shape","width","height","depth"],"properties":{"shape":{"type":"string","enum":["pyramid","platform","wall"]},"width":{"type":"integer","minimum":1,"maximum":9},"height":{"type":"integer","minimum":1,"maximum":5},"depth":{"type":"integer","minimum":1,"maximum":9}}}"""))],
    ["action"])

proc gameActionOutcome(actions: OrderedTable[string, string], arguments: string, itemSlots: int): GameAction =
  let supplied=fromJson(arguments, Table[string,RawJson])
  for key in supplied.keys:
    if key notin ["action","name","items","structure"]: raise newException(ValueError,"unknown action argument")
  var contract=DecisionJob(itemSlots:itemSlots,nameField:true,structureField:true)
  for key,desc in actions: contract.options.add (key,desc)
  let normalized = DecisionInput(choice:supplied.getOrDefault("action"),
    items:supplied.getOrDefault("items", RawJson("[]")),
    name:supplied.getOrDefault("name", RawJson("\"\"")),
    structure:supplied.getOrDefault("structure", RawJson("null")))
  let (choice, args) = contract.decisionArguments(normalized)
  if args.malformed > 0: raise newException(ValueError,"invalid item or quantity")
  GameAction(choice:choice, arguments:args)

proc ask(api: ModelConnection, cfg: WorkerConfig, job: Job, trace, toolEvidence: var string,
    selectedAction: var Option[GameAction], memoryWriteAttempted: var bool): string =
  ## Request a chat reply and retain its complete context and raw response.
  let
    companion = job.agentActions != "" and not job.captureAction
    agentActions = if job.agentActions != "":
      fromJson(job.agentActions, OrderedTable[string, string])
      else: initOrderedTable[string, string]()
  var tools = if companion: chattools.definitions()
    elif job.memoryOnly: @[]
    elif job.referenceOnly or job.captureAction: @[chattools.referenceDefinition()]
    elif job.requireObservation: chattools.definitions()
    else: @[]
  if agentActions.len > 0: tools.add gameActionTool(agentActions, job.actionSlots)
  if (job.requireObservation or companion or job.captureAction) and not job.referenceOnly and cfg.memoryDir != "" and job.actor != "":
    tools.add memories.tools(job.canEditMemory or job.memoryAccess == "remember",
      job.canEditMemory or job.memoryAccess == "forget")
  let body = CreateResponseReq(
    model: cfg.model,
    max_output_tokens: some(cfg.model.outputTokens(MaxReplyTokens * (if job.requireObservation: 4 else: 2))),
    stream: some(true),
    temperature: some(0.35'f32),
    tools: some(tools),
    tool_choice: some(%(if companion or job.referenceOnly or job.captureAction: "auto"
      elif job.requireObservation: "required" else: "none")),
    input: some(@[message("system", ChatPrompt)]))
  body.input.get().add message("user", "Game-supplied conversation context: " & toJson(job.context))
  if job.transcript.startsWith("["):
    body.input.get().add job.replyInput()
  else:
    body.input.get().add message("user", job.transcript)
  let reasoning = if cfg.reasoning != "": cfg.reasoning
    elif not job.requireObservation: "none"
    else: ""
  if reasoning != "":
    body.reasoning = some(fromJson(toJson(ModelReasoning(effort: reasoning)), JsonNode))
  let
    path=cfg.dumpDir / ("chat-" & $getCurrentProcessId() & "-" & $job.generation & "-" & $getMonoTime().ticks & ".md")
    started=getMonoTime().ticks
    metadata="# Wayfolk chat\n\nFolk: " & job.folk & "\nProvider: " & cfg.baseUrl & "\n" &
      "Exchange start (monotonic ns): " & $started & (if job.queuedAt>0: "; queued for " & $((started-job.queuedAt) div 1_000_000) & " ms" else: "") & "\n\n"
  var transcript=metadata
  trace = path.extractFilename
  var calls=0
  var evidence: seq[ConversationItem]
  # A factual answer needs a usable result: a successful read or a definitive
  # answer about an invalid query. Any world read that only failed, with no
  # usable world read, cannot be replaced by general knowledge.
  var answered,worldAttempted,worldAnswered=false
  var gameActionSubmitted=false
  var gameReply=""
  var emptyRetried=false
  var selfObservation: JsonNode

  var selfOutputIndex= -1
  for round in 0..<MaxToolRounds:
    if round==MaxToolRounds-1 or calls>=MaxToolCalls or gameActionSubmitted:
      body.tool_choice = some(%"none")
    let encoded = responseRequestBody(body)
    let before=transcript
    let exactRequest="\n\n## Exact request JSON\n\n```json\n" & parseJson(encoded).pretty & "\n```\n"
    transcript.add "\n## Round " & $(round+1) & "\n\n" & body.toMarkdown & exactRequest
    writeChatDump(path,transcript)
    var rawResponse,responseMetadata: string
    var output: seq[ResponseOutput]
    let roundStarted=getMonoTime().ticks
    try:
      let reply = api.streamResponse(body, cfg.timeout)
      output = reply.output
      let response = reply.wire
      rawResponse=response.body
      responseMetadata.add "\n- model latency: " & $((getMonoTime().ticks-roundStarted) div 1_000_000) & " ms\n"
      responseMetadata.add "- streamed: " & $response.streamed & "\n"
      if response.reasoning != "":
        responseMetadata.add "\n### Streamed reasoning\n\n" & response.reasoning & "\n"
      for (key,value) in response.headers:
        if key.toLowerAscii in ["x-mle-request-id","x-model-router-selected-model"]:
          responseMetadata.add "\n- " & key & ": " & value & "\n"
    except CatchableError as error:
      writeChatDump(path,transcript & "\n## Request failure\n\n```\n" & error.msg & "\n```\n")
      if gameReply!="":
        toolEvidence = toJson(evidence)
        return $(%*{"action":"reply","text":gameReply})
      raise
    let exactResponse="\n## Exact response JSON\n\n```json\n" & rawResponse & "\n```\n"
    transcript.add responseMetadata & exactResponse
    writeChatDump(path,transcript)
    let rendered=OpenAiResponse(model:cfg.model,output: @[])
    var toolCalls: seq[ChatToolCall]
    var text=""
    for item in output:
      if item.isNil: continue
      if item.`type`=="function_call":
        if toolCalls.len>=4: raise newException(ValueError,"too many simultaneous chat tool calls")
        let name=item.name.get("")
        let callId=item.call_id.get("")
        let arguments=item.arguments.get("")
        if name.len notin 1..64 or callId.len notin 1..128 or arguments.len>4096:
          raise newException(ValueError,"invalid chat tool call")
        let id=if companion: "wf_" & $job.queuedAt & "_" & $round & "_" & $toolCalls.len else: callId
        toolCalls.add ChatToolCall(name:name, callId:id, arguments:arguments)
        rendered.output.add item
      elif item.`type`=="message" and item.content.isSome:
        for part in item.content.get():
          if not part.isNil and part.`type`=="output_text":
            text.add part.text.get("")
            if text.len>16_384: raise newException(ValueError,"model reply exceeds size limit")
        rendered.output.add item
    transcript=before & "\n## Round " & $(round+1) & "\n\n" & body.toMarkdown(rendered) & exactRequest & responseMetadata & exactResponse
    if toolCalls.len==0:
      if companion:
        let line = if "<tool_call>" in text or "<function=" in text: "I couldn't check that just now."
          elif text.strip.len==0 and gameReply!="": gameReply
          elif text.strip.len==0: "I couldn't answer that just now."
          else: cleanReply(text)
        toolEvidence = toJson(evidence)
        result = $(%*{"action":"reply","text":line})
        writeChatDump(path, transcript & "\n## Chat text\n\n" & line & "\n")
        return
      if "<tool_call>" in text or "<function=" in text:
        result="I couldn't check that just now."
        writeChatDump(path,transcript & "\n## Invalid tool text\n\n" & result & "\n")
        return
      if job.requireObservation and not job.memoryOnly and (calls==0 or not answered or (worldAttempted and not worldAnswered)):
        result="I couldn't check that just now."
        writeChatDump(path,transcript & "\n## Chat text\n\n" & result & "\n")
        return
      if not selfObservation.isNil:
        let fresh=chattools.observe(job.folk,"inspect_self","{}",job.generation,recipient=job.recipient)
        if not fresh{"ok"}.getBool:
          result="I couldn't refresh that information just now."
          writeChatDump(path,transcript & "\n## Activity refresh failed\n\n```json\n" & fresh.pretty & "\n```\n\n## Chat text\n\n" & result & "\n")
          return
        if workState(fresh)!=workState(selfObservation):
          selfObservation=fresh
          body.input.get()[selfOutputIndex].output = some($fresh)
          transcript.add "\n## Activity changed while answering\n\n```json\n" & fresh.pretty & "\n```\n"
          if round<MaxToolRounds-1:
            writeChatDump(path,transcript)
            continue
          result="My work changed while I was checking. I haven't finished giving you an up-to-date answer yet."
          writeChatDump(path,transcript & "\n## Chat text\n\n" & result & "\n")
          return
      if text.strip.len==0:
        # A successful transport can still contain reasoning without an
        # answer. Repair once within this exchange's original deadline and
        # round budget, without sending filler or losing the player's input.
        if not emptyRetried and round<MaxToolRounds-1:
          emptyRetried=true
          body.input.get().add message("user",
            "The previous response contained no answer. Answer the player's original message now, using the observations already returned. Do not invent activities or promise new work.")
          transcript.add "\n## Empty answer recovery\n\nRetry once within the original exchange deadline.\n"
          writeChatDump(path,transcript)
          continue
        result="I couldn't produce an answer to that message. Please ask again."
        writeChatDump(path,transcript & "\n## Empty model answer\n\nThe provider returned no chat text.\n\n## Chat text\n\n" & result & "\n")
        stderr.writeLine("Wayfolk chat: provider returned no chat text for " & job.folk)
        return
      result=if job.allowQuestions:text else:withoutFollowupQuestions(text)
      if result.strip.len==0:
        if round<MaxToolRounds-1:
          body.input.get().add message("assistant", text)
          body.input.get().add message("user",
            "Replace that question with a short statement reacting to my original message. Do not ask another question.")
          transcript.add "\n## Question budget\n\nThe reply contained only questions; request a statement before delivering it.\n"
          continue
        result="Fair enough."
      writeChatDump(path,transcript & "\n## Chat text\n\n" & cleanReply(result) & "\n")
      if job.captureAction: toolEvidence = toJson(evidence)
      return
    if round==MaxToolRounds-1: raise newException(ValueError,"model exceeded the chat tool round limit")
    for call in toolCalls:
      let wire = ConversationItem(`type`: "function_call", name: some(call.name),
        call_id: some(call.callId), arguments: some(call.arguments))
      body.input.get().add wire
      evidence.add wire
    for call in toolCalls:
      inc calls
      let toolStarted=getMonoTime().ticks
      var observation: JsonNode
      try:
        if calls>MaxToolCalls:
          observation= %*{"ok":false,"error":"chat tool call limit reached"}
        elif not tools.anyIt(it.name == call.name):
          observation= %*{"ok":false,"error":"this tool was not offered"}
        elif call.name=="game_action" and agentActions.len > 0:
          if gameActionSubmitted or toolCalls.len!=1:
            observation= %*{"ok":false,"error":"one game action per turn; send it on its own"}
          else:
            gameActionSubmitted=true
            let action=gameActionOutcome(agentActions,call.arguments,job.actionSlots)
            if job.captureAction:
              selectedAction = some(action)
              writeChatDump(path, transcript & "\n## Selected action\n\n" & toJson(action) & "\n")
              return
            observation=chattools.observe(job.folk,"game_action",toJson(action),job.generation,
              recipient=job.recipient,turnKey=job.storageKey)
            gameReply=cleanReply(observation{"policy_reply"}.getStr)
        elif job.memoryOnly and call.name notin ["recall_memory","remember_fact","forget_fact"]:
          observation= %*{"ok":false,"error":"world tools are unavailable here; only memory tools exist"}
        elif job.referenceOnly and call.name!=LookupToolName:
          observation= %*{"ok":false,"error":"only the bundled Minecraft reference is available here"}
        elif call.name==LookupToolName:
          observation=lookupArguments(call.arguments)
        elif call.name in ["recall_memory","remember_fact","forget_fact"]:
          if call.name != "recall_memory": memoryWriteAttempted = true
          observation=memories.execute(cfg.memoryDir,job.folk,job.actor,job.source,
            job.recipient!="",call.name,call.arguments,job.message,job.speakerAt)
        else:
          observation=chattools.observe(job.folk,call.name,call.arguments,job.generation,
            recipient=job.recipient)
      except CatchableError as error:
        observation= %*{"ok":false,"complete":false,"error":error.msg}
      let output = ConversationItem(`type`: "function_call_output", call_id: some(call.callId), output: some($observation))
      body.input.get().add output
      evidence.add output
      if call.name=="inspect_self" and observation{"ok"}.getBool:
        selfObservation=observation
        selfOutputIndex = body.input.get().high
      let usable=observation{"ok"}.getBool or observation{"invalid_query"}.getBool
      if usable: answered=true
      if call.name notin [LookupToolName,"recall_memory","remember_fact","forget_fact","game_action"]:
        worldAttempted=true
        if usable: worldAnswered=true
      transcript.add "\n### Tool result: " & call.name & "\n\nLatency: " & $((getMonoTime().ticks-toolStarted) div 1_000_000) & " ms\n\n```json\n" & observation.pretty & "\n```\n"
    body.tool_choice = some(%"auto")
    writeChatDump(path,transcript)

proc workerLoop(cfg: WorkerConfig) {.thread.} =
  try:
    let api = openModelConnection(cfg.baseUrl, cfg.apiKey)
    defer: api.close()
    withLock gate.lock:
      gate.ready = true
    while true:
      var job: Job
      var received, stopping, loading: bool
      var loadPath: string
      withLock gate.lock:
        stopping = gate.stopping
        if not stopping and not gate.paused:
          let item = jobs.tryRecv()
          received = item.dataAvailable
          if received:
            job = item.msg
            received = job.generation == gate.generation
            gate.active = received
          else:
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
        trace, toolEvidence: string
        selectedAction: Option[GameAction]
        memoryWriteAttempted: bool
      try:
        let text = api.ask(cfg, job, trace, toolEvidence, selectedAction, memoryWriteAttempted)
        if job.storageKey != "":
          storageTurns.send(StorageTurn(folk:job.folk,key:job.storageKey,details:text,
            generation:job.generation,evidence:toolEvidence,queuedAt:job.queuedAt,
            selectedAction:selectedAction,memoryWriteAttempted:memoryWriteAttempted))
        else:
          let reply = cleanReply(text)
          if reply.len > 0:
            publishReply(FolkReply(folk: job.folk, text: reply, trace:trace, generation: job.generation, recipient:job.recipient))
      except CatchableError as e:
        if job.storageKey != "":
          let detail = if e of ModelIdleError: $(%*{"action":"reply","text":
            "The model stopped responding for " & $cfg.timeout & " seconds. Please try again."}) else: ""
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

proc start*(dumpDir="chat-dumps",memoryDir="") =
  ## Start the chat worker with the configured endpoint, model and dump directory.
  if running:
    return
  let baseUrl=llmBaseUrl()
  let model=llmModel()
  let timeout = requestTimeout(if model.routedModel:RoutedTimeoutSeconds else:30)
  jobs.open()
  results.open()
  storageTurns.open()
  chattools.start()
  gate.reset()
  let cfg: WorkerConfig = (
    baseUrl: baseUrl,
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: model,
    reasoning: getEnv("WAYFOLK_LLM_REASONING", DefaultReasoning),
    dumpDir:getEnv("WAYFOLK_CHAT_DUMP_DIR",dumpDir),memoryDir:memoryDir,timeout: timeout
  )
  memories.start(memoryDir)
  try:
    createThread(worker, workerLoop, cfg)
  except Exception:
    memories.shutdown()
    chattools.shutdown()
    jobs.close()
    results.close()
    storageTurns.close()
    jobs = default(Channel[Job])
    results = default(Channel[FolkReply])
    storageTurns = default(Channel[StorageTurn])
    raise
  running = true

proc requestQuiescence*() = gate.pause()
proc workerReady*(): bool = not running or gate.ready()
proc workerFault*(): string = gate.failureMessage()
proc setGeneration*(value: int) =
  withLock gate.lock:
    generation = value
    gate.generation = value
proc quiescent*(): bool = not running or gate.quiet()
proc resume*() = gate.resume()

proc requestStop*() =
  if running:
    gate.stop()

proc stopped*(): bool = not running or not worker.running()

proc shutdown*() =
  ## Disposes a stopped worker; never waits for network IO.
  if not running:
    return
  gate.pause()
  gate.stop()
  if worker.running():
    raise newException(ValueError, "worker shutdown is still pending")
  joinThread(worker)
  chattools.shutdown()
  memories.shutdown()
  while jobs.tryRecv().dataAvailable:
    discard
  while results.tryRecv().dataAvailable:
    discard
  while storageTurns.tryRecv().dataAvailable:
    discard
  jobs.close()
  results.close()
  storageTurns.close()
  jobs = default(Channel[Job])
  results = default(Channel[FolkReply])
  storageTurns = default(Channel[StorageTurn])
  withLock stateLock:
    folks = default(OrderedTable[string, seq[string]])
    privateHistory = default(Table[string, seq[string]])
    toolHistory = default(Table[string, seq[ToolExchange]])
    statuses = default(Table[string, string])
  running = false

proc addFolk*(name: string) =
  withLock stateLock:
    if name notin folks:
      folks[name] = @[]

proc removeFolk*(name: string) =
  withLock stateLock:
    folks.del(name)
    statuses.del(name)

proc setStatus*(name, status: string) =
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
    memoryOnly = false, referenceOnly = false, storageKey = "", agentActions = "", canEditMemory = false,
    captureAction = false, actionSlots = 16) =
  ## Answer a specific human message with optional verified activity context.
  ## `memoryOnly` offers only the memory tools to callers without world access.
  ## `referenceOnly` offers the generic Minecraft reference, not world or memory tools.
  ## `speakerAt` is the server-captured speaker snapshot used by memory tools.
  ## `captureAction` returns the validated tool call for another actor adapter to execute.
  if not running:
    return
  if jobs.peek() >= 64: raise newException(ValueError, "chat queue is full")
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
    let source = if recipient == "": folks[name] else: privateHistory.getOrDefault(name & ":" & recipient)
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
      transcript: toJson(input))
  jobs.send(job)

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
  if not quiescent():
    raise newException(ValueError, "chat worker is not quiescent")
  var state = ChatState(contextVersion: ChatContextVersion, history: folks, privateHistory: privateHistory,
    toolHistory: toolHistory, statuses: statuses)
  while true:
    let item = jobs.tryRecv()
    if not item.dataAvailable: break
    state.jobs.add item.msg
  for job in state.jobs: jobs.send(job)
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

proc exportState*(): JsonNode =
  ## Development and compatibility view of the typed checkpoint.
  fromJson(toJson(checkpoint()), JsonNode)

proc restore*(state: ChatState) =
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
    jobs.send(job)
  for reply in state.results:
    var reply = reply
    reply.generation = generation
    publishReply(reply)
  for turn in state.storageTurns:
    var turn = turn
    turn.generation = generation
    storageTurns.send(turn)

proc importState*(node: JsonNode) =
  ## Restore the checkpoint supplied by development or compatibility callers.
  if node{"history"}.isNil or node["history"].kind!=JObject or node{"statuses"}.isNil or
      node["statuses"].kind!=JObject or node{"jobs"}.isNil or node["jobs"].kind!=JArray or
      node{"results"}.isNil or node["results"].kind!=JArray:
    raise newException(ValueError,"invalid chat checkpoint")
  restore(fromJson($node, ChatState))
