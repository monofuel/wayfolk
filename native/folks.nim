import
  std/[json, locks, options, os, strutils, tables],
  openai_leap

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

  WorkerConfig = tuple[baseUrl, apiKey, model, reasoning: string]

  FolkReply* = object
    folk*: string
    text*: string
    isError*: bool

var
  jobs: Channel[Job]
  results: Channel[FolkReply]
  worker: Thread[WorkerConfig]
  running: bool
  stateLock: Lock
  folks: OrderedTable[string, seq[string]]
  statuses: Table[string, string]

initLock(stateLock)

proc systemPrompt(name, status: string): string =
  result = "You are " & name & ", a friendly player in a peaceful Minecraft world. " &
    "You are talking with other players in the in-game chat. Reply with one " &
    "short, casual chat message under 200 characters. No markdown, no emoji, " &
    "and do not prefix the message with your name."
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

proc outputText(resp: OpenAiResponse): string =
  for item in resp.output:
    if item.`type` == "message" and item.content.isSome:
      for part in item.content.get:
        if part.`type` == "output_text" and part.text.isSome:
          result.add part.text.get

# TODO: prompt caching. Every request resends the rolling window, so once a
# folk's history passes HistoryLines the transcript prefix changes and the
# server's prompt cache misses. Options: chain turns with
# previous_response_id (needs store and a reset rule as chains grow), or fork
# one stored "base context" response (long persona/world context, cached
# once) and send only the recent window on top of it each time.
proc ask(api: OpenAiApi, cfg: WorkerConfig, job: Job): string =
  let req = CreateResponseReq()
  req.model = cfg.model
  req.max_output_tokens = option(MaxReplyTokens)
  req.instructions = option(job.systemPrompt)
  req.input = option(@[ResponseInput(
    `type`: "message",
    role: option("user"),
    content: option(@[ResponseInputContent(
      `type`: "input_text",
      text: option(job.transcript)
    )])
  )])
  if cfg.reasoning != "":
    req.reasoning = option(%*{"effort": cfg.reasoning})
  api.createResponse(req).outputText()

proc workerLoop(cfg: WorkerConfig) {.thread.} =
  let api = newOpenAiApi(cfg.baseUrl, cfg.apiKey)
  while true:
    let job = jobs.recv()
    if job.kind == jkStop:
      break
    try:
      let reply = cleanReply(api.ask(cfg, job))
      if reply.len > 0:
        results.send(FolkReply(folk: job.folk, text: reply))
    except CatchableError as e:
      results.send(FolkReply(folk: job.folk, text: e.msg, isError: true))
  api.close()

proc start*() =
  ## Starts the LLM worker. Configured from WAYFOLK_LLM_BASE_URL,
  ## WAYFOLK_LLM_MODEL, WAYFOLK_LLM_API_KEY and WAYFOLK_LLM_REASONING
  ## (Responses API reasoning effort; empty sends none).
  if running:
    return
  jobs.open()
  results.open()
  let cfg: WorkerConfig = (
    baseUrl: getEnv("WAYFOLK_LLM_BASE_URL", DefaultBaseUrl),
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: getEnv("WAYFOLK_LLM_MODEL", DefaultModel),
    reasoning: getEnv("WAYFOLK_LLM_REASONING", DefaultReasoning)
  )
  createThread(worker, workerLoop, cfg)
  running = true

proc shutdown*() =
  ## Stops the worker. Waits for an in-flight request to finish.
  if not running:
    return
  jobs.send(Job(kind: jkStop))
  joinThread(worker)
  while results.tryRecv().dataAvailable:
    discard
  jobs.close()
  results.close()
  jobs = default(Channel[Job])
  results = default(Channel[FolkReply])
  withLock stateLock:
    folks.clear()
    statuses.clear()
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
  var job: Job
  withLock stateLock:
    if name notin folks:
      return
    var prompt = systemPrompt(name, statuses.getOrDefault(name))
    if hint != "":
      prompt.add " " & hint
    job = Job(kind: jkChat, folk: name, systemPrompt: prompt,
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
  if not result.isError:
    withLock stateLock:
      if result.folk in folks:
        folks[result.folk].remember("<" & result.folk & "> " & result.text)

proc say*(folk, text: string) =
  ## Posts a chat line as the folk, through the same queue as LLM replies.
  let line = cleanReply(text)
  if running and line.len > 0:
    results.send(FolkReply(folk: folk, text: line))
