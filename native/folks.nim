import
  std/[locks, os, strutils, tables],
  openai_leap

const
  DefaultBaseUrl = "http://10.11.2.22:1234/v1"
  DefaultModel = "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0"
  HistoryLines = 20
  MaxReplyLen = 256

type
  JobKind = enum
    jkChat, jkStop

  Job = object
    kind: JobKind
    folk: string
    systemPrompt: string
    transcript: string

  FolkReply* = object
    folk*: string
    text*: string
    isError*: bool

var
  jobs: Channel[Job]
  results: Channel[FolkReply]
  worker: Thread[tuple[baseUrl, apiKey, model: string]]
  running: bool
  stateLock: Lock
  folks: OrderedTable[string, seq[string]]

initLock(stateLock)

proc systemPrompt(name: string): string =
  "You are " & name & ", a friendly player in a peaceful Minecraft world. " &
  "You are talking with other players in the in-game chat. Reply with one " &
  "short, casual chat message under 200 characters. No markdown, no emoji, " &
  "and do not prefix the message with your name."

proc cleanReply(text: string): string =
  for line in text.splitLines:
    let line = line.strip
    if line.len > 0:
      if result.len > 0:
        result.add ' '
      result.add line
  if result.len > MaxReplyLen:
    result.setLen(MaxReplyLen)

proc workerLoop(cfg: tuple[baseUrl, apiKey, model: string]) {.thread.} =
  let api = newOpenAiApi(cfg.baseUrl, cfg.apiKey)
  while true:
    let job = jobs.recv()
    if job.kind == jkStop:
      break
    try:
      let text = api.createChatCompletion(cfg.model, job.systemPrompt, job.transcript)
      let reply = cleanReply(text)
      if reply.len > 0:
        results.send(FolkReply(folk: job.folk, text: reply))
    except CatchableError as e:
      results.send(FolkReply(folk: job.folk, text: e.msg, isError: true))
  api.close()

proc start*() =
  ## Starts the LLM worker. Configured from WAYFOLK_LLM_BASE_URL,
  ## WAYFOLK_LLM_MODEL and WAYFOLK_LLM_API_KEY.
  if running:
    return
  jobs.open()
  results.open()
  let cfg = (
    baseUrl: getEnv("WAYFOLK_LLM_BASE_URL", DefaultBaseUrl),
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: getEnv("WAYFOLK_LLM_MODEL", DefaultModel)
  )
  createThread(worker, workerLoop, cfg)
  running = true

proc shutdown*() =
  ## Stops the worker. Waits for an in-flight request to finish.
  if not running:
    return
  jobs.send(Job(kind: jkStop))
  joinThread(worker)
  jobs.close()
  results.close()
  withLock stateLock:
    folks.clear()
  running = false

proc addFolk*(name: string) =
  withLock stateLock:
    if name notin folks:
      folks[name] = @[]

proc removeFolk*(name: string) =
  withLock stateLock:
    folks.del(name)

proc remember(history: var seq[string], line: string) =
  history.add line
  if history.len > HistoryLines:
    history.delete(0)

proc onChat*(sender, text: string) =
  ## A human said something. Every folk hears it and gets a reply job.
  if not running:
    return
  let line = "<" & sender & "> " & text
  var toSend: seq[Job]
  withLock stateLock:
    for name, history in folks.mpairs:
      history.remember(line)
      toSend.add Job(
        kind: jkChat,
        folk: name,
        systemPrompt: systemPrompt(name),
        transcript: history.join("\n") & "\n\nWrite " & name & "'s next chat message."
      )
  for job in toSend:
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
