## Replay a terrain read and an incomplete recovery response through the real worker.

import
  std/[json, monotimes, net, options, os, strutils, tables, tempfiles, times],
  chattools, folks, game_actions,
  observations/[block_map, outcomes]

var fixturePort: Channel[int]

block separateIdleDesign:
  let offered = {"build_design": "Build a structure", "walk_to": "Walk", "sail_boat": "Sail"}.toOrderedTable
  let design = validateIdleAction("build_design",
    """{"name":"shelter","x":-2,"y":64,"z":-12,"design":{"palette":[{"symbol":"S","item":"stone"}],"layers":[["SS","SS"],["S.",".S"]]}}""",
    offered, 0)
  doAssert design.choice == "build_design" and design.arguments.x.get() == -2
  doAssert design.arguments.design.get().layers == @["SS/SS","S./.S"]
  doAssert validateIdleAction("game_action", """{"action":"sail_boat","x":12,"z":-5}""", offered, 0).choice == "sail_boat"
  try:
    discard validateIdleAction("game_action", """{"action":"walk_to","x":1,"y":70,"z":2,"design":{}}""", offered, 0)
    doAssert false, "walking must never swallow a blueprint"
  except ValueError: discard

block buildDesignRejectionsNameOffenders:
  # #169: build_design range and palette failures must name actual counts and the offending entry.
  let offered = {"build_design": "Build a structure"}.toOrderedTable
  try:
    discard validateIdleAction("build_design",
      """{"name":"shelter","design":{"palette":[],"layers":[["SS"]]}}""", offered, 0)
    doAssert false, "empty palette must be rejected"
  except ValueError as e:
    doAssert "a design needs 1 to 12 palette entries and 1 to 10 layers" in e.msg,
      "range rejection must keep the exact prefix: " & e.msg
    doAssert "got 0 palette entries and 1 layers" in e.msg,
      "range rejection must name the actual counts: " & e.msg
  try:
    discard validateIdleAction("build_design",
      """{"name":"shelter","design":{"palette":[{"symbol":"S","item":"stone"},{"symbol":"S","item":"cobblestone"}],"layers":[["SS"]]}}""", offered, 0)
    doAssert false, "duplicate symbol must be rejected"
  except ValueError as e:
    doAssert "palette entries need unique uppercase symbols and exact item IDs" in e.msg,
      "palette rejection must keep the exact prefix: " & e.msg
    doAssert "symbol 'S' duplicates an earlier palette entry" in e.msg,
      "palette rejection must name the duplicate symbol: " & e.msg
  try:
    discard validateIdleAction("build_design",
      """{"name":"shelter","design":{"palette":[{"symbol":"s","item":"stone"}],"layers":[["SS"]]}}""", offered, 0)
    doAssert false, "lowercase symbol must be rejected"
  except ValueError as e:
    doAssert "symbol 's' is not an uppercase letter" in e.msg,
      "palette rejection must name the bad symbol: " & e.msg
  try:
    discard validateIdleAction("build_design",
      """{"name":"shelter","design":{"palette":[{"symbol":"S","item":"stone block"}],"layers":[["SS"]]}}""", offered, 0)
    doAssert false, "invalid item ID must be rejected"
  except ValueError as e:
    doAssert "item 'stone block' is not an exact short item ID" in e.msg,
      "palette rejection must name the bad item: " & e.msg

block redundantAirPaletteEntryIsDropped:
  # #186: a redundant '.'=air palette entry must be filtered out before validation.
  let offered = {"build_design": "Build a structure"}.toOrderedTable
  let okDesign = validateIdleAction("build_design",
    """{"name":"shelter","design":{"palette":[{"symbol":".","item":"air"},{"symbol":"S","item":"stone"}],"layers":[["S."]]}}""", offered, 0)
  doAssert okDesign.choice == "build_design"
  doAssert okDesign.arguments.design.get().palette.len == 1,
    "redundant '.'=air entry must be dropped from decodedDesign.palette"
  try:
    discard validateIdleAction("build_design",
      """{"name":"shelter","design":{"palette":[{"symbol":".","item":"cobblestone"},{"symbol":"S","item":"stone"}],"layers":[["S."]]}}""", offered, 0)
    doAssert false, "'.'=cobblestone must still be rejected"
  except ValueError as e:
    doAssert "symbol '.' is not an uppercase letter" in e.msg, e.msg

