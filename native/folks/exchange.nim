## Run the shared tool-calling conversation loop against the configured model.

import
  std/[json, monotimes, options, os, sequtils, strutils, tables, times],
  jsony, openai_leap, openai_leap/tokenstreams,
  ../[chattools, game_actions, memories, memory_tool_wire, minecraftfacts, modelconfig, modelwire],
  ../observations/[actor_status, outcomes],
  state

type
  ChatToolCall = object
    name, callId, arguments: string

const
  ChatPrompt* = staticRead("../prompts/conversation.md")
  MaxReplyLen = 256
  MaxReplyTokens = 256
  MaxSettlementDesignTokens = 4096
  IdleSystemPrompt* =
    "P0-P3 survival interrupts run as native reflexes before any reasoning: P0 lava/fire, drowning, falling, or a Creeper within 4 blocks -> place water, swim up, or sprint away now; P1 taking mob damage, HP < 50%, or night in open terrain -> raise shield, wall off, or dig/sleep; P2 hunger < 16/20, missing food/torches, or tool durability < 15% -> eat, craft, or return to base; P3 mine/build/farm/trade/explore only when P0-P2 are green. " &
    "You are an imaginative Minecraft companion shaping a lively, welcoming settlement to explore and share in VR. " &
    "Use game_action for exploration, creative detailing (place_block, break_block, use_held, place_sign, build_road, drop_item), and survival upkeep that fuels your projects; add a short project note to chain multi-step ideas smoothly. " &
    "For an original structure use the separate build_design tool if offered: give it warmth and character (glazed windows, garden beds, seats, warm lanterns, scenic viewpoints) instead of bare boxes; pick a surveyed clear plot or inspect_block_map (radius 5, vertical 3) or omit x/y/z for automatic selection, walk closer to distant plots first, place the floor above solid ground, and include headroom and light. " &
    "Plan only steps your offered skills can finish. Once a goal's target is met, transition to a distinct next project instead of hoarding excess torches/stone/bricks. " &
    "Use what you gathered, adapt if a step failed or changed nothing, leave players space, keep routes open, avoid duplicates, and do not add storage. " &
    "Raw copper smelts into copper_ingot (9 craft 1 copper_block); raw gold smelts into gold_ingot; upkeep stocks bread in shared Food from surplus wheat."
  IdleDecisionSeconds = 45 # Total budget across up to 3 idle tool rounds (e.g. inspect_block_map -> build_design) on local models.
  LiveChatSeconds = 30
  MaxToolRounds = 6
  MaxToolCalls = 8
  CompanionItemSlots = 16
  MaxToolFormatRetries = 2
  MaxTransientStreamRetries* = 2
  MinStreamSentenceLen = 8
  MinStreamClauseLen = 28

proc cleanReply*(text: string): string =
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

proc stripTrailingNag*(text: string): string =
  ## Remove unsolicited trailing "Want me to...?" / "Should I...?" prompts when a statement already precedes them.
  let trimmed = text.strip()
  if not trimmed.endsWith("?"): return trimmed
  var sentences: seq[string]
  var start = 0
  for i, c in trimmed:
    if c in {'.', '!', '?'}:
      let part = trimmed[start .. i].strip()
      if part.len > 0: sentences.add part
      start = i + 1
  if start < trimmed.len:
    let tail = trimmed[start .. ^1].strip()
    if tail.len > 0: sentences.add tail
  if sentences.len < 2: return trimmed
  let lastLow = sentences[^1].toLowerAscii()
  const nagPrefixes = [
    "want me to ", "do you want me to ", "would you like me to ", "would you like ",
    "should i ", "shall i ", "need me to ", "do you want to ", "want to ",
    "anything else", "can i help", "is there anything else"
  ]
  var isNag = false
  for p in nagPrefixes:
    if lastLow.startsWith(p):
      isNag = true
      break
  if not isNag: return trimmed
  sentences[0 ..< ^1].join(" ")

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

proc writeChatDump*(path, content: string) =
  ## Write debugging exchanges atomically without disrupting the chat worker.
  try:
    createDir(path.parentDir)
    writeFile(path & ".tmp",content)
    moveFile(path & ".tmp",path)
  except CatchableError as error:
    stderr.writeLine("Wayfolk chat dump failed: " & error.msg & "\n" & error.getStackTrace())

