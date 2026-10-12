## Typed decisions for Lua policies, answered by an LLM with structured
## output on a worker thread.

import
  std/[json, os],
  openai_leap

const
  DefaultBaseUrl = "http://10.11.2.22:1234/v1"
  DefaultModel = "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0"
  DefaultReasoning = "none"

type
  DecisionJob* = object
    stop: bool
    folk*, key*, instructions*, state*: string
    options*: seq[(string, string)]

  Decision* = object
    folk*, key*, choice*, error*: string

  Config = tuple[baseUrl, apiKey, model, reasoning: string]

var
  jobs: Channel[DecisionJob]
  results: Channel[Decision]
  worker: Thread[Config]
  running: bool

proc requestBody(cfg: Config, job: DecisionJob): string =
  var keys = newJArray()
  var described = ""
  for (key, desc) in job.options:
    keys.add %key
    described.add "- " & key & ": " & desc & "\n"
  var body = %*{
    "model": cfg.model,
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

proc answer(api: OpenAiApi, cfg: Config, job: DecisionJob): Decision =
  result = Decision(folk: job.folk, key: job.key)
  try:
    let
      resp = api.post("/chat/completions", requestBody(cfg, job))
      content = parseJson(resp.body)["choices"][0]["message"]["content"].getStr
      choice = parseJson(content)["choice"].getStr
    for (key, _) in job.options:
      if key == choice:
        result.choice = choice
        return
    result.error = "model chose an unknown option: " & choice
  except CatchableError as e:
    result.error = e.msg

proc workerLoop(cfg: Config) {.thread.} =
  let api = newOpenAiApi(cfg.baseUrl, cfg.apiKey)
  while true:
    let job = jobs.recv()
    if job.stop:
      break
    results.send(api.answer(cfg, job))
  api.close()

proc start*() =
  ## Configured from WAYFOLK_LLM_BASE_URL, WAYFOLK_LLM_API_KEY,
  ## WAYFOLK_DECIDE_MODEL and WAYFOLK_DECIDE_REASONING.
  if running:
    return
  jobs.open()
  results.open()
  let cfg: Config = (
    baseUrl: getEnv("WAYFOLK_LLM_BASE_URL", DefaultBaseUrl),
    apiKey: getEnv("WAYFOLK_LLM_API_KEY", "none"),
    model: getEnv("WAYFOLK_DECIDE_MODEL", DefaultModel),
    reasoning: getEnv("WAYFOLK_DECIDE_REASONING", DefaultReasoning)
  )
  createThread(worker, workerLoop, cfg)
  running = true

proc shutdown*() =
  if not running:
    return
  jobs.send(DecisionJob(stop: true))
  joinThread(worker)
  while results.tryRecv().dataAvailable:
    discard
  jobs.close()
  results.close()
  jobs = default(Channel[DecisionJob])
  results = default(Channel[Decision])
  running = false

proc ask*(job: DecisionJob) =
  if running:
    jobs.send(job)

proc poll*(): seq[Decision] =
  ## Finished decisions, without blocking.
  if not running:
    return
  while true:
    let (ok, d) = results.tryRecv()
    if not ok:
      break
    result.add d

