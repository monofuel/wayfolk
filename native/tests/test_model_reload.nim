import
  std/[json, monotimes, net, options, os, strutils, tables, tempfiles, times],
  jsony,
  folks, folks/state, lua53, policy/[query_answer_lua, query_answers], policy_state
from policy import nil

const
  Before = "Reply to the first request."
  After = "Reply to the queued follow-up."

var
  ports: Channel[int]
  admitted, release: Channel[bool]

proc serveFixture() {.thread.} =
  ## Hold the first real model call until the checkpoint has been requested.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for prompt in [Before, After]:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine(timeout = 3000).startsWith("POST /v1/responses ")
    var size = 0
    while true:
      let line = client.recvLine(timeout = 3000).strip()
      if line == "": break
      if line.toLowerAscii.startsWith("content-length:"):
        size = parseInt(line.split(':')[1].strip())
    let request = parseJson(client.recv(size, timeout = 3000))
    let input = request["input"]
    doAssert input[^1]["content"][0]["text"].getStr == prompt
    let response = if prompt == Before:
      admitted.send(true)
      discard release.recv()
      "First answer"
    else: "Second answer"
    let payload = $(%*{"output":[{"type":"message","content":[{"type":"output_text","text":response}]}]})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $payload.len & "\r\n\r\n" & payload)
    client.close()

proc waitFor(predicate: proc(): bool) =
  ## Bound checkpoint transitions and model receipt waits.
  let deadline = getMonoTime() + initDuration(seconds = 8)
  while not predicate():
    doAssert getMonoTime() < deadline, "chat reload fixture timed out"
    sleep(2)

proc stopWorker() =
  ## Dispose only a quiescent worker.
  requestStop()
  waitFor(proc(): bool = stopped())
  shutdown()

proc main() =
  ## Verify that an in-flight answer and a queued follow-up survive the same checkpoint.
  ports.open()
  admitted.open()
  release.open()
  var fixture: Thread[void]
  createThread(fixture, serveFixture)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "fixture-reload")
  putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "5")
  let scratch = createTempDir("wayfolk-model-reload-", "")
  defer: removeDir(scratch)
  start(dumpDir = scratch)
  addFolk("Probe")
  reply("Probe", "", Before, includeStatus = false)
  waitFor(proc(): bool = admitted.tryRecv().dataAvailable)
  requestQuiescence()
  doAssert not quiescent()
  reply("Probe", "", After, includeStatus = false)
  release.send(true)
  waitFor(proc(): bool = quiescent())
  let saved = checkpoint()
  let receipt = exportState()
  doAssert receipt["jobs"].len == 1 and receipt["results"].len == 1
  stopWorker()

  setGeneration(2)
  start(dumpDir = scratch)
  requestQuiescence()
  waitFor(proc(): bool = quiescent())
  restore(saved)
  let first = takeReply()
  doAssert first.text == "First answer" and first.generation == 2
  resume()
  waitFor(proc(): bool = pendingReplies() > 0)
  let second = takeReply()
  doAssert second.text == "Second answer" and second.generation == 2
  requestQuiescence()
  waitFor(proc(): bool = quiescent())
  doAssert exportState()["jobs"].len == 0 and pendingReplies() == 0
  stopWorker()
  joinThread(fixture)
  ports.close()
  admitted.close()
  release.close()

proc restorePreviousPolicy() =
  ## Retain an accepted game request and a completed chat reply without reviving retired work.
  policy.start("")
  policy.addFolk("Probe", 7)
  let saved = policy.exportState()
  policy.shutdown()
  let folk = saved["folks"][0]
  let accepted = %*{"id":17, "kind":"craft", "status":"queued", "outputs":[{"item":"crafting_table", "count":1}]}
  let evidence = """[{"type":"function_call_output","call_id":"previous-read","output":"{}"}]"""
  folk["memory"]["requests"] = %*[accepted]
  folk["pending"] = %*["homestead_plan:4", "agent:16"]
  folk["events"] = %*[
    {"kind":"ekDecision","key":"road_surface:3","choice":"boardwalk"},
    {"kind":"ekDecision","key":"agent:16","results":"{\"text\":\"Keep this receipt.\"}","agentEvidence":evidence}]
  folk.delete("agentChats")
  folk["decisionChats"] = %*{
    "homestead_plan:4":{"kind":"ekChat","text":"Do not restart this plan"},
    "agent:16":{"kind":"ekChat","text":"Keep this reply route"}}
  policy.importState(saved)
  defer: policy.shutdown()
  while not policy.restoreStep(): discard
  let restored = policy.exportState()["folks"][0]
  doAssert restored["memory"]["requests"] == %*[accepted]
  doAssert restored["pending"] == %*["agent:16"]
  doAssert restored["events"].len == 1 and restored["events"][0]["kind"].getStr == "ekAgentReply"
  doAssert parseJson(restored["events"][0]["results"].getStr) == %*{"text":"Keep this receipt."}
  doAssert parseJson(restored["events"][0]["agentEvidence"].getStr) == parseJson(evidence)
  doAssert restored["agentChats"].len == 1 and restored["agentChats"]["agent:16"]["text"].getStr == "Keep this reply route"