proc designArgumentSchema(): ArgumentSchema =
  ## Shared 3D stacked-layer blueprint schema for original survival builds (chat and idle).
  let entry = objectArgument([
    ("symbol", stringArgument("One uppercase A-Z symbol used in layers (use '.' or space for air; do not invent undeclared symbols).")),
    ("item", stringArgument("Exact Minecraft block item ID."))], ["symbol", "item"])
  let level = ArgumentSchema(`type`: "array", maxItems: some(11),
    items: stringArgument("One Z row (up to 11 chars). Use '.' or space for air; every other character MUST be declared in palette."))
  objectArgument([
    ("palette", ArgumentSchema(`type`: "array", maxItems: some(12), items: entry)),
    ("layers", ArgumentSchema(`type`: "array", maxItems: some(10), items: level, description: some(
      "One array of horizontal Z rows per Y level, bottom up (1-10 layers). Use '.' or space for air and only declared palette symbols. For a 3x3 floor and walls above it: [[\"SSS\",\"SSS\",\"SSS\"],[\"S.S\",\"S.S\",\"SSS\"]].")))],
    ["palette", "layers"])

proc idleBuildTool(): FunctionTool =
  ## A blueprint has its own required schema; walking and chores never take layers.
  functionTool("build_design",
    "Start one original survival structure. Use a surveyed plot or omit all coordinates to let the builder choose.",
    [("name", stringArgument("Short lowercase design name.")),
     ("design", designArgumentSchema()),
     ("x", integerArgument(-30_000_000, 30_000_000, "Lowest X of the surveyed footprint.")),
     ("y", integerArgument(-64, 319, "Floor Y, normally air immediately above solid ground.")),
     ("z", integerArgument(-30_000_000, 30_000_000, "Lowest Z of the surveyed footprint.")),
     ("project", ArgumentSchema(`type`: "string", maxLength: some(MaxProjectLength),
       description: some("Optional short self-authored plan/intent note to persist across turns.")))],
    ["name", "design"])

proc gameActionTool(itemSlots: int, idle: bool): FunctionTool =
  ## Describe the fixed argument vocabulary. The turn context lists the allowed actions.
  let action = stringArgument("Exact action ID from the available game actions listed for this turn.")
  if idle:
    return functionTool("game_action", "Choose the next available skill for your settlement project.",
      [
      ("project", ArgumentSchema(`type`: "string", maxLength: some(MaxProjectLength),
        description: some("Optional short self-authored multi-step plan/intent to persist across turns (objective, next step, and how to verify it)."))),
      ("action", action),
      ("name", ArgumentSchema(`type`: "string", maxLength: some(64),
        description: some("Minecraft output item ID for crafting or smelting, block/item ID for place_block, drop_item, or use_held (omit or 'hand' for bare-hand interact), resource for gathering, or animal species."))),
      ("building", ArgumentSchema(`type`: "string", description: some("One offered building or project kind."))),
      ("count", integerArgument(1, MaxRequestedCount, "Quantity (1-16 normally; up to 64 for drop_item on wheat_seeds, beetroot_seeds, or rotten_flesh).")),
      ("x", integerArgument(-30_000_000, 30_000_000, "Destination X for walk_to, sail_boat, place_block, break_block, or use_held.")),
      ("y", integerArgument(-64, 319, "Required supported foot Y for walk_to or target Y for place_block/break_block/use_held. Omit for sailing.")),
      ("z", integerArgument(-30_000_000, 30_000_000, "Destination Z for walk_to, sail_boat, place_block, break_block, or use_held. Keep its sign."))],
      ["action"])
  let output = objectArgument([
    ("item", ArgumentSchema(`type`: "string")),
    ("count", integerArgument(1, MaxRequestedCount))], ["item", "count"])
  let structure = objectArgument([
    ("shape", ArgumentSchema(`type`: "string", `enum`: some(@["pyramid", "platform", "wall"]))),
    ("width", integerArgument(1, 9)), ("height", integerArgument(1, 5)),
    ("depth", integerArgument(1, 9))], ["shape", "width", "height", "depth"])
  let properties = [
    ("action", action),
    ("name", ArgumentSchema(`type`: "string", maxLength: some(64),
      description: some("Optional name, such as a player name, bot name, chest label, or lowercase build_design name."))),
    ("building", ArgumentSchema(`type`: "string", maxLength: some(64),
      description: some("Building kind for build_building: house (5x6x5 enclosed), large_house (7x6x7 enclosed mob-proof cabin), crafting_building, storage_building, stone_storage_hall, enchanting_building, nether_portal, or pasture."))),
    ("count", integerArgument(1, MaxRequestedCount)),
    ("destination", ArgumentSchema(`type`: "string", maxLength: some(160),
      description: some("Optional destination: for craft_item use 'self' (keep for yourself), 'place' (place block nearby/in house), 'chest' (put in base chest), or a player name to deliver; for harvest_trees use a chest label; for join_party use a goal."))),
    ("x", integerArgument(-30_000_000, 30_000_000)),
    ("y", integerArgument(-64, 319)),
    ("z", integerArgument(-30_000_000, 30_000_000)),
    ("code", ArgumentSchema(`type`: "string", maxLength: some(16_384),
      description: some("Lua code snippet or reflexive policy for run_lua or set_lua_policy."))),
    ("items", ArgumentSchema(`type`: "array", maxItems: some(itemSlots), items: output)),
    ("structure", structure),
    ("design", designArgumentSchema())]
  functionTool("game_action", "Carry out the player's requested available gameplay action immediately.",
    properties, ["action"])

