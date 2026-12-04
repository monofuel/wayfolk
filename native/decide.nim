## Typed decisions for Lua policies, answered off the game thread.

import
  std/[json, locks, options, os, strutils, tables],
  jsony, openai_leap/tokenstreams,
  minecraftfacts, modelconfig, modelgate, modelwire, wire_fields

type
  DecisionOption = tuple[key, description: string]
  DecisionOptionWire = object
    key, description: string

  DecisionJob* = object
    stop: bool
    folk*, key*, instructions*, state*: string
    options*: seq[DecisionOption]
    itemSlots*: int
    requiredItems*: bool
    nameField*: bool
    structureField*: bool
    generation*: int

  # Raw fields keep the distinction between omitted, null and invalid fields
  # at the provider boundary. Validated arguments use concrete game types.
  DecisionInput* = object
    choice*, items*, name*, structure*, reference_query*: RawJson

  RequestedItem* = object
    item*: string
    count*: int

  StructureSpec* = object
    shape*: string
    width*, height*, depth*: int

  DecisionArguments* = object
    items*: seq[RequestedItem]
    malformed*: int
    name*: string
    structure*: Option[StructureSpec]

  GameAction* = object
    choice*: string
    arguments*: DecisionArguments

  DecisionPayload* = object
    structure*: Option[StructureSpec]
    name*, validation_error*: Option[string]
    items*: Option[seq[RequestedItem]]
    malformed*: Option[int]

  Decision* = object
    folk*, key*, choice*, error*: string
    generation*: int
    payload*: DecisionPayload

  SavedDecision = object
    folk, key, choice, error, details: string
    generation: int

  ItemInput = object
    item, count: RawJson

  StructureInput = object
    shape, width, height, depth: RawJson

  DecisionContext = object
    actor, guidance: string
    options: seq[DecisionOptionWire]
    reference: Option[RawJson]

  DecisionMessage = object
    role, content: string

  DecisionFormatSchema = object
    name: string
    strict: bool
    schema: ToolParameters

  DecisionFormat = object
    `type`: string
    json_schema: DecisionFormatSchema

  DecisionRequest = object
    model: string
    max_tokens: int
    temperature: float
    messages: seq[DecisionMessage]
    response_format: DecisionFormat
    stream: bool

  CompletionMessage = object
    content: string

  CompletionChoice = object
    message: CompletionMessage

  CompletionResponse = object
    choices: seq[CompletionChoice]

  DecisionState* = object
    jobs: seq[DecisionJob]
    results: seq[Decision]

  Config = tuple[baseUrl, apiKey, model, reasoning, intentReasoning: string, timeout: int, chatWorker: bool]

const
  DecisionPrompt = staticRead("prompts/decision.md")
  HomesteadPrompt = staticRead("prompts/homestead.md")
  RoadSurfacePrompt = staticRead("prompts/road-surface.md")
  DirectedGoalPrompt = staticRead("prompts/directed-goal.md")
  DefaultReasoning = "none"
  DefaultIntentReasoning = "none"
  MaxRequestedItems* = 8
  MaxRequestedCount* = 64
  ChoiceOutputTokens = 256

proc dumpHook(text: var string, choice: DecisionOption) =
  ## Existing reload checkpoints represent an offered option as an object.
  text.dumpHook(DecisionOptionWire(key:choice.key,description:choice.description))

proc parseHook(text: string, index: var int, choice: var DecisionOption) =
  var wire: DecisionOptionWire
  parseHook(text,index,wire)
  choice = (wire.key,wire.description)

proc dumpHook(text: var string, payload: DecisionPayload) =
  ## Encode only the arguments present in this decision's contract.
  text.dumpPresent(payload)

proc payloadFromJson*(encoded: string): DecisionPayload =
  ## Read the existing serialized arguments at a checkpoint or fixture boundary.
  if encoded != "": result = fromJson(encoded, DecisionPayload)

proc details*(decision: Decision): string =
  ## Serialize a validated decision for the Lua boundary.
  let encoded = toJson(decision.payload)
  if encoded != "{}": result = encoded

proc arguments*(decision: Decision): DecisionArguments =
  ## Give model consumers the validated values without decoding JSON again.
  DecisionArguments(items: decision.payload.items.get(@[]), malformed: decision.payload.malformed.get(0),
    name: decision.payload.name.get(""), structure: decision.payload.structure)

