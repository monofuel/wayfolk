## Request grounding: placement and building receipts reach the settlement
## read, a misrouted question is answered by reading without a job or gap,
## conversation is told no work started, and failed reads cannot become an
## answer.
import
  std/[json, monotimes, net, os, strutils, times],
  bridge, policy, folks, decide, chattools, observations

const
  Alice = "00000000-0000-0000-0000-00000000000a"
  Bob = "00000000-0000-0000-0000-00000000000b"
  AliceId = 42'i32
  # Owned copy of the actual Wayfarer settlement and request receipts 23-30.
  Captured = "grounding_r4_captured.json"

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
  ports: Channel[int]

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)
  root = getTempDir() / ("wayfolk-grounding-r4-" & $getCurrentProcessId())

proc settlementRead(memory: JsonNode, recipient: string): JsonNode =
  ## The inspect_settlement result a chat channel receives.
  let request = ToolRequest(id: 1, folk: "Wayfarer", name: "inspect_settlement", arguments: "{}", recipient: recipient)
  let observation = beginObservation(request, memory, newJArray(), newJNull(), 766558)
  doAssert observation.queries.len == 0
  result = finishObservation(observation, 766558)
  doAssert ($result).len <= MaxToolResultBytes

proc entry(list: JsonNode, key: string, value: JsonNode): JsonNode =
  ## The list element whose field equals a value.
  for item in list:
    if item{key} == value: return item

proc capturedReceipts() =
  ## The actual double chest and the unfinished cobblestone building.
  let fixture = parseJson(readFile(currentSourcePath().parentDir / Captured))
  doAssert fixture["label"].getStr.startsWith("CAPTURED FROM ACTUAL RECEIPTS")
  let memory = fixture["memory"]
  let public = settlementRead(memory, "")
  let chest = public["requested_chest_placements"].entry("request_id", %28)
  doAssert chest != nil, $public
  doAssert chest["status"].getStr == "done" and chest["requested_chests"].getInt == 2
  doAssert chest["placed_chest_blocks"] == %*[{"x": -40, "y": 69, "z": 7}, {"x": -39, "y": 69, "z": 7}], $chest
  doAssert chest["verified_container_slots"] == %*[54], $chest
  let building = public["requested_buildings"].entry("request_id", %30)
  doAssert building != nil, $public
  doAssert building["requested_material"].getStr == "cobblestone" and building["status"].getStr == "blocked"
  doAssert not building["finished"].getBool and building["registered_state"].kind == JNull
  doAssert building["building_id"].getStr == "requested_store_30"
  doAssert "existing block" in building["blocker"].getStr
  # The completed shed is wooden; an adopted house's placeholder plan is unknown.
  doAssert public["buildings"].entry("id", %"storage_shed")["shell_material"].getStr == "spruce_planks"
  doAssert public["buildings"].entry("id", %"human_home")["shell_material"].kind == JNull
  doAssert public["buildings"].entry("id", %"requested_store_30") == nil
  # Crafting-only orders are neither placements nor buildings.
  for id in 23..27:
    doAssert public["requested_chest_placements"].entry("request_id", %id) == nil
    doAssert public["requested_buildings"].entry("request_id", %id) == nil

  # A private placement is visible only on its own channel.
  let scoped = memory.copy()
  scoped["requests"].add %*{"id": 31, "kind": "place_chests", "status": "queued", "count": 2, "recipient": Alice,
    "actor": Alice, "source": {"text": "place two chests in my secret room"}}
  doAssert settlementRead(scoped, "")["requested_chest_placements"].entry("request_id", %31) == nil
  doAssert settlementRead(scoped, Bob)["requested_chest_placements"].entry("request_id", %31) == nil
  let own = settlementRead(scoped, Alice)["requested_chest_placements"].entry("request_id", %31)
  doAssert own != nil and own["placed_chest_blocks"].kind == JNull and own["verified_container_slots"].kind == JNull, $own

proc step() =
  ## Advance one server tick through the production policy.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)

proc lua(code: string): string =
  ## Evaluate Lua in the probe folk and fail on Lua errors.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc lastDecision(key: string): JsonNode =
  ## The latest production decision request queued for a key.
  for job in decide.exportState()["jobs"]:
    if job["key"].getStr == key: result = job
  doAssert result != nil, "no decision was requested for " & key