proc restorePreviousChatJobs() =
  ## Decode older prompt/action strings once and emit the same checkpoint fields.
  let legacy = fromJson("""{"transcript":"An older prompt","agentActions":""}""", Job)
  doAssert legacy.transcript.legacyText == some("An older prompt")
  doAssert not legacy.agentActions.available
  doAssert parseJson(toJson(legacy))["transcript"].getStr == "An older prompt"
  let empty = fromJson("""{"transcript":"[]","agentActions":"{}"}""", Job)
  doAssert empty.transcript.legacyText.isNone and empty.transcript.messages.len == 0
  doAssert empty.agentActions.available and empty.agentActions.descriptions.len == 0
  let record = """{"transcript":"[{\"type\":\"message\",\"role\":\"user\",\"content\":[{\"type\":\"input_text\",\"text\":\"Take a walk\"}]}]","agentActions":"{\"walk\":\"Walk to a block\"}"}"""
  let restored = fromJson(record, Job)
  doAssert restored.transcript.messages.len == 1
  doAssert restored.agentActions.descriptions["walk"] == "Walk to a block"
  let roundTrip = parseJson(toJson(restored))
  for key in ["transcript", "agentActions"]:
    doAssert parseJson(roundTrip[key].getStr) == parseJson(parseJson(record)[key].getStr)

proc restoreAgentResults() =
  ## Restore actual queued reply and goal fields using the previous checkpoint shape.
  let goal = %*{"items":[{"item":"cobblestone","count":35}],"malformed":0,"name":"Base",
    "structure":{"shape":"pyramid","width":5,"height":3,"depth":5}}
  let event = fromJson(toJson(%*{"kind":"ekGoal","key":"agent:pilot:2",
    "choice":"build_structure","results": $goal}), Event)
  doAssert event.arguments.isSome and event.arguments.get().items[0].count == 35
  doAssert event.arguments.get().structure.get().height == 3
  doAssert parseJson(parseJson(toJson(event))["results"].getStr) == goal
  let reply = %*{"action":"reply","text":"Four iron pickaxes."}
  let turn = fromJson(toJson(%*{"folk":"Probe","key":"agent:81","details": $reply}), StorageTurn)
  doAssert turn.details.replyValue().get().text == some("Four iron pickaxes.")
  doAssert parseJson(parseJson(toJson(turn))["details"].getStr) == reply
  let absent = fromJson("""{"kind":"ekGoal","key":"agent:pilot:3","results":""}""", Event)
  doAssert absent.arguments.isNone
  let query = fromJson("""{"kind":"ekQuery","queryId":5,"results":"[true,18]"}""", Event)
  doAssert query.queryResult.worldReplyWire() == "[true,18]"
  doAssert parseJson(toJson(query))["results"].getStr == "[true,18]"

