## Drives factual questions through the same native path that browser voice
## turns and private /tell messages share (heardPrivate with the sender UUID),
## plus the public chat route, into the real chat worker with a scripted local
## model. Checks unknown item names, empty sourced knowledge versus failed
## world reads, and that a slow route does not call a question a request.

import
  std/[json, monotimes, net, os, strutils, times],
  bridge, policy, folks, decide

const
  Owner = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  SeedsQuestion = "How many seeds do we have?"
  BedrockQuestion = "How did Bedrock Edition start?"
  SlabQuestion = "What's the half-height slab step for?"
  SlabAnswer = "Use a bottom slab to walk up a one-block rise without jumping."
  DiamondQuestion = "How many diamonds do we have, and where do they spawn?"
  SeedsAnswer = "Seed isn't one item ID. In the chests I can read: 12 wheat_seeds and 3 beetroot_seeds; one chest wasn't checked."
  BedrockAnswer = "From memory, Bedrock grew out of Pocket Edition and was unified around 2017; I may be fuzzy on details."
  GuessedDiamonds = "We have 5 diamonds, and they spawn below Y=16."
  Unchecked = "I couldn't check that just now."
  FakeModelConnections = 32

var
  ports: Channel[int]
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

proc lastUserText(input: JsonNode): string =
  ## The newest human message in a Responses input list.
  for item in input:
    if item{"type"}.getStr == "message" and item{"role"}.getStr == "user":
      result = item["content"][0]["text"].getStr

proc answer(request: JsonNode): JsonNode =
  ## Script one model round from the question and the tool results so far.
  let input = request["input"]
  let question = input.lastUserText
  let last = input[^1]
  result = newJArray()
  if last{"type"}.getStr != "function_call_output":
    doAssert request["tool_choice"].getStr == "required", "factual questions must require a read"
    if question == SeedsQuestion:
      result.add %*{"type": "function_call", "name": "inspect_storage", "call_id": "seeds", "arguments": "{\"item\":\"seed\"}"}
    elif question == BedrockQuestion:
      result.add %*{"type": "function_call", "name": "lookup_minecraft_fact", "call_id": "bedrock",
        "arguments": "{\"query\":\"origin of Minecraft Bedrock Edition\"}"}
    elif question == SlabQuestion:
      result.add %*{"type": "function_call", "name": "lookup_minecraft_fact", "call_id": "slab",
        "arguments": "{\"query\":\"half-height slab steps\"}"}
    elif question == DiamondQuestion:
      result.add %*{"type": "function_call", "name": "inspect_storage", "call_id": "stock", "arguments": "{\"item\":\"diamond\"}"}
      result.add %*{"type": "function_call", "name": "lookup_minecraft_fact", "call_id": "ore", "arguments": "{\"query\":\"diamond ore height\"}"}
    else: doAssert false, "unexpected question: " & question
    return
  if question == SeedsQuestion:
    let observation = parseJson(last["output"].getStr)
    doAssert not observation["ok"].getBool and observation["invalid_query"].getBool
    doAssert observation["counts"].kind == JNull, "an unknown name must not report a total"
    doAssert observation["matching_observed_items"] == %*{"wheat_seeds": 12, "beetroot_seeds": 3}, $observation
    doAssert not observation["complete"].getBool and observation["unobserved_containers"].getInt == 1
    result.add %*{"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": SeedsAnswer}]}
  elif question == BedrockQuestion:
    let fact = parseJson(last["output"].getStr)
    doAssert fact["ok"].getBool and not fact["known"].getBool and fact["general_knowledge_allowed"].getBool
    doAssert not fact.hasKey("error"), "an empty reference must not read as a failure"
    result.add %*{"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": BedrockAnswer}]}
  elif question == SlabQuestion:
    let fact = parseJson(last["output"].getStr)
    doAssert fact["known"].getBool, "the committed slab note was not retrieved: " & $fact
    doAssert fact["facts"][0]["source"].getStr == "knowledge/playing-minecraft.md#slabs-torches-and-snow"
    doAssert "two half-block" in fact["facts"][0]["fact"].getStr
    result.add %*{"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": SlabAnswer}]}
  else:
    let stock = parseJson(input[^2]["output"].getStr)
    doAssert not stock["ok"].getBool and not stock.hasKey("invalid_query"), $stock
    result.add %*{"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": GuessedDiamonds}]}

proc fakeModel() {.thread.} =
  ## Answer Responses requests with scripted rounds until told to stop.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for _ in 0 ..< FakeModelConnections:
    var client: Socket
    listener.accept(client)
    let requestLine = client.recvLine()
    if requestLine.startsWith("STOP"):
      client.close()
      break
    doAssert requestLine.startsWith("POST /v1/responses "), requestLine
    var size = 0
    while true:
      let line = client.recvLine()
      if line.strip.len == 0: break
      if line.toLowerAscii.startsWith("content-length:"): size = parseInt(line.split(':')[1].strip)
    var body = ""
    while body.len < size: body.add client.recv(size - body.len)
    let response = $(%*{"output": answer(parseJson(body))})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $response.len & "\r\n\r\n" & response)
    client.close()
  listener.close()