proc offered(job: JsonNode, action: string): bool =
  ## Whether a queued decision offers an action.
  for option in job["options"]:
    if option["key"].getStr == action: return true

proc hear(text: string, private = false): string =
  ## Deliver one message from Alice and return its interpretation key.
  if private: policy.heardPrivate("Probe", AliceId, "Alice", text, Alice)
  else: policy.heard(AliceId, "Alice", text, Alice)
  step()
  result = lua("local c=memory.get('pending_chats') or {}; for i=#c,1,-1 do if not c[i].suspended then return c[i].key end end")

proc decided(key, choice: string, details = "") =
  ## Deliver a model decision for an interpretation stage.
  policy.deliverDecision(Decision(folk: "Probe", key: key, choice: choice, payload:payloadFromJson(details)))
  step()

proc lastChatJob(): JsonNode =
  ## The most recent queued chat worker job.
  folks.exportState()["jobs"][^1]

proc dispatcher() =
  ## Questions read without jobs or gaps; conversation starts no work.
  discard lua("memory.set('pending_chats',nil); memory.set('requests',nil); memory.set('clarifications',nil); memory.set('capability_requests',nil)")
  let original = hear("please place 2 chests by the lighthouse", private = true)
  decided(original.replace("intent:", "chat_route:"), "task")
  decided(original, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"lighthouse"}""")
  doAssert lua("#memory.get('clarifications')") == "1"

  # The recipe question misrouted to task (as observed live) can still be
  # answered by reading; the open question and its key survive.
  let recipe = hear("how do you craft a lantern?", private = true)
  decided(recipe.replace("intent:", "chat_route:"), "task")
  let menu = lastDecision(recipe)
  doAssert menu.offered("status") and menu.offered("unsupported_request") and menu.offered("place_chests")
  decided(recipe, "status")
  let read = lastChatJob()
  doAssert read["requireObservation"].getBool and read["message"].getStr == "how do you craft a lantern?"
  doAssert read["recipient"].getStr == Alice and read["actor"].getStr == Alice
  doAssert lua("#(memory.get('requests') or {})") == "0"
  doAssert lua("#(memory.get('capability_requests') or {})") == "0"
  doAssert lua("local c=memory.get('clarifications'); return #c==1 and c[1].key=='" & original & "'") == "true"

  # The answer continues the original exactly once.
  let answer = hear("it's at 30 70 -12", private = true)
  decided(answer.replace("intent:", "chat_route:"), "task")
  # Answering the open question is not a factual question: reading instead is
  # rejected and the interpretation is retained for its own action.
  decided(answer, "status")
  doAssert lastChatJob()["message"].getStr == "how do you craft a lantern?"
  doAssert lua("#(memory.get('requests') or {})") == "0"
  doAssert lua("local c=memory.get('clarifications'); return #c==1 and c[1].key=='" & original & "'") == "true"
  doAssert lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & answer & "' then return true end end; return false") == "true"
  decided(answer, "place_chests", """{"items":[{"item":"chest","count":2}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].count==2 and r[1].target.x==30 and r[1].source.continues.key=='" &
    original & "'") == "true"

  # Repeating the answer as conversation adds nothing and says so to the model.
  let repeat = hear("it's at 30 70 -12", private = true)
  decided(repeat.replace("intent:", "chat_route:"), "chat")
  let chat = lastChatJob()
  doAssert not chat["requireObservation"].getBool
  doAssert "This message started or changed no work." in chat["systemPrompt"].getStr
  doAssert "Never say you are starting, placing, building" in chat["systemPrompt"].getStr
  # The only work it may mention is the accepted request on this channel.
  doAssert "Accepted unfinished requests from this player: \"please place 2 chests by the lighthouse it's at 30 70 -12\" (queued)." in
    chat["systemPrompt"].getStr, chat["systemPrompt"].getStr
  let publicChat = hear("haha nice")
  decided(publicChat.replace("intent:", "chat_route:"), "chat")
  doAssert "This player has no accepted unfinished requests; promise no work." in lastChatJob()["systemPrompt"].getStr
  doAssert lua("#memory.get('requests')") == "1"
  doAssert lua("#(memory.get('capability_requests') or {})") == "0"

  # A real unsupported task still records its truthful gap.
  let mining = hear("can you find some iron ore for me?")
  decided(mining.replace("intent:", "chat_route:"), "task")
  doAssert not lastDecision(mining).offered("status") and lastDecision(mining).offered("unsupported_request")
  decided(mining, "status")
  doAssert lua("#(memory.get('capability_requests') or {})") == "0"
  doAssert lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & mining & "' then return true end end; return false") == "true"
  decided(mining, "unsupported_request")
  doAssert lua("local g=memory.get('capability_requests'); return #g==1 and g[1].capability=='mining'") == "true"
  doAssert lua("#memory.get('requests')") == "1"

  # A factual question about ore routed as status is still answered by reading.
  let height = hear("where can I find iron ore?")
  decided(height.replace("intent:", "chat_route:"), "status")
  doAssert lastChatJob()["message"].getStr == "where can I find iron ore?" and lastChatJob()["requireObservation"].getBool
  doAssert lua("#memory.get('capability_requests')") == "1" and lua("#memory.get('requests')") == "1"

