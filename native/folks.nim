import
  std/[json, locks, os, strutils, tables],
  openai_leap, modelgate, boundedjson

const
  DefaultBaseUrl = "http://10.11.2.22:1234/v1"
  DefaultModel = "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0"
  DefaultReasoning = "none"
  HistoryLines = 20
  MaxReplyLen = 256
  MaxReplyTokens = 256

type
  JobKind = enum
    jkChat, jkStop

  Job = object
    kind: JobKind
    folk: string
    systemPrompt: string
    transcript: string
    generation: int

  WorkerConfig = tuple[baseUrl, apiKey, model, reasoning: string, timeout: int]

  FolkReply* = object
    folk*: string
    text*: string
    isError*: bool
    generation*: int

var
  jobs: Channel[Job]
  results: Channel[FolkReply]
  worker: Thread[WorkerConfig]
  running: bool
  stateLock: Lock
  folks: OrderedTable[string, seq[string]]
  statuses: Table[string, string]
  gate: ModelGate
  generation* = 1

initLock(stateLock)
gate.initialize()

proc systemPrompt(name, status: string): string =
  result = "You are " & name & ", a friendly player in a peaceful Minecraft world. " &
    "You are talking with other players in the in-game chat. Reply with one " &
    "short, casual chat message under 200 characters. No markdown, no emoji, " &
    "and do not prefix the message with your name. " &
    "Only claim items, crops, buildings and completed actions confirmed by your current status or policy instructions. " &
    "Do not invent details, and do not repeat unsupported claims from earlier chat."
  if status != "":
    result.add " Right now you are: " & status & ". Don't claim to be doing anything else."

proc cleanReply(text: string): string =
  for line in text.splitLines:
    let line = line.strip
    if line.len > 0:
      if result.len > 0:
        result.add ' '
      result.add line
  if result.len > MaxReplyLen:
    result.setLen(MaxReplyLen)

proc ask(api: OpenAiApi, cfg: WorkerConfig, job: Job): string =
  var body = %*{
    "model": cfg.model, "max_output_tokens": MaxReplyTokens, "stream": false,
    "instructions": job.systemPrompt,
    "input": [{"type": "message", "role": "user",
      "content": [{"type": "input_text", "text": job.transcript}]}]
  }
  if cfg.reasoning != "":
    body["reasoning"] = %*{"effort": cfg.reasoning}
  let response = api.post("/responses", $body)
  let node = parseBoundedJson(response.body, 1_048_576, 32, 65_536)
  if node.kind != JObject or not node.hasKey("output") or node["output"].kind != JArray:
    raise newException(ValueError, "invalid model response")
  for item in node["output"]:
    if item.kind == JObject and item.hasKey("type") and item["type"].getStr() == "message" and
        item.hasKey("content") and item["content"].kind == JArray:
      for part in item["content"]:
        if part.kind == JObject and part.hasKey("type") and part["type"].getStr() == "output_text" and part.hasKey("text"):
          result.add part["text"].getStr()
          if result.len > 16_384: raise newException(ValueError, "model reply exceeds size limit")

proc workerLoop(cfg: WorkerConfig) {.thread.} =
  var api: OpenAiApi
  try:
    api = newOpenAiApi(cfg.baseUrl, cfg.apiKey, curlTimeout = cfg.timeout)
    withLock gate.lock:
      gate.ready = true
    while true:
      var job: Job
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
        let reply = cleanReply(api.ask(cfg, job))
        if reply.len > 0:
          results.send(FolkReply(folk: job.folk, text: reply, generation: job.generation))
      except CatchableError as e:
        results.send(FolkReply(folk: job.folk, text: e.msg, isError: true, generation: job.generation))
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
  ## Starts the LLM worker. Configured from WAYFOLK_LLM_BASE_URL,
  ## WAYFOLK_LLM_MODEL, WAYFOLK_LLM_API_KEY and WAYFOLK_LLM_REASONING
  ## (Responses API reasoning effort; empty sends none).
  if running:
    return
  let timeout = requestTimeout()
  jobs.open()
  results.open()
  gate.reset()
  let cfg: WorkerConfig = (
    baseUrl: getEnv("WAYFOLK_LLM_BASE_URL", DefaultBaseUrl),
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: getEnv("WAYFOLK_LLM_MODEL", DefaultModel),
    reasoning: getEnv("WAYFOLK_LLM_REASONING", DefaultReasoning), timeout: timeout
  )
  try:
    createThread(worker, workerLoop, cfg)
  except Exception:
    jobs.close()
    results.close()
    jobs = default(Channel[Job])
    results = default(Channel[FolkReply])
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
  while jobs.tryRecv().dataAvailable:
    discard
  while results.tryRecv().dataAvailable:
    discard
  jobs.close()
  results.close()
  jobs = default(Channel[Job])
  results = default(Channel[FolkReply])
  withLock stateLock:
    folks = default(OrderedTable[string, seq[string]])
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

proc remember(history: var seq[string], line: string) =
  history.add line
  if history.len > HistoryLines:
    history.delete(0)

proc onChat*(sender, text: string) =
  ## A human said something. Every folk hears it; the policy decides whether
  ## and how to answer (see `reply`).
  let line = "<" & sender & "> " & text
  withLock stateLock:
    for name, history in folks.mpairs:
      history.remember(line)

proc reply*(name, hint: string) =
  ## Asks the LLM for this folk's next chat line. `hint` tells it what the
  ## folk just decided, so the words match what the body does.
  if not running:
    return
  if jobs.peek() >= 64: raise newException(ValueError, "chat queue is full")
  let fault = workerFault()
  if fault != "": raise newException(ValueError, fault)
  var job: Job
  withLock stateLock:
    if name notin folks:
      return
    var prompt = systemPrompt(name, statuses.getOrDefault(name))
    if hint != "":
      prompt.add " " & hint
    job = Job(kind: jkChat, folk: name, systemPrompt: prompt,
      generation: generation,
      transcript: folks[name].join("\n") & "\n\nWrite " & name & "'s next chat message.")
  jobs.send(job)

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
  if not result.isError:
    withLock stateLock:
      if result.folk in folks:
        folks[result.folk].remember("<" & result.folk & "> " & result.text)

proc say*(folk, text: string) =
  ## Posts a chat line as the folk, through the same queue as LLM replies.
  let line = cleanReply(text)
  if running and line.len > 0:
    results.send(FolkReply(folk: folk, text: line, generation: generation))

proc exportState*(): JsonNode =
  if not quiescent():
    raise newException(ValueError, "chat worker is not quiescent")
  result = %*{"history": folks, "statuses": statuses, "jobs": [], "results": []}
  var pending: seq[Job]
  while true:
    let item = jobs.tryRecv()
    if not item.dataAvailable: break
    pending.add item.msg
    result["jobs"].add %item.msg
  for job in pending: jobs.send(job)
  var finished: seq[FolkReply]
  while true:
    let item = results.tryRecv()
    if not item.dataAvailable: break
    finished.add item.msg
    result["results"].add %item.msg
  for item in finished: results.send(item)

proc importState*(node: JsonNode) =
  folks = node["history"].to(OrderedTable[string, seq[string]])
  statuses = node["statuses"].to(Table[string, string])
  for value in node["jobs"]:
    var job = value.to(Job)
    job.generation = generation
    jobs.send(job)
  for value in node["results"]:
    var reply = value.to(FolkReply)
    reply.generation = generation
    results.send(reply)