proc restoreObservedResults() =
  ## Preserve field presence, actual counts and fractional route heights across reload.
  let vm = newstate()
  defer: vm.close()
  vm.openSandbox()
  for (query, answer, expected) in [
    ("path", """{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":64.875,"z":2.5,"gateY":64}]}""",
      "reply.ok and not reply.reached and reply.nodes[1].y == 64.875 and reply.nodes[1].gateY == 64 and reply.nodes[1].water == nil"),
    ("inventory", """{"ok":true,"items":[{"slot":4,"item":"iron_pickaxe","count":1,"damage":8,"custom":true}]}""",
      "reply.items[1].slot == 4 and reply.items[1].damage == 8 and reply.items[1].custom and reply.items[1].nutrition == nil"),
    ("craftIngredients", """{"ok":true,"chests":[{"x":31,"y":64,"z":4,"items":{"iron_ingot":7}}]}""",
      "reply.chests[1].x == 31 and reply.chests[1].items.iron_ingot == 7"),
    ("chestDestinations", """{"ok":true,"chests":[{"x":2,"y":64,"z":-4,"labels":["Tool Order"]},{"x":8,"y":64,"z":-3,"labels":[]}]}""",
      "reply.chests[1].labels[1] == 'Tool Order' and #reply.chests[2].labels == 0"),
    ("inspect", """{"ok":true,"block":"chest","visible":false,"containerSlots":54,"items":[{"slot":32,"item":"bread","count":12,"maxCount":64,"food":true,"custom":false}],"chestPeer":{"x":31,"y":64,"z":-4}}""",
      "reply.visible == false and reply.chestPeer.x == 31 and reply.items[1].slot == 32 and reply.items[1].maxCount == 64 and reply.items[1].custom == false"),
    ("inspect", """{"ok":true,"block":"spruce_wall_sign","facing":"north","front":["Tools","","and",""],"back":["Supplies","","",""]}""",
      "reply.front[3] == 'and' and reply.back[1] == 'Supplies' and reply.chestPeer == nil"),
    ("inspect", """{"ok":true,"block":"diamond_ore","ore":true,"oreKinds":["diamond"],"harvestTools":["iron_pickaxe"],"oreDrops":["diamond"],"fluidAdjacent":false,"fallingAbove":false,"neighborsStable":true}""",
      "reply.ore and reply.oreDrops[1] == 'diamond' and reply.harvestTools[1] == 'iron_pickaxe' and reply.fluidAdjacent == false"),
    ("interact", """{"ok":true,"items":[{"slot":0,"item":"raw_iron","count":3,"custom":false}],"cooking":{"lit":true,"progress":14}}""",
      "reply.cooking.lit and reply.cooking.progress == 14 and reply.items[1].count == 3 and reply.burnTicks == nil"),
    ("interact", """{"ok":true,"moved":3,"block":"furnace","burnTicks":1400,"cookTicks":20,"cookTotalTicks":200,"storedFuelTicks":0,"items":[]}""",
      "reply.moved == 3 and reply.cookTicks == 20 and reply.storedFuelTicks == 0 and #reply.items == 0 and reply.cooking == nil"),
    ("craft", """{"ok":true,"item":"minecraft:iron_pickaxe","crafted":1}""",
      "reply.item == 'minecraft:iron_pickaxe' and reply.crafted == 1 and reply.count == nil"),
    ("craft", """{"ok":true,"count":4}""",
      "reply.count == 4 and reply.crafted == nil"),
    ("recipe", """{"ok":true,"complete":true,"fuels":{"oak_planks":300},"recipes":[{"id":"minecraft:clock","type":"minecraft:crafting","output_count":1,"width":3,"height":3,"slots":[null,{"constraint":[{"item":"minecraft:gold_ingot"},{"tag":"forge:ingots/gold"}],"candidates":["minecraft:gold_ingot"],"remainders":{}},{"constraint":{"type":"forge:custom_fixture","filter":{"fixture_value":true}}}]}]}""",
      "reply.fuels.oak_planks == 300 and reply.recipes[1].slots[1] == nil and reply.recipes[1].slots[2].constraint[2].tag == 'forge:ingots/gold' and reply.recipes[1].slots[3].constraint.filter.fixture_value")]:
    let decoded = Event(kind: ekQuery, queryId: 42, queryResult: decodeWorldReply(answer, answerKind(query)))
    let saved = toJson(decoded)
    doAssert parseJson(parseJson(saved)["results"].getStr) == parseJson(answer)
    let restored = fromJson(saved, Event)
    doAssert restored.queryId == 42 and restored.queryResult.kind == answerKind(query)
    vm.pushWorldReply(restored.queryResult)
    vm.setglobal("reply")
    let outcome = vm.eval("assert(" & expected & "); return 'passed'")
    doAssert outcome == "passed", outcome

when isMainModule:
  main()
  restorePreviousPolicy()
  restorePreviousChatJobs()
  restoreAgentResults()
  restoreObservedResults()
