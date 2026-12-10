## Remote Bot MCP server built on mcport/mcp_core (Streamable HTTP JSON-RPC 2.0).
## Exposes full companion parity over standard MCP tools (`get_state`, `check_chests`,
## `run_action`, `queue_action`, `cancel_all`, `say`, `get_memory`, `set_memory`,
## `run_lua`, `read_docs`) plus MCP documentation resources (`wayfolk://docs/<topic>`),
## so any MCP client (Claude Code, Codex, Hermes/OpenClaw, Antigravity, Switchyard
## harnesses, or wayfolk-remote) can drive a remote Wayfolk bot natively.

import
  std/[json, options, strutils],
  jsony,
  mcport/mcp_core,
  minecraftfacts, policy, tool_schema

const
  RemoteLlmsTxt* = staticRead("voice/web/llms.txt")

  RemoteMcpInstructions* =
    "Wayfolk Remote Bot MCP server. You are controlling an authenticated Minecraft survival bot " &
    "running the unified Nim/Lua survival engine. Call get_state to read position, vitals, inventory, " &
    "survival/hostiles, runtime task/queue status, and incoming player chat (pass 'after' with the " &
    "previous lastMessageId cursor to read only new messages). Call check_chests before answering " &
    "storage questions (ordinary chests work without permissions). Use run_action or queue_action " &
    "for survival skills and say to reply in chat. Before writing Lua (`run_lua`) or replacing " &
    "policy.lua, call read_docs with topic='lua-api' for exact bot.* signatures, sandbox globals " &
    "(me, inventory, blocks, memory), and policy.lua callbacks. Call read_docs (with topic or query) " &
    "for official server Minecraft guides (enchanting, mobs-and-combat, nether-portals, remote-actions, etc.)."

  RemoteActionEnum* = @[
    "harvest_trees", "build_building", "build_near", "demolish", "craft_item",
    "smelt_item", "mine_resource", "tend_crops", "enchant_gear", "light_portal",
    "visit_nether", "scout_nether", "barter_piglins", "hunt_blazes", "hunt_endermen",
    "open_end_portal", "breed_animals", "herd_animals", "build_road", "village_road", "tidy_base", "build_farm",
    "base_upkeep", "trade_villager", "go_fishing", "sail_boat", "defend", "eat_food",
    "upgrade_netherite", "join_party", "leave_party", "party_point", "extinguish", "light_base", "recover_death", "sleep_bed", "goto", "come", "follow", "stop", "mine",
    "place", "chest_put", "chest_take"
  ]

proc toolResultFromJson(wire: string): ToolResult =
  ## Wrap a JSON payload string into an MCP ToolResult with structuredContent and isError flag.
  var parsed: JsonNode
  var isErr = false
  try:
    parsed = parseJson(wire)
    if parsed.kind == JObject and parsed.hasKey("ok") and parsed["ok"].kind == JBool:
      isErr = not parsed["ok"].getBool()
  except CatchableError:
    parsed = %*{"ok": false, "error": wire}
    isErr = true
  ToolResult(
    content: @[ToolContent(kind: tctText, textContent: TextContent(`type`: "text", text: wire))],
    structuredContent: some(parsed),
    isError: isErr
  )

proc docsIndexJson(): JsonNode =
  ## Build a compact JSON index of all bundled reference and knowledge documents.
  var topics = newJArray()
  for doc in bundledDocs():
    topics.add(%*{
      "topic": doc.name,
      "uri": "wayfolk://docs/" & doc.name,
      "path": doc.path,
      "title": doc.title,
      "bytes": doc.content.len
    })
  %*{"ok": true, "topics": topics}