proc dumpHook(text: var string, decision: Decision) =
  ## Serialize queued results for readers of the established snapshot format.
  text.dumpHook SavedDecision(folk: decision.folk, key: decision.key, choice: decision.choice,
    error: decision.error, generation: decision.generation, details: decision.details())

proc parseHook(text: string, index: var int, decision: var Decision) =
  ## Reconstitute validated arguments from a queued result's snapshot.
  var saved: SavedDecision
  parseHook(text, index, saved)
  decision = Decision(folk: saved.folk, key: saved.key, choice: saved.choice, error: saved.error,
    generation: saved.generation, payload: payloadFromJson(saved.details))

var
  jobs, chatJobs: Channel[DecisionJob]
  results: Channel[Decision]
  worker, chatWorker: Thread[Config]
  running: bool
  gate, chatGate: ModelGate
  configuredTimeout = 30
  generation* = 1

gate.initialize()
chatGate.initialize()

proc supportsReference(key: string): bool =
  key.startsWith("intent:") or key.startsWith("intent_args:")

proc decisionBody(model, reasoning: string, job: DecisionJob,
    reference = none(RawJson), stream = false): string =
  ## Build the structured choice with static instructions and separate game data.
  if job.requiredItems and job.itemSlots <= 0:
    raise newException(ValueError, "required item extraction needs item slots")
  let prompt = if job.key.startsWith("homestead_plan:"): HomesteadPrompt
    elif job.key.startsWith("road_surface:"): RoadSurfacePrompt
    elif job.key.supportsReference: DirectedGoalPrompt
    else: ""
  var
    context = DecisionContext(actor: job.folk, guidance: job.instructions, reference: reference)
    schema = ToolParameters(`type`: "object", required: @["choice"])
    keys: seq[string]
  for (key, description) in job.options:
    context.options.add DecisionOptionWire(key: key, description: description)
    keys.add key
  # Local enum-constrained intent decoding selected the first option for unrelated requests.
  schema.properties["choice"] = if job.key.supportsReference or job.key.startsWith("chat_verify:"):
    RawJson("""{"type":"string","maxLength":64}""")
    else: RawJson("""{"type":"string","maxLength":64,"enum":""" & toJson(keys) & "}")
  if job.itemSlots > 0:
    schema.required.add "items"
    let minimum = if job.requiredItems: ""","minItems":1""" else: ""
    schema.properties["items"] = RawJson("""{"type":"array","maxItems":""" & $job.itemSlots & minimum &
      ""","items":{"type":"object","additionalProperties":false,"required":["item","count"],"properties":{"item":{"type":"string"},"count":{"type":"integer","minimum":1,"maximum":""" &
      $MaxRequestedCount & "}}}}")
  if job.nameField:
    schema.required.add "name"
    schema.properties["name"] = RawJson("""{"type":"string","maxLength":64,"description":"A separately named place or destination. Use an empty string if none was specified."}""")
  if job.structureField:
    schema.required.add "structure"
    schema.properties["structure"] = RawJson("""{"anyOf":[{"type":"null"},{"type":"object","additionalProperties":false,"required":["shape","width","height","depth"],"properties":{"shape":{"type":"string","enum":["pyramid","platform","wall"]},"width":{"type":"integer","minimum":1,"maximum":9},"height":{"type":"integer","minimum":1,"maximum":5},"depth":{"type":"integer","minimum":1,"maximum":9}}}]}""")
  if reference.isNone and job.key.supportsReference:
    schema.required.add "reference_query"
    schema.properties["reference_query"] = RawJson("""{"description":"A short topic if a general Minecraft mechanics reference is needed before deciding. This makes the choice provisional. Use null if no lookup is needed. A reference is not world state.","anyOf":[{"type":"null"},{"type":"string","maxLength":256}]}""")
  let body = DecisionRequest(
    model: model,
    max_tokens: model.outputTokens(if reasoning == "none": ChoiceOutputTokens else: RoutedOutputTokens),
    messages: @[
      DecisionMessage(role: "system", content: DecisionPrompt & prompt),
      DecisionMessage(role: "user", content: "Decision context: " & toJson(context)),
      DecisionMessage(role: "user", content: job.state)
    ],
    response_format: DecisionFormat(`type`: "json_schema",
      json_schema: DecisionFormatSchema(name: "decision", strict: true, schema: schema)),
    stream: stream)
  if reasoning == "": toJson(body)
  else: toJson(body)[0..^2] & ",\"reasoning_effort\":" & toJson(reasoning) & "}"

