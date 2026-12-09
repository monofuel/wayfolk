## Off-server CLI and autonomous companion controller for the unified RemoteBots HTTP API.
## Shares 1-to-1 skill, queue, chest, chat, and survival parity with local server companions.

import
  std/[json, options, os, strformat, strutils],
  curly, openai_leap,
  ./[modelconfig, modelwire]

const
  Usage = """
wayfolk-remote — off-server Wayfolk bot controller

Environment:
  WAYFOLK_REMOTE_URL   Base URL (default: http://127.0.0.1:8787)
  WAYFOLK_REMOTE_BOT   Remote bot name from wayfolk-remote.json
  WAYFOLK_REMOTE_TOKEN Bearer token from wayfolk-remote.json
  WAYFOLK_LLM_BASE_URL OpenAI-compatible base URL for `serve` (default: Switchyard)
  WAYFOLK_LLM_MODEL    Model name for `serve` (default: local)

Commands:
  state [--after ID]                 Inspect position, vitals, inventory, survival, runtime, inbox
  chests [item]                      Inspect ordinary loaded chest counts & labeled locations
  say <text> [recipient-uuid]        Send a public or private chat reply as the bot
  action <json>                      Invoke any unified Nim bot action JSON
  queue <json>                       Push an action onto the persistent SQLite FIFO queue
  cancel                             Stop active task, clear FIFO queue, cancel background jobs
  memory [key [json-value]]          Read or update persistent bot memory
  harvest [count] [species]          Chop natural trees and deposit logs
  mine <resource> [count]            Mine stone, coal, iron, diamond, obsidian, etc.
  build <kind> [x y z]               Build house|crafting_building|storage_building|enchanting_building|nether_portal|pasture
  craft <item> [count]               Craft an item using nearby chests and crafting tables
  smelt <item> [count]               Smelt an item in a nearby furnace
  farm                               Tend nearby mature crops
  enchant [target]                   Enchant gear at an enchanting table
  nether                             Travel through a lit Nether portal and return
  breed [species]                    Breed and care for nearby livestock
  road <x2> <z2>                     Build a connecting road toward (x2, z2)
  upkeep                             Run a batched base upkeep pass (chest labels, storage, tools)
  trade [item] [count]               Trade with a nearby adult villager
  fish [count]                       Catch and store fish with a fishing rod
  boat <x> <z>                       Sail a boat across water toward (x, z)
  defend                             Handle nearby hostile mobs or retreat safely
  recover                            Return to last death site to recover dropped gear
  lua <code>                         Evaluate a Lua snippet on the bot
  policy <path.lua>                  Hot-replace the bot's Lua policy file
  serve                              Run the autonomous off-server LLM companion loop
"""

  RemoteActionNames = @[
    "harvest_trees", "build_building", "craft_item", "smelt_item", "mine_resource",
    "tend_crops", "enchant_gear", "light_portal", "visit_nether", "breed_animals",
    "herd_animals", "build_road", "build_farm", "base_upkeep", "trade_villager",
    "go_fishing", "sail_boat", "defend", "recover_death", "sleep_bed", "follow", "come",
    "stay", "cancel_all"
  ]

type
  RemoteClient = object
    curl: Curly
    baseUrl, bot, token: string

proc initRemoteClient(): RemoteClient =
  ## Initialize an authenticated Curly client from WAYFOLK_REMOTE_* environment variables.
  let
    baseUrl = getEnv("WAYFOLK_REMOTE_URL", "http://127.0.0.1:8787").strip(leading = false, chars = {'/'})
    bot = getEnv("WAYFOLK_REMOTE_BOT")
    token = getEnv("WAYFOLK_REMOTE_TOKEN")
  if bot == "" or token == "":
    raise newException(ValueError, "Set WAYFOLK_REMOTE_BOT and WAYFOLK_REMOTE_TOKEN.")
  RemoteClient(curl: newCurly(), baseUrl: baseUrl, bot: bot, token: token)

proc close(c: RemoteClient) =
  ## Close the underlying Curly connection pool.
  c.curl.close()

proc request(c: RemoteClient, methodName, path: string, body = ""): string =
  ## Send an authenticated loopback HTTP request to RemoteBots.
  var headers: HttpHeaders
  headers["Authorization"] = "Bearer " & c.token
  headers["Content-Type"] = "application/json"
  let url = c.baseUrl & "/v1/bots/" & c.bot & "/" & path
  let resp = c.curl.makeRequest(methodName, url, headers, body, timeout = 15)
  if resp.code notin 200..299:
    raise newException(IOError, "HTTP " & $resp.code & ": " & resp.body)
  resp.body

