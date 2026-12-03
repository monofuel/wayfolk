import
  std/[json, monotimes, net, os, strutils, times],
  bridge, folks, modelconfig, modelgate, policy

const Actor = "11111111-1111-1111-1111-111111111111"
const ChestA = "22222222-2222-4222-8222-222222222222"
const ChestB = "33333333-3333-4333-8333-333333333333"
var ports: Channel[int]
var worldBytes = newSeq[byte](WorldBufferSize)
var actionBytes = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](worldBytes[0].addr)
let actions = cast[Buffer](actionBytes[0].addr)
var ticks: int64

proc fixtureModel() {.thread.} =
  ## Check provider requests and return a tool call followed by a typed outcome.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  # Stock questions must not use the provider. Only the food proposal should.
  for round in 0..<2:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine().startsWith("POST /v1/responses ")
    var size: int
    while true:
      let line = client.recvLine().strip
      if line.len == 0: break
      if line.toLowerAscii.startsWith("content-length:"): size = parseInt(line.split(':')[1].strip)
    var body: string
    while body.len < size: body.add client.recv(size - body.len)
    let request = parseJson(body)
    doAssert request["tools"].len == 3
    doAssert request["tools"][0]["name"].getStr == "inspect_chests"
    var output: JsonNode
    if round == 0:
      doAssert request["input"][^1]["content"][0]["text"].getStr == "Can we work on organizing our chests better?"
      let args = %*{"category":"food","item":"","include_containers":true}
      output = %*[{"type":"function_call","name":"inspect_chests","call_id":"storage","arguments": $args}]
    else:
      let observed = parseJson(request["input"][^1]["output"].getStr)
      doAssert observed["counts"]["wheat"].getInt == 38
      doAssert observed.hasKey("containers")
      output = %*[{"type":"function_call","name":"finish_storage_turn","call_id":"finish","arguments":"{\"action\":\"propose_food\"}"}]
    let response = $(%*{"output":output})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $response.len & "\r\n\r\n" & response)
    client.close()
  listener.close()

proc step() =
  ## Advance the real native dispatch; use isolated chest and recipe observations.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)
  while policy.pendingQueries() > 0:
    let query = policy.takeQuery()
    let answer = case query.kind
      of "survival": %*{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}
      of "recipe": %*{"ok":true,"registered_item":parseJson(query.name)["item"].getStr == "wheat"}
      of "inspectNearbyChests": %*{"ok":true,"observed_containers":2,"complete":true,"items":{
        "wheat":1753,"iron_pickaxe":1,"stone_pickaxe":1,"diamond_pickaxe":1,"iron_axe":1}}
      of "inspectSharedStorage":
        let args = parseJson(query.name)
        let x = args["x"].getInt
        doAssert x in [4, 40], "outside shared storage scope"
        let id = if x == 4: ChestA else: ChestB
        doAssert args["storageId"].getStr == id, "the read did not carry the registered chest identity"
        %*{"ok":true,"block":"chest","storageId":id,"containerSlots":27,"items":[
          {"slot":0,"item":"wheat","count":(if x == 4: 7 else: 31)},
          {"slot":1,"item":(if x == 4: "iron_pickaxe" else: "stone_pickaxe"),"count":1},
          {"slot":2,"item":(if x == 4: "diamond_pickaxe" else: "iron_axe"),"count":1}]}
      else: raise newException(ValueError, "unexpected request: " & query.kind)
    policy.queryResult(query.id, query.folk, $answer)

proc turn(message: string): string =
  ## Wait for a private response without touching a live world or bot.
  folks.onPrivateChat("Probe", Actor, "Alice", message)
  policy.heardPrivate("Probe", 42, "Alice", message, Actor)
  let defaultTimeout = if llmModel(llmBaseUrl()).routedModel: RoutedTimeoutSeconds else: 30
  let deadline = getMonoTime() + initDuration(seconds = requestTimeout(defaultTimeout) + 10)
  while folks.pendingReplies() == 0:
    doAssert getMonoTime() < deadline, "storage turn timed out: " & message
    step()
    sleep(5)
  let reply = folks.takeReply()
  doAssert not reply.isError, reply.text
  doAssert reply.recipient == Actor, "private storage reply leaked into public chat"
  reply.text

let live = paramCount() == 1 and paramStr(1) == "--live"
var server: Thread[void]
if not live:
  ports.open()
  createThread(server, fixtureModel)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "fixture-model")
world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 71.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start("")
policy.addFolk("Probe", 7)
step()
doAssert policy.evalLua("Probe", """
update=function() end
memory.set('storage',{food={{x=4,y=71,z=1,storageId='$1'},{x=40,y=71,z=1,storageId='$2'}}})
return true
""" % [ChestA, ChestB]) == "true"
folks.start(getTempDir() / ("wayfolk-planner-model-" & $getCurrentProcessId()))
folks.addFolk("Probe")
let stock = turn("How much wheat do we have?")
doAssert stock == "We have 1753 wheat.", stock
doAssert policy.evalLua("Probe", "#(memory.get('requests') or {})") == "0"
let tools = turn("How many pickaxes do we have?")
doAssert tools == "We have 3 pickaxes.", tools
doAssert policy.evalLua("Probe", "#(memory.get('requests') or {})") == "0"
let proposal = turn("Can we work on organizing our chests better?")
doAssert "partial food stacks" in proposal and proposal.endsWith("?"), proposal
doAssert policy.evalLua("Probe", "#(memory.get('requests') or {})") == "0"
let accepted = turn("Go ahead")
doAssert "combine matching partial stacks" in accepted, accepted
doAssert policy.evalLua("Probe", "memory.get('requests')[1].kind") == "consolidate_food"
doAssert policy.evalLua("Probe", "memory.get('requests')[1].locations[1].storageId") == ChestA
doAssert policy.evalLua("Probe", "memory.get('requests')[1].locations[2].storageId") == ChestB
if not live: joinThread(server);ports.close()
folks.requestStop()
while not folks.stopped(): sleep(5)
folks.shutdown()
policy.shutdown()
