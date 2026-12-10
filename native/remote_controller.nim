## Wayfolk Remote Bot MCP Controller CLI & Autonomous Companion Daemon.
## Connects to Wayfolk's Streamable HTTP MCP endpoint (`POST http://127.0.0.1:<port>/mcp`,
## powered by mcport/mcp_core) with Bearer auth from wayfolk-remote.json, giving
## remote bots 100% skill, memory, chat, queue, survival, and LLM parity.

import
  std/[httpclient, json, options, os, strformat, strutils],
  openai_leap,
  modelconfig, modelwire, tool_schema

const
  Usage = """
Usage:
  wayfolk-remote [options] <command> [args...]

Options:
  --url=URL        Base URL (default: http://127.0.0.1:25596/mcp or WAYFOLK_REMOTE_URL)
  --token=TOKEN    Bearer token (or WAYFOLK_REMOTE_TOKEN)
  --bot=NAME       Optional bot display label (auth token selects the bot on the MCP server)

Commands:
  tools                            List all MCP tools exposed by the remote bot server
  state [afterId]                  Show full bot state, inventory, survival, runtime, and chat inbox
  chests [item]                    Inspect ordinary loaded chests (counts & locations)
  say <text>                       Send a chat reply from the remote bot
  memory [key] [jsonValue]         Read all memory or set a memory key
  action <json>                    Invoke any unified Nim bot action JSON via MCP run_action
  queue <json>                     Push a multi-step action onto the persistent FIFO queue
  cancel                           Stop active task, clear queue, and cancel background jobs
  harvest [count] [species]        Harvest natural trees and store logs
  build <kind> [x y z]             Build house, crafting_building, storage_building, enchanting_building, nether_portal, pasture
  craft <item> [count]             Craft item (pulling from ordinary chests as needed)
  mine <resource> [count]          Mine stone, coal, iron, diamond, obsidian, etc.
  farm                             Tend mature crops and replant
  smelt <item> [count]             Smelt item in nearby furnace
  enchant [target]                 Set up enchanting table and enchant gear
  nether                           Visit Nether through lit portal and return
  breed [species]                  Feed, breed, and shear nearby livestock
  road <x2> <z2>                   Build a connecting road toward (x2, z2)
  upkeep                           Label unlabeled chests, expand full chests, replenish tools
  trade [item] [count]             Trade with a nearby villager
  fish [count]                     Go fishing at nearby open water
  boat <x> <z>                     Take a boat across water toward (x, z)
  defend                           Defend against nearby hostile mobs or retreat safely
  recover                          Return to last death site and recover dropped gear
  sleep                            Find a nearby Overworld bed and sleep (never in Nether/End)
  docs [topic]                     List or read bundled Wayfolk & Minecraft docs (lua-api, enchanting, etc.)
  lua <code>                       Evaluate a Lua snippet in the bot's sandbox
  policy <file>                    Hot-replace the bot's reflexive Lua policy from file
  serve                            Run autonomous LLM companion loop via MCP + Switchyard
"""

  RemoteActions = @[
    "harvest_trees", "build_building", "build_near", "demolish", "craft_item",
    "smelt_item", "mine_resource", "tend_crops", "enchant_gear", "light_portal",
    "visit_nether", "scout_nether", "barter_piglins", "hunt_blazes", "hunt_endermen",
    "open_end_portal", "breed_animals", "herd_animals", "build_road", "village_road", "tidy_base", "build_farm",
    "base_upkeep", "trade_villager", "go_fishing", "sail_boat", "defend", "eat_food",
    "upgrade_netherite", "join_party", "leave_party", "party_point", "extinguish", "light_base", "recover_death", "sleep_bed", "follow", "come", "stay", "cancel_all", "goto"
  ]

type
  McpClient = object
    mcpUrl: string
    token: string
    botLabel: string
    seqId: int

proc normalizeMcpUrl(raw: string): string =
  ## Ensure the configured endpoint targets `/mcp`.
  let trimmed = raw.strip(leading = false, chars = {'/'})
  if trimmed.endsWith("/mcp"): trimmed
  else: trimmed & "/mcp"

proc rpc(c: var McpClient, meth: string, params: JsonNode = nil, notification = false): JsonNode =
  ## Send one MCP JSON-RPC 2.0 request over Streamable HTTP with Bearer authentication.
  var client = newHttpClient(timeout = 15_000)
  defer: client.close()
  client.headers = newHttpHeaders({
    "Authorization": "Bearer " & c.token,
    "Content-Type": "application/json",
    "Accept": "application/json"
  })
  var payload = %*{"jsonrpc": "2.0", "method": meth}
  if not notification:
    inc c.seqId
    payload["id"] = %c.seqId
  if params != nil:
    payload["params"] = params
  let resp = client.request(c.mcpUrl, httpMethod = HttpPost, body = $payload)
  if resp.code == Http204 or resp.body.strip() == "":
    return newJNull()
  if resp.code.int >= 400:
    raise newException(IOError, &"HTTP {resp.code}: {resp.body}")
  parseJson(resp.body)

