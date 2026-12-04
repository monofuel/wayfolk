## Stable conversation jobs and checkpoint records.

import
  std/[options, strutils, tables],
  jsony,
  ../[game_actions, modelwire]

type
  ChatContext* = object
    player*, activity*, recipient*, detail*: string
    referenceOnly*, memoryOnly*: bool

  ChatTranscript* = object
    messages*: seq[ConversationItem]
    legacyText*: Option[string]

  OfferedActions* = object
    available*: bool
    descriptions*: OrderedTable[string, string]

  JobKind* = enum
    jkChat, jkStop

  Job* = object
    kind*: JobKind
    folk*: string
    systemPrompt*: string
    context*: ChatContext
    transcript*: ChatTranscript
    allowQuestions*: bool
    requireObservation*: bool
    ## Only memory tools are offered and executed; no world observation exists.
    memoryOnly*: bool
    ## Only the bundled game reference is available; no world tools or memory.
    referenceOnly*: bool
    generation*: int
    recipient*: string
    actor*, memoryAccess*, source*, message*: string
    canEditMemory*: bool
    captureAction*: bool
    actionSlots*: int
    speakerAt*: string
    storageKey*: string
    agentActions*: OfferedActions
    ## Monotonic nanoseconds when the reply was queued; zero when unknown.
    queuedAt*: int64

  WorkerConfig* = tuple[baseUrl, apiKey, model, reasoning, dumpDir, memoryDir: string, timeout: int]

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

  ToolExchangeMessages* = object
    entries*: seq[ConversationItem]

  ToolExchange* = object
    priorAt*: int64
    reply*: string
    pairs*: ToolExchangeMessages

  ChatState* = object
    contextVersion*: int
    history*: OrderedTable[string, seq[string]]
    privateHistory*: Table[string, seq[string]]
    toolHistory*: Table[string, seq[ToolExchange]]
    statuses*: Table[string, string]
    jobs*: seq[Job]
    results*: seq[FolkReply]
    storageTurns*: seq[StorageTurn]

proc newHook*(job: var Job) =
  ## Preserve defaults for fields absent from older chat checkpoints.
  job.allowQuestions = true
  job.actionSlots = 16
  job.transcript.legacyText = some("")

proc dumpHook*(text: var string, messages: ToolExchangeMessages) =
  ## Keep the checkpoint's original JSON string field for older runtimes.
  text.dumpHook(toJson(messages.entries))

proc parseHook*(text: string, offset: var int, messages: var ToolExchangeMessages) =
  ## Read the existing serialized tool-history field.
  var encoded: string
  parseHook(text, offset, encoded)
  messages.entries = fromJson(encoded, seq[ConversationItem])

proc parseHook*(input: string, offset: var int, transcript: var ChatTranscript) =
  ## Read older checkpoint messages while retaining the supported plain-text form.
  var body: string
  input.parseHook(offset, body)
  if body.startsWith("["):
    transcript = ChatTranscript(messages: fromJson(body, seq[ConversationItem]))
  else:
    transcript = ChatTranscript(legacyText: some(body))

proc dumpHook*(output: var string, transcript: ChatTranscript) =
  ## Preserve the existing checkpoint field while keeping messages typed in memory.
  if transcript.legacyText.isSome: output.dumpHook(transcript.legacyText.get())
  else: output.dumpHook(toJson(transcript.messages))

proc parseHook*(input: string, offset: var int, actions: var OfferedActions) =
  ## Read the action map from an older checkpoint only when it was offered.
  var body: string
  input.parseHook(offset, body)
  actions = if body == "": OfferedActions()
    else: OfferedActions(available: true, descriptions: fromJson(body, OrderedTable[string, string]))

proc dumpHook*(output: var string, actions: OfferedActions) =
  ## Keep the established distinction between no action tool and an empty map.
  output.dumpHook(if actions.available: toJson(actions.descriptions) else: "")