block idleBuildCoordsAndSeedDrops:
  let offered = {"build_road": "Road", "place_sign": "Sign", "build_farm": "Farm",
    "build_building": "Building", "drop_item": "Drop", "tend_crops": "Crops"}.toOrderedTable
  doAssert validateIdleAction("game_action", """{"action":"build_road","x":10,"z":-4}""", offered, 0).choice == "build_road"
  doAssert validateIdleAction("game_action", """{"action":"place_sign","x":10,"y":64,"z":-4}""", offered, 0).choice == "place_sign"
  doAssert validateIdleAction("game_action", """{"action":"build_farm","x":10,"y":64,"z":-4}""", offered, 0).choice == "build_farm"
  doAssert validateIdleAction("game_action", """{"action":"build_building","x":10,"y":64,"z":-4}""", offered, 0).choice == "build_building"
  try:
    discard validateIdleAction("game_action", """{"action":"build_road","x":10}""", offered, 0)
    doAssert false, "build_road must require both X and Z"
  except ValueError: discard
  let tended = validateIdleAction("game_action", """{"action":"tend_crops","x":10,"y":64,"z":-4}""", offered, 0)
  doAssert tended.choice == "tend_crops" and tended.arguments.x.isNone and tended.arguments.y.isNone and tended.arguments.z.isNone
  doAssert validateIdleAction("game_action", """{"action":"drop_item","name":"wheat_seeds","count":64}""", offered, 0).choice == "drop_item"
  doAssert validateIdleAction("game_action", """{"action":"drop_item","name":"rotten_flesh","count":64}""", offered, 0).choice == "drop_item"
  try:
    discard validateIdleAction("game_action", """{"action":"drop_item","name":"diamond","count":64}""", offered, 0)
    doAssert false, "diamond drops must stay clamped to 16"
  except ValueError: discard
  try:
    discard validateIdleAction("game_action", """{"action":"drop_item","name":"wheat_seeds","count":65}""", offered, 0)
    doAssert false, "seed drops above 64 must be rejected"
  except ValueError: discard
  try:
    discard validateIdleAction("game_action", """{"action":"harvest_trees"}""", offered, 0)
    doAssert false, "unoffered action must be rejected"
  except ValueError as e:
    let msg = e.msg
    doAssert "the selected game action was not offered" in msg,
      "rejection must keep the exact prefix: " & msg
    doAssert "harvest_trees" in msg,
      "rejection must name the rejected action: " & msg
    doAssert "build_road" in msg and "drop_item" in msg,
      "rejection must list offered actions: " & msg
  try:
    discard validateIdleAction("game_action", """{"action":"build_design","name":"shelter"}""", offered, 0)
    doAssert false, "build_design must be rejected when not offered"
  except ValueError as e:
    let msg = e.msg
    doAssert "the selected game action was not offered" in msg,
      "rejection must keep the exact prefix: " & msg
    doAssert "build_design" in msg,
      "rejection must name the rejected action: " & msg
    doAssert "do NOT call build_design" in msg,
      "rejection must steer away from build_design when unoffered: " & msg
    doAssert "on cooldown" in msg,
      "rejection must explain the build_design cooldown: " & msg

block actionArgumentAliasesNormalize:
  # #214: LLM argument aliases fold into name before strict decoding.
  let offered = {"place_sign": "Sign", "place_block": "Block"}.toOrderedTable
  let signAct = validateIdleAction("game_action",
    """{"action":"place_sign","label":"Cave Opening","x":-5,"y":72,"z":4}""", offered, 0)
  doAssert signAct.choice == "place_sign" and signAct.arguments.name == "Cave Opening"
  let blockAct = validateIdleAction("game_action",
    """{"action":"place_block","item":"torch","x":-5,"y":72,"z":4}""", offered, 0)
  doAssert blockAct.choice == "place_block" and blockAct.arguments.name == "torch"
  try:
    discard validateIdleAction("game_action", """{"action":"place_sign","bogus":"x"}""", offered, 0)
    doAssert false, "unknown argument must be rejected"
  except ValueError as e:
    doAssert "unknown action argument: bogus" in e.msg, e.msg
    doAssert "valid fields:" in e.msg, e.msg