proc initialize(c: var McpClient) =
  ## Perform the standard MCP initialize handshake before calling tools.
  discard c.rpc("initialize", %*{
    "protocolVersion": "2025-06-18",
    "capabilities": {},
    "clientInfo": {"name": "wayfolk-remote", "version": "1.0.0"}
  })
  discard c.rpc("notifications/initialized", newJObject(), notification = true)

proc callTool(c: var McpClient, name: string, arguments: JsonNode = newJObject()): JsonNode =
  ## Invoke an MCP tool via tools/call and return its parsed JSON payload.
  let env = c.rpc("tools/call", %*{"name": name, "arguments": arguments})
  if env.hasKey("error"):
    return %*{"ok": false, "error": env["error"]}
  let res = env{"result"}
  if res != nil and res.kind == JObject:
    if res.hasKey("structuredContent") and res["structuredContent"].kind != JNull:
      return res["structuredContent"]
    if res.hasKey("content") and res["content"].kind == JArray and res["content"].len > 0:
      let text = res["content"][0]{"text"}.getStr()
      try: return parseJson(text)
      except CatchableError: return %*{"ok": not res{"isError"}.getBool(false), "text": text}
  %*{"ok": false, "error": "empty MCP tool result"}

proc buildTools(): seq[FunctionTool] =
  ## Build the Responses API tool schema for the autonomous off-server LLM loop.
  let actionTool = functionTool(
    "game_action",
    "Start or queue a survival gameplay action on the remote Minecraft bot.",
    [
      ("action", ArgumentSchema(`type`: "string", `enum`: some(RemoteActions), description: some("Survival action to perform."))),
      ("item", ArgumentSchema(`type`: "string", description: some("Item or resource ID (e.g. iron_ore, oak_planks, torch)."))),
      ("count", integerArgument(1, 64)),
      ("building", ArgumentSchema(`type`: "string", description: some("house, crafting_building, storage_building, enchanting_building, nether_portal, or pasture."))),
      ("name", ArgumentSchema(`type`: "string", description: some("Player name, animal species, villager trade item, or log species."))),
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
  let docsTool = functionTool(
    "read_docs",
    "Read official Wayfolk & Minecraft 1.20.1 docs (lua-api, remote-actions, enchanting, mobs-and-combat, nether-portals) or search by keyword.",
    [
      ("topic", ArgumentSchema(`type`: "string", description: some("Doc topic (e.g. lua-api, enchanting, mobs-and-combat) or empty to list all."))),
      ("query", ArgumentSchema(`type`: "string", description: some("Optional keyword search across all bundled docs.")))
    ],
    []
  )
  let luaTool = functionTool(
    "run_lua",
    "Evaluate a Lua snippet against the bot.* sandbox (returned tables serialize as JSON). Call read_docs(topic='lua-api') first if unsure of signatures.",
    [
      ("code", ArgumentSchema(`type`: "string", description: some("Lua code snippet."))),
      ("replace", ArgumentSchema(`type`: "boolean", description: some("If true, replace policy.lua.")))
    ],
    ["code"]
  )
  @[actionTool, chestTool, docsTool, luaTool]

proc handleMessage(c: var McpClient, api: OpenAiApi, model: string, state: JsonNode, msg: JsonNode) =
  ## Process one inbound player message via openai_leap and dispatch resulting MCP tool calls.
  let sender = msg{"sender"}.getStr("player")
  let recipient = msg{"recipient"}.getStr()
  let text = msg{"text"}.getStr()
  let botName = state{"bot"}.getStr(c.botLabel)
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
    &"You are {botName}, a survival Minecraft teammate talking to {sender}. " &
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
            toolResult = $c.callTool("check_chests", %*{"item": args{"item"}.getStr("")})
          elif fnName == "read_docs":
            toolResult = $c.callTool("read_docs", args)
          elif fnName == "run_lua":
            toolResult = $c.callTool("run_lua", args)
          elif fnName == "game_action":
            let act = args{"action"}.getStr()
            if act == "cancel_all":
              toolResult = $c.callTool("cancel_all", newJObject())
            else:
              var payload = copy(args)
              payload["recipient"] = %recipient
              if act in ["come", "follow"] and not payload.hasKey("player") and not payload.hasKey("name"):
                payload["player"] = %sender
              let shouldQueue = busy or startedAny
              let res = c.callTool(if shouldQueue: "queue_action" else: "run_action", payload)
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
    discard c.callTool("say", %*{"text": finalReply.strip(), "recipient": recipient})

proc runServe(c: var McpClient) =
  ## Run the autonomous off-server companion loop polling MCP get_state and calling Switchyard.
  let baseUrl = llmBaseUrl()
  let model = llmModel()
  let apiKey = getEnv("WAYFOLK_LLM_API_KEY", "unused")
  let api = newOpenAiApi(baseUrl = baseUrl, apiKey = if apiKey != "": apiKey else: "unused")
  defer: api.close()

  c.initialize()
  echo &"Starting wayfolk-remote MCP autonomous loop at {c.mcpUrl} (model={model}, llm={baseUrl})"
  stdout.flushFile()
  var lastMsgId = 0'i64
  var wasActive = false
  var lastTaskMsg = ""

  try:
    let initState = c.callTool("get_state", %*{"after": 0})
    lastMsgId = initState{"lastMessageId"}.getBiggestInt(0)
  except CatchableError as e:
    stderr.writeLine("Initial MCP get_state failed: " & e.msg)

  while true:
    try:
      let state = c.callTool("get_state", %*{"after": lastMsgId})
      if not state{"ok"}.getBool(false):
        sleep(1000)
        continue
      lastMsgId = max(lastMsgId, state{"lastMessageId"}.getBiggestInt(lastMsgId))
      let runtime = state{"runtime"}
      let isActive = runtime != nil and runtime{"active"}.getBool(false)
      let taskMsg = if runtime != nil: runtime{"message"}.getStr() else: ""
      if wasActive and not isActive and taskMsg != "" and taskMsg != lastTaskMsg:
        lastTaskMsg = taskMsg
        discard c.callTool("say", %*{"text": taskMsg})
      wasActive = isActive

      # Survival reflex parity: recover dropped gear or defend against close hostiles when idle.
      let surv = state{"survival"}
      if not isActive and surv != nil and surv.kind == JObject:
        if surv.hasKey("lastDeath") and surv["lastDeath"].kind == JObject:
          discard c.callTool("run_action", %*{"action": "recover_death"})
        elif surv.hasKey("hostiles") and surv["hostiles"].kind == JArray:
          for h in surv["hostiles"]:
            let trig = if h{"type"}.getStr() == "creeper": 10.0 else: 7.5
            if h{"attackable"}.getBool(false) and h{"distance"}.getFloat(99.0) <= trig:
              discard c.callTool("run_action", %*{"action": "defend"})
              break

      # Handle any new inbound player chat messages.
      if state.hasKey("messages") and state["messages"].kind == JArray:
        for msg in state["messages"]:
          handleMessage(c, api, model, state, msg)
    except CatchableError as e:
      stderr.writeLine("wayfolk-remote MCP poll error: " & e.msg)
    sleep(800)

proc main() =
  var
    rawUrl = getEnv("WAYFOLK_REMOTE_URL", "http://127.0.0.1:25596/mcp")
    token = getEnv("WAYFOLK_REMOTE_TOKEN", "")
    botLabel = getEnv("WAYFOLK_REMOTE_BOT", "RemoteBot")
    args: seq[string]

  for p in commandLineParams():
    if p.startsWith("--url="): rawUrl = p[6..^1]
    elif p.startsWith("--token="): token = p[8..^1]
    elif p.startsWith("--bot="): botLabel = p[6..^1]
    elif p in ["-h", "--help"]:
      echo Usage
      quit 0
    else:
      args.add p

  if args.len == 0:
    echo Usage
    quit 1
  if token == "":
    quit "Missing Bearer token: pass --token=... or set WAYFOLK_REMOTE_TOKEN."

  var client = McpClient(mcpUrl: normalizeMcpUrl(rawUrl), token: token, botLabel: botLabel)
  let cmd = args[0].toLowerAscii()
  if cmd == "serve":
    runServe(client)
    return

  client.initialize()
  case cmd
  of "tools":
    echo client.rpc("tools/list", newJObject()).pretty()
  of "state":
    let after = if args.len >= 2: parseBiggestInt(args[1]) else: 0'i64
    echo client.callTool("get_state", %*{"after": after}).pretty()
  of "chests":
    let item = if args.len >= 2: args[1] else: ""
    echo client.callTool("check_chests", %*{"item": item}).pretty()
  of "say":
    if args.len < 2: quit "Specify message text."
    echo client.callTool("say", %*{"text": args[1..^1].join(" ")}).pretty()
  of "memory":
    if args.len == 1:
      echo client.callTool("get_memory", newJObject()).pretty()
    elif args.len >= 3:
      let val = (try: parseJson(args[2]) except CatchableError: %args[2])
      echo client.callTool("set_memory", %*{"key": args[1], "value": val}).pretty()
    else:
      quit "Usage: memory [key jsonValue]"
  of "action":
    if args.len < 2: quit "Provide JSON action payload."
    echo client.callTool("run_action", parseJson(args[1])).pretty()
  of "queue":
    if args.len < 2: quit "Provide JSON action payload."
    echo client.callTool("queue_action", parseJson(args[1])).pretty()
  of "cancel":
    echo client.callTool("cancel_all", newJObject()).pretty()
  of "harvest":
    let count = if args.len >= 2: parseInt(args[1]) else: 8
    let species = if args.len >= 3: args[2] else: ""
    echo client.callTool("run_action", %*{"action": "harvest_trees", "count": count, "species": species}).pretty()
  of "build":
    if args.len < 2: quit "Specify building kind."
    var payload = %*{"action": "build_building", "building": args[1]}
    if args.len >= 5:
      payload["x"] = %parseInt(args[2])
      payload["y"] = %parseInt(args[3])
      payload["z"] = %parseInt(args[4])
    echo client.callTool("run_action", payload).pretty()
  of "craft":
    if args.len < 2: quit "Specify item."
    let count = if args.len >= 3: parseInt(args[2]) else: 1
    echo client.callTool("run_action", %*{"action": "craft_item", "item": args[1], "count": count}).pretty()
  of "mine":
    if args.len < 2: quit "Specify resource."
    let count = if args.len >= 3: parseInt(args[2]) else: 16
    echo client.callTool("run_action", %*{"action": "mine_resource", "item": args[1], "count": count}).pretty()
  of "farm":
    echo client.callTool("run_action", %*{"action": "tend_crops"}).pretty()
  of "smelt":
    if args.len < 2: quit "Specify item."
    let count = if args.len >= 3: parseInt(args[2]) else: 8
    echo client.callTool("run_action", %*{"action": "smelt_item", "item": args[1], "count": count}).pretty()
  of "enchant":
    let target = if args.len >= 2: args[1] else: "gear"
    echo client.callTool("run_action", %*{"action": "enchant_gear", "item": target}).pretty()
  of "nether":
    echo client.callTool("run_action", %*{"action": "visit_nether"}).pretty()
  of "breed":
    let species = if args.len >= 2: args[1] else: ""
    echo client.callTool("run_action", %*{"action": "breed_animals", "species": species}).pretty()
  of "road":
    if args.len < 3: quit "Specify destination x2 z2."
    echo client.callTool("run_action", %*{"action": "build_road", "x2": parseInt(args[1]), "z2": parseInt(args[2])}).pretty()
  of "upkeep":
    echo client.callTool("run_action", %*{"action": "base_upkeep"}).pretty()
  of "trade":
    let item = if args.len >= 2: args[1] else: ""
    let count = if args.len >= 3: parseInt(args[2]) else: 1
    echo client.callTool("run_action", %*{"action": "trade_villager", "item": item, "count": count}).pretty()
  of "fish":
    let count = if args.len >= 2: parseInt(args[1]) else: 3
    echo client.callTool("run_action", %*{"action": "go_fishing", "count": count}).pretty()
  of "boat":
    if args.len < 3: quit "Specify destination x z."
    echo client.callTool("run_action", %*{"action": "sail_boat", "x": parseFloat(args[1]), "z": parseFloat(args[2])}).pretty()
  of "defend":
    echo client.callTool("run_action", %*{"action": "defend"}).pretty()
  of "recover":
    echo client.callTool("run_action", %*{"action": "recover_death"}).pretty()
  of "sleep":
    echo client.callTool("run_action", %*{"action": "sleep_bed"}).pretty()
  of "docs":
    if args.len >= 2:
      echo client.callTool("read_docs", %*{"topic": args[1]}).pretty()
    else:
      echo client.callTool("read_docs", newJObject()).pretty()
  of "lua":
    if args.len < 2: quit "Provide Lua code."
    echo client.callTool("run_lua", %*{"code": args[1], "replace": false}).pretty()
  of "policy":
    if args.len < 2: quit "Provide a Lua policy path."
    echo client.callTool("run_lua", %*{"code": readFile(args[1]), "replace": true}).pretty()
  else:
    echo Usage
    quit 1

when isMainModule:
  main()