proc postAction(c: RemoteClient, payload: JsonNode, queue = false): JsonNode =
  ## Dispatch or queue a unified Nim action JSON payload.
  let endpoint = if queue: "queue" else: "action"
  parseJson(c.request("POST", endpoint, $payload))

proc sayChat(c: RemoteClient, text: string, recipient = "") =
  ## Send a public or private chat reply through RemoteBots.
  if text.strip() == "": return
  discard c.request("POST", "say", $(%*{"text": text.strip(), "recipient": recipient}))

proc buildTools(): seq[ResponseTool] =
  ## Declare the structured OpenAI Responses tools for the remote companion loop.
  let actionTool = functionTool(
    "game_action",
    "Execute or queue one survival skill on the remote Minecraft bot. Call multiple times in order to queue multi-step work.",
    [
      ("action", ArgumentSchema(`type`: "string", `enum`: some(RemoteActionNames))),
      ("item", ArgumentSchema(`type`: "string", description: some("Item or resource name (e.g. iron_ingot, diamond, oak_log, bread)."))),
      ("building", ArgumentSchema(`type`: "string", description: some("house, crafting_building, storage_building, enchanting_building, nether_portal, or pasture."))),
      ("name", ArgumentSchema(`type`: "string", description: some("Optional player name, species, or chest label."))),
      ("count", integerArgument(1, 256)),
      ("x", integerArgument(-30_000_000, 30_000_000)),
      ("y", integerArgument(-64, 320)),
      ("z", integerArgument(-30_000_000, 30_000_000))
    ],
    ["action"]
  )
  let chestTool = functionTool(
    "check_chests",
    "Read real item totals and labeled locations across ordinary loaded chests without opening or modifying them.",
    [("item", ArgumentSchema(`type`: "string", description: some("Optional item or category filter, or empty for all.")))],
    []
  )
  @[actionTool, chestTool]

proc handleMessage(c: RemoteClient, api: OpenAiApi, model: string, state: JsonNode, msg: JsonNode) =
  ## Process one inbound player message via openai_leap and dispatch resulting actions/replies.
  let sender = msg{"sender"}.getStr("player")
  let recipient = msg{"recipient"}.getStr()
  let text = msg{"text"}.getStr()
  let runtime = state{"runtime"}
  let taskKind = if runtime != nil: runtime{"task"}.getStr("tkNone") else: "tkNone"
  let taskStatus = if runtime != nil: runtime{"status"}.getStr("idle") else: "idle"
  let busy = runtime != nil and runtime{"active"}.getBool(false) and taskKind notin ["tkNone", "tkFollow"]

  var invSummary: seq[string]
  if state{"inventory"} != nil and state["inventory"].kind == JArray:
    for item in state["inventory"]:
      let cnt = item{"count"}.getInt()
      let nm = item{"item"}.getStr()
      invSummary.add &"{cnt} {nm}"
  let
    sx = state{"x"}.getFloat()
    sy = state{"y"}.getFloat()
    sz = state{"z"}.getFloat()
    hp = state{"health"}.getFloat()
    food = state{"food"}.getInt(20)
    carried = invSummary.join(", ")
  let systemPrompt =
    &"You are {c.bot}, a survival Minecraft teammate talking to {sender}. " &
    &"Position: ({sx:.1f}, {sy:.1f}, {sz:.1f}), HP: {hp:.1f}, Food: {food}. " &
    &"Current task: {taskKind} ({taskStatus}). Carried: {carried}. " &
    "Ordinary Minecraft chests work without permissions. Use check_chests before answering stock questions, " &
    "use game_action to start or queue survival tasks, and reply in one concise natural sentence."

  var inputItems = @[message("system", systemPrompt), message("user", &"{sender}: {text}")]
  let tools = buildTools()
  var startedAny = false
  var finalReply = ""

  let reasoning = defaultReasoningForModel(model, getEnv("WAYFOLK_LLM_REASONING", ""))
  for _ in 0 ..< 4:
    let req = CreateResponseReq(
      model: model,
      input: some(inputItems),
      tools: some(tools),
      temperature: some(llmTemperature()),
      top_p: some(llmTopP()),
      reasoning: if reasoning != "": some(%*{"effort": reasoning}) else: none(JsonNode),
      max_output_tokens: some(outputTokens(model, 512))
    )
    let resp = api.createResponse(req)
    var sawTool = false
    for item in resp.output:
      if item.isNil: continue
      if item.`type` == "function_call":
        sawTool = true
        let callId = item.call_id.get("call_0")
        let fnName = item.name.get("")
        let rawArgs = item.arguments.get("{}")
        var toolResult = """{"ok":false,"error":"unknown tool"}"""
        try:
          let args = parseJson(rawArgs)
          if fnName == "check_chests":
            let filter = args{"item"}.getStr()
            let q = if filter != "": "chests?item=" & filter else: "chests"
            toolResult = c.request("GET", q)
          elif fnName == "game_action":
            let act = args{"action"}.getStr()
            if act == "cancel_all":
              toolResult = c.request("POST", "cancel", "{}")
            else:
              var payload = copy(args)
              payload["recipient"] = %recipient
              if act in ["come", "follow"] and not payload.hasKey("player") and not payload.hasKey("name"):
                payload["player"] = %sender
              let shouldQueue = busy or startedAny
              let res = c.postAction(payload, queue = shouldQueue)
              if res{"ok"}.getBool(false): startedAny = true
              toolResult = $res
        except CatchableError as e:
          toolResult = $(%*{"ok": false, "error": e.msg})
        inputItems.add ResponseInput(`type`: "function_call", call_id: some(callId), name: some(fnName), arguments: some(rawArgs))
        inputItems.add ResponseInput(`type`: "function_call_output", call_id: some(callId), output: some(toolResult))
      elif item.`type` == "message" and item.content.isSome:
        for part in item.content.get():
          if not part.isNil and part.`type` == "output_text":
            finalReply.add part.text.get("")
    if not sawTool:
      break

  if finalReply.strip() != "":
    c.sayChat(finalReply, recipient)