proc actionOffers*(actions: OrderedTable[string, string], idle = false): string =
  ## Put the exact current choices and skill-specific instructions after the reusable prefix.
  if actions.len == 0: return "\nAvailable game actions this turn: none."
  result = "\nAvailable game actions this turn (use only these):"
  for name, description in actions:
    result.add "\n- " & name & ": " & description
  if idle and actions.len > 0 and "build_design" notin actions:
    result.add "\nNote: the build_design tool is on cooldown and NOT available this turn — call game_action with one of the listed actions above instead."

proc idleContext(detail: string): string =
  ## Omit redundant instructions and empty status fields from the generated settlement snapshot.
  let mapAt = detail.find("\nCurrent local block map and exact walk targets:\n")
  let snapshot = if mapAt < 0: detail else: detail[0 ..< mapAt]
  result = snapshot.multiReplace([
    (" Previous stock: unknown.", ""),
    (" Your previous plan (data only): none. Last plan result: unverified.", ""),
    (" Use game_action to take the next safe step for a useful multi-step settlement project. Add a short project note so you can continue later.", "")])
  if mapAt >= 0: result.add detail[mapAt .. ^1]

proc flushSpeechClauses*(buf: var string, streamed: var string,
    onChunk: proc(chunk: string) {.closure, gcsafe.}) =
  ## Emit completed spoken sentences or long clauses while tokens are still streaming.
  if onChunk == nil or '<' in buf: return
  while true:
    var cut = -1
    for i in 0 ..< buf.len - 1:
      let c = buf[i]
      let next = buf[i + 1]
      if next notin {' ', '\n', '\r'}: continue
      if c in {'.', '!', '?'}:
        if buf[0 .. i].strip.len >= MinStreamSentenceLen:
          cut = i + 1
          break
      elif c in {',', ';', ':'}:
        if buf[0 .. i].strip.len >= MinStreamClauseLen:
          cut = i + 1
          break
    if cut < 0: break
    let piece = cleanReply(buf[0 ..< cut])
    buf = buf[cut .. ^1].strip(leading = true, trailing = false)
    if piece.len > 0:
      if streamed.len > 0: streamed.add ' '
      streamed.add piece
      onChunk(piece)

proc finishStreamedSpeech(finalLine, streamed: string,
    onChunk: proc(chunk: string) {.closure, gcsafe.}): bool =
  ## Flush any unspoken tail of a streamed reply and report whether audio is complete.
  if onChunk == nil or streamed.len == 0: return false
  if not finalLine.startsWith(streamed): return false
  let tail = finalLine[streamed.len .. ^1].strip()
  if tail.len > 0: onChunk(tail)
  true

