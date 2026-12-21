import
  std/[json, monotimes, net, os, strutils, times],
  curly, jsony,
  ../devmcp/[request_wire, service]

block typedReads:
  for (tool, args) in [
    ("inspect_chests", """{"item":"wheat"}"""),
    ("lookup_recipe", """{"item":"clock","include_layout":false}"""),
    ("inspect_livestock", """{}"""),
    ("lookup_minecraft_fact", """{"query":"clock"}""")]:
    let input = %*{"worldId":"fixture", "generation":7, "folk":"Wayfarer", "read_tool": tool,
      "read_arguments": parseJson(args)}
    doAssert parseJson(toJson(readInspectCommand($input))) == input

let
  curl = newCurly()
  directory = getTempDir() / ("wayfolk-mcp-test-" & $getCurrentProcessId())
  socket = newSocket()
socket.bindAddr(Port(0), "127.0.0.1")
let port = socket.getLocalAddr()[1].int
socket.close()
let url = "http://127.0.0.1:" & $port & "/mcp"
var sequence = 0

proc rpcBody(name: string, args: JsonNode): string =
  ## Encode one JSON-RPC request with a unique fixture correlation ID.
  inc sequence
  $(%*{"jsonrpc":"2.0","id":"test-" & $sequence,"method":name,"params":args})

proc rpc(name: string, args: JsonNode): JsonNode =
  ## Call the fixture's loopback MCP service and decode its actual reply.
  let response = curl.post(url, headers = @[("Content-Type","application/json")], body = rpcBody(name,args), timeout = 15)
  doAssert response.code == 200, response.body
  parseJson(response.body)

proc call(name: string, args: JsonNode): JsonNode =
  ## Extract the tool result only after checking that the MCP call succeeded.
  let response = rpc("tools/call", %*{"name":name,"arguments":args})
  doAssert not response.hasKey("error"), $response
  let resultNode = response["result"]
  parseJson(resultNode["content"][0]["text"].getStr)

proc acceptGameCall(name: string, arguments, reply: JsonNode): JsonNode =
  ## Round-trip MCP input through the real game mailbox without performing a mutation.
  curl.startRequest("POST", url, headers = @[("Content-Type","application/json")],
    body = rpcBody("tools/call", %*{"name":name,"arguments":arguments}), timeout = 15)
  let deadline = getMonoTime() + initDuration(seconds = 2)
  while getMonoTime() < deadline:
    let text = takeRequest()
    if text != "":
      let submitted = parseJson(text)
      doAssert submitted["tool"].getStr == name and submitted["arguments"] == arguments, $submitted
      answerRequest(submitted["id"].getStr, $reply)
      return parseJson(curl.waitForResponse().response.body)["result"]
    sleep(2)
  doAssert false, "game mailbox did not accept " & name

startService(directory, port)
let gameStatus = %*{
  "worldId": "world-one", "generation": 1, "devPaused": false, "worldAvailable": true,
  "tick": 120, "statusAgeMs": 50, "sampledAt": 1_790_000_000_000'i64,
  "bridge": "headless fixture", "nativeReload": true, "nativeGeneration": 1,
  "folks": [{"name": "Wayfarer", "identity": "Wayfarer", "id": 7, "x": 1.5, "y": 65.0, "z": -2.5, "health": 20.0}],
  "players": [{"name": "Alice", "id": 8, "x": -1.5, "y": 65.0, "z": 4.5, "health": 19.0}],
  "reload": {"requestId": "reload-1", "kind": "native", "phase": "committed", "generation": 1,
    "nativeGeneration": 1, "luaGeneration": 2, "buildId": "native", "luaBuildId": "lua",
    "reason": "", "elapsedMs": 17, "queuedRequestId": nil, "watcherError": ""}}
updateCache($gameStatus)
let initialized = rpc("initialize", %*{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}})
doAssert initialized["id"].getStr.startsWith("test-")
doAssert initialized["result"]["capabilities"].len == 1
doAssert initialized["result"]["instructions"].getStr.contains("goal.md")
let tools = rpc("tools/list", %*{})["result"]["tools"]
doAssert tools.len == 11
for tool in tools:
  let schema = tool["inputSchema"]
  doAssert schema["type"].getStr == "object" and not schema["additionalProperties"].getBool
  case tool["name"].getStr
  of "status":
    doAssert schema["properties"] == %*{} and schema["required"] == %*[]
  of "wait_for_events":
    doAssert schema["properties"]["timeout_seconds"] == %*{"type":"integer","minimum":0,"maximum":45}
  of "request_reload":
    doAssert schema["properties"]["kind"] == %*{"type":"string","enum":["native","lua"]}
    doAssert schema["required"] == %*["worldId","generation","owner","kind"]
  else: discard