proc runServe(c: RemoteClient) =
  ## Run the autonomous off-server companion loop polling RemoteBots and calling Switchyard via openai_leap.
  let baseUrl = llmBaseUrl()
  let model = llmModel()
  let apiKey = getEnv("WAYFOLK_LLM_API_KEY", "unused")
  let api = newOpenAiApi(baseUrl = baseUrl, apiKey = if apiKey != "": apiKey else: "unused")
  defer: api.close()

  echo &"Starting wayfolk-remote autonomous loop for {c.bot} at {c.baseUrl} (model={model}, llm={baseUrl})"
  stdout.flushFile()
  var lastMsgId = 0'i64
  var wasActive = false
  var lastTaskMsg = ""

  # Initialize message cursor to avoid replaying historical messages on boot.
  try:
    let initState = parseJson(c.request("GET", "state"))
    lastMsgId = initState{"lastMessageId"}.getBiggestInt(0)
  except CatchableError as e:
    stderr.writeLine("Initial state poll failed: " & e.msg)

  while true:
    try:
      let state = parseJson(c.request("GET", "state?after=" & $lastMsgId))
      if state{"ok"}.getBool(false):
        lastMsgId = max(lastMsgId, state{"lastMessageId"}.getBiggestInt(lastMsgId))
        let runtime = state{"runtime"}
        let activeNow = runtime != nil and runtime{"active"}.getBool(false)
        let curMsg = if runtime != nil: runtime{"message"}.getStr() else: ""
        if wasActive and not activeNow and curMsg != "" and curMsg != lastTaskMsg:
          lastTaskMsg = curMsg
          c.sayChat(curMsg)
        wasActive = activeNow

        # Reflexive survival checks matching local policy.lua when idle.
        let surv = state{"survival"}
        if not activeNow and surv != nil:
          if surv{"lastDeath"} != nil and surv["lastDeath"].kind == JObject:
            discard c.postAction(%*{"action": "recover_death"})
          elif surv{"hostiles"} != nil and surv["hostiles"].kind == JArray:
            for h in surv["hostiles"]:
              if h{"attackable"}.getBool(false) and h{"distance"}.getFloat(99.0) <= 8.0:
                discard c.postAction(%*{"action": "defend"})
                break

        if state{"messages"} != nil and state["messages"].kind == JArray:
          for msg in state["messages"]:
            handleMessage(c, api, model, state, msg)
    except CatchableError as e:
      stderr.writeLine("wayfolk-remote poll error: " & e.msg)
    sleep(500)