proc fakeModel() {.thread.} =
  ## Two exchanges: read wheat storage, then answer with a number.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for round in 0..3:
    var client: Socket
    listener.accept(client)
    discard client.recvLine()
    var size = 0
    while true:
      let line = client.recvLine()
      if line.strip.len == 0: break
      if line.toLowerAscii.startsWith("content-length:"): size = parseInt(line.split(':')[1].strip)
    var body = ""
    while body.len < size: body.add client.recv(size - body.len)
    let response = if round mod 2 == 0:
        %*{"output": [{"type": "function_call", "name": "inspect_storage", "call_id": "wheat" & $round, "arguments": """{"item":"wheat"}"""}]}
      else:
        %*{"output": [{"type": "message", "role": "assistant", "content": [{"type": "output_text",
          "text": if round == 1: "We have 100 wheat in storage." else: "One chest couldn't be read, so the wheat total is unknown."}]}]}
    let contents = $response
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $contents.len & "\r\n\r\n" & contents)
    client.close()
  listener.close()

proc answerWith(observation: JsonNode): string =
  ## Ask about wheat and answer every read with one observation.
  folks.reply("Wayfarer", "", "how much wheat do we have?", false, true)
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while folks.pendingReplies() == 0:
    doAssert getMonoTime() < deadline, "the chat worker did not reply"
    for request in chattools.poll(): chattools.respond(request, observation)
    sleep(1)
  let reply = folks.takeReply()
  doAssert not reply.isError, reply.text
  reply.text

proc failedReads() =
  ## Only failed reads cannot support numbers; an incomplete read is delivered.
  ports.open()
  defer: ports.close()
  var server: Thread[void]
  createThread(server, fakeModel)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "local")
  folks.start(root / "dumps")
  folks.addFolk("Wayfarer")
  let unavailable = answerWith(%*{"ok": false, "complete": false, "error": "the game did not return an observation in time"})
  doAssert unavailable == "I couldn't check that just now.", unavailable
  let incomplete = answerWith(%*{"ok": true, "complete": false, "item": "wheat",
    "containers": [{"x": 7, "y": 71, "z": -2, "ok": false, "error": "unavailable chest"}]})
  doAssert incomplete == "One chest couldn't be read, so the wheat total is unknown.", incomplete
  joinThread(server)
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()

proc main() =
  ## Run the grounding regressions in an owned temporary directory.
  createDir(root)
  defer: removeDir(root)
  capturedReceipts()
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:9/v1")
  folks.start()
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  decide.start()
  decide.requestQuiescence()
  while not decide.quiescent(): sleep(1)
  folks.addFolk("Probe")
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 64.0)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(HeaderPlayerCount, 1'i32)
  world.write(playerSlot(0) + PlayerEntityId, AliceId)
  world.write(playerSlot(0) + PlayerPosX, 15.5)
  world.write(playerSlot(0) + PlayerPosY, 71.0)
  world.write(playerSlot(0) + PlayerPosZ, -10.5)
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:lantern\nminecraft:raw_iron")
  policy.start("")
  policy.addFolk("Probe", 7)
  step()
  discard lua("update=function() end")
  dispatcher()
  policy.shutdown()
  folks.requestStop()
  decide.requestStop()
  while not folks.stopped() or not decide.stopped(): sleep(1)
  folks.shutdown()
  decide.shutdown()
  failedReads()

when isMainModule: main()
