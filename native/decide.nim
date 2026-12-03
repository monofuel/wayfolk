## Typed decisions for Lua policies, answered off the game thread.

import
  std/[json, locks, math, monotimes, options, os, strutils, tables],
  openai_leap, modelgate, modelconfig, boundedjson, minecraftfacts

const
  DefaultReasoning = "none"
  DefaultIntentReasoning = "none"
  MaxRequestedItems* = 8
  MaxRequestedCount* = 64
  ChoiceOutputTokens = 256

type
  DecisionJob* = object
    stop: bool
    folk*, key*, instructions*, state*: string
    options*: seq[tuple[key, description: string]]
    itemSlots*: int
    requiredItems*: bool
    nameField*: bool
    structureField*: bool
    generation*: int

  Decision* = object
    folk*, key*, choice*, error*, details*: string
    generation*: int

  Config = tuple[baseUrl, systemOneBaseUrl, apiKey, systemOneApiKey, model, roadModel, chatRouteModel, reasoning, intentReasoning: string, timeout: int, chatWorker: bool]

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

proc `%`(value: tuple[key, description: string]): JsonNode =
  %*{"key": value.key, "description": value.description}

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

proc parseDecision*(job: DecisionJob, content: string): tuple[choice, details: string] =
  ## Validate a structured decision and its requested items without trusting their registry identity.
  let parsed = parseBoundedJson(content, 16_384, 16, 256)
  if parsed.kind != JObject or parsed{"choice"}.isNil or parsed["choice"].kind != JString:
    raise newException(ValueError, "decision model returned no choice")
  let reference = parsed{"reference_query"}
  if not reference.isNil and reference.kind != JNull:
    raise newException(ValueError, "a provisional reference request is not a final decision")
  result.choice = parsed["choice"].getStr
  var offered=false
  for option in job.options:
    if option[0]==result.choice: offered=true
  if not offered: raise newException(ValueError,"decision model selected an action that was not offered: " & result.choice)
  var details=newJObject()
  if job.structureField:
    let spec=parsed{"structure"}
    if spec.isNil: raise newException(ValueError,"decision omitted structure arguments")
    if spec.kind!=JNull:
      if spec.kind!=JObject or spec{"shape"}.isNil or spec["shape"].kind!=JString or spec["shape"].getStr notin ["pyramid","platform","wall"]:
        raise newException(ValueError,"invalid structure shape")
      for field in ["width","height","depth"]:
        let value=spec{field}
        if value.isNil or value.kind!=JInt or value.getInt notin 1..(if field=="height":5 else:9):
          raise newException(ValueError,"structure dimensions exceed the supported bounds")
      details["structure"]=spec
    result.details= $details
  if job.nameField:
    let name=parsed{"name"}
    if name.isNil or name.kind!=JString or name.getStr.len>64:
      raise newException(ValueError,"decision model omitted a bounded name")
    details["name"]= %name.getStr.strip
    result.details= $details

  if job.itemSlots <= 0: return
  let items = parsed{"items"}
  if items.isNil or items.kind != JArray:
    raise newException(ValueError, "decision model omitted requested items")
  if items.len > job.itemSlots:
    raise newException(ValueError, "decision model returned too many requested items")
  if job.requiredItems and items.len == 0:
    raise newException(ValueError, "the selected action requires at least one requested item and quantity")
  var
    valid = newJArray()
    malformed = 0
  for entry in items:
    let
      item = if entry.kind == JObject: entry{"item"} else: nil
      count = if entry.kind == JObject: entry{"count"} else: nil
    var name = if not item.isNil and item.kind == JString: item.getStr.strip else: ""
    if name.startsWith("minecraft:"): name = name[10 .. ^1]
    if name.len notin 1 .. 64 or not name.allCharsInSet({'a' .. 'z', '0' .. '9', '_'}) or
        count.isNil or count.kind != JInt or count.getInt notin 1 .. MaxRequestedCount:
      inc malformed
      continue
    valid.add %*{"item": name, "count": count.getInt}
  if job.requiredItems and valid.len == 0:
    raise newException(ValueError, "the selected action requires at least one valid item ID and positive quantity")
  details["items"]=valid
  details["malformed"]= %malformed
  result.details = $details