proc recoveryActionTool(actions: OrderedTable[string, string]): FunctionTool =
  ## Offer only the survival recovery decision and its optional absolute coordinates.
  var names, instructions: seq[string]
  for name, description in actions:
    names.add(name)
    instructions.add(name & ": " & description)
  functionTool("game_action", "Choose one safe recovery action. " & instructions.join(" "),
    [("action", ArgumentSchema(`type`: "string", `enum`: some(names))),
     ("x", integerArgument(-30_000_000, 30_000_000)),
     ("y", integerArgument(-64, 319)),
     ("z", integerArgument(-30_000_000, 30_000_000))], ["action"])

proc isTransientStreamDrop*(msg: string): bool =
  ## True for transient provider stream drops (response.incomplete / response.failed)
  ## that can be retried cleanly without fabricating output.
  let low = msg.toLowerAscii()
  "response.incomplete" in low or "response.failed" in low or
    "provider did not complete the response: incomplete" in low or
    "provider did not complete the response: failed" in low

proc checkRecoveryCoordinates(action: GameAction) =
  ## Reject incomplete positions before passing a captured action to survival policy.
  let args = action.arguments
  let complete = args.x.isSome and args.y.isSome and args.z.isSome
  let partial = args.x.isSome or args.y.isSome or args.z.isSome
  if not complete and (action.choice in ["walk_to", "place_step"] or partial):
    raise newException(ValueError, "Provide all three observed recovery coordinates x, y, z.")