proc handleReadDocs(args: JsonNode): string =
  ## Serve full bundled docs by topic, search sections by query, or list all topics.
  let topic = args{"topic"}.getStr("").strip()
  let query = args{"query"}.getStr("").strip()
  if topic != "" and topic.toLowerAscii() != "index" and topic.toLowerAscii() != "list":
    let found = readBundledDoc(topic)
    if found.isSome:
      let d = found.get()
      return $(%*{
        "ok": true,
        "topic": d.name,
        "uri": "wayfolk://docs/" & d.name,
        "path": d.path,
        "title": d.title,
        "content": d.content
      })
    var available: seq[string]
    for d in bundledDocs(): available.add d.name
    return $(%*{
      "ok": false,
      "error": "unknown doc topic: " & topic,
      "available_topics": available
    })
  if query != "":
    let refResult = parseJson(toJson(lookupMinecraftFact(query)))
    var available: seq[string]
    for d in bundledDocs(): available.add d.name
    refResult["available_topics"] = %available
    return $refResult
  $docsIndexJson()

proc readDocResource(reqUri: string): ResourceContent {.gcsafe.} =
  ## Resolve `wayfolk://docs/<topic>` to its exact embedded Markdown document.
  const Prefix = "wayfolk://docs/"
  let topic = if reqUri.startsWith(Prefix): reqUri[Prefix.len .. ^1] else: reqUri
  let found = readBundledDoc(topic)
  if found.isSome:
    ResourceContent(isText: true, text: found.get().content)
  else:
    ResourceContent(isText: true, text: "unknown doc resource: " & reqUri)

