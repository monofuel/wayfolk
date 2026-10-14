## Typed decisions for Lua policies, answered off the game thread.

import
  std/[json, locks, math, options, os, strutils, tables],
  openai_leap, modelgate, boundedjson

const
  DefaultBaseUrl = "http://10.11.2.22:1234/v1"
  DefaultModel = "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0"
  DefaultRoadModel = "kev-4b"
  DefaultReasoning = "none"

type
  DecisionJob* = object
    stop: bool
    folk*, key*, instructions*, state*: string
    options*: seq[tuple[key, description: string]]
    generation*: int

  Decision* = object
    folk*, key*, choice*, error*: string
    generation*: int

  Config = tuple[baseUrl, apiKey, model, roadModel, reasoning: string, timeout: int]

var
  jobs: Channel[DecisionJob]
  results: Channel[Decision]
  worker: Thread[Config]
  running: bool
  gate: ModelGate
  generation* = 1

gate.initialize()

proc `%`(value: tuple[key, description: string]): JsonNode =
  %*{"key": value.key, "description": value.description}

proc requestBody(cfg: Config, job: DecisionJob): string =
  var keys = newJArray()
  var described = ""
  for (key, desc) in job.options:
    keys.add %key
    described.add "- " & key & ": " & desc & "\n"
  var body = %*{
    "model": cfg.model,
    "max_tokens": 256, "temperature": 0.0,
    "messages": [
      {"role": "system", "content": "You make decisions for " & job.folk &
        ", a player in a Minecraft world. " & job.instructions},
      {"role": "user", "content": job.state & "\n\nOptions:\n" & described &
        "\nPick one option."}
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
          "properties": {"choice": {"type": "string", "enum": keys}}
        }
      }
    }
  }
  if cfg.reasoning != "":
    body["reasoning_effort"] = %cfg.reasoning
  $body

proc systemOneChoice(api: OpenAiApi, cfg: Config, job: DecisionJob): string =
  ## Request an offered choice through the decision model API.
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

proc answer(api: OpenAiApi, config: Config, job: DecisionJob): Decision =
  result = Decision(folk: job.folk, key: job.key, generation: job.generation)
  try:
    var cfg = config
    if job.key.startsWith("road_surface:"):
      cfg.model = cfg.roadModel
    let choice = if cfg.model == "kev-4b": api.systemOneChoice(cfg, job)
      else:
        let
          resp = api.post("/chat/completions", requestBody(cfg, job))
          content = parseBoundedJson(resp.body, 1_048_576, 32, 65_536)["choices"][0]["message"]["content"].getStr
        parseBoundedJson(content, 16_384, 16, 256)["choice"].getStr
    for (key, _) in job.options:
      if key == choice:
        result.choice = choice
        return
    result.error = "model chose an unknown option: " & choice
  except Exception as e:
    result.error = e.msg

proc workerLoop(cfg: Config) {.thread.} =
  var api: OpenAiApi
  try:
    api = newOpenAiApi(cfg.baseUrl, cfg.apiKey, curlTimeout = cfg.timeout)
    withLock gate.lock:
      gate.ready = true
    while true:
      var job: DecisionJob
      var received, stopping: bool
      withLock gate.lock:
        stopping = gate.stopping
        if not stopping and not gate.paused:
          let item = jobs.tryRecv()
          received = item.dataAvailable
          if received:
            job = item.msg
            received = job.generation == gate.generation
            gate.active = received
      if stopping:
        break
      if not received:
        sleep(5)
        continue
      try:
        results.send(api.answer(cfg, job))
      finally:
        withLock gate.lock:
          gate.active = false
  except Exception as e:
    gate.markFailed(e.msg)
  finally:
    if api != nil:
      try:
        api.close()
      except Exception as e:
        gate.markFailed(e.msg)
    withLock gate.lock:
      gate.active = false

proc start*() =
  ## Configured from WAYFOLK_LLM_BASE_URL, WAYFOLK_LLM_API_KEY,
  ## WAYFOLK_DECIDE_MODEL, WAYFOLK_ROAD_MODEL and WAYFOLK_DECIDE_REASONING.
  if running:
    return
  let timeout = requestTimeout()
  jobs.open()
  results.open()
  gate.reset()
  let cfg: Config = (
    baseUrl: getEnv("WAYFOLK_LLM_BASE_URL", DefaultBaseUrl),
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: getEnv("WAYFOLK_DECIDE_MODEL", DefaultModel),
    roadModel: getEnv("WAYFOLK_ROAD_MODEL", DefaultRoadModel),
    reasoning: getEnv("WAYFOLK_DECIDE_REASONING", DefaultReasoning), timeout: timeout
  )
  try:
    createThread(worker, workerLoop, cfg)
  except Exception:
    jobs.close()
    results.close()
    jobs = default(Channel[DecisionJob])
    results = default(Channel[Decision])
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
  if running: gate.stop()
proc stopped*(): bool = not running or not worker.running()

proc shutdown*() =
  if not running:
    return
  gate.pause()
  gate.stop()
  if worker.running():
    raise newException(ValueError, "decision worker shutdown is still pending")
  joinThread(worker)
  while jobs.tryRecv().dataAvailable:
    discard
  while results.tryRecv().dataAvailable:
    discard
  jobs.close()
  results.close()
  jobs = default(Channel[DecisionJob])
  results = default(Channel[Decision])
  running = false

proc ask*(job: DecisionJob) =
  if running:
    if jobs.peek() >= 64: raise newException(ValueError, "decision queue is full")
    let fault = workerFault()
    if fault != "": raise newException(ValueError, fault)
    var tagged = job
    tagged.generation = generation
    jobs.send(tagged)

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
  while true:
    let item = jobs.tryRecv()
    if not item.dataAvailable: break
    pending.add item.msg
    result["jobs"].add %item.msg
  for job in pending: jobs.send(job)
  let finished = poll()
  for item in finished:
    result["results"].add %item
    results.send(item)

proc importState*(node: JsonNode) =
  for value in node["jobs"]:
    var job = value.to(DecisionJob)
    job.generation = generation
    jobs.send(job)
  for value in node["results"]:
    var item = value.to(Decision)
    item.generation = generation
    results.send(item)