proc requestBody*(model, reasoning: string, job: DecisionJob): string =
  ## Serialize the initial structured request for diagnostics and tests.
  decisionBody(model, reasoning, job)

proc intentReasoning*(): string =
  ## Reasoning for human action requests; explicit overrides win over the default.
  getEnv("WAYFOLK_INTENT_REASONING", getEnv("WAYFOLK_DECIDE_REASONING", DefaultIntentReasoning))

proc decisionReasoning(cfg: Config, job: DecisionJob): string =
  ## Human action requests need more deliberation than background choices.
  if job.key.startsWith("intent:") or job.key.startsWith("intent_args:") or job.key.startsWith("chat_verify:"):
    cfg.intentReasoning
  else: cfg.reasoning

proc wireString(raw: RawJson, fallback = ""): string =
  let text = string(raw).strip()
  if text.len > 0 and text[0] == '"': fromJson(text, string) else: fallback

proc wireCount(raw: RawJson): int =
  let text = string(raw).strip()
  if text.len in 1..2 and text.allCharsInSet({'0'..'9'}): parseInt(text) else: 0

proc decisionArguments*(job: DecisionJob, input: DecisionInput): tuple[choice: string, arguments: DecisionArguments] =
  ## Validate the provider's values before any Lua or Minecraft code sees the action.
  if not string(input.choice).startsWith("\""):
    raise newException(ValueError, "decision model returned no choice")
  if string(input.reference_query) notin ["", "null"]:
    raise newException(ValueError, "a provisional reference request is not a final decision")
  result.choice = wireString(input.choice)
  var offered = false
  for option in job.options:
    if option.key == result.choice: offered = true
  if not offered:
    raise newException(ValueError, "decision model selected an action that was not offered: " & result.choice)
  if job.structureField:
    let wire = string(input.structure)
    if wire == "": raise newException(ValueError, "decision omitted structure arguments")
    if wire != "null":
      if not wire.startsWith("{"): raise newException(ValueError, "invalid structure shape")
      let fields = fromJson(wire, StructureInput)
      let spec = StructureSpec(shape: wireString(fields.shape), width: wireCount(fields.width),
        height: wireCount(fields.height), depth: wireCount(fields.depth))
      if spec.shape notin ["pyramid","platform","wall"]: raise newException(ValueError, "invalid structure shape")
      if spec.width notin 1..9 or spec.height notin 1..5 or spec.depth notin 1..9:
        raise newException(ValueError, "structure dimensions exceed the supported bounds")
      result.arguments.structure = some(spec)
  if job.nameField:
    if not string(input.name).startsWith("\""):
      raise newException(ValueError, "decision model omitted a bounded name")
    let name = wireString(input.name)
    if name.len > 64: raise newException(ValueError, "decision model omitted a bounded name")
    result.arguments.name = name.strip()
  if job.itemSlots <= 0: return
  let wire = string(input.items)
  if not wire.startsWith("["): raise newException(ValueError, "decision model omitted requested items")
  let items = fromJson(wire, seq[RawJson])
  if items.len > job.itemSlots: raise newException(ValueError, "decision model returned too many requested items")
  if job.requiredItems and items.len == 0:
    raise newException(ValueError, "the selected action requires at least one requested item and quantity")
  for entry in items:
    let raw = string(entry).strip()
    let fields = if raw.startsWith("{"): fromJson(raw, ItemInput) else: ItemInput()
    var name = wireString(fields.item).strip()
    if name.startsWith("minecraft:"): name = name[10..^1]
    let count = wireCount(fields.count)
    if name.len notin 1..64 or not name.allCharsInSet({'a'..'z','0'..'9','_'}) or count notin 1..MaxRequestedCount:
      inc result.arguments.malformed
    else:
      result.arguments.items.add RequestedItem(item:name, count:count)
  if job.requiredItems and result.arguments.items.len == 0:
    raise newException(ValueError, "the selected action requires at least one valid item ID and positive quantity")

proc selectedDecision(job: DecisionJob, content: string): tuple[choice: string, payload: DecisionPayload] =
  ## Keep optional fields tied to the supplied decision contract.
  let input = fromJson(content, DecisionInput)
  let (choice, args) = decisionArguments(job, input)
  result.choice = choice
  result.payload.structure = args.structure
  if job.nameField: result.payload.name = some(args.name)
  if job.itemSlots > 0:
    result.payload.items = some(args.items)
    result.payload.malformed = some(args.malformed)

