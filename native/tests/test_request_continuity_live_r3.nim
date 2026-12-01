## Opt-in production-model check of taught-place provenance and a multi-turn
## clarification interrupted by a recipe question: the unchanged configured
## route, action and chat clients and budgets, an owned isolated fact store and
## native snapshot, and no Minecraft world or main chat.
import
  std/[json, monotimes, os, strutils, times],
  bridge, policy, folks, decide

const
  Folk = "Wayfarer"
  Alice = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Bob = "00000000-0000-0000-0000-00000000000b"
  AliceId = 42'i32
  BobId = 43'i32
  WaitSeconds = 300
  # Marks the only recipe data this check can return; nothing here comes
  # from a Minecraft server.
  RecipeFixture = "TEST FIXTURE: isolated lantern recipe, not a live RecipeManager read"

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
  failures: seq[string]
  said: seq[FolkReply]
  recipeReads: seq[string]
  lastAnswer: string

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

proc event(node: JsonNode) =
  ## Emit one evidence line with a UTC timestamp.
  node["at_utc"] = %getTime().utc.format("yyyy-MM-dd HH:mm:ss")
  echo $node

proc verify(condition: bool, detail: string) =
  ## Retain every failed expectation and report them together.
  if not condition:
    failures.add detail
    event(%*{"event": "failure", "detail": detail})

proc recipeAnswer(item: string): JsonNode =
  ## The fixture recipe read: a lantern, or no fixed recipe for anything else.
  if item != "lantern":
    return %*{"ok": true, "complete": true, "minecraft_version": "1.20.1", "source": RecipeFixture,
      "item": "minecraft:" & item, "recipes": []}
  let nugget = %*{"constraint": {"item": "minecraft:iron_nugget"}, "example_items": ["minecraft:iron_nugget"], "examples_only": true}
  let torch = %*{"constraint": {"item": "minecraft:torch"}, "example_items": ["minecraft:torch"], "examples_only": true}
  %*{"ok": true, "complete": true, "minecraft_version": "1.20.1", "source": RecipeFixture, "scope": "fixed recipes only",
    "recipes": [{"id": "minecraft:lantern", "type": "minecraft:crafting", "output_count": 1, "requires_crafting_table": true,
      "width": 3, "height": 3, "ingredients_complete": true,
      "slots": [nugget, nugget, nugget, nugget, torch, nugget, nugget, nugget, nugget]}]}

proc step() =
  ## Advance the isolated snapshot; only the marked recipe fixture answers reads.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)
  while policy.pendingQueries() > 0:
    let query = policy.takeQuery()
    if query.kind == "recipe":
      let item = parseJson(query.name)["item"].getStr
      recipeReads.add item
      event(%*{"event": "recipe_fixture_read", "item": item})
      policy.queryResult(query.id, query.folk, $recipeAnswer(item))
    else:
      policy.queryResult(query.id, query.folk, $(%*{"ok": false, "complete": false,
        "error": "isolated check: no world observation is available"}))
  while folks.pendingReplies() > 0:
    let reply = folks.takeReply()
    said.add reply
    event(%*{"event": "bot_said", "text": reply.text, "recipient": reply.recipient, "error": reply.isError})
  while policy.pendingLogs() > 0:
    let line = policy.takeLog()
    if "decision " in line or "capability gap" in line or "clarification" in line:
      event(%*{"event": "policy_log", "line": line})

proc lua(code: string): string =
  ## Evaluate Lua in the isolated folk and fail on a Lua error.
  result = evalLua(Folk, code)
  doAssert not result.startsWith("error:"), result

proc place(slot: int, id: int32, x, y, z: float) =
  ## Put a player in the snapshot.
  world.write(playerSlot(slot) + PlayerEntityId, id)
  world.write(playerSlot(slot) + PlayerPosX, x)
  world.write(playerSlot(slot) + PlayerPosY, y)
  world.write(playerSlot(slot) + PlayerPosZ, z)

proc memoryList(name: string): JsonNode =
  ## One list from the isolated snapshot's folk memory.
  result = policy.exportState()["folks"][0]["memory"]{name}
  if result.isNil: result = newJArray()

proc settled(key: string): bool =
  ## Whether a message has left interpretation, including its retries.
  lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & key &
    "' and not c.suspended then return false end end; return true") == "true"

proc answered(before: int, recipient: string): JsonNode =
  ## The first speech since `before` addressed to a recipient ("" is public).
  for i in before ..< said.len:
    if said[i].recipient == recipient: return %said[i].text

