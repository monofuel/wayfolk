import
  std/[json, monotimes, net, os, strutils, times],
  bridge, policy, folks, decide, memories

const
  Alice = "00000000-0000-0000-0000-00000000000a"
  Bob = "00000000-0000-0000-0000-00000000000b"
  AliceId = 42'i32
  BobId = 43'i32
  WorkerExchanges = 3

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
  ports: Channel[int]

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)
  root = getTempDir() / ("wayfolk-continuity-r2-" & $getCurrentProcessId())

proc fakeModel() {.thread.} =
  ## Answer the chat worker's memory exchanges with fixed tool calls.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for _ in 0 ..< WorkerExchanges * 2:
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
    let latest = $parseJson(body)["input"][^1]
    var response: JsonNode
    if "function_call_output" in latest:
      response = %*{"output": [{"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "Done."}]}]}
    else:
      let arguments =
        if "forget the mine entrance" in latest: %*{"key": "mine_entrance", "scope": "shared"}
        elif "lookout" in latest: %*{"key": "lookout", "value": "lookout", "scope": "shared", "here": true}
        else: %*{"key": "mine_entrance", "value": "our mine entrance", "scope": "shared", "here": true}
      let name = if "forget" in latest: "forget_fact" else: "remember_fact"
      response = %*{"output": [{"type": "function_call", "name": name, "call_id": "memory", "arguments": $arguments}]}
    let contents = $response
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $contents.len & "\r\n\r\n" & contents)
    client.close()
  listener.close()

proc receiveReply(): string =
  ## Wait for the worker's delivered reply.
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while folks.pendingReplies() == 0:
    doAssert getMonoTime() < deadline, "the chat worker did not reply"
    sleep(1)
  let reply = folks.takeReply()
  doAssert not reply.isError, reply.text
  reply.text

proc lookup(directory, folk, actor: string, private: bool, name: string, waitFor = ""): JsonNode =
  ## Resolve a place the way the game thread does, optionally waiting for a
  ## cold store to arrive from the worker.
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while true:
    result = memories.locate(directory, folk, actor, private, name)
    let reason = result{"reason"}.getStr
    if waitFor == "" or reason != "pending" or getMonoTime() > deadline: return
    sleep(2)

proc stopWorker() =
  ## Stop and dispose the chat worker as native disposal does.
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()

proc cacheThroughWorker() =
  ## Tick lookups read only the worker-maintained cache, which follows every
  ## durable remember/forget, ignores failed writes and reloads after restart.
  let directory = root / "worker-facts"
  createDir(directory)
  writeFile(directory / "Probe.json", $(%*{"schema": 1, "facts": [
    {"key": "tower", "value": "tower at 10 80 10", "scope": "shared", "owner": Alice, "source": "Alice"},
    {"key": "secret_cave", "value": "secret cave", "scope": "private", "owner": Alice, "source": "Alice",
      "location": {"x": 100.5, "y": 60, "z": 100.5}}]}))
  writeFile(directory / "Broken.json", "{not json")
  ports.open()
  var server: Thread[void]
  createThread(server, fakeModel)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "local")
  folks.start(root / "dumps", directory)
  folks.addFolk("Probe")

  # The worker preloads existing stores; a corrupt store is unavailable, not empty.
  doAssert lookup(directory, "Probe", Bob, false, "tower", "wait")["y"].getFloat == 80.0
  doAssert lookup(directory, "Broken", Alice, false, "tower", "wait")["reason"].getStr == "unavailable"
  doAssert lookup(directory, "Probe", Bob, true, "secret cave")["reason"].getStr == "unknown"
  doAssert lookup(directory, "Probe", Alice, false, "secret cave")["reason"].getStr == "unknown"
  doAssert lookup(directory, "Probe", Alice, true, "secret cave")["x"].getFloat == 100.5
  # Model-supplied names may keep a spatial preposition.
  doAssert lookup(directory, "Probe", Alice, false, "by the tower")["y"].getFloat == 80.0
  doAssert lookup(directory, "Probe", Alice, true, "inside the secret cave")["x"].getFloat == 100.5

  # A deictic fact taught through the worker is visible to the next lookup.
  let speakerAt = $(%*{"x": -37.860667414165, "y": 69, "z": 9.5985907756771, "at": 12})
  folks.reply("Probe", "", "remember this is our mine entrance", false, true, actor = Alice,
    memoryAccess = "remember", speaker = "Alice", speakerAt = speakerAt)
  doAssert receiveReply() == "Done."
  let taught = lookup(directory, "Probe", Bob, false, "the mine entrance")
  doAssert taught["ok"].getBool and taught["x"].getFloat == -37.860667414165 and taught["z"].getFloat == 9.5985907756771, $taught

  # Forgetting removes it from lookups.
  folks.reply("Probe", "", "please forget the mine entrance", false, true, actor = Alice,
    memoryAccess = "forget", speaker = "Alice")
  doAssert receiveReply() == "Done."
  doAssert lookup(directory, "Probe", Bob, false, "mine entrance")["reason"].getStr == "unknown"

  # A failed write leaves both the file and the cache unchanged.
  let before = readFile(directory / "Probe.json")
  setFilePermissions(directory, {fpUserRead, fpUserExec})
  folks.reply("Probe", "", "remember the lookout is here", false, true, actor = Alice,
    memoryAccess = "remember", speaker = "Alice", speakerAt = speakerAt)
  doAssert receiveReply() == "I couldn't confirm that memory change."
  setFilePermissions(directory, {fpUserRead, fpUserWrite, fpUserExec})
  doAssert readFile(directory / "Probe.json") == before
  doAssert lookup(directory, "Probe", Alice, false, "lookout")["reason"].getStr == "unknown"
  doAssert lookup(directory, "Probe", Alice, false, "tower")["x"].getFloat == 10.0

  # The game thread never reads the file: an out-of-band edit is not seen
  # until the worker reloads the store after a restart.
  let edited = parseJson(before)
  edited["facts"].add %*{"key": "well", "value": "well at 1 70 2", "scope": "shared", "owner": Alice, "source": "Alice"}
  writeFile(directory / "Probe.json", $edited)
  doAssert lookup(directory, "Probe", Alice, false, "well")["reason"].getStr == "unknown"
  joinThread(server)
  ports.close()
  stopWorker()
  doAssert memories.locate(directory, "Probe", Alice, false, "well")["reason"].getStr == "unavailable"
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:9/v1")
  folks.start(root / "dumps", directory)
  let restarted = lookup(directory, "Probe", Alice, false, "well", "wait")
  doAssert restarted["ok"].getBool and restarted["z"].getFloat == 2.0, $restarted
  stopWorker()

proc nonFinite() =
  ## NaN and infinite coordinate text is never accepted as a location.
  let directory = root / "finite-facts"
  createDir(directory)
  for value in ["x=nan y=64 z=0", "NaN NaN NaN", "inf 64 0", "x=1 y=-inf z=1", "x=1e999 y=64 z=1"]:
    let saved = memories.execute(directory, "Probe", Alice, "Alice", false, "remember", "remember_fact",
      %*{"key": "spot", "value": value, "scope": "shared"}, "remember the spot", "")
    doAssert saved{"location"}.isNil, value
  for at in ["{\"x\":1e999,\"y\":64,\"z\":0}", "{\"x\":1,\"y\":-1e999,\"z\":0}"]:
    try:
      discard memories.execute(directory, "Probe", Alice, "Alice", false, "remember", "remember_fact",
        %*{"key": "camp", "value": "camp", "scope": "shared", "here": true}, "remember the camp is here", at)
      doAssert false, "a non-finite speaker position was saved"
    except ValueError:
      discard
  let saved = memories.execute(directory, "Probe", Alice, "Alice", false, "remember", "remember_fact",
    %*{"key": "spot", "value": "x=-3.5 y=64 z=7.25", "scope": "shared"}, "remember the spot is x=-3.5 y=64 z=7.25", "")
  doAssert saved["location"]["x"].getFloat == -3.5 and saved["location"]["z"].getFloat == 7.25

proc step() =
  ## Advance one server tick through the production policy.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)

proc lua(code: string): string =
  ## Evaluate Lua in the probe folk and fail on Lua errors.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc place(slot: int, id: int32, x, y, z: float) =
  ## Put a player in the world snapshot.
  world.write(playerSlot(slot) + PlayerEntityId, id)
  world.write(playerSlot(slot) + PlayerPosX, x)
  world.write(playerSlot(slot) + PlayerPosY, y)
  world.write(playerSlot(slot) + PlayerPosZ, z)

proc lastDecision(key: string): JsonNode =
  ## Return the latest production decision request queued for a key.
  for job in decide.exportState()["jobs"]:
    if job["key"].getStr == key: result = job
  doAssert result != nil, "no decision was requested for " & key

proc offered(job: JsonNode, action: string): bool =
  ## Whether a queued decision offers an action.
  for option in job["options"]:
    if option["key"].getStr == action: return true

proc spoken(): seq[FolkReply] =
  ## Drain delivered bot speech.
  while folks.pendingReplies() > 0: result.add folks.takeReply()

proc hear(id: int32, sender, text, actor: string, private = false): string =
  ## Deliver one human message and return its interpretation key.
  if private: policy.heardPrivate("Probe", id, sender, text, actor)
  else: policy.heard(id, sender, text, actor)
  step()
  result = lua("local c=memory.get('pending_chats') or {}; for i=#c,1,-1 do if not c[i].suspended then return c[i].key end end")

proc decided(key, choice: string, details = "") =
  ## Deliver a model decision for an interpretation stage.
  policy.deliverDecision(Decision(folk: "Probe", key: key, choice: choice, details: details))
  step()

proc continued(key: string): bool =
  ## Whether a received message was attached to an open clarification.
  lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & key & "' then return v.followUp~=nil end end; return false") == "true"