proc parseDecision*(job: DecisionJob, content: string): tuple[choice, details: string] =
  ## Expose the Lua argument wire for fixture and development callers.
  let parsed = selectedDecision(job, content)
  (parsed.choice, Decision(payload: parsed.payload).details())

proc completionMessage(api: ModelConnection, cfg: Config, key, body: string): CompletionMessage =
  let resp = api.postModel("/chat/completions", body, cfg.timeout)
  if getEnv("WAYFOLK_DECIDE_TRACE") == "1":
    var headers = newJObject()
    for (key, value) in resp.headers:
      if key.toLowerAscii in ["x-mle-request-id", "x-model-router-selected-model"]: headers[key] = %value
    stderr.writeLine($(%*{"event":"decision_wire","key":key,"endpoint":cfg.baseUrl,"model":cfg.model,
      "headers":headers,"response":resp.body,"streamed":resp.streamed,"streamed_reasoning":resp.reasoning}))
  let wire = fromJson(resp.body, CompletionResponse)
  if wire.choices.len == 0: raise newException(ValueError, "decision model returned no choice")
  wire.choices[0].message

proc referenceQuery(message: CompletionMessage): RawJson =
  ## Leave malformed final output to the normal decision validator.
  try:
    result = fromJson(message.content, DecisionInput).reference_query
  except CatchableError:
    discard

proc structuredMessage(api: ModelConnection, cfg: Config, job: DecisionJob): CompletionMessage =
  ## Obtain a structured decision, allowing one bounded knowledge lookup first.
  let reasoning = cfg.decisionReasoning(job)
  let body = decisionBody(cfg.model, reasoning, job, stream = true)
  result = api.completionMessage(cfg, job.key, body)
  let query = result.referenceQuery()
  if string(query) notin ["", "null"]:
    if not string(query).startsWith("\"") or not job.key.supportsReference:
      raise newException(ValueError, "invalid decision reference query")
    let lookup = lookupMinecraftFact(wireString(query))
    result = api.completionMessage(cfg, job.key, decisionBody(cfg.model, reasoning, job, some(RawJson($lookup)), stream = true))

proc answer(api: ModelConnection, cfg: Config, job: DecisionJob): Decision =
  ## Return one offered typed decision or a bounded validation failure.
  result = Decision(folk: job.folk, key: job.key, generation: job.generation)
  try:
    let message = api.structuredMessage(cfg, job)
    try:
      let selected = selectedDecision(job, message.content)
      result.choice = selected.choice
      result.payload = selected.payload
    except CatchableError as error:
      result.error = error.msg
      result.payload.validation_error = some(error.msg[0..<min(error.msg.len,1024)])
  except Exception as e:
    result.error = e.msg

proc workerLoop(cfg: Config) {.thread.} =
  let
    input=if cfg.chatWorker:addr chatJobs else:addr jobs
    workerGate=if cfg.chatWorker:addr chatGate else:addr gate
  try:
    let api = openModelConnection(cfg.baseUrl, cfg.apiKey)
    defer: api.close()
    withLock workerGate[].lock:
      workerGate[].ready = true
    while true:
      var job: DecisionJob
      var received, stopping: bool
      withLock workerGate[].lock:
        stopping = workerGate[].stopping
        if not stopping and not workerGate[].paused:
          let item = input[].tryRecv()
          received = item.dataAvailable
          if received:
            job = item.msg
            received = job.generation == workerGate[].generation
            workerGate[].active = received
      if stopping:
        break
      if not received:
        sleep(5)
        continue
      try:
        results.send(api.answer(cfg, job))
      finally:
        withLock workerGate[].lock:
          workerGate[].active = false
  except Exception as e:
    workerGate[].markFailed(e.msg)
  finally:
    withLock workerGate[].lock:
      workerGate[].active = false