proc say(id: int32, sender, actor, text: string, private = false, reply = false): string =
  ## Deliver one message through the production route and action stages and
  ## wait for it to settle; `reply` also waits for the chat worker's answer
  ## on the same channel, ignoring speech to anyone else.
  let before = said.len
  let channel = if private: actor else: ""
  event(%*{"event": "human", "sender": sender, "text": text, "private": private})
  if private: policy.heardPrivate(Folk, id, sender, text, actor)
  else: policy.heard(id, sender, text, actor)
  step()
  result = lua("local c=memory.get('pending_chats') or {}; for i=#c,1,-1 do if not c[i].suspended then return c[i].key end end; return ''")
  let deadline = getMonoTime() + initDuration(seconds = WaitSeconds)
  var retried = 0
  while getMonoTime() < deadline:
    step()
    if result != "" and lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & result &
        "' and c.retryAt and c.retryAt<=tick then return true end end; return false") == "true":
      inc retried
      discard lua("productionUpdate(); update=function() end")
    if (result == "" or settled(result)) and (not reply or answered(before, channel) != nil): break
    sleep(10)
  verify(result == "" or settled(result), text & ": interpretation did not settle")
  verify(not reply or answered(before, channel) != nil, text & ": no chat reply on its channel")
  lastAnswer = answered(before, channel).getStr
  event(%*{"event": "settled", "key": result, "retries": retried, "requests": memoryList("requests"),
    "clarifications": memoryList("clarifications")})

proc lastSaid(): string =
  ## The bot's latest delivered speech.
  if said.len > 0: said[^1].text else: ""

proc facts(directory: string): JsonNode =
  ## The owned isolated fact store as persisted.
  let path = directory / (Folk & ".json")
  if fileExists(path): parseJson(readFile(path))["facts"] else: newJArray()

proc reset() =
  ## Clear interpretation state between scenarios.
  discard lua("memory.set('pending_chats',nil); memory.set('requests',nil); memory.set('clarifications',nil); memory.set('capability_requests',nil)")

