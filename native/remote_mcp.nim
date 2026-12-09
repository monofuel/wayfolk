## Remote Bot MCP server built on mcport/mcp_core (Streamable HTTP JSON-RPC 2.0).
## Exposes full companion parity over standard MCP tools (`get_state`, `check_chests`,
## `run_action`, `queue_action`, `cancel_all`, `say`, `get_memory`, `set_memory`, `run_lua`)
## so any MCP client (Claude Code, Codex, Hermes/OpenClaw, Antigravity, or wayfolk-remote)
## can drive a remote Wayfolk bot natively.

import
  std/[json, options, strutils],
  jsony,
  mcport/mcp_core,
  policy, tool_schema

const
  RemoteLlmsTxt* = staticRead("voice/web/llms.txt")

  RemoteMcpInstructions* =
    "Wayfolk Remote Bot MCP server. You are controlling an authenticated Minecraft survival bot " &
    "running the unified Nim/Lua survival engine. Call get_state to read position, vitals, inventory, " &
    "survival/hostiles, runtime task/queue status, and incoming player chat (pass 'after' with the " &
    "previous lastMessageId cursor to read only new messages). Call check_chests before answering " &
    "storage questions (ordinary chests work without permissions). Use run_action or queue_action " &
    "for survival skills (harvest_trees, build_building, craft_item, smelt_item, mine_resource, " &
    "tend_crops, enchant_gear, visit_nether, breed_animals, herd_animals, build_road, build_farm, " &
    "base_upkeep, trade_villager, go_fishing, sail_boat, defend, recover_death, sleep_bed, goto, " &
    "come, follow, stop), and use say to reply naturally in Minecraft chat."

  RemoteActionEnum* = @[
    "harvest_trees", "build_building", "build_near", "demolish", "craft_item",
    "smelt_item", "mine_resource", "tend_crops", "enchant_gear", "visit_nether",
    "breed_animals", "herd_animals", "build_road", "build_farm", "base_upkeep",
    "trade_villager", "go_fishing", "sail_boat", "defend", "recover_death",
    "sleep_bed", "goto", "come", "follow", "stop", "mine", "place",
    "chest_put", "chest_take"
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

proc buildRemoteMcpServer(botName, lease, hostData: string): McpServer =
  ## Build an mcport McpServer instance scoped to one authenticated remote bot.
  result = newMcpServer("Wayfolk Remote Bot", "1.0.0")
  result.toolsOnly = true

  let
    strArg = ArgumentSchema(`type`: "string")
    intArg = ArgumentSchema(`type`: "integer")
    numArg = ArgumentSchema(`type`: "number")
    boolArg = ArgumentSchema(`type`: "boolean")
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
      "item": parseJson(toJson(strArg)),
      "count": parseJson(toJson(intArg)),
      "building": parseJson(toJson(strArg)),
      "name": parseJson(toJson(strArg)),
      "species": parseJson(toJson(strArg)),
      "player": parseJson(toJson(strArg)),
      "deliver_to": parseJson(toJson(strArg)),
      "chest": parseJson(toJson(strArg)),
      "recipient": parseJson(toJson(strArg)),
      "x": parseJson(toJson(numArg)),
      "y": parseJson(toJson(numArg)),
      "z": parseJson(toJson(numArg)),
      "x1": parseJson(toJson(intArg)),
      "y1": parseJson(toJson(intArg)),
      "z1": parseJson(toJson(intArg)),
      "x2": parseJson(toJson(intArg)),
      "y2": parseJson(toJson(intArg)),
      "z2": parseJson(toJson(intArg)),
      "radius": parseJson(toJson(numArg))
    },
    "required": ["action"],
    "additionalProperties": true
  }
  result.reg("run_action",
    "Immediately start a unified Nim survival skill or primitive action on this bot.",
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
    ("code", ArgumentSchema(`type`: "string", description: some("Lua snippet (or full policy.lua when replace=true)."))),
    ("replace", ArgumentSchema(`type`: "boolean", description: some("If true, hot-replace the bot's reflexive Lua policy.")))
  ], ["code"])))
  result.reg("run_lua",
    "Evaluate a Lua snippet against the bot.* sandbox or hot-replace the bot's reflexive Lua policy.",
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