proc start*() =
  ## Start structured workers using the same model selection as conversation.
  if running:
    return
  let baseUrl=llmBaseUrl()
  let model=llmModel(baseUrl)
  let timeout = requestTimeout(if model.routedModel:RoutedTimeoutSeconds else:30)
  configuredTimeout=timeout
  jobs.open()
  chatJobs.open()
  results.open()
  gate.reset()
  chatGate.reset()
  let cfg: Config = (
    baseUrl: baseUrl,
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: model,
    reasoning: getEnv("WAYFOLK_DECIDE_REASONING", DefaultReasoning),
    intentReasoning: intentReasoning(),
    timeout: timeout,chatWorker:false
  )
  var workerStarted=false
  try:
    createThread(worker, workerLoop, cfg)
    workerStarted=true
    var chatCfg=cfg
    chatCfg.chatWorker=true
    createThread(chatWorker,workerLoop,chatCfg)
  except Exception:
    if workerStarted:
      gate.pause()
      gate.stop()
      joinThread(worker)
    jobs.close()
    chatJobs.close()
    results.close()
    jobs = default(Channel[DecisionJob])
    chatJobs = default(Channel[DecisionJob])
    results = default(Channel[Decision])
    raise
  running = true

proc timeoutSeconds*(): int = configuredTimeout
proc requestQuiescence*() =
  gate.pause()
  chatGate.pause()
proc workerReady*(): bool = not running or (gate.ready() and chatGate.ready())
proc workerFault*(): string = gate.failureMessage() & chatGate.failureMessage()
proc setGeneration*(value: int) =
  withLock gate.lock:
    generation = value
    gate.generation = value
  withLock chatGate.lock: chatGate.generation=value
proc quiescent*(): bool = not running or (gate.quiet() and chatGate.quiet())
proc resume*() =
  gate.resume()
  chatGate.resume()
proc requestStop*() =
  if running:
    gate.stop()
    chatGate.stop()
proc stopped*(): bool = not running or (not worker.running() and not chatWorker.running())

proc shutdown*() =
  if not running:
    return
  requestQuiescence()
  requestStop()
  if not stopped():
    raise newException(ValueError, "decision worker shutdown is still pending")
  joinThread(worker)
  joinThread(chatWorker)
  while jobs.tryRecv().dataAvailable:
    discard
  while results.tryRecv().dataAvailable:
    discard
  while chatJobs.tryRecv().dataAvailable:
    discard
  jobs.close()
  chatJobs.close()
  results.close()
  jobs = default(Channel[DecisionJob])
  chatJobs = default(Channel[DecisionJob])
  results = default(Channel[Decision])
  running = false

proc foreground(key:string):bool =
  ## Human interpretation and actions must not queue behind homestead planning.
  key.startsWith("chat_verify:") or key.startsWith("intent:") or key.startsWith("intent_args:")

proc ask*(job: DecisionJob) =
  if running:
    if jobs.peek() + chatJobs.peek() >= 64: raise newException(ValueError, "decision queue is full")
    let fault = workerFault()
    if fault != "": raise newException(ValueError, fault)
    var tagged = job
    tagged.generation = generation
    if tagged.key.foreground: chatJobs.send(tagged)
    else: jobs.send(tagged)

proc poll*(): seq[Decision] =
  ## Finished decisions, without blocking.
  if not running:
    return
  while true:
    let (ok, d) = results.tryRecv()
    if not ok:
      break
    result.add d

proc checkpoint*(): DecisionState =
  if not quiescent():
    raise newException(ValueError, "decision worker is not quiescent")
  var state: DecisionState
  for queue in [addr jobs,addr chatJobs]:
    while true:
      let item = queue[].tryRecv()
      if not item.dataAvailable: break
      state.jobs.add item.msg
  for job in state.jobs:
    if job.key.foreground:chatJobs.send(job)
    else:jobs.send(job)
  state.results = poll()
  for item in state.results:
    results.send(item)
  state

proc exportState*(): JsonNode =
  ## Development and compatibility view of the typed checkpoint.
  fromJson(toJson(checkpoint()), JsonNode)

proc restore*(state: DecisionState) =
  for job in state.jobs:
    var job = job
    job.generation = generation
    if job.key.foreground:chatJobs.send(job)
    else:jobs.send(job)
  for item in state.results:
    var item = item
    item.generation = generation
    results.send(item)

proc importState*(node: JsonNode) =
  ## Restore queued work supplied by a development or compatibility caller.
  if node{"jobs"}.isNil or node["jobs"].kind!=JArray or node{"results"}.isNil or node["results"].kind!=JArray:
    raise newException(ValueError,"invalid model checkpoint")
  restore(fromJson($node, DecisionState))