doAssert call("status", %*{"unlisted":true})["error"].getStr == "invalid_arguments"
doAssert call("request_reload", %*{"worldId":"world-one","generation":1,"owner":"test",
  "kind":"other"})["error"].getStr == "invalid_arguments"
doAssert curl.get(url, timeout = 1).code == 405
doAssert curl.post(url, headers = @[("Origin","http://evil.example")], body = "{}", timeout = 1).code == 403
curl.startRequest("POST", url, headers = @[("Content-Type","application/json")],
  body = rpcBody("tools/call", %*{"name":"wait_for_events","arguments":{"cursor":0,"timeout_seconds":5}}), timeout = 10)
let snapshot = call("status", %*{})
for key, value in gameStatus:
  doAssert snapshot[key] == value, "changed game status field: " & key
doAssert snapshot["progress"] == %*{}
publishEvent("{\"kind\":\"human_chat\",\"worldId\":\"world-one\",\"data\":{\"text\":\"please plant cane\"}}")
let wake = parseJson(curl.waitForResponse().response.body)
let wakeResult = parseJson(wake["result"]["content"][0]["text"].getStr)
doAssert wakeResult["events"].len == 1
doAssert wakeResult["cursor"].getInt == 1
doAssert wakeResult["events"][0]["data"] == %*{"text":"please plant cane"}
doAssert call("wait_for_events", %*{"cursor":10,"timeout_seconds":0}) == %*{
  "ok": false, "error": "cursor_gap", "refresh_required": true, "cursor": 1, "first_available": 1}
doAssert call("wait_for_events", %*{"cursor":1,"timeout_seconds":0})["events"].len == 0
doAssert call("eval_lua", %*{"worldId":"world-one","generation":0,"folk":"Wayfarer","owner":"test","code":"return 1"})["error"].getStr == "stale_runtime"
doAssert call("eval_lua", %*{"worldId":"world-one","generation":1,"folk":"Wayfarer","owner":"test","code":"return 1"})["error"].getStr == "writer_required"
doAssert call("claim_work", %*{"owner":"test","issue":"cane"})["ok"].getBool
doAssert call("claim_work", %*{"owner":"other","issue":"cane"})["error"].getStr == "writer_busy"
updateCache("{\"worldId\":\"world-one\",\"generation\":1,\"devPaused\":true}")
doAssert call("claim_work", %*{"owner":"test","issue":"cane"})["error"].getStr == "paused"
doAssert call("eval_lua", %*{"worldId":"world-one","generation":1,"folk":"Wayfarer","owner":"test","code":"42"})["error"].getStr == "paused"
updateCache("{\"worldId\":\"world-one\",\"generation\":1,\"devPaused\":false}")
let answered = acceptGameCall("eval_lua", %*{"worldId":"world-one","generation":1,
  "owner":"test","folk":"Wayfarer","code":"return 42"}, %*{"ok":true,"result":"42"})
doAssert parseJson(answered["content"][0]["text"].getStr) == %*{"ok": true, "result": "42"}
doAssert answered["structuredContent"] == %*{"ok": true, "result": "42"}
let inspection = acceptGameCall("inspect", %*{"worldId":"world-one","generation":1,"folk":"Wayfarer",
  "read_tool":"inspect_chests","read_arguments":{"item":"wheat"}}, %*{"ok":true,"counts":{"wheat":523}})
doAssert inspection["structuredContent"]["counts"] == %*{"wheat":523}
let deployment = %*{"worldId":"world-one","generation":1,"owner":"test",
  "bundle":{
    "catalog.lua":"-- catalog\n",
    "vr_social.lua":"-- vr_social\n",
    "stranding_recovery.lua":"-- stranding_recovery\n",
    "goal_verify.lua":"-- goal_verify\n",
    "policy.lua":"-- policy\n"
  }}
let accepted = acceptGameCall("deploy_lua", deployment, %*{"ok":true,"request":"reload-2"})
doAssert accepted["structuredContent"]["request"].getStr == "reload-2"
let missingSub = deployment.copy()
missingSub["bundle"].delete("vr_social.lua")
doAssert call("deploy_lua", missingSub)["error"].getStr == "request_failed"
doAssert takeRequest() == "", "a bundle missing vr_social.lua reached the game"
deployment["bundle"].delete("policy.lua")
doAssert call("deploy_lua", deployment)["error"].getStr == "request_failed"
doAssert takeRequest() == "", "an incomplete typed bundle reached the game"
discard acceptGameCall("request_reload", %*{"worldId":"world-one","generation":1,"owner":"test","kind":"native"},
  %*{"ok":true,"request":"reload-3"})