proc recoveryProvider() {.thread.} =
  ## Return a map call, a truncated action response, and a complete observed move.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  fixturePort.send(listener.getLocalAddr()[1].int)
  for round in 0..2:
    var client: Socket
    listener.accept(client)
    defer: client.close()
    doAssert client.recvLine(timeout = 3000).startsWith("POST /v1/responses ")
    var size = 0
    while true:
      let line = client.recvLine(timeout = 3000).strip()
      if line == "": break
      if line.toLowerAscii.startsWith("content-length:"):
        size = parseInt(line.split(':')[1].strip())
    let req = parseJson(client.recv(size, timeout = 3000))
    doAssert req["model"].getStr == "alternate-recovery-fixture"
    doAssert req["tool_choice"].getStr == "required"
    let tools = req["tools"]
    doAssert tools[0]["name"].getStr == "game_action"
    doAssert tools[0]["parameters"]["properties"].len == 4
    if round == 0:
      doAssert req["max_output_tokens"].getInt == 1536
      doAssert tools.len == 2 and tools[1]["name"].getStr == "inspect_block_map"
    else:
      doAssert req["max_output_tokens"].getInt == 4096
      doAssert req["reasoning"]["effort"].getStr == "low"
      doAssert tools.len == 1
      doAssert "surveyed alternate landing" in $req["input"]
    let contentType = if round == 1: "text/event-stream" else: "application/json"
    let response = case round
      of 0:
        $(%*{"status": "completed", "output": [{"type": "function_call",
          "name": "inspect_block_map", "call_id": "map", "arguments": """{"radius":5,"vertical":3}"""}]})
      of 1:
        "event: response.incomplete\ndata: " &
          """{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"}}}""" & "\n\n"
      else:
        $(%*{"status": "completed", "output": [{"type": "function_call",
          "name": "game_action", "call_id": "escape", "arguments": """{"action":"walk_to","x":-2,"y":58,"z":-340}"""}]})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: " & contentType & "\r\nConnection: close\r\nContent-Length: " &
      $response.len & "\r\n\r\n" & response)

proc waitFor(predicate: proc(): bool) =
  ## Bound the local worker test while servicing its real observation mailbox.
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while not predicate():
    doAssert getMonoTime() < deadline, "recovery provider fixture timed out"
    sleep(2)

proc main() =
  ## Verify the captured action preserves the coordinates from the observed exit.
  let scratch = createTempDir("wayfolk-recovery-model-", "")
  defer: removeDir(scratch)
  fixturePort.open()
  var fixture: Thread[void]
  createThread(fixture, recoveryProvider)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $fixturePort.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "alternate-recovery-fixture")
  delEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS")
  delEnv("WAYFOLK_LLM_REASONING")
  start(dumpDir = scratch)
  addFolk("Probe")
  var actions = OfferedActions(available: true)
  actions.descriptions["walk_to"] = "Walk to an observed dry landing"
  actions.descriptions["request_help"] = "Request help when no safe step remains"
  reply("Probe", "The signed return is obstructed.", "Recover safely", includeStatus = false,
    storageKey = "agent:recovery:1", captureAction = true, agentActions = actions)
  var
    reads = 0
    turns: seq[StorageTurn]
  waitFor(proc(): bool =
    for request in chattools.poll():
      inc reads
      doAssert request.read.kind == readBlockMapTool
      chattools.respond(request, ReadOutcome(kind: readBlockMap,
        blocks: BlockMap(ok: true, bot: (-1,57,-342), map: "surveyed alternate landing",
          walk_targets: @[(-2,58,-340)])))
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert reads == 1 and not turns[0].failed
  let selected = turns[0].selectedAction.get()
  doAssert selected.choice == "walk_to"
  doAssert (selected.arguments.x.get(), selected.arguments.y.get(), selected.arguments.z.get()) ==
    (-2, 58, -340)
  requestQuiescence()
  waitFor(proc(): bool = quiescent())
  requestStop()
  waitFor(proc(): bool = stopped())
  folks.shutdown()
  joinThread(fixture)
  fixturePort.close()

block idleArgumentRejectionsNameOffenders:
  # #224: idle action rejections must name the offending field, not a generic message.
  let offered = {"craft_item": "Craft"}.toOrderedTable
  try:
    discard validateIdleAction("game_action", """{"action":"craft_item","name":"torch","items":[{"item":"stone"}]}""", offered, 0)
    doAssert false, "items must be rejected for idle actions"
  except ValueError as e:
    doAssert "use name and count" in e.msg, "items rejection must name the field: " & e.msg
  try:
    discard validateIdleAction("game_action", """{"action":"craft_item","name":"torch","count":32}""", offered, 0)
    doAssert false, "count over 16 must be rejected"
  except ValueError as e:
    doAssert "between 1 and 16" in e.msg, "count rejection must name the range: " & e.msg
  try:
    discard validateIdleAction("game_action", """{"action":"craft_item","name":"torch","destination":"chest"}""", offered, 0)
    doAssert false, "destination must be rejected for idle actions"
  except ValueError as e:
    doAssert "omit destination" in e.msg, "destination rejection must name the field: " & e.msg

when isMainModule: main()