proc buildRemoteMcpServer(botName, lease, hostData: string): McpServer =
  ## Build an mcport McpServer instance scoped to one authenticated remote bot.
  result = newMcpServer("Wayfolk Remote Bot", "1.0.0")
  result.toolsOnly = false

  # Register all embedded knowledge and API docs as MCP resources (`wayfolk://docs/<topic>`).
  for doc in bundledDocs():
    let uri = "wayfolk://docs/" & doc.name
    result.registerResource(
      McpResource(
        uri: uri,
        name: some(doc.name),
        title: some(doc.title),
        description: some("Official Wayfolk documentation (" & doc.path & ")"),
        mimeType: some("text/markdown"),
        size: some(doc.content.len)
      ),
      readDocResource
    )

  let
    actionArg = ArgumentSchema(`type`: "string", `enum`: some(RemoteActionEnum),
      description: some("Survival skill or primitive action to start."))

  proc reg(srv: McpServer, name, desc: string, schema: JsonNode,
      handler: proc(args: JsonNode): string) =
    srv.registerRichTool(
      McpTool(name: name, description: desc, inputSchema: schema),
      proc(arguments: JsonNode): ToolResult {.gcsafe.} =
        {.cast(gcsafe).}:
          var wire: string
          try:
            let safeArgs = if arguments.isNil or arguments.kind == JNull: newJObject() else: arguments
            if safeArgs.kind != JObject:
              wire = $(%*{"ok": false, "error": "tool arguments must be a JSON object"})
            else:
              wire = handler(safeArgs)
          except CatchableError as e:
            wire = $(%*{"ok": false, "error": e.msg})
          result = toolResultFromJson(wire)
    )

  # 1. get_state
  let stateSchema = parseJson(toJson(objectArgument([
    ("after", ArgumentSchema(`type`: "integer", description: some("Return only chat messages with id > after (default 0).")))
  ], [])))
  result.reg("get_state",
    "Read full bot state: position, vitals, inventory, survival/hostiles/time, active Nim task/queue/jobs, and chat inbox.",
    stateSchema,
    proc(args: JsonNode): string =
      if hostData != "": hostData
      else: policy.remoteControl(botName, lease, "status", "", "")
  )

  # 2. check_chests
  let chestsSchema = parseJson(toJson(objectArgument([
    ("item", ArgumentSchema(`type`: "string", description: some("Optional Minecraft item ID or category filter (e.g. iron_ingot, logs, food), or empty for all.")))
  ], [])))
  result.reg("check_chests",
    "Count items and labeled locations across ordinary loaded chests without opening or modifying them.",
    chestsSchema,
    proc(args: JsonNode): string =
      if hostData != "": hostData
      else: $(%*{"ok": false, "error": "chest observation unavailable"})
  )

  # 3. run_action
  let actionProps = %*{
    "type": "object",
    "properties": {
      "action": parseJson(toJson(actionArg)),
      "item": {"type": "string", "description": "Item or resource ID for craft_item, smelt_item, mine_resource, enchant_gear, trade_villager, place, chest_put, chest_take."},
      "count": {"type": "integer", "description": "Quantity for harvest_trees, mine_resource, craft_item, smelt_item, trade_villager, go_fishing, chest_put, chest_take."},
      "building": {"type": "string", "description": "Building kind for build_building/build_near: house, crafting_building, storage_building, enchanting_building, nether_portal, or pasture."},
      "name": {"type": "string", "description": "Optional player, species, or trade item alias."},
      "species": {"type": "string", "description": "Log species for harvest_trees or animal species (cow, sheep, chicken) for breed_animals/herd_animals."},
      "player": {"type": "string", "description": "Target player name for come, follow, or build_building anchor."},
      "deliver_to": {"type": "string", "description": "Player name to deliver crafted/enchanted items to."},
      "chest": {"type": "string", "description": "Optional chest label hint for harvest_trees."},
      "recipient": {"type": "string", "description": "Optional player UUID for private completion reply."},
      "x": {"type": "number", "description": "Target X coordinate (goto, build_building, build_near, build_farm, build_road dest, herd_animals, light_portal, sail_boat, mine, place, chest_put/take)."},
      "y": {"type": "number", "description": "Target Y coordinate."},
      "z": {"type": "number", "description": "Target Z coordinate."},
      "x1": {"type": "integer", "description": "Start/min X for build_road or demolish."},
      "y1": {"type": "integer", "description": "Min Y for demolish."},
      "z1": {"type": "integer", "description": "Start/min Z for build_road or demolish."},
      "x2": {"type": "integer", "description": "End/max X for build_road or demolish."},
      "y2": {"type": "integer", "description": "Max Y for demolish."},
      "z2": {"type": "integer", "description": "End/max Z for build_road or demolish."},
      "radius": {"type": "number", "description": "Arrival radius in blocks for goto (default 1.5)."}
    },
    "required": ["action"],
    "additionalProperties": true
  }
  result.reg("run_action",
    "Immediately start a unified Nim survival skill or primitive action. Call read_docs(topic='remote-actions') for exact per-action arguments.",
    actionProps,
    proc(args: JsonNode): string =
      let recipient = args{"recipient"}.getStr("")
      policy.remoteControl(botName, lease, "action", recipient, $args)
  )

  # 4. queue_action
  var queueProps = copy(actionProps)
  queueProps["properties"]["summary"] = %*{"type": "string", "description": "Short human-readable summary of the queued step."}
  result.reg("queue_action",
    "Append a multi-step survival action onto the bot's persistent SQLite FIFO queue.",
    queueProps,
    proc(args: JsonNode): string =
      policy.remoteControl(botName, lease, "queue", "", $args)
  )

  # 5. cancel_all
  let emptySchema = parseJson(toJson(objectArgument([], [])))
  result.reg("cancel_all",
    "Stop the active task, clear all queued tasks, and cancel background async jobs.",
    emptySchema,
    proc(args: JsonNode): string =
      policy.remoteControl(botName, lease, "cancel", "", "")
  )

  # 6. say
  let saySchema = parseJson(toJson(objectArgument([
    ("text", ArgumentSchema(`type`: "string", description: some("Natural chat message to send in Minecraft (1..4096 bytes)."))),
    ("recipient", ArgumentSchema(`type`: "string", description: some("Optional player UUID for private reply; omit for public chat.")))
  ], ["text"])))
  result.reg("say",
    "Send a public or private (UUID-targeted) chat message from this remote bot.",
    saySchema,
    proc(args: JsonNode): string =
      let recipient = args{"recipient"}.getStr("")
      policy.remoteControl(botName, lease, "say", recipient, $args)
  )

  # 7. get_memory
  result.reg("get_memory",
    "Read the bot's persistent JSON memory key-value store.",
    emptySchema,
    proc(args: JsonNode): string =
      policy.remoteControl(botName, lease, "memory", "", "")
  )

  # 8. set_memory
  let memSetSchema = %*{
    "type": "object",
    "properties": {
      "key": {"type": "string", "description": "Memory key to write (non-reserved)."},
      "value": {"description": "Any JSON value to persist under key."},
      "delete": {"type": "string", "description": "Memory key to delete instead of writing."}
    },
    "additionalProperties": false
  }
  result.reg("set_memory",
    "Store or delete a key in the bot's persistent JSON memory.",
    memSetSchema,
    proc(args: JsonNode): string =
      policy.remoteControl(botName, lease, "memory", "", $args)
  )

  # 9. run_lua
  let luaSchema = parseJson(toJson(objectArgument([
    ("code", ArgumentSchema(`type`: "string", description: some("Lua snippet (or full policy.lua when replace=true). Returned Lua tables are auto-serialized as JSON."))),
    ("replace", ArgumentSchema(`type`: "boolean", description: some("If true, hot-replace the bot's reflexive Lua policy.")))
  ], ["code"])))
  result.reg("run_lua",
    "Evaluate a Lua snippet against the bot.* sandbox (returned tables serialize as JSON) or hot-replace policy.lua. Call read_docs(topic='lua-api') first for exact bot.* signatures, globals (me, inventory, blocks, memory), and policy.lua callbacks.",
    luaSchema,
    proc(args: JsonNode): string =
      let code = args{"code"}.getStr("")
      let replace = args{"replace"}.getBool(false)
      if replace:
        let err = policy.setPolicy(botName, code)
        if err == "": $(%*{"ok": true})
        else: $(%*{"ok": false, "error": err})
      else:
        let res = policy.evalLua(botName, code)
        $(%*{"ok": not res.startsWith("error:"), "result": res})
  )

  # 10. read_docs
  let docsSchema = parseJson(toJson(objectArgument([
    ("topic", ArgumentSchema(`type`: "string", description: some("Exact doc topic to read in full (e.g. 'lua-api', 'remote-actions', 'enchanting', 'mobs-and-combat', 'nether-portals', 'playing-minecraft', 'biomes', 'aiming-and-moving-in-3d', or 'index' to list all)."))),
    ("query", ArgumentSchema(`type`: "string", description: some("Search term across all bundled Minecraft & Wayfolk knowledgebase sections (e.g. 'enchanting bookshelves', 'place_block', 'creeper').")))
  ], [])))
  result.reg("read_docs",
    "Read official bundled Wayfolk & Minecraft 1.20.1 docs (Lua API signatures, sandbox globals, policy.lua callbacks, remote action schemas, enchanting, mobs/combat, nether portals). Call with {} to list all topics, topic='lua-api' for the full Lua reference, or query='...' to search.",
    docsSchema,
    handleReadDocs
  )

proc handleRemoteMcp*(botName, lease, body, hostData: string): string =
  ## Process one MCP Streamable HTTP JSON-RPC 2.0 request via mcport/mcp_core.
  ## Returns empty string for notifications (HTTP 204), or serialized JSON-RPC response (HTTP 200).
  let parsed = fromJson(body, RpcRequest)
  let srv = buildRemoteMcpServer(botName, lease, hostData)
  let response = srv.handleRequest(body)
  if response.isError:
    return $(%response.error)
  if parsed.id.isNil:
    return ""
  var node = %response.response
  if parsed.`method` == "initialize" and node.hasKey("result") and node["result"].kind == JObject:
    node["result"]["instructions"] = %RemoteMcpInstructions
  $node