proc systemOneChoice(api: OpenAiApi, cfg: Config, job: DecisionJob): string =
  ## Request an offered choice through the decision model API.
  if job.itemSlots > 0 or job.nameField or job.structureField:
    raise newException(ValueError, "requested items need a structured chat-completion decision model")
  var
    criteria = newJObject()
    questions: OrderedTable[string, SystemOneQuestion]
  for (key, description) in job.options:
    criteria[key] = %description
  questions["decision"] = SystemOneQuestion(`type`: "choice",
    instructions: %("You make decisions for " & job.folk & ", a player in Minecraft. " & job.instructions),
    criteria: some(criteria))
  let response = api.createSystemOne(cfg.model, job.state, questions)
  if response.isNil or not response.answers.hasKey("decision"):
    raise newException(ValueError, "decision model omitted its answer")
  let answer = response.answers["decision"]
  if answer.isNil or answer.`type` != "choice" or answer.choice.isNone:
    raise newException(ValueError, "decision model returned an invalid choice answer")
  if answer.confidence.isSome and answer.confidence.get notin 0.0 .. 1.0:
    raise newException(ValueError, "decision model returned invalid confidence")
  if answer.probabilities.isSome:
    let probabilities = answer.probabilities.get
    if probabilities.len != job.options.len:
      raise newException(ValueError, "decision model returned incomplete probabilities")
    var total = 0.0
    for key, probability in probabilities:
      if not criteria.hasKey(key) or probability notin 0.0 .. 1.0:
        raise newException(ValueError, "decision model returned invalid probabilities")
      total += probability
    if abs(total - 1.0) > 0.001:
      raise newException(ValueError, "decision model probabilities do not sum to one")
  answer.choice.get

proc completionMessage(api: OpenAiApi, cfg: Config, key: string, body: JsonNode, deadline: int64): JsonNode =
  ## Use one shared deadline for the initial decision and its optional lookup round.
  let remaining = deadline - getMonoTime().ticks
  if remaining <= 0: raise newException(ValueError, "decision deadline exceeded")
  let resp = api.post("/chat/completions", $body, Opts(curlTimeout: max(1, ((remaining+999_999_999) div 1_000_000_000).int)))
  if getEnv("WAYFOLK_DECIDE_TRACE") == "1":
    var headers = newJObject()
    for (key, value) in resp.headers:
      if key.toLowerAscii in ["x-mle-request-id", "x-model-router-selected-model"]: headers[key] = %value
    stderr.writeLine($(%*{"event":"decision_wire","key":key,"endpoint":cfg.baseUrl,"model":cfg.model,"headers":headers,"response":resp.body}))
  parseBoundedJson(resp.body, 1_048_576, 32, 65_536)["choices"][0]["message"]

proc referenceQuery(message: JsonNode): JsonNode =
  ## Read the optional reference query; preserve ordinary response validation on malformed JSON.
  try:
    let parsed = parseBoundedJson(message{"content"}.getStr, 16_384, 16, 256)
    result = parsed{"reference_query"}
  except CatchableError:
    discard

proc structuredMessage(api: OpenAiApi, cfg: Config, job: DecisionJob): JsonNode =
  ## Obtain a structured decision, allowing one bounded knowledge lookup first.
  let deadline = getMonoTime().ticks + cfg.timeout.int64 * 1_000_000_000
  let reasoning = cfg.decisionReasoning(job)
  let body = decisionBody(cfg.model, reasoning, job)
  result = api.completionMessage(cfg, job.key, body, deadline)
  let query = result.referenceQuery()
  if not query.isNil and query.kind != JNull:
    if query.kind != JString or not body["response_format"]["json_schema"]["schema"]["properties"].hasKey("reference_query"):
      raise newException(ValueError, "invalid decision reference query")
    let lookup = lookupMinecraftFact(query.getStr)
    result = api.completionMessage(cfg, job.key, decisionBody(cfg.model, reasoning, job, lookup), deadline)

