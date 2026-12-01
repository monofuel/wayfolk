import
  std/[json, os, strutils],
  bridge, policy, folks, decide, memories

const
  Alice = "00000000-0000-0000-0000-00000000000a"
  Bob = "00000000-0000-0000-0000-00000000000b"
  AliceId = 42'i32
  BobId = 43'i32

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)
  root = getTempDir() / ("wayfolk-continuity-r1-" & $getCurrentProcessId())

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

proc reset() =
  ## Clear request state between independent scenarios.
  discard lua("memory.set('pending_chats',nil); memory.set('requests',nil); memory.set('clarifications',nil); memory.set('capability_requests',nil)")
  discard spoken()

proc writeFacts(facts: JsonNode) =
  ## Write a player-taught fact store as the chat worker persists it.
  createDir(root / "facts")
  writeFile(root / "facts" / "Probe.json", $(%*{"schema": 1, "facts": facts}))

proc continuity() =
  ## A clarification answer continues the original request exactly once,
  ## keeping its speaker, channel, message identity and captured position.
  reset()
  place(0, AliceId, 11.5, 69.0, 13.5)
  let original = hear(AliceId, "Alice", "wayfarer can you please make a double chest here in this room at the mine entrance? thank you", Alice)
  decided(original.replace("intent:", "chat_route:"), "task")
  decided(original, "craft_items", """{"items":[{"item":"double chest","count":1}],"name":""}""")
  let question = spoken()
  doAssert question.len == 1 and "couldn't match double chest" in question[0].text and question[0].recipient == ""
  doAssert lua("#memory.get('clarifications')") == "1"
  doAssert lua("local c=memory.get('clarifications')[1]; return c.key=='" & original & "' and c.actor=='" & Alice &
    "' and c.observed.x==11.5 and c.messageKey:find('^chat:')~=nil") == "true"
  doAssert lua("#(memory.get('requests') or {})") == "0"
  let originalMessage = lua("memory.get('clarifications')[1].messageKey")

  # Ordinary remarks and recipe questions answer without consuming the request.
  place(0, AliceId, 99.5, 70.0, 99.5)
  let remark = hear(AliceId, "Alice", "lol this cave is so dark", Alice)
  doAssert "Open question" in lastDecision(remark.replace("intent:", "chat_route:"))["state"].getStr
  decided(remark.replace("intent:", "chat_route:"), "chat")
  let recipe = hear(AliceId, "Alice", "what is the recipe for a chest?", Alice)
  decided(recipe.replace("intent:", "chat_route:"), "status")
  doAssert "what is the recipe for a chest?" in $folks.exportState()["jobs"]
  doAssert lua("#memory.get('clarifications')") == "1"
  doAssert lua("#(memory.get('requests') or {})") == "0"

  # Another player and the same player's private channel are separate scopes.
  place(1, BobId, 0.5, 64.0, 0.5)
  let other = hear(BobId, "Bob", "two chests side by side", Bob)
  doAssert lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & other & "' then return v.followUp==nil end end") == "true"
  let whisper = hear(AliceId, "Alice", "two chests side by side", Alice, private = true)
  doAssert lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & whisper & "' then return v.followUp==nil end end") == "true"
  discard lua("local c=memory.get('pending_chats'); for i=#c,1,-1 do if c[i].key=='" & other & "' or c[i].key=='" & whisper & "' then table.remove(c,i) end end; memory.set('pending_chats',c)")

  # The answer goes through the normal route and action stages with the
  # original request; it cannot become a factual memory without asking.
  let answer = hear(AliceId, "Alice", "oh double chest is 2 regular chests side by side", Alice)
  let routeJob = lastDecision(answer.replace("intent:", "chat_route:"))
  doAssert "make a double chest here in this room" in routeJob["state"].getStr
  decided(answer.replace("intent:", "chat_route:"), "task")
  let actionJob = lastDecision(answer)
  doAssert "Earlier unfinished request from <Alice>: wayfarer can you please make a double chest" in actionJob["state"].getStr
  doAssert "Latest reply: <Alice> oh double chest is 2 regular chests side by side" in actionJob["state"].getStr
  doAssert not actionJob.offered("remember_fact")
  decided(answer, "place_chests", """{"items":[{"item":"chest","count":2}],"name":""}""")
  doAssert lua("#memory.get('requests')") == "1"
  doAssert lua("local r=memory.get('requests')[1]; return r.kind=='place_chests' and r.count==2 and r.target.x==11.5 and r.target.z==13.5 and " &
    "r.actor=='" & Alice & "' and (r.recipient or '')=='' and r.locationSource=='captured speaker position'") == "true"
  doAssert lua("local s=memory.get('requests')[1].source; return s.continues.key=='" & original & "' and s.continues.messageKey=='" &
    originalMessage & "' and s.key=='" & answer & "' and s.text:find('make a double chest',1,true)~=nil and s.text:find('side by side',1,true)~=nil") == "true"
  doAssert lua("#memory.get('clarifications')") == "0"
  # A repeated delivery of the accepted decision cannot submit it again.
  decided(answer, "place_chests", """{"items":[{"item":"chest","count":2}],"name":""}""")
  doAssert lua("#memory.get('requests')") == "1"
  # A later message has nothing left to continue.
  let later = hear(AliceId, "Alice", "and two more side by side", Alice)
  doAssert lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & later & "' then return v.followUp==nil end end") == "true"

