## Typed decisions for Lua policies, answered off the game thread.

import
  std/[json, locks, options, os, strutils, tables], jsony,
  modelgate, modelconfig, boundedjson, minecraftfacts, llmstream

const
  DefaultReasoning = "none"
  DefaultIntentReasoning = "none"
  MaxRequestedItems* = 8
  MaxRequestedCount* = 64
  ChoiceOutputTokens = 256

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

  Decision* = object
    folk*, key*, choice*, error*, details*: string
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

  ItemInput = object
    item, count: RawJson

  StructureInput = object
    shape, width, height, depth: RawJson

  CompletionMessage = object
    content: string

  CompletionChoice = object
    message: CompletionMessage

  CompletionResponse = object
    choices: seq[CompletionChoice]

  DecisionState = object
    jobs: seq[DecisionJob]
    results: seq[Decision]

  Config = tuple[baseUrl, apiKey, model, reasoning, intentReasoning: string, timeout: int, chatWorker: bool]

proc dumpHook(text: var string, choice: DecisionOption) =
  ## Existing reload checkpoints represent an offered option as an object.
  text.dumpHook(DecisionOptionWire(key:choice.key,description:choice.description))

proc parseHook(text: string, index: var int, choice: var DecisionOption) =
  var wire: DecisionOptionWire
  parseHook(text,index,wire)
  choice = (wire.key,wire.description)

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

proc decisionBody(model, reasoning: string, job: DecisionJob, reference: JsonNode = nil): JsonNode =
  ## Build the typed choice and optionally offer or supply a generic reference lookup.
  if job.requiredItems and job.itemSlots<=0:
    raise newException(ValueError,"required item extraction needs item slots")
  # Keep offered-key validation in parseDecision: local enum-constrained decoding
  # selected the first option for unrelated requests in the permutation check.
  var described = ""
  var keys = newJArray()
  for (key, desc) in job.options:
    keys.add %key
    described.add "- " & key & ": " & desc & "\n"
  var body = %*{
    "model": model,
    "max_tokens": model.outputTokens(if reasoning == "none": ChoiceOutputTokens else: RoutedOutputTokens),
    "temperature": 0.0,
    "messages": [
      {"role": "system", "content": "You make decisions for " & job.folk &
        ", a player in a Minecraft world. " & job.instructions &
        "\nChoose the exact key of the option matching this decision.\nOptions:\n" & described},
      {"role": "user", "content": job.state}
    ],
    "response_format": {
      "type": "json_schema",
      "json_schema": {
        "name": "decision",
        "strict": true,
        "schema": {
          "type": "object",
          "additionalProperties": false,
          "required": ["choice"],
          "properties": {"choice": {"type": "string", "maxLength": 64}}
        }
      }
    }
  }
  if not (job.key.startsWith("intent:") or job.key.startsWith("intent_args:") or job.key.startsWith("chat_verify:")):
    body["response_format"]["json_schema"]["schema"]["properties"]["choice"]["enum"] = keys
  if job.itemSlots > 0:
    let schema = body["response_format"]["json_schema"]["schema"]
    schema["required"].add %"items"
    schema["properties"]["items"] = %*{
      "type": "array", "maxItems": job.itemSlots,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["item", "count"],
        "properties": {
          "item": {"type": "string"},
          "count": {"type": "integer", "minimum": 1, "maximum": MaxRequestedCount}
        }
      }
    }
    if job.requiredItems:
      schema["properties"]["items"]["minItems"] = %1
  if job.nameField:
    let schema=body["response_format"]["json_schema"]["schema"]
    schema["required"].add %"name"
    schema["properties"]["name"]= %*{"type":"string","maxLength":64}
  if job.structureField:
    let schema=body["response_format"]["json_schema"]["schema"]
    schema["required"].add %"structure"
    schema["properties"]["structure"] = %*{
      "anyOf":[{"type":"null"},{"type":"object","additionalProperties":false,
        "required":["shape","width","height","depth"],"properties":{
          "shape":{"type":"string","enum":["pyramid","platform","wall"]},
          "width":{"type":"integer","minimum":1,"maximum":9},
          "height":{"type":"integer","minimum":1,"maximum":5},
          "depth":{"type":"integer","minimum":1,"maximum":9}}}]}
  if not reference.isNil:
    body["messages"][0]["content"] = %(body["messages"][0]["content"].getStr &
      "\nMinecraft reference result (not world state):\n" & $reference)
  elif job.key.startsWith("intent:") or job.key.startsWith("intent_args:"):
    let schema = body["response_format"]["json_schema"]["schema"]
    schema["required"].add %"reference_query"
    schema["properties"]["reference_query"] = %*{"anyOf":[{"type":"null"},{"type":"string","maxLength":256}]}
    body["messages"][0]["content"] = %(body["messages"][0]["content"].getStr &
      "\nTo look up a generic Minecraft mechanic before deciding, set reference_query to a short topic. " &
      "When reference_query is set, the choice is provisional and the engine only reads the reference. " &
      "Use null when no lookup is needed. The reference cannot establish world state or add an action.")
  if reasoning != "":
    body["reasoning_effort"] = %reasoning
  body