discard acceptGameCall("replay_message", %*{"worldId":"world-one","generation":1,"owner":"test","eventId":1},
  %*{"ok":true,"eventId":1})
curl.startRequest("POST", url, headers = @[("Content-Type","application/json")],
  body = rpcBody("tools/call", %*{"name":"eval_lua","arguments":{"worldId":"world-one","generation":1,"owner":"test","folk":"Wayfarer","code":"42"}}), timeout = 15)
let timedOut = parseJson(parseJson(curl.waitForResponse().response.body)["result"]["content"][0]["text"].getStr)
doAssert timedOut["error"].getStr == "timeout"
doAssert timedOut["outcome"].getStr == "not dispatched"
doAssert takeRequest() == "", "expired mutation must never execute when game resumes"
doAssert call("finish_work", %*{"owner":"test","cursor":1,"verified":false,"evidence":"reload"})["error"].getStr == "verification_required"
doAssert call("finish_work", %*{"owner":"test","cursor":1,"verified":true,"evidence":"three planted roots verified"})["ok"].getBool
let replyEvent = %*{"kind":"bot_reply","worldId":"world-one","generation":1,
  "data":{"folk":"Wayfarer","text":"Three cane plants.","trace":"chat-fixture.md"}}
let actorFailure = %*{"kind":"runtime_failure","data":{"folk":"Wayfarer","value":"the route changed"}}
let hostFailure = %*{"kind":"runtime_failure","data":{"source":"observation","detail":"snapshot unavailable"}}
let extension = %*{"kind":"request_transition","data":{"folk":"Wayfarer","value":[
  {"id":7,"kind":"wood","status":"done","script_field":{"custom":true}}]}}
let wood = %*{"id":8,"kind":"wood","status":"done","recipient":nil,
  "destination":{"x":22,"y": -59,"z":9},
  "wood":{"yield":{"oak_log":4},"stored":{"oak_log":4}}}
let savedRequest = %*{"kind":"request_transition","data":{"folk":"Wayfarer","value":[wood]}}
let capability = %*{"kind":"capability_gap","data":{"folk":"RemoteWayfarer","value":[
  {"id":"intent:19","sender":"Alice","text":"Store the boards","status":"queued","tick":140,
   "requestId":15,"recipient":"alice","continues":{"text":"Which chest?","messageKeys":["18","19"]}}]}}
let cleanup = %*{"kind":"significant_blocker","data":{"folk":"Wayfarer","value":true}}
let chores = %*{"kind":"significant_blocker","data":{"folk":"Wayfarer","value":{
  "wood":{"reason":"the tree changed"},"farm":{},"storage":{"reason":nil}}}}
for event in [replyEvent, actorFailure, hostFailure, extension, savedRequest, capability, cleanup, chores,
    %*{"kind":"message_replayed","data":{"sourceEventId":1}}]:
  publishEvent($event)
let journalDeadline = getMonoTime() + initDuration(seconds = 2)
while eventById(12) == "" and getMonoTime() < journalDeadline: sleep(2)
for index, original in [replyEvent, actorFailure, hostFailure, extension, savedRequest, capability, cleanup, chores]:
  let saved = parseJson(eventById(index + 4))
  doAssert saved["kind"] == original["kind"] and saved["data"] == original["data"], $saved
doAssert parseJson(eventById(1))["replayed"].getBool
stopService()
let started = parseJson(eventById(2))
let completed = parseJson(eventById(3))
doAssert started["kind"].getStr == "work_started" and started["data"]["owner"].getStr == "test"
doAssert completed["kind"].getStr == "work_completed" and completed["data"]["verified"].getBool
doAssert parseJson(readFile(directory / "progress.json")) == completed["data"]
var damaged = open(directory / "events.jsonl", fmAppend)
damaged.write("{\"partial\":")
damaged.close()
startService(directory, port)
doAssert call("status", %*{})["progress"] == completed["data"]
doAssert call("status", %*{})["journal_error"].getStr.contains("recovered")
doAssert parseJson(eventById(1))["replayed"].getBool
doAssert parseJson(eventById(8))["data"] == savedRequest["data"]
doAssert parseJson(eventById(9))["data"] == capability["data"]
doAssert parseJson(eventById(10))["data"] == cleanup["data"]
doAssert parseJson(eventById(11))["data"] == chores["data"]
stopService()
let occupied = newSocket()
occupied.setSockOpt(OptReuseAddr, true)
occupied.bindAddr(Port(port), "127.0.0.1")
occupied.listen()
try:
  startService(directory, port)
  doAssert false, "bind failure must disable service"
except ValueError: discard
occupied.close()
curl.close()
removeDir(directory)
