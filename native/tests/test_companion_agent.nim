import
  std/[json, monotimes, net, os, strutils, tables, times],
  bridge, folks, game_actions, modelconfig, modelgate, policy

block:
  let offered = {"craft_items": "Craft the requested item."}.toOrderedTable()
  let parsed = validateAction("""{"action":"craft_items","name":"","structure":null,"items":[{"item": "crafting_table", "count": 1}]}""", offered, 16)
  doAssert parsed.arguments.items == @[RequestedItem(item: "crafting_table", count: 1)]

const ChatPrompt = staticRead("../prompts/conversation.md")
const Actor = "11111111-1111-4111-8111-111111111111"
var ports: Channel[int]
var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](wb[0].addr)
let actions = cast[Buffer](ab[0].addr)
var tick, reads: int
let scratch = getTempDir() / ("wayfolk-agent-test-" & $getCurrentProcessId())
let live = paramCount() == 1 and paramStr(1) == "--live"

proc fixture() {.thread.} =
  ## Serve the scripted model exchange on an ephemeral loopback port.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for round in 0..<20:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine().startsWith("POST /v1/responses ")
    var size = 0
    while true:
      let line = client.recvLine().strip
      if line == "": break
      if line.toLowerAscii.startsWith("content-length:"): size = parseInt(line.split(':')[1].strip)
    var body: string
    while body.len < size: body.add client.recv(size - body.len)
    let req = parseJson(body)
    var offered: seq[string]
    for tool in req["tools"]:
      let name = tool["name"].getStr
      offered.add name
      if round == 0:
        let parameters = tool["parameters"]
        doAssert parameters["type"].getStr == "object"
        doAssert not parameters["additionalProperties"].getBool
        let properties = parameters["properties"]
        case name
        of "game_action":
          doAssert parameters["required"] == %*["action"]
          doAssert "craft_items" in $properties["action"]["enum"]
          doAssert properties["items"] == %*{"type":"array", "maxItems":16, "items":{
            "type":"object", "additionalProperties":false, "required":["item", "count"],
            "properties":{"item":{"type":"string"},
              "count":{"type":"integer", "minimum":1, "maximum":64}}}}
          doAssert properties["structure"] == %*{"type":"object", "additionalProperties":false,
            "required":["shape", "width", "height", "depth"], "properties":{
              "shape":{"type":"string", "enum":["pyramid", "platform", "wall"]},
              "width":{"type":"integer", "minimum":1, "maximum":9},
              "height":{"type":"integer", "minimum":1, "maximum":5},
              "depth":{"type":"integer", "minimum":1, "maximum":9}}}
        of "lookup_recipe":
          doAssert parameters["required"] == %*["item", "include_layout"]
          doAssert properties["include_layout"]["type"].getStr == "boolean"
        of "remember_fact":
          doAssert parameters["required"] == %*["key", "value", "scope"]
          doAssert properties["scope"]["enum"] == %*["shared", "private"]
          doAssert properties["here"]["type"].getStr == "boolean"
        else: discard
    doAssert "inspect_chests" in offered and "inspect_storage" notin offered
    doAssert "game_action" in offered
    doAssert "remember_fact" in offered and "forget_fact" in offered
    let input = req["input"]
    let prompt = input[0]["content"][0]["text"].getStr
    doAssert input[0]["role"].getStr == "system"
    doAssert prompt == ChatPrompt
    for name in offered:
      doAssert name notin prompt
    doAssert input[1]["role"].getStr == "user"
    doAssert input[1]["content"][0]["text"].getStr.startsWith("Game-supplied conversation context: ")
    let last = input[^1]
    var output: JsonNode
    case round
    of 0, 2:
      doAssert last["content"][0]["text"].getStr == (if round == 0: "how are we doing on seeds?" else: "what kinds?")
      if round == 2:
        var priorCall = ""
        var priorResult, priorReply = false
        for entry in input:
          if entry{"type"}.getStr == "function_call" and entry{"name"}.getStr == "inspect_chests":
            priorCall = entry["call_id"].getStr
          if entry{"type"}.getStr == "function_call_output" and priorCall != "" and entry["call_id"].getStr == priorCall:
            let historical = parseJson(entry["output"].getStr)
            priorResult = historical["historical"].getBool and historical["result"]["counts"]["wheat_seeds"].getInt == 17
          if entry{"role"}.getStr == "assistant" and entry["content"][0]["text"].getStr == "We have 17 wheat seeds.":
            priorReply = priorResult
        doAssert priorCall != "" and priorResult and priorReply, "the follow-up lost the earlier tool call, result, or reply"
      output = %*[{"type":"function_call","name":"inspect_chests","call_id":"stock","arguments":"{\"item\":\"seeds\"}"}]
    of 1, 3:
      doAssert last["type"].getStr == "function_call_output"
      let receipt = parseJson(last["output"].getStr)
      doAssert receipt["ok"].getBool
      doAssert receipt["counts"] == (if round == 1: %*{"wheat_seeds":17} else: %*{"wheat_seeds":12,"pumpkin_seeds":5})
      let line = if round == 1: "We have 17 wheat seeds." else: "12 wheat seeds and 5 pumpkin seeds."
      output = %*[{"type":"message","content":[{"type":"output_text","text":line}]}]
    of 4:
      doAssert last["content"][0]["text"].getStr == "thanks!"
      doAssert req["tool_choice"].getStr == "auto"
      for entry in input:
        doAssert entry{"role"}.getStr != "assistant" or "pumpkin seeds" notin entry["content"][0]["text"].getStr
        doAssert entry{"type"}.getStr != "function_call_output", "private tool result leaked into public chat"
      output = %*[{"type":"message","content":[{"type":"output_text","text":"You're welcome!"}]}]
    of 5:
      doAssert last["content"][0]["text"].getStr == "Stay right where you are."
      output = %*[{"type":"function_call","name":"game_action","call_id":"stay","arguments":"{\"action\":\"stay\"}"}]
    of 6:
      doAssert req["tool_choice"].getStr == "none"
      doAssert parseJson(last["output"].getStr)["policy_reply"].getStr == "I'll wait right here."
      output = %*[{"type":"message","content":[{"type":"output_text","text":"I'll wait right here."}]}]
    of 7:
      doAssert last["content"][0]["text"].getStr == "What did I just ask?"
      var actionId = ""
      var receipt = false
      for entry in input:
        if entry{"type"}.getStr == "function_call" and entry{"name"}.getStr == "game_action":
          actionId = entry["call_id"].getStr
        if actionId != "" and entry{"type"}.getStr == "function_call_output" and entry["call_id"].getStr == actionId:
          receipt = parseJson(entry["output"].getStr)["result"]["policy_reply"].getStr == "I'll wait right here."
      doAssert receipt, "the action tool call did not retain the game's reply"
      output = %*[{"type":"message","content":[{"type":"output_text","text":"You asked me to stay right here."}]}]
    of 8:
      doAssert last["content"][0]["text"].getStr == "What height is good for diamonds?"
      output = %*[{"type":"function_call","name":"lookup_minecraft_fact","call_id":"ore",
        "arguments":"{\"query\":\"diamond ore height\"}"}]
    of 9:
      let receipt = parseJson(last["output"].getStr)
      doAssert receipt["ok"].getBool, $receipt
      output = %*[{"type":"message","content":[{"type":"output_text","text":"Diamond ore gets more common at lower elevations."}]}]
    of 10:
      doAssert last["content"][0]["text"].getStr == "What are you doing right now?"
      output = %*[{"type":"function_call","name":"inspect_self","call_id":"work","arguments":"{}"}]
    of 11:
      let receipt = parseJson(last["output"].getStr)
      doAssert receipt["ok"].getBool and receipt["mode"].getStr == "stay", $receipt
      output = %*[{"type":"message","content":[{"type":"output_text","text":"I'm staying put, like you asked."}]}]
    of 12:
      doAssert last["content"][0]["text"].getStr == "Can you remember that the meeting point is the west workshop door?"
      output = %*[{"type":"function_call","name":"remember_fact","call_id":"bad",
        "arguments":"{\"key\":\"meeting point\",\"value\":\"west workshop door\",\"scope\":\"invalid\"}"}]
    of 13:
      doAssert parseJson(last["output"].getStr)["error"].getStr == "invalid memory scope"
      output = %*[{"type":"function_call","name":"remember_fact","call_id":"corrected",
        "arguments":"{\"key\":\"meeting point\",\"value\":\"west workshop door\",\"scope\":\"private\"}"}]
    of 14:
      let receipt=parseJson(last["output"].getStr)
      doAssert receipt["durable"].getBool and receipt["value"].getStr=="west workshop door"
      output = %*[{"type":"message","content":[{"type":"output_text","text":"I saved the meeting point as the west workshop door."}]}]
    of 15:
      doAssert last["content"][0]["text"].getStr == "Could you make one of those?"
      output = %*[{"type":"function_call","name":"game_action","call_id":"clarify","arguments":"{\"action\":\"craft_items\"}"}]
    of 16:
      doAssert req["tool_choice"].getStr == "none"
      doAssert "which item should I craft?" in parseJson(last["output"].getStr)["policy_reply"].getStr
      output = %*[{"type":"message","content":[{"type":"output_text","text":"Which item should I craft?"}]}]
    of 17:
      doAssert last["content"][0]["text"].getStr == "Can you remember the place I meant?"
      output = %*[{"type":"message","content":[{"type":"output_text","text":"Which place should I remember?"}]}]
    of 18:
      doAssert last["content"][0]["text"].getStr == "Make 65 chests."
      output = %*[{"type":"function_call","name":"game_action","call_id":"invalid",
        "arguments":"{\"action\":\"craft_items\",\"items\":[{\"item\":\"chest\",\"count\":65}]}"}]
    else:
      doAssert req["tool_choice"].getStr == "none"
      doAssert parseJson(last["output"].getStr)["error"].getStr == "invalid item or quantity"
      output = %*[{"type":"message","content":[{"type":"output_text","text":"I couldn't accept that quantity."}]}]
    let response = $(%*{"output":output})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $response.len & "\r\n\r\n" & response)
    client.close()
  listener.close()

proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc tick
  world.write(HeaderTick, tick.int64)
  policy.tick(world, actions)
  while policy.pendingQueries() > 0:
    let q = policy.takeQuery()
    let answer = case q.kind
      of "inspectLoadedChests":
        inc reads
        %*{"ok":true,"complete":true,"observed_containers":2,"items":
          (if reads == 1: %*{"wheat_seeds":17} else: %*{"wheat_seeds":12,"pumpkin_seeds":5})}
      of "survival": %*{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}
      else: raise newException(ValueError, "unexpected query: " & q.kind)
    policy.queryResult(q.id, q.folk, $answer)

proc turn(text: string, private = true): string =
  ## Drive a normal public or private companion turn to the fixture's player-visible result.
  if private:
    folks.onPrivateChat("Probe", Actor, "Alice", text)
    policy.heardPrivate("Probe", 42, "Alice", text, Actor)
  else:
    folks.onChat("Alice", text)
    policy.heard(42, "Alice", text, Actor)
  let deadline = getMonoTime() + initDuration(seconds = (if live: requestTimeout(RoutedTimeoutSeconds)+10 else: 8))
  while folks.pendingReplies() == 0 and getMonoTime() < deadline:
    step()
    sleep(5)
  doAssert folks.pendingReplies() > 0, "the message never reached the tool-calling agent: " & text
  let reply = folks.takeReply()
  doAssert not reply.isError, reply.text
  doAssert reply.recipient == (if private: Actor else: "")
  reply.text