proc main() =
  ## Teach places with provenance, then hold a clarification across a recipe question.
  doAssert paramCount() == 1, "Usage: test_request_continuity_live_r3 OUTPUT_DIRECTORY"
  let root = absolutePath(paramStr(1))
  let scratch = root / "lua"
  let factsDir = root / "facts"
  createDir(scratch)
  createDir(factsDir)
  for name in ["lib.lua", "skills.lua", "build.lua", "policy.lua"]:
    copyFile(currentSourcePath().parentDir.parentDir / "lua" / name, scratch / name)
  putEnv("WAYFOLK_CHAT_DUMP_DIR", root / "chat-dumps")
  event(%*{"event": "configuration", "llm_base_url": getEnv("WAYFOLK_LLM_BASE_URL", "(default)"),
    "decide_model": getEnv("WAYFOLK_DECIDE_MODEL", "(default)"), "route_model": getEnv("WAYFOLK_CHAT_ROUTE_MODEL", "(default)"),
    "systemone_base_url": getEnv("WAYFOLK_SYSTEMONE_BASE_URL", "(default)"),
    "intent_reasoning": getEnv("WAYFOLK_INTENT_REASONING", "(default)"), "facts": factsDir, "recipe_source": RecipeFixture})
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(folkSlot(0) + FolkPosY, 71.0)
  world.write(HeaderPlayerCount, 2'i32)
  place(0, AliceId, -37.860667414165, 69.0, 9.5985907756771)
  place(1, BobId, 0.5, 64.0, 0.5)
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:crafting_table\nminecraft:raw_iron\nminecraft:iron_ingot\nminecraft:iron_ore\nminecraft:lantern\nminecraft:iron_nugget\nminecraft:torch")
  folks.start(root / "chat-dumps", factsDir)
  folks.addFolk(Folk)
  decide.start()
  policy.start(scratch)
  defer:
    folks.requestQuiescence()
    decide.requestQuiescence()
    while not folks.quiescent() or not decide.quiescent(): sleep(10)
    folks.requestStop()
    decide.requestStop()
    while not folks.stopped() or not decide.stopped(): sleep(10)
    policy.shutdown()
    folks.shutdown()
    decide.shutdown()
  policy.addFolk(Folk, 7)
  step()
  discard lua("productionUpdate=update; update=function() end")
  # Trace each delivered route and action choice; the decision itself is unchanged.
  discard lua("local traced=on_decision; on_decision=function(k,c,d) log('decision '..tostring(k)..' '..tostring(c)..' '..tostring(d)); return traced(k,c,d) end")

  # 1. Deictic teaching still stores the captured speaker position under the
  # provenance check.
  discard say(AliceId, "monofuel", Alice, "please remember this is our mine entrance", reply = true)
  var taught: JsonNode
  for fact in facts(factsDir):
    if "mine" in fact["key"].getStr.toLowerAscii and fact{"location"} != nil: taught = fact
  verify(taught != nil and taught["location"]["source"].getStr == "captured speaker position" and
    abs(taught["location"]["x"].getFloat + 37.860667414165) < 1e-9, "deictic teaching lost the captured position: " & $facts(factsDir))

  # 2. A place named without any location is never given invented coordinates.
  reset()
  discard say(AliceId, "monofuel", Alice, "please remember the old mill", reply = true)
  var mill: JsonNode
  for fact in facts(factsDir):
    if "mill" in fact["key"].getStr.toLowerAscii: mill = fact
  verify(mill.isNil or mill{"location"}.isNil, "the old mill received coordinates the player never gave: " & $facts(factsDir))
  verify(not ("saved" in lastAnswer.toLowerAscii and mill.isNil), "the bot claimed an unsaved memory: " & lastAnswer)
  event(%*{"event": "facts_after_teaching", "facts": facts(factsDir)})

  # 3. Private request for an unknown place, an unrelated public message from
  # Bob, a private recipe question, then the location answer.
  reset()
  place(0, AliceId, 15.5, 71.0, -10.5)
  let original = say(AliceId, "monofuel", Alice, "please place 2 chests by the lighthouse", private = true)
  let questions = memoryList("clarifications")
  verify(memoryList("requests").len == 0 and questions.len == 1 and questions[0]{"actor"}.getStr == Alice and
    questions[0]{"recipient"}.getStr == Alice and questions[0]{"key"}.getStr == original,
    "unknown lighthouse did not leave one private question open: " & $questions & " said=" & lastSaid())
  verify(said.len > 0 and said[^1].recipient == Alice and "lighthouse" in lastSaid().toLowerAscii,
    "the location question was not asked privately: " & lastSaid())
  discard say(BobId, "Bob", Bob, "the lighthouse is at 5 64 5")
  verify(memoryList("requests").len == 0, "another player's message answered the private question: " & $memoryList("requests"))
  let readsBefore = recipeReads.len
  discard say(AliceId, "monofuel", Alice, "how do you craft a lantern?", private = true, reply = true)
  verify(recipeReads.len > readsBefore and "lantern" in recipeReads[readsBefore .. ^1],
    "the recipe question did not read the recipe fixture: " & $recipeReads)
  verify(memoryList("requests").len == 0, "the recipe question started a job: " & $memoryList("requests"))
  verify(memoryList("clarifications").len == 1 and memoryList("clarifications")[0]{"key"}.getStr == original,
    "the recipe question closed the open location question: " & $memoryList("clarifications"))
  event(%*{"event": "recipe_answer", "text": lastAnswer})
  discard say(AliceId, "monofuel", Alice, "it's at 30 70 -12", private = true)
  let accepted = memoryList("requests")
  verify(accepted.len == 1, "the answer was not accepted exactly once: " & $accepted)
  if accepted.len == 1:
    let order = accepted[0]
    verify(order{"kind"}.getStr == "place_chests" and order{"count"}.getInt == 2,
      "the continued request changed kind or quantity: " & $order)
    verify(order{"target"}{"x"}.getFloat == 30.0 and order{"target"}{"y"}.getFloat == 70.0 and order{"target"}{"z"}.getFloat == -12.0,
      "the continued request lost the answered location: " & $order)
    verify(order{"actor"}.getStr == Alice and order{"recipient"}.getStr == Alice,
      "the continued request lost its actor or private channel: " & $order)
    verify(order{"source"}{"continues"}{"key"}.getStr == original,
      "the continued request did not record the original message: " & $order)
  verify(memoryList("clarifications").len == 0, "the answered question stayed open: " & $memoryList("clarifications"))
  discard say(AliceId, "monofuel", Alice, "it's at 30 70 -12", private = true)
  verify(memoryList("requests").len == 1, "a repeated answer accepted the request twice: " & $memoryList("requests"))

  # 4. Finding ore is mining, a truthful capability gap, not a substitute job.
  reset()
  discard say(AliceId, "monofuel", Alice, "can you find some iron ore for me?")
  let gap = memoryList("capability_requests")
  verify(memoryList("requests").len == 0, "finding ore accepted a substitute job: " & $memoryList("requests"))
  verify(gap.len == 1 and gap[0]{"capability"}.getStr == "mining", "finding ore was not a mining gap: " & $gap)
  verify("can't mine ore" in lastSaid(), "the mining reply was not truthful: " & lastSaid())

  event(%*{"event": "summary", "failures": failures, "recipe_reads": recipeReads})
  if failures.len > 0: quit(1)

when isMainModule: main()