proc step() =
  ## Advance one tick and answer the chat worker's registry and block reads.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)
  while policy.pendingQueries() > 0:
    let query = policy.takeQuery()
    if query.kind == "recipe":
      let item = parseJson(query.name)["item"].getStr
      policy.queryResult(query.id, query.folk, $(%*{"ok": true, "complete": true, "recipes": [],
        "registered_item": item notin ["seed", "seeds"]}))
    elif query.kind == "inspectSharedStorage":
      let position = parseJson(query.name)
      let response =
        if position["x"].getInt == 7: %*{"ok": true, "block": "chest", "containerSlots": 27, "items": [
          {"item": "wheat_seeds", "count": 12}, {"item": "wheat", "count": 9}, {"item": "beetroot_seeds", "count": 3}]}
        else: %*{"ok": false, "error": "block unavailable or outside observation range"}
      policy.queryResult(query.id, query.folk, $response)

proc receive(recipient: string): string =
  ## Run the game until the bot's next non-error reply arrives.
  let deadline = getMonoTime() + initDuration(seconds = 20)
  while true:
    while folks.pendingReplies() == 0:
      doAssert getMonoTime() < deadline, "no reply arrived"
      step()
      sleep(1)
    let reply = folks.takeReply()
    doAssert not reply.isError, reply.text
    doAssert reply.recipient == recipient, "reply took the wrong route: " & reply.text
    doAssert "still working out" notin reply.text, "a question was called an unstarted request"
    return reply.text

proc route(choice: string) =
  ## Deliver the chat-route decision for the newest pending message.
  let key = policy.evalLua("Wayfarer", "local c=memory.get('pending_chats'); return c[#c].key")
  policy.deliverDecision(Decision(folk: "Wayfarer", key: key.replace("intent:", "chat_route:"), choice: choice))

proc main() =
  ## Ask each question on the shared private path and the seeds question publicly.
  ports.open()
  var server: Thread[void]
  createThread(server, fakeModel)
  let port = ports.recv()
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $port & "/v1")
  let dumpDir = getTempDir() / ("wayfolk-voice-facts-" & $getCurrentProcessId())
  createDir(dumpDir)
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 71.0)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  policy.start("")
  policy.addFolk("Wayfarer", 7)
  folks.start(dumpDir)
  folks.addFolk("Wayfarer")
  # Routing decisions are delivered by the test, standing in for a slow router.
  decide.start()
  decide.requestQuiescence()
  while not decide.quiescent(): sleep(1)
  step()
  discard policy.evalLua("Wayfarer", """
planStorage=function() return nil end -- this fixture drives the legacy factual router
memory.set('job','homestead'); memory.set('__job',{phase='preserved'})
memory.set('storage',{food={{x=7,y=71,z=-2}},stone={{x=40,y=71,z=0}}})
""")

  # A voice turn or /tell: routing is slow, so 220 ticks pass first. A
  # question must not be described as an unstarted request meanwhile.
  policy.heardPrivate("Wayfarer", 42, "monofuel", SeedsQuestion, Owner)
  for _ in 0 ..< 220: step()
  while folks.pendingReplies() > 0:
    doAssert "still working out" notin folks.takeReply().text, "a delayed question was called a request"
  route("status")
  doAssert receive(Owner) == SeedsAnswer, "the honest unknown-ID answer was replaced"

  # The same question in public chat uses the same worker and tools.
  policy.heard(42, "monofuel", SeedsQuestion, Owner)
  step()
  route("status")
  doAssert receive("") == SeedsAnswer

  # No sourced note: general knowledge is allowed and delivered unchanged.
  policy.heardPrivate("Wayfarer", 42, "monofuel", BedrockQuestion, Owner)
  step()
  route("status")
  doAssert receive(Owner) == BedrockAnswer

  policy.heardPrivate("Wayfarer", 42, "monofuel", SlabQuestion, Owner)
  step()
  route("status")
  doAssert receive(Owner) == SlabAnswer

  # A failed world read is never replaced by a guess, even when a knowledge
  # lookup in the same exchange succeeded.
  discard policy.evalLua("Wayfarer", "memory.set('storage',nil)")
  policy.heardPrivate("Wayfarer", 42, "monofuel", DiamondQuestion, Owner)
  step()
  route("status")
  doAssert receive(Owner) == Unchecked

  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  decide.requestStop()
  while not folks.stopped() or not decide.stopped(): sleep(1)
  folks.shutdown()
  decide.shutdown()
  policy.shutdown()
  let stop = newSocket()
  stop.connect("127.0.0.1", Port(port))
  stop.send("STOP\r\n")
  stop.close()
  joinThread(server)
  ports.close()
  var dumps = 0
  for path in walkFiles(dumpDir / "*.md"):
    let content = readFile(path)
    doAssert "Exchange start (monotonic ns): " in content and "model latency: " in content
    doAssert "Latency: " in content, "tool results must record their latency"
    inc dumps
    removeFile(path)
  doAssert dumps == 5
  removeDir(dumpDir)

main()