proc answer(api, systemOneApi: OpenAiApi, config: Config, job: DecisionJob): Decision =
  result = Decision(folk: job.folk, key: job.key, generation: job.generation)
  try:
    var cfg = config
    if job.key.startsWith("road_surface:"):
      cfg.model = cfg.roadModel
    elif job.key.startsWith("chat_route:"):
      cfg.model = cfg.chatRouteModel
    let choice = if cfg.model == "kev-4b": systemOneApi.systemOneChoice(cfg, job)
      else:
        let message = api.structuredMessage(cfg, job)
        var parsed: tuple[choice,details:string]
        try:
          parsed=job.parseDecision(message["content"].getStr)
        except CatchableError as error:
          result.error=error.msg
          result.details= $(%*{"validation_error":error.msg[0..<min(error.msg.len,1024)]})
          return
        result.details = parsed.details
        parsed.choice
    for (key, _) in job.options:
      if key == choice:
        result.choice = choice
        return
    result.details = ""
    result.error = "model chose an unknown option: " & choice
    result.details= $(%*{"validation_error":result.error[0..<min(result.error.len,1024)]})
  except Exception as e:
    result.error = e.msg

proc workerLoop(cfg: Config) {.thread.} =
  let
    input=if cfg.chatWorker:addr chatJobs else:addr jobs
    workerGate=if cfg.chatWorker:addr chatGate else:addr gate
  var api, systemOneApi: OpenAiApi
  try:
    api = newOpenAiApi(cfg.baseUrl, cfg.apiKey, curlTimeout = cfg.timeout)
    systemOneApi = newOpenAiApi(cfg.systemOneBaseUrl, cfg.systemOneApiKey, curlTimeout = cfg.timeout)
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
        results.send(api.answer(systemOneApi, cfg, job))
      finally:
        withLock workerGate[].lock:
          workerGate[].active = false
  except Exception as e:
    workerGate[].markFailed(e.msg)
  finally:
    if systemOneApi != nil:
      try:
        systemOneApi.close()
      except Exception as e:
        workerGate[].markFailed(e.msg)
    if api != nil:
      try:
        api.close()
      except Exception as e:
        workerGate[].markFailed(e.msg)
    withLock workerGate[].lock:
      workerGate[].active = false

proc start*() =
  ## Start workers using the selected decision model, with optional legacy overrides.
  if running:
    return
  let baseUrl=llmBaseUrl()
  let model=getEnv("WAYFOLK_DECIDE_MODEL", defaultLlmModel(baseUrl))
  let timeout = requestTimeout(if model.routedModel:RoutedTimeoutSeconds else:30)
  configuredTimeout=timeout
  jobs.open()
  chatJobs.open()
  results.open()
  gate.reset()
  chatGate.reset()
  let cfg: Config = (
    baseUrl: baseUrl,
    systemOneBaseUrl:getEnv("WAYFOLK_SYSTEMONE_BASE_URL",AzemBaseUrl).strip(leading=false,chars={'/'}),
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    systemOneApiKey:getEnv("WAYFOLK_SYSTEMONE_API_KEY","none"),
    model: model,
    roadModel: getEnv("WAYFOLK_ROAD_MODEL", model),
    chatRouteModel:getEnv("WAYFOLK_CHAT_ROUTE_MODEL",model),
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
  key.startsWith("chat_route:") or key.startsWith("chat_verify:") or key.startsWith("intent:") or key.startsWith("intent_args:")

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
  result = %*{"jobs": [], "results": []}
  var pending: seq[DecisionJob]
  for queue in [addr jobs,addr chatJobs]:
    while true:
      let item = queue[].tryRecv()
      if not item.dataAvailable: break
      pending.add item.msg
      result["jobs"].add %item.msg
  for job in pending:
    if job.key.foreground:chatJobs.send(job)
    else:jobs.send(job)
  let finished = poll()
  for item in finished:
    result["results"].add %item
    results.send(item)

proc importState*(node: JsonNode) =
  ## Restore queued work, including snapshots written before typed item requests existed.
  for value in node["jobs"]:
    let stored = value.copy()
    if not stored.hasKey("itemSlots"): stored["itemSlots"] = %0
    if not stored.hasKey("requiredItems"): stored["requiredItems"] = %false
    if not stored.hasKey("nameField"): stored["nameField"] = %false
    if not stored.hasKey("structureField"): stored["structureField"] = %false
    var job = stored.to(DecisionJob)
    job.generation = generation
    if job.key.foreground:chatJobs.send(job)
    else:jobs.send(job)
  for value in node["results"]:
    let stored = value.copy()
    if not stored.hasKey("details"): stored["details"] = %""
    var item = stored.to(Decision)
    item.generation = generation
    results.send(item)