var server: Thread[void]
if not live:
  ports.open()
  createThread(server, fixture)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "fixture")
  putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "5")
world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 71.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start("")
policy.addFolk("Probe", 7)
folks.start(scratch / "dumps", scratch / "facts")
folks.addFolk("Probe")
step()
doAssert policy.evalLua("Probe", "update=function() end; decide=function() error('legacy classifier invoked') end; return true") == "true"
let first = turn("how are we doing on seeds?")
let followup = turn("what kinds?")
if live:
  echo "Seeds: ", first
  echo "Follow-up: ", followup
  doAssert "17" in first and "wheat seeds" in first.toLowerAscii, first
  doAssert "12" in followup and "5" in followup and "wheat" in followup.toLowerAscii and "pumpkin" in followup.toLowerAscii, followup
  for reply in [first, followup]:
    doAssert "shared storage" notin reply.toLowerAscii and "register" notin reply.toLowerAscii, reply
else:
  doAssert first == "We have 17 wheat seeds."
  doAssert followup == "12 wheat seeds and 5 pumpkin seeds."
doAssert reads == 2
doAssert policy.evalLua("Probe", "#(memory.get('requests') or {})") == "0"
if not live:
  doAssert turn("thanks!", private = false) == "You're welcome!"
  discard turn("Stay right where you are.")
  doAssert policy.evalLua("Probe", "memory.get('mode')") == "stay", "the game action tool did not reach the executor"
  doAssert turn("What did I just ask?") == "You asked me to stay right here."
  doAssert turn("What height is good for diamonds?") == "Diamond ore gets more common at lower elevations."
  doAssert turn("What are you doing right now?") == "I'm staying put, like you asked."
  doAssert turn("Can you remember that the meeting point is the west workshop door?") ==
    "I saved the meeting point as the west workshop door."
  let fact=parseFile(scratch / "facts" / "Probe.json")["facts"][0]
  doAssert fact["owner"].getStr==Actor and fact["value"].getStr=="west workshop door"
  doAssert turn("Could you make one of those?") == "Which item should I craft?"
  doAssert turn("Can you remember the place I meant?") == "Which place should I remember?"
  doAssert turn("Make 65 chests.") == "I couldn't accept that quantity."
  doAssert policy.evalLua("Probe", "#(memory.get('requests') or {})") == "0"
  joinThread(server)
  ports.close()
  folks.requestQuiescence()
  let chatDeadline = getMonoTime() + initDuration(seconds = 5)
  while not folks.quiescent() and getMonoTime() < chatDeadline: sleep(5)
  let chatSnapshot = folks.exportState()
  let exchanges = chatSnapshot["toolHistory"]["Probe:" & Actor]
  doAssert exchanges.len > 0
  let recent = parseJson(exchanges[^1]["pairs"].getStr)
  doAssert recent[^1]["type"].getStr == "function_call_output"
  folks.importState(chatSnapshot)
  doAssert folks.exportState() == chatSnapshot
  folks.resume()
  policy.requestCheckpoint()
  step()
  doAssert policy.checkpointsReady()
  policy.heardPrivate("Probe", 42, "Alice", "pending during reload", Actor)
  let snapshot = policy.exportState()
  for folk in snapshot["folks"]:
    doAssert folk["events"].len > 0
    for event in folk["events"]:
      event.delete("agentEvidence")
      event.delete("agentQueuedAt")
  policy.shutdown()
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  policy.requestCheckpoint()
  let restored = policy.exportState()
  doAssert restored["folks"][0]["events"][0]["text"].getStr == "pending during reload"
  doAssert restored["folks"][0]["events"][0]["recipient"].getStr == Actor
  # A native-only update must refuse a saved policy that still requires the
  # removed storage planner. A green restore must not leave chat broken.
  let candidate = restored["bundle"]["policy.lua"].getStr
  let legacy = candidate.replace("storageTurns=makeStorageTurns({", "storageTurns=makeStorageTurns({dispatch=function() end,")
  doAssert candidate != legacy
  restored["bundle"]["policy.lua"] = %legacy
  policy.shutdown()
  policy.importState(restored)
  var refused = false
  try:
    while not policy.restoreStep(): discard
  except ValueError as error:
    refused = "obsolete companion chat policy" in error.msg
  doAssert refused, "native-only reload accepted incompatible Lua"
folks.requestStop()
while not folks.stopped(): sleep(5)
folks.shutdown()
policy.shutdown()
removeDir(scratch)
echo (if live: "companion agent: routed model checked seeds and the follow-up" else:
  "companion agent: chat, stock, fresh follow-up, private tool history, and game action passed")