proc reset() =
  ## Clear request state between independent scenarios.
  discard lua("memory.set('pending_chats',nil); memory.set('requests',nil); memory.set('clarifications',nil); memory.set('capability_requests',nil)")
  discard spoken()

proc coldRestart() =
  ## Checkpoint, dispose and restore native state with server uptime restarting.
  policy.requestCheckpoint()
  for _ in 0..<1000:
    step()
    if policy.checkpointsReady(): break
  doAssert policy.checkpointsReady()
  let snapshot = policy.exportState()
  policy.shutdown()
  ticks = 3
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  discard lua("update=function() end")
  step()

proc ask(text: string, private = false): string =
  ## Leave a clarification open for Alice.
  result = hear(AliceId, "Alice", text, Alice, private)
  decided(result.replace("intent:", "chat_route:"), "task")
  decided(result, "craft_items", """{"items":[{"item":"thingamajig","count":3}],"name":""}""")
  discard spoken()

proc restartExpiry() =
  ## Clarification age is wall-clock time, so a server restart neither keeps
  ## an old question open for hours nor discards a fresh one.
  reset()
  for _ in 0..<5000: step()
  discard lua("local r={{id=1,kind='craft',status='queued',actor='" & Alice & "',outputs={{item='lantern',count=1}}}}; memory.set('requests',r)")
  let original = ask("please make 3 thingamajigs")
  doAssert lua("local c=memory.get('clarifications')[1]; return type(c.askedClock)=='number' and math.abs(c.askedClock-wallClock())<=5") == "true"
  coldRestart()
  doAssert lua("tick<memory.get('clarifications')[1].askedAt") == "true"
  # Unrelated speakers and channels stay separate after the restart.
  place(1, BobId, 0.5, 64.0, 0.5)
  doAssert not continued(hear(BobId, "Bob", "lanterns", Bob))
  doAssert not continued(hear(AliceId, "Alice", "lanterns", Alice, private = true))
  discard lua("memory.set('pending_chats',nil)")
  let answer = hear(AliceId, "Alice", "I meant 3 lanterns", Alice)
  doAssert continued(answer)
  decided(answer.replace("intent:", "chat_route:"), "task")
  decided(answer, "craft_items", """{"items":[{"item":"lantern","count":3}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==2 and r[1].id==1 and r[2].source.continues.key=='" & original & "'") == "true"

  # A question asked eleven minutes before the restart has expired, even
  # though uptime ticks went backwards; accepted work and pending text stay.
  discard lua("memory.set('requests',{{id=1,kind='craft',status='queued',actor='" & Alice & "',outputs={{item='lantern',count=1}}}})")
  discard ask("please make 3 whatchamacallits")
  discard lua("local c=memory.get('clarifications'); c[1].askedClock=c[1].askedClock-60*11; memory.set('clarifications',c)")
  let unanswered = hear(BobId, "Bob", "how are you today", Bob)
  coldRestart()
  doAssert lua("for _,c in ipairs(memory.get('pending_chats')) do if c.key=='" & unanswered & "' then return true end end; return false") == "true"
  let stale = hear(AliceId, "Alice", "I meant lanterns", Alice)
  doAssert not continued(stale)
  doAssert lua("#memory.get('clarifications')") == "0"
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].id==1") == "true"
  doAssert lua("for _,c in ipairs(memory.get('pending_chats')) do if c.key=='" & unanswered & "' then return true end end; return false") == "true"

  # Entries without a wall-clock time from an earlier uptime have unknown age.
  reset()
  discard ask("please make 3 doohickeys")
  discard lua("local c=memory.get('clarifications'); c[1].askedClock=nil; c[1].askedAt=tick+100000; memory.set('clarifications',c)")
  doAssert not continued(hear(AliceId, "Alice", "I meant lanterns", Alice))
  reset()
  discard ask("please make 3 doohickeys")
  discard lua("local c=memory.get('clarifications'); c[1].askedClock=nil; c[1].askedAt=tick-100; memory.set('clarifications',c)")
  doAssert continued(hear(AliceId, "Alice", "I meant lanterns", Alice))

proc gatherVersusSmelt() =
  ## Gathering a mineral extracts it from the world like mining; smelting
  ## processes supplied inputs. Neither substitutes for the other.
  for text in ["can you gather iron?", "please gather 12 iron for me", "collect some iron please",
      "could you find iron for the anvil", "gather iron ore and smelt it", "please obtain some coal"]:
    reset()
    let request = hear(AliceId, "Alice", text, Alice)
    decided(request.replace("intent:", "chat_route:"), "task")
    doAssert not lastDecision(request).offered("smelt_iron"), text
    decided(request, "smelt_iron")
    doAssert lua("#(memory.get('requests') or {})") == "0", text
    decided(request, "craft_items", """{"items":[{"item":"iron_ingot","count":12}],"name":""}""")
    doAssert lua("#(memory.get('requests') or {})") == "0", text
    decided(request, "unsupported_request")
    doAssert lua("local g=memory.get('capability_requests')[1]; return g.capability=='mining' and g.status=='missing' and g.actor=='" &
      Alice & "'") == "true", text
    let reply = spoken()
    doAssert reply.len == 1 and "can't mine ore" in reply[^1].text, text

  # Supplied iron, existing supplies and iron items keep their actions.
  reset()
  for text in ["please smelt the raw iron in the chest", "collect the raw iron from the chest and smelt it",
      "gather the iron from storage and turn it into ingots", "that's mine, smelt the iron we brought back from the mine"]:
    let smelt = hear(AliceId, "Alice", text, Alice)
    decided(smelt.replace("intent:", "chat_route:"), "task")
    doAssert lastDecision(smelt).offered("smelt_iron"), text
    decided(smelt, "smelt_iron")
    doAssert lua("local r=memory.get('requests'); return r[#r].kind=='smelt_iron' and r[#r].source.key=='" & smelt & "'") == "true", text
  for text in ["please craft an iron pickaxe", "find me an iron pickaxe to craft"]:
    reset()
    let craft = hear(AliceId, "Alice", text, Alice)
    decided(craft.replace("intent:", "chat_route:"), "task")
    decided(craft, "craft_items", """{"items":[{"item":"iron_pickaxe","count":1}],"name":""}""")
    doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='craft' and r[1].outputs[1].item=='iron_pickaxe'") == "true", text

  # A gathering answer to an open question keeps the original speaker and
  # quantity question, then records the gap once.
  reset()
  let unclear = ask("please get me 5 shiny things")
  let follow = hear(AliceId, "Alice", "I mean gather 5 iron", Alice)
  doAssert continued(follow)
  decided(follow.replace("intent:", "chat_route:"), "task")
  doAssert not lastDecision(follow).offered("smelt_iron")
  decided(follow, "unsupported_request")
  doAssert lua("local g=memory.get('capability_requests'); return #g==1 and g[1].capability=='mining' and g[1].continues.key=='" &
    unclear & "' and g[1].text:find('gather 5 iron',1,true)~=nil") == "true"
  doAssert lua("#(memory.get('requests') or {})") == "0"

proc coordinateAnswer() =
  ## A location answer is not a movement request, and an intervening recipe
  ## question leaves the private question open for exactly one continuation.
  reset()
  let original = hear(AliceId, "Alice", "please place 2 chests by the lighthouse", Alice, private = true)
  decided(original.replace("intent:", "chat_route:"), "task")
  decided(original, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"lighthouse"}""")
  doAssert lua("local c=memory.get('clarifications'); return #c==1 and c[1].key=='" & original & "' and c[1].recipient=='" & Alice & "'") == "true"
  let question = hear(AliceId, "Alice", "how do you craft a lantern?", Alice, private = true)
  decided(question.replace("intent:", "chat_route:"), "status")
  doAssert lua("#(memory.get('requests') or {})") == "0" and lua("#memory.get('clarifications')") == "1"
  let bob = hear(BobId, "Bob", "the lighthouse is at 5 64 5", Bob)
  doAssert not continued(bob)
  decided(bob.replace("intent:", "chat_route:"), "task")
  for action in ["come", "follow", "stay"]: doAssert not lastDecision(bob).offered(action), action
  decided(bob, "unsupported_request")
  let answer = hear(AliceId, "Alice", "it's at 30 70 -12", Alice, private = true)
  doAssert continued(answer)
  decided(answer.replace("intent:", "chat_route:"), "task")
  for action in ["come", "follow", "stay"]: doAssert not lastDecision(answer).offered(action), action
  decided(answer, "come")
  doAssert lua("#(memory.get('requests') or {})") == "0" and lua("#memory.get('clarifications')") == "1"
  decided(answer, "place_chests", """{"items":[{"item":"chest","count":2}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='place_chests' and r[1].count==2 and " &
    "r[1].target.x==30 and r[1].target.y==70 and r[1].target.z==-12 and r[1].actor=='" & Alice & "' and r[1].recipient=='" & Alice &
    "' and r[1].source.continues.key=='" & original & "'") == "true", lua("return tostring(#(memory.get('requests') or {}))")
  doAssert lua("#memory.get('clarifications')") == "0"
  # "Come to" with coordinates still offers movement.
  let come = hear(AliceId, "Alice", "come to 30 70 -12", Alice)
  decided(come.replace("intent:", "chat_route:"), "task")
  doAssert lastDecision(come).offered("come")

proc main() =
  ## Run the fact-cache, coordinate, restart-expiry and gather-intent regressions.
  createDir(root)
  defer: removeDir(root)
  cacheThroughWorker()
  nonFinite()

  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:9/v1")
  folks.start()
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  decide.start()
  decide.requestQuiescence()
  while not decide.quiescent(): sleep(1)
  defer:
    folks.requestStop()
    decide.requestStop()
    while not folks.stopped() or not decide.stopped(): sleep(1)
    folks.shutdown()
    decide.shutdown()
  folks.addFolk("Probe")
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 64.0)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(HeaderPlayerCount, 2'i32)
  place(0, AliceId, 11.5, 69.0, 13.5)
  place(1, BobId, 0.5, 64.0, 0.5)
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:lantern\nminecraft:iron_pickaxe\nminecraft:iron_ingot\nminecraft:raw_iron")
  policy.start("")
  defer: policy.shutdown()
  policy.addFolk("Probe", 7)
  step()
  discard lua("update=function() end")
  restartExpiry()
  gatherVersusSmelt()
  coordinateAnswer()

when isMainModule: main()