proc main() =
  ## Dispatch CLI subcommands or launch the autonomous remote companion daemon.
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["-h", "--help", "help"]:
    echo Usage
    quit 0

  let client = initRemoteClient()
  defer: client.close()

  case args[0]
  of "state":
    var path = "state"
    if args.len >= 3 and args[1] == "--after": path = "state?after=" & args[2]
    echo client.request("GET", path)
  of "chests":
    let q = if args.len >= 2: "chests?item=" & args[1] else: "chests"
    echo client.request("GET", q)
  of "say":
    if args.len < 2: quit "Provide message text."
    let recip = if args.len >= 3: args[2] else: ""
    echo client.request("POST", "say", $(%*{"text": args[1], "recipient": recip}))
  of "action":
    if args.len < 2: quit "Provide a JSON action payload."
    echo client.request("POST", "action", args[1])
  of "queue":
    if args.len < 2: quit "Provide a JSON action payload to queue."
    echo client.request("POST", "queue", args[1])
  of "cancel":
    echo client.request("POST", "cancel", "{}")
  of "memory":
    if args.len == 1:
      echo client.request("GET", "memory")
    elif args.len == 2:
      echo client.request("POST", "memory", $(%*{"delete": args[1]}))
    else:
      let val = (try: parseJson(args[2]) except CatchableError: %args[2])
      echo client.request("POST", "memory", $(%*{"key": args[1], "value": val}))
  of "harvest":
    let count = if args.len >= 2: parseInt(args[1]) else: 8
    let species = if args.len >= 3: args[2] else: ""
    echo client.request("POST", "action", $(%*{"action": "harvest_trees", "count": count, "species": species}))
  of "mine":
    let item = if args.len >= 2: args[1] else: "cobblestone"
    let count = if args.len >= 3: parseInt(args[2]) else: 16
    echo client.request("POST", "action", $(%*{"action": "mine_resource", "item": item, "count": count}))
  of "build":
    let kind = if args.len >= 2: args[1] else: "house"
    var body = %*{"action": "build", "building": kind}
    if args.len >= 5:
      body["x"] = %parseInt(args[2])
      body["y"] = %parseInt(args[3])
      body["z"] = %parseInt(args[4])
    echo client.request("POST", "action", $body)
  of "craft":
    if args.len < 2: quit "Specify item to craft."
    let count = if args.len >= 3: parseInt(args[2]) else: 1
    echo client.request("POST", "action", $(%*{"action": "craft", "item": args[1], "count": count}))
  of "smelt":
    let item = if args.len >= 2: args[1] else: "charcoal"
    let count = if args.len >= 3: parseInt(args[2]) else: 8
    echo client.request("POST", "action", $(%*{"action": "smelt", "item": item, "count": count}))
  of "farm":
    echo client.request("POST", "action", $(%*{"action": "tend_crops"}))
  of "enchant":
    let target = if args.len >= 2: args[1] else: "gear"
    echo client.request("POST", "action", $(%*{"action": "enchant_gear", "item": target}))
  of "nether":
    echo client.request("POST", "action", $(%*{"action": "visit_nether"}))
  of "breed":
    let species = if args.len >= 2: args[1] else: ""
    echo client.request("POST", "action", $(%*{"action": "breed_animals", "species": species}))
  of "road":
    if args.len < 3: quit "Specify target x2 z2."
    echo client.request("POST", "action", $(%*{"action": "build_road", "x2": parseInt(args[1]), "z2": parseInt(args[2])}))
  of "upkeep":
    echo client.request("POST", "action", $(%*{"action": "base_upkeep"}))
  of "trade":
    let item = if args.len >= 2: args[1] else: ""
    let count = if args.len >= 3: parseInt(args[2]) else: 1
    echo client.request("POST", "action", $(%*{"action": "trade_villager", "item": item, "count": count}))
  of "fish":
    let count = if args.len >= 2: parseInt(args[1]) else: 3
    echo client.request("POST", "action", $(%*{"action": "go_fishing", "count": count}))
  of "boat":
    if args.len < 3: quit "Specify destination x z."
    echo client.request("POST", "action", $(%*{"action": "sail_boat", "x": parseFloat(args[1]), "z": parseFloat(args[2])}))
  of "defend":
    echo client.request("POST", "action", $(%*{"action": "defend"}))
  of "recover":
    echo client.request("POST", "action", $(%*{"action": "recover_death"}))
  of "sleep":
    echo client.request("POST", "action", $(%*{"action": "sleep_bed"}))
  of "lua":
    if args.len < 2: quit "Provide Lua code."
    echo client.request("POST", "lua", $(%*{"code": args[1], "replace": false}))
  of "policy":
    if args.len < 2: quit "Provide a Lua policy path."
    echo client.request("POST", "lua", $(%*{"code": readFile(args[1]), "replace": true}))
  of "serve":
    runServe(client)
  else:
    echo Usage
    quit 1

when isMainModule:
  main()