proc ask*(api: ModelConnection, cfg: WorkerConfig, job: Job,
    replyInput: proc(job: Job): seq[ConversationItem] {.gcsafe.}, trace: var string, toolEvidence: var ToolExchangeMessages,
    selectedAction: var Option[GameAction], memoryWriteAttempted: var bool,
    alreadySpoken: var bool,
    onSpeechChunk: proc(chunk: string) {.closure, gcsafe.} = nil,
    shouldCancel: CancelModelRequest = nil): string =
  ## Request a chat reply and retain its complete context and raw response.
  const
    RecoverySurveyTokens = 1536
    RecoveryDecisionTokens = 4096
  alreadySpoken = false
  let
    idle = job.storageKey.startsWith("agent:idle:")
    recovery = job.storageKey.startsWith("agent:recovery:")
    companion = job.agentActions.available and not job.captureAction
    agentActions = job.agentActions.descriptions
    stableTools = idle or companion
    memoryAvailable = not (idle or recovery) and
      (job.requireObservation or companion or job.captureAction) and
      not job.referenceOnly and cfg.memoryDir != "" and job.actor != ""
    canRemember = job.canEditMemory or job.memoryAccess == "remember"
    canForget = job.canEditMemory or job.memoryAccess == "forget"
    enabledMemoryTools = if memoryAvailable: memories.tools(canRemember, canForget) else: @[]
    timedTurn = idle or recovery or companion or job.storageKey == ""
    seconds = if idle: IdleDecisionSeconds
      else: LiveChatSeconds
  var tools = if recovery: @[recoveryActionTool(agentActions), chattools.blockMapDefinition()]
    elif idle: @[chattools.blockMapDefinition(), idleBuildTool(), gameActionTool(job.actionSlots, true)]
    elif companion: chattools.definitions()
    elif job.memoryOnly: @[]
    elif job.referenceOnly or job.captureAction: @[chattools.referenceDefinition()]
    elif job.requireObservation: chattools.definitions()
    else: @[]
  if not (idle or recovery) and (companion or agentActions.len > 0):
    tools.add gameActionTool(if companion: CompanionItemSlots else: job.actionSlots, false)
  if companion:
    tools.add memories.tools(true, true)
  else:
    tools.add enabledMemoryTools
  let outputBudget = if "build_design" in agentActions: MaxSettlementDesignTokens
    elif recovery: RecoverySurveyTokens
    elif idle: MaxReplyTokens * 8
    elif job.requireObservation: MaxReplyTokens * 4
    else: MaxReplyTokens * 2
  let body = CreateResponseReq(
    model: cfg.model,
    max_output_tokens: some(if idle or recovery: min(outputBudget, cfg.model.outputTokens(outputBudget))
      else: cfg.model.outputTokens(outputBudget)),
    stream: some(true),
    temperature: some(llmTemperature()),
    top_p: some(llmTopP()),
    tools: (if tools.len > 0: some(tools) else: none(seq[FunctionTool])),
    tool_choice: (if tools.len > 0: some(%(if idle or recovery: "required"
      elif companion or job.referenceOnly or job.captureAction: "auto"
      elif job.requireObservation: "required" else: "none")) else: none(JsonNode)),
    input: some(@[message("system", if idle:
      IdleSystemPrompt
      elif recovery:
        "You are a stranded Minecraft bot. Choose one safe survival action through game_action. If needed, inspect the local terrain once with radius 5 and vertical 3. Then choose a supported observed landing or request help. Keep exact coordinate signs and do not dig into water, lava, signed stairs, or player structures."
      else: ChatPrompt)]))
  var turnContext = if idle: idleContext(job.context.detail) else:
    "Companion context (your own name is " & job.context.player & "; do not address the human player by your own name): " &
    toJson(job.context)
  if stableTools or (not recovery and agentActions.len > 0):
    turnContext.add actionOffers(agentActions, idle)
  if companion:
    let names = enabledMemoryTools.mapIt(it.name).join(", ")
    turnContext.add "\nAvailable memory tools this turn: " & (if names == "": "none" else: names) & "."
  let ctxMsg = message("user", turnContext)
  if job.transcript.legacyText.isSome:
    body.input.get().add ctxMsg
    body.input.get().add message("user", job.transcript.legacyText.get())
  else:
    let hist = replyInput(job)
    # Keep prior conversation history immediately after the system prompt so the
    # prefix stays byte-identical across turns and hits the LLM's KV cache!
    if hist.len > 1:
      for i in 0 ..< hist.len - 1:
        body.input.get().add hist[i]
      body.input.get().add ctxMsg
      body.input.get().add hist[^1]
    else:
      body.input.get().add ctxMsg
      body.input.get().add hist
  let reasoning = defaultReasoningForModel(cfg.model, cfg.reasoning)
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
  var speechSent=false
  var gameActionsCount=0
  var gameReply=""
  var lastRejectReason=""
  var emptyRetried=false
  var toolFormatRetries=0
  var selfObservation: ActorStatus

  var selfOutputIndex= -1
  let deadline = getMonoTime() + initDuration(seconds = seconds)
  let rounds = if idle or recovery: 3 else: MaxToolRounds
  var recoveryIncomplete = false
  for round in 0..<rounds:
    if recovery: body.tool_choice = some(%"required")
    if recovery and answered:
      # Direct reasoning models can spend the entire survey allowance interpreting
      # the map before emitting coordinates. Reserve room for the actual decision.
      body.max_output_tokens = some(min(RecoveryDecisionTokens, cfg.model.outputTokens(RecoveryDecisionTokens)))
      if reasoning == "":
        body.reasoning = some(fromJson(toJson(ModelReasoning(effort: "low")), JsonNode))
    let idleDecision = idle and round == rounds - 1
    if idleDecision:
      body.input.get().add message("user", "Final decision round. Use the available game_action or build_design now. Terrain reads are finished for this turn.")
    if recovery and (answered or round == rounds - 1):
      body.tools = some(tools.filterIt(it.name == "game_action"))
    let toolsClosed = round == MaxToolRounds - 1 or calls >= MaxToolCalls or gameActionSubmitted
    if toolsClosed:
      if stableTools:
        # Keep the tool prefix reusable even for the final text response.
        body.tool_choice = some(%"none")
      else:
        body.tools = none(seq[FunctionTool])
        body.tool_choice = none(JsonNode)
    let encoded = responseRequestBody(body)
    let before=transcript
    let exactRequest="\n\n## Exact request JSON\n\n```json\n" & parseJson(encoded).pretty & "\n```\n"
    transcript.add "\n## Round " & $(round+1) & "\n\n" & body.toMarkdown & exactRequest
    writeChatDump(path,transcript)
    var rawResponse,responseMetadata: string
    var output: seq[ResponseOutput]
    var roundStreamBuf, roundStreamed: string
    let canStreamVoice = onSpeechChunk != nil and
      (companion or (not job.requireObservation and job.allowQuestions and selfOutputIndex < 0))
    let roundStarted=getMonoTime().ticks
    try:
      let onDelta: TextDeltaCallback = if canStreamVoice:
          proc(delta: string) {.closure, gcsafe.} =
            roundStreamBuf.add delta
            flushSpeechClauses(roundStreamBuf, roundStreamed, onSpeechChunk)
            if roundStreamed.len > 0: speechSent = true
        else:
          nil
      for attempt in 0 .. MaxTransientStreamRetries:
        if shouldCancel != nil and shouldCancel():
          raise newException(ModelCancelledError, "model request cancelled before retry")
        let remaining = (deadline - getMonoTime()).inMilliseconds
        if timedTurn and remaining <= 0:
          raise newException(ValueError, "model turn reached its response deadline")
        let timeout = if timedTurn: min(cfg.timeout, ((remaining + 999) div 1000).int) else: cfg.timeout
        try:
          let reply = api.streamResponse(body, timeout, onDelta, shouldCancel)
          if recovery and getMonoTime() >= deadline:
            raise newException(ValueError, "recovery turn reached its response deadline")
          output = reply.output
          let response = reply.wire
          rawResponse=response.body
          responseMetadata.add "\n- model latency: " & $((getMonoTime().ticks-roundStarted) div 1_000_000) & " ms\n"
          responseMetadata.add "- streamed: " & $response.streamed & "\n"
          if attempt > 0:
            responseMetadata.add "- transient stream retries: " & $attempt & "\n"
          if response.reasoning != "":
            responseMetadata.add "\n### Streamed reasoning\n\n" & response.reasoning & "\n"
          for (key,value) in response.headers:
            if key.toLowerAscii in ["x-mle-request-id","x-model-router-selected-model"]:
              responseMetadata.add "\n- " & key & ": " & value & "\n"
          break
        except ModelCancelledError:
          raise
        except CatchableError as streamErr:
          if not speechSent and isTransientStreamDrop(streamErr.msg) and
              attempt < MaxTransientStreamRetries and (not timedTurn or getMonoTime() < deadline):
            roundStreamBuf = ""
            roundStreamed = ""
            transcript.add "\n## Transient stream drop\n\n" & streamErr.msg &
              " — retrying (" & $(attempt + 1) & "/" & $MaxTransientStreamRetries & ").\n"
            writeChatDump(path, transcript)
            let waitMs = 150 * (attempt + 1)
            var slept = 0
            while slept < waitMs:
              if shouldCancel != nil and shouldCancel():
                raise newException(ModelCancelledError, "model request cancelled during retry backoff")
              if timedTurn and getMonoTime() >= deadline:
                raise
              let step = min(50, waitMs - slept)
              sleep(step)
              slept += step
            continue
          raise
    except ModelCancelledError as error:
      writeChatDump(path, transcript & "\n## Request interrupted\n\n" & error.msg & "\n")
      if gameActionSubmitted or memoryWriteAttempted or speechSent:
        # An action, memory edit or audible reply may already be visible.
        toolEvidence.entries = evidence
        return if gameReply != "": gameReply else: "I was interrupted before I could finish the reply."
      raise
    except CatchableError as error:
      if recovery and not recoveryIncomplete and round + 1 < rounds and getMonoTime() < deadline and
          error.msg in ["the provider ended the model stream: response.incomplete",
            "provider did not complete the response: incomplete"]:
        recoveryIncomplete = true
        if answered:
          body.input.get().add message("user", "Use the terrain already returned. Call game_action with a safe move or request_help.")
        transcript.add "\n## Incomplete recovery response\n\nRetrying once within the original deadline.\n"
        continue
      writeChatDump(path,transcript & "\n## Request failure\n\n```\n" & error.msg & "\n```\n")
      if gameReply!="":
        toolEvidence.entries = evidence
        return gameReply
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
      if "<tool_call>" in text or "<function=" in text:
        if toolFormatRetries < MaxToolFormatRetries and round < MaxToolRounds - 1:
          inc toolFormatRetries
          body.input.get().add message("assistant", text)
          body.input.get().add message("user",
            "Error: your previous message emitted raw tool-call XML as plain text instead of a structured tool call. " &
            "Either invoke a declared tool via the tool API, or answer the player directly in plain text without XML markup.")
          transcript.add "\n## Malformed tool call recovery\n\nRetry " & $toolFormatRetries & " within the original exchange deadline.\n"
          writeChatDump(path, transcript)
          continue
        let fallback = if gameReply != "": gameReply
          else: "My tool call errored out—please try asking again."
        toolEvidence.entries = evidence
        result = fallback
        writeChatDump(path, transcript & "\n## Invalid tool text\n\n" & fallback & "\n")
        return
      if companion:
        if text.strip.len == 0 and gameReply == "" and not emptyRetried and round < MaxToolRounds - 1:
          emptyRetried = true
          body.input.get().add message("user",
            "The previous response contained no answer. Answer the player's original message now using the tool results already returned.")
          transcript.add "\n## Empty answer recovery\n\nRetry once within the original exchange deadline.\n"
          writeChatDump(path, transcript)
          continue
        let line = if text.strip.len==0 and gameReply!="": gameReply
          elif text.strip.len==0: "I didn't get a reply back from my model—try asking again."
          else: stripTrailingNag(cleanReply(text))
        alreadySpoken = finishStreamedSpeech(line, roundStreamed, onSpeechChunk)
        toolEvidence.entries = evidence
        result = line
        writeChatDump(path, transcript & "\n## Chat text\n\n" & line & "\n")
        return
      if job.requireObservation and not job.memoryOnly and (calls==0 or not answered or (worldAttempted and not worldAnswered)):
        result="I couldn't check that just now."
        writeChatDump(path,transcript & "\n## Chat text\n\n" & result & "\n")
        return
      if selfOutputIndex >= 0:
        var fresh = chattools.observe(job.folk, "inspect_self", "{}", job.generation, recipient=job.recipient)
        let freshWire = observationWire(fresh)
        if fresh.kind != readSelf or not fresh.usable():
          result="I couldn't refresh that information just now."
          writeChatDump(path,transcript & "\n## Activity refresh failed\n\n```json\n" & freshWire & "\n```\n\n## Chat text\n\n" & result & "\n")
          return
        if not sameWork(selfObservation, fresh.self):
          selfObservation = fresh.self
          body.input.get()[selfOutputIndex].output = some(freshWire)
          transcript.add "\n## Activity changed while answering\n\n```json\n" & freshWire & "\n```\n"
          if round < rounds - 1:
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
      let finalLine = cleanReply(result)
      alreadySpoken = finishStreamedSpeech(finalLine, roundStreamed, onSpeechChunk)
      writeChatDump(path,transcript & "\n## Chat text\n\n" & finalLine & "\n")
      if job.captureAction: toolEvidence.entries = evidence
      return
    if round==MaxToolRounds-1: raise newException(ValueError,"model exceeded the chat tool round limit")
    for call in toolCalls:
      let wire = ConversationItem(`type`: "function_call", name: some(call.name),
        call_id: some(call.callId), arguments: some(call.arguments))
      body.input.get().add wire
      evidence.add wire
    var allGameActions = toolCalls.len > 0
    var allActionsOk = true
    for call in toolCalls:
      let isGameAction = call.name == "game_action" or (idle and call.name == "build_design")
      inc calls
      let toolStarted=getMonoTime().ticks
      var observation: ReadOutcome
      var reference: Option[MinecraftReference]
      var memoryReply: Option[MemoryReply]
      var actionReply: Option[ActionReceipt]
      try:
        if calls>MaxToolCalls:
          observation = failedRead("chat tool call limit reached", none(bool))
          allGameActions = false
        elif toolsClosed or (idleDecision and not isGameAction) or
            not body.tools.get(@[]).anyIt(it.name == call.name):
          observation = failedRead(unofferedToolMessage(call.name, idle, agentActions), none(bool))
          allGameActions = false
        elif isGameAction:
          if gameActionsCount >= 4:
            observation = failedRead("too many game actions in one turn (max 4)", none(bool))
            allActionsOk = false
          else:
            inc gameActionsCount
            let action = if idle: validateIdleAction(call.name, call.arguments, agentActions, job.actionSlots)
              else: validateAction(call.arguments, agentActions, job.actionSlots)
            if recovery: checkRecoveryCoordinates(action)
            if action.choice == "run_lua": allGameActions = false # Answer from the returned observation.
            if job.captureAction:
              selectedAction = some(action)
              writeChatDump(path, transcript & "\n## Selected action\n\n" & toJson(action) & "\n")
              return
            gameActionSubmitted = true
            let receipt = chattools.perform(job.folk, action, job.generation, job.recipient, job.storageKey)
            if not receipt.ok: allActionsOk = false
            let rep = cleanReply(receipt.policy_reply.get(""))
            if rep != "":
              gameReply = if gameReply == "": rep else: gameReply & " " & rep
            actionReply = some(receipt)
        elif job.memoryOnly and call.name notin ["recall_memory","remember_fact","forget_fact"]:
          allGameActions = false
          observation = failedRead("world tools are unavailable here; only memory tools exist", none(bool))
        elif job.referenceOnly and call.name!=LookupToolName:
          allGameActions = false
          observation = failedRead("only the bundled Minecraft reference is available here", none(bool))
        elif call.name==LookupToolName:
          allGameActions = false
          reference = some(lookupArguments(call.arguments))
        elif call.name in ["recall_memory","remember_fact","forget_fact"]:
          allGameActions = false
          if enabledMemoryTools.anyIt(it.name == call.name):
            if call.name != "recall_memory": memoryWriteAttempted = true
            memoryReply = some(memories.execute(cfg.memoryDir,job.folk,job.actor,job.source,
              job.recipient!="",call.name,call.arguments,job.message,job.speakerAt))
          else:
            observation = failedRead("this memory tool is unavailable for this turn", none(bool))
        else:
          allGameActions = false
          observation=chattools.observe(job.folk,call.name,call.arguments,job.generation,
            exchangeDeadline=(if timedTurn: deadline.ticks else: 0), recipient=job.recipient)
      except CatchableError as error:
        allActionsOk = false
        lastRejectReason = if isGameAction: error.msg else: call.name & ": " & error.msg
        observation = failedRead(error.msg)
      let failMsg = observation.failureReason()
      if failMsg.len > 0:
        lastRejectReason = if isGameAction: failMsg else: call.name & ": " & failMsg
      let encoded =
        if reference.isSome: toJson(reference.get())
        elif memoryReply.isSome: toJson(memoryReply.get())
        elif actionReply.isSome: toJson(actionReply.get())
        else: observationWire(observation)
      let output = ConversationItem(`type`: "function_call_output", call_id: some(call.callId), output: some(encoded))
      body.input.get().add output
      evidence.add output
      if observation.kind == readSelf and observation.usable():
        selfObservation = observation.self
        selfOutputIndex = body.input.get().high
      let usable =
        if reference.isSome: reference.get().ok
        elif memoryReply.isSome: true
        elif actionReply.isSome: actionReply.get().ok
        else: observation.usable()
      if usable: answered=true
      if not isGameAction and call.name notin [LookupToolName,"recall_memory","remember_fact","forget_fact"]:
        worldAttempted=true
        if usable: worldAnswered=true
      let display = if reference.isSome or memoryReply.isSome or actionReply.isSome: encoded else: parseJson(encoded).pretty
      transcript.add "\n### Tool result: " & call.name & "\n\nLatency: " & $((getMonoTime().ticks-toolStarted) div 1_000_000) & " ms\n\n```json\n" & display & "\n```\n"
    if companion and not job.captureAction and allGameActions and allActionsOk:
      let direct = cleanReply(text)
      if direct.len > 0 and "<tool_call>" notin direct and "<function=" notin direct:
        alreadySpoken = finishStreamedSpeech(direct, roundStreamed, onSpeechChunk)
        toolEvidence.entries = evidence
        result = direct
        writeChatDump(path, transcript & "\n## Chat text (single-round action)\n\n" & direct & "\n")
        return
    body.tool_choice = some(%(if idle: "required" else: "auto"))
    writeChatDump(path,transcript)
  if job.captureAction and selectedAction.isNone:
    if lastRejectReason.len > 0:
      return "rejected: " & lastRejectReason
    return "empty: model returned no game_action"