proc requestBody*(model, reasoning: string, job: DecisionJob): string =
  ## Serialize the initial typed request for diagnostics and tests.
  $decisionBody(model, reasoning, job)

proc intentReasoning*(): string =
  ## Reasoning for human action requests; explicit overrides win over the default.
  getEnv("WAYFOLK_INTENT_REASONING", getEnv("WAYFOLK_DECIDE_REASONING", DefaultIntentReasoning))

proc decisionReasoning(cfg: Config, job: DecisionJob): string =
  ## Human action requests need more deliberation than background choices.
  if job.key.startsWith("intent:") or job.key.startsWith("intent_args:") or job.key.startsWith("chat_verify:"):
    cfg.intentReasoning
  else: cfg.reasoning

proc wireString(raw: RawJson, fallback = ""): string =
  let text = string(raw)
  if text.len > 0 and text[0] == '"': fromJson(text, string) else: fallback

proc wireCount(raw: RawJson): int =
  let text = string(raw)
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
    let raw = string(entry)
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

proc parseDecision*(job: DecisionJob, content: string): tuple[choice, details: string] =
  ## Marshal the typed action into the existing Lua and remote reply contract.
  let input = decodeBoundedJson(content, DecisionInput, 16_384, 16, 256)
  let (choice, args) = decisionArguments(job, input)
  result.choice = choice
  if not (job.structureField or job.nameField or job.itemSlots > 0): return
  var fields: OrderedTable[string, RawJson]
  if args.structure.isSome: fields["structure"] = RawJson(toJson(args.structure.get()))
  if job.nameField: fields["name"] = RawJson(toJson(args.name))
  if job.itemSlots > 0:
    fields["items"] = RawJson(toJson(args.items))
    fields["malformed"] = RawJson(toJson(args.malformed))
  result.details = toJson(fields)

proc completionMessage(api: ModelConnection, cfg: Config, key: string, body: JsonNode): CompletionMessage =
  body["stream"] = %true
  let resp = api.postModel("/chat/completions", $body, cfg.timeout)
  if getEnv("WAYFOLK_DECIDE_TRACE") == "1":
    var headers = newJObject()
    for (key, value) in resp.headers:
      if key.toLowerAscii in ["x-mle-request-id", "x-model-router-selected-model"]: headers[key] = %value
    stderr.writeLine($(%*{"event":"decision_wire","key":key,"endpoint":cfg.baseUrl,"model":cfg.model,
      "headers":headers,"response":resp.body,"streamed":resp.streamed,"streamed_reasoning":resp.reasoning}))
  let wire = decodeBoundedJson(resp.body, CompletionResponse, 1_048_576, 32, 65_536)
  if wire.choices.len == 0: raise newException(ValueError, "decision model returned no choice")
  wire.choices[0].message

proc referenceQuery(message: CompletionMessage): RawJson =
  ## Leave malformed final output to the normal decision validator.
  try:
    result = decodeBoundedJson(message.content, DecisionInput, 16_384, 16, 256).reference_query
  except CatchableError:
    discard

proc structuredMessage(api: ModelConnection, cfg: Config, job: DecisionJob): CompletionMessage =
  ## Obtain a structured decision, allowing one bounded knowledge lookup first.
  let reasoning = cfg.decisionReasoning(job)
  let body = decisionBody(cfg.model, reasoning, job)
  result = api.completionMessage(cfg, job.key, body)
  let query = result.referenceQuery()
  if string(query) notin ["", "null"]:
    if not string(query).startsWith("\"") or not body["response_format"]["json_schema"]["schema"]["properties"].hasKey("reference_query"):
      raise newException(ValueError, "invalid decision reference query")
    let lookup = lookupMinecraftFact(wireString(query))
    result = api.completionMessage(cfg, job.key, decisionBody(cfg.model, reasoning, job, lookup))

proc answer(api: ModelConnection, cfg: Config, job: DecisionJob): Decision =
  ## Return one offered typed decision or a bounded validation failure.
  result = Decision(folk: job.folk, key: job.key, generation: job.generation)
  try:
    let message = api.structuredMessage(cfg, job)
    var parsed: tuple[choice, details: string]
    try:
      parsed = job.parseDecision(message.content)
    except CatchableError as error:
      result.error = error.msg
      result.details = $(%*{"validation_error":error.msg[0..<min(error.msg.len,1024)]})
      return
    result.details = parsed.details
    for (key, _) in job.options:
      if key == parsed.choice:
        result.choice = parsed.choice
        return
    result.details = ""
    result.error = "model chose an unknown option: " & parsed.choice
    result.details= $(%*{"validation_error":result.error[0..<min(result.error.len,1024)]})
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

proc exportState*(): JsonNode =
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
  parseJson(toJson(state))

proc importState*(node: JsonNode) =
  ## Restore queued work, including snapshots written before typed item requests existed.
  if node{"jobs"}.isNil or node["jobs"].kind!=JArray or node{"results"}.isNil or node["results"].kind!=JArray:
    raise newException(ValueError,"invalid model checkpoint")
  let state = fromJson($node, DecisionState)
  for job in state.jobs:
    var job = job
    job.generation = generation
    if job.key.foreground:chatJobs.send(job)
    else:jobs.send(job)
  for item in state.results:
    var item = item
    item.generation = generation
    results.send(item)