proc separateTask() =
  ## A different task during an open question is handled on its own: it
  ## cannot borrow the earlier request's words, location or receipt identity.
  reset()
  place(0, AliceId, 11.5, 69.0, 13.5)
  let house = hear(AliceId, "Alice", "Build a house near -70 72", Alice)
  decided(house.replace("intent:", "chat_route:"), "task")
  decided(house, "build_house", """{"items":[],"name":""}""")
  doAssert lua("local c=memory.get('clarifications'); return #c==1 and c[1].choice=='build_house' and not c[1].reinterpret") == "true"
  discard spoken()

  # A misrouted building action for an unrelated message stays rejected.
  let unrelated = hear(AliceId, "Alice", "Please craft two lanterns and put them in shared storage", Alice)
  decided(unrelated.replace("intent:", "chat_route:"), "task")
  doAssert not lastDecision(unrelated).offered("build_storage")
  decided(unrelated, "build_storage", """{"items":[],"name":""}""")
  doAssert lua("#(memory.get('requests') or {})") == "0"
  doAssert lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & unrelated &
    "' then return v.validationError~=nil end end") == "true"
  decided(unrelated, "craft_items", """{"items":[{"item":"lantern","count":2}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='craft' and r[1].source.continues==nil and " &
    "r[1].source.text=='Please craft two lanterns and put them in shared storage'") == "true"
  doAssert lua("local c=memory.get('clarifications'); return #c==1 and c[1].key=='" & house & "'") == "true"

  # The actual answer still continues the house request once.
  let answer = hear(AliceId, "Alice", "it is at -40 70 12", Alice)
  decided(answer.replace("intent:", "chat_route:"), "task")
  doAssert lastDecision(answer).offered("build_house")
  decided(answer, "build_house", """{"items":[],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==2 and r[2].kind=='house_building' and r[2].target.x==-40 and " &
    "r[2].locationSource=='explicit coordinates' and r[2].source.continues.key=='" & house & "'") == "true", lua("return #memory.get('requests')")
  doAssert lua("#memory.get('clarifications')") == "0"

proc privateAndExpiry() =
  ## Private clarifications stay private, survive a native restart and expire.
  reset()
  place(0, AliceId, -5.5, 70.0, 4.5)
  let original = hear(AliceId, "Alice", "please make 3 thingamajigs", Alice, private = true)
  decided(original.replace("intent:", "chat_route:"), "task")
  decided(original, "craft_items", """{"items":[{"item":"thingamajig","count":3}],"name":""}""")
  let question = spoken()
  doAssert question.len == 1 and question[0].recipient == Alice, "a private clarification leaked publicly"
  let public = hear(AliceId, "Alice", "lanterns", Alice)
  doAssert lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & public & "' then return v.followUp==nil end end") == "true"
  discard lua("memory.set('pending_chats',nil)")

  policy.requestCheckpoint()
  for _ in 0..<1000:
    step()
    if policy.checkpointsReady(): break
  doAssert policy.checkpointsReady()
  let snapshot = policy.exportState()
  policy.shutdown()
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  discard lua("update=function() end")

  let answer = hear(AliceId, "Alice", "I meant 3 lanterns", Alice, private = true)
  decided(answer.replace("intent:", "chat_route:"), "task")
  decided(answer, "craft_items", """{"items":[{"item":"lantern","count":3}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='craft' and r[1].outputs[1].item=='lantern' and r[1].outputs[1].count==3 and " &
    "r[1].recipient=='" & Alice & "' and r[1].source.continues.key=='" & original & "'") == "true"
  for reply in spoken(): doAssert reply.recipient == Alice

  let expired = hear(AliceId, "Alice", "please make 2 whatchamacallits", Alice)
  decided(expired.replace("intent:", "chat_route:"), "task")
  decided(expired, "craft_items", """{"items":[{"item":"whatchamacallit","count":2}],"name":""}""")
  discard lua("local c=memory.get('clarifications'); c[1].askedClock=c[1].askedClock-60*11; memory.set('clarifications',c)")
  let stale = hear(AliceId, "Alice", "lanterns", Alice)
  doAssert lua("local c=memory.get('pending_chats'); for _,v in ipairs(c) do if v.key=='" & stale & "' then return v.followUp==nil end end") == "true"
  doAssert lua("#memory.get('clarifications')") == "0"

proc mining() =
  ## Mining asks to gather ore in the world; smelting only processes supplies.
  reset()
  place(0, AliceId, 11.5, 69.0, 13.5)
  let mine = hear(AliceId, "Alice", "wayfarer can you mine for iron please?", Alice)
  decided(mine.replace("intent:", "chat_route:"), "task")
  doAssert not lastDecision(mine).offered("smelt_iron")
  decided(mine, "smelt_iron")
  doAssert lua("#(memory.get('requests') or {})") == "0"
  doAssert lua("local c=memory.get('pending_chats')[1]; return c.validationError:find('mine or dig',1,true)~=nil") == "true"
  decided(mine, "unsupported_request")
  doAssert lua("local g=memory.get('capability_requests')[1]; return g.capability=='mining' and g.status=='missing' and g.actor=='" & Alice & "'") == "true"
  let reply = spoken()
  doAssert reply.len == 1 and "can't mine ore" in reply[0].text and "smelt" in reply[0].text, $reply.len
  doAssert lua("#(memory.get('requests') or {})") == "0"

  let dig = hear(AliceId, "Alice", "could you dig up some iron ore", Alice)
  decided(dig.replace("intent:", "chat_route:"), "task")
  decided(dig, "craft_items", """{"items":[{"item":"raw_iron","count":4}],"name":""}""")
  doAssert lua("#(memory.get('requests') or {})") == "0"
  discard lua("memory.set('pending_chats',nil)")

  let stone = hear(AliceId, "Alice", "please mine 8 cobblestone for the walls", Alice)
  decided(stone.replace("intent:", "chat_route:"), "task")
  decided(stone, "craft_items", """{"items":[{"item":"cobblestone","count":8}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].outputs[1].item=='cobblestone'") == "true"

  for text in ["please smelt the raw iron in the chest", "smelt the iron we brought back from the mine", "that pickaxe is mine, smelt the raw iron"]:
    let smelt = hear(AliceId, "Alice", text, Alice)
    decided(smelt.replace("intent:", "chat_route:"), "task")
    doAssert lastDecision(smelt).offered("smelt_iron"), text
    decided(smelt, "smelt_iron")
    doAssert lua("local r=memory.get('requests'); return r[#r].kind=='smelt_iron' and r[#r].source.key=='" & smelt & "'") == "true", text

  # A mining follow-up to an open question keeps the mining intent.
  reset()
  let unclear = hear(AliceId, "Alice", "get me some shiny stuff", Alice)
  decided(unclear.replace("intent:", "chat_route:"), "task")
  decided(unclear, "craft_items", """{"items":[{"item":"shiny stuff","count":1}],"name":""}""")
  let follow = hear(AliceId, "Alice", "I mean go mine some iron", Alice)
  decided(follow.replace("intent:", "chat_route:"), "task")
  doAssert not lastDecision(follow).offered("smelt_iron")
  decided(follow, "unsupported_request")
  doAssert lua("local g=memory.get('capability_requests')[1]; return g.capability=='mining' and g.continues.key=='" & unclear & "'") == "true"
  doAssert lua("#memory.get('clarifications')") == "0"

proc taughtFacts() =
  ## Deictic facts store the captured speaker position; stated coordinates and
  ## legacy facts resolve without guessing; scope and ambiguity stay explicit.
  let directory = root / "unit-facts"
  createDir(directory)
  let here = $(%*{"x": -37.860667414165, "y": 69, "z": 9.5985907756771, "at": 5})
  let saved = memories.execute(directory, "Probe", Alice, "Alice", false, "remember", "remember_fact",
    %*{"key": "mine_entrance", "value": "mine entrance here", "scope": "shared"}, "please remember this is our mine entrance!", here)
  doAssert saved["location"]["x"].getFloat == -37.860667414165 and saved["location"]["source"].getStr == "captured speaker position"
  let stored = parseJson(readFile(directory / "Probe.json"))["facts"][0]
  doAssert stored["value"].getStr == "mine entrance here" and stored["location"]["z"].getFloat == 9.5985907756771
  doAssert stored["location"]["observedTick"].getInt == 5
  let recalled = memories.execute(directory, "Probe", Bob, "Bob", false, "", "recall_memory", %*{"query": "mine"})
  doAssert recalled["facts"][0]["location"]["y"].getFloat == 69.0
  let found = memories.locate(directory, "Probe", Bob, false, "the mine entrance")
  doAssert found["ok"].getBool and found["key"].getStr == "mine_entrance" and found["x"].getFloat == -37.860667414165

  # A typed flag carries the same evidence without relying on wording.
  discard memories.execute(directory, "Probe", Alice, "Alice", false, "remember", "remember_fact",
    %*{"key": "pumpkin_patch", "value": "our pumpkin patch", "scope": "shared", "here": true}, "remember this is the pumpkin patch", here)
  doAssert memories.locate(directory, "Probe", Alice, false, "pumpkin patch")["z"].getFloat == 9.5985907756771

  # Without a captured snapshot the speaker's place is unknown, so nothing is saved.
  let before = readFile(directory / "Probe.json")
  try:
    discard memories.execute(directory, "Probe", Alice, "Alice", false, "remember", "remember_fact",
      %*{"key": "lookout", "value": "the lookout is here", "scope": "shared"}, "remember the lookout is here", "")
    doAssert false, "a deictic fact without speaker evidence was saved"
  except ValueError as error:
    doAssert "not captured" in error.msg
  doAssert readFile(directory / "Probe.json") == before

  # Legacy and corrected live formats: literal text has no coordinates; a
  # stated correction resolves; nearby buildings are never substituted.
  let legacy = root / "legacy-facts"
  createDir(legacy)
  writeFile(legacy / "Probe.json", $(%*{"schema": 1, "facts": [
    {"key": "old_mine", "value": "old mine here", "scope": "shared", "owner": Alice, "source": "monofuel"},
    {"key": "mine_entrance_location", "value": "X=-37.860667414165, Y=69, Z=9.5985907756771", "scope": "shared", "owner": Alice, "source": "monofuel"},
    {"key": "tower", "value": "tower at 10 80 10", "scope": "shared", "owner": Alice, "source": "monofuel"},
    {"key": "tower_two", "value": "the other tower x=50 y=90 z=50", "scope": "shared", "owner": Bob, "source": "Bob"},
    {"key": "secret_cave", "value": "x 100 y 60 z 100", "scope": "private", "owner": Alice, "source": "Alice"}]}))
  # Lookups read only the cache the chat worker fills; a cold store is pending.
  doAssert memories.locate(legacy, "Probe", Alice, false, "old mine")["reason"].getStr == "pending"
  memories.service(legacy, "")
  doAssert memories.locate(legacy, "Probe", Alice, false, "old mine")["reason"].getStr == "no coordinates"
  doAssert memories.locate(legacy, "Probe", Alice, false, "mine entrance")["y"].getFloat == 69.0
  doAssert memories.locate(legacy, "Probe", Alice, false, "tower")["reason"].getStr == "ambiguous"
  doAssert memories.locate(legacy, "Probe", Alice, false, "workshop")["reason"].getStr == "unknown"
  doAssert memories.locate(legacy, "Probe", Alice, false, "secret cave")["reason"].getStr == "unknown"
  doAssert memories.locate(legacy, "Probe", Bob, true, "secret cave")["reason"].getStr == "unknown"
  doAssert memories.locate(legacy, "Probe", Alice, true, "secret cave")["x"].getFloat == 100.0

proc namedPlaces() =
  ## Physical requests use taught places, ask when unknown, and keep HERE.
  reset()
  memories.factsDirectory = root / "facts"
  writeFacts(%*[
    {"key": "mine_entrance_location", "value": "X=-37.860667414165, Y=69, Z=9.5985907756771", "scope": "shared", "owner": Alice, "source": "monofuel"},
    {"key": "secret_cave", "value": "secret cave", "scope": "private", "owner": Alice, "source": "Alice",
      "location": {"x": 100.5, "y": 60, "z": 100.5, "source": "captured speaker position"}}])
  memories.service(root / "facts", "")
  place(0, AliceId, 15.5, 71.0, -10.5)
  let mine = hear(AliceId, "Alice", "Please place the 2 chests by the crafting table inside the mine entrance", Alice)
  decided(mine.replace("intent:", "chat_route:"), "task")
  decided(mine, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"the mine entrance"}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].target.x==-37.860667414165 and r[1].target.y==69 and r[1].target.z==9.5985907756771 and " &
    "r[1].nearTable and r[1].locationSource=='remembered place mine_entrance_location'") == "true", lua("return tostring(#(memory.get('requests') or {}))")

  # HERE semantics stay with the captured speaker position.
  let here = hear(AliceId, "Alice", "place 2 chests here at the mine entrance", Alice)
  decided(here.replace("intent:", "chat_route:"), "task")
  decided(here, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"mine entrance"}""")
  doAssert lua("local r=memory.get('requests'); return #r==2 and r[2].target.x==15.5 and r[2].locationSource=='captured speaker position'") == "true"

  # Private places resolve only for their owner in private.
  reset()
  let publicCave = hear(AliceId, "Alice", "place 2 chests at the secret cave", Alice)
  decided(publicCave.replace("intent:", "chat_route:"), "task")
  decided(publicCave, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"secret cave"}""")
  doAssert lua("#(memory.get('requests') or {})") == "0"
  let ask = spoken()
  doAssert ask.len == 1 and "don't have a remembered location for secret cave" in ask[0].text and ask[0].recipient == ""
  discard lua("memory.set('clarifications',nil)")
  let privateCave = hear(AliceId, "Alice", "place 2 chests at the secret cave", Alice, private = true)
  decided(privateCave.replace("intent:", "chat_route:"), "task")
  decided(privateCave, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"secret cave"}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].target.x==100.5 and r[1].recipient=='" & Alice & "'") == "true"

  # An unknown place asks; the answer's coordinates continue the same request.
  reset()
  let portal = hear(AliceId, "Alice", "please place two chests by the nether portal", Alice)
  decided(portal.replace("intent:", "chat_route:"), "task")
  decided(portal, "place_chests", """{"items":[{"item":"chest","count":2}],"name":"nether portal"}""")
  doAssert lua("#(memory.get('requests') or {})") == "0"
  doAssert "nether portal" in spoken()[0].text
  # The earlier placement words do not block an unrelated crafting request.
  let lanterns = hear(AliceId, "Alice", "please craft 2 lanterns", Alice)
  decided(lanterns.replace("intent:", "chat_route:"), "task")
  doAssert lastDecision(lanterns).offered("craft_items")
  decided(lanterns, "craft_items", """{"items":[{"item":"lantern","count":2}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='craft' and r[1].source.continues==nil") == "true"
  discard lua("memory.set('requests',nil)")
  discard spoken()
  let coordinates = hear(AliceId, "Alice", "it is at -40 70 12", Alice)
  decided(coordinates.replace("intent:", "chat_route:"), "task")
  decided(coordinates, "place_chests", """{"items":[{"item":"chest","count":2}],"name":""}""")
  doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].target.x==-40 and r[1].target.z==12 and r[1].locationSource=='explicit coordinates' and " &
    "r[1].source.continues.key=='" & portal & "'") == "true"

  # Teaching a place hands the authoritative captured snapshot to the memory tool.
  reset()
  place(0, AliceId, -37.860667414165, 69.0, 9.5985907756771)
  let teach = hear(AliceId, "Alice", "please remember this is our mine entrance!", Alice)
  decided(teach.replace("intent:", "chat_route:"), "task")
  decided(teach, "remember_fact")
  let job = folks.exportState()["jobs"][^1]
  doAssert job["memoryAccess"].getStr == "remember" and job["actor"].getStr == Alice
  let speakerAt = job["speakerAt"].getStr
  doAssert parseJson(speakerAt)["x"].getFloat == -37.860667414165, speakerAt
  let saved = memories.execute(root / "taught", "Probe", Alice, "Alice", false, "remember", "remember_fact",
    %*{"key": "mine_entrance", "value": "mine entrance here", "scope": "shared"}, job["message"].getStr, speakerAt)
  doAssert saved["location"]["z"].getFloat == 9.5985907756771

proc main() =
  ## Run the request continuity, named-place and mining-intent regressions.
  createDir(root)
  defer: removeDir(root)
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
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:lantern\nminecraft:cobblestone\nminecraft:raw_iron")
  policy.start("")
  defer: policy.shutdown()
  policy.addFolk("Probe", 7)
  step()
  discard lua("update=function() end")
  continuity()
  separateTask()
  privateAndExpiry()
  mining()
  taughtFacts()
  namedPlaces()

when isMainModule: main()
