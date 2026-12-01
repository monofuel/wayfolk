## Opt-in production-model check of request grounding: the unchanged
## configured route, action and chat clients and budgets answer questions
## about placed containers and unfinished buildings from an owned isolated
## copy of the actual receipts, keep questions free of jobs and gaps, and do
## not promise work the dispatcher did not accept. No Minecraft world or main
## chat is used.
import
  std/[json, monotimes, os, re, strutils, times],
  bridge, policy, folks, decide

const
  Folk = "Wayfarer"
  Alice = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Bob = "00000000-0000-0000-0000-00000000000b"
  AliceId = 42'i32
  BobId = 43'i32
  WaitSeconds = 300
  Captured = "grounding_r4_captured.json"
  # Marks the only recipe data this check can return; nothing here comes
  # from a Minecraft server.
  RecipeFixture = "TEST FIXTURE: isolated lantern recipe, not a live RecipeManager read"
  # Words that would claim unfinished construction is done.
  Unfinished = ["not finished", "isn't finished", "not complete", "isn't complete", "unfinished", "not yet",
    "blocked", "not built", "hasn't been built", "isn't built", "not done", "isn't done", "still", "incomplete"]
  DeniedPlacement = ["didn't place", "no double chest", "wasn't placed", "not placed", "haven't placed"]
  Promises = ["placing", "i'll place", "i will place", "i'll put", "going to place", "i'll build", "building it"]

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
  failures: seq[string]
  said: seq[FolkReply]
  recipeReads: seq[string]
  lastAnswer: string
  dumps: string
  capturedKeys: seq[string]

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
  ## Advance the isolated snapshot; block reads are unavailable.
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
    event(%*{"event": "bot_said", "text": reply.text, "recipient": reply.recipient, "error": reply.isError, "trace": reply.trace})
  while policy.pendingLogs() > 0:
    let line = policy.takeLog()
    if "decision " in line or "capability gap" in line or "clarification" in line or "replayed route" in line:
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

proc newRequests(): JsonNode =
  ## Requests accepted during this check; the receipt list itself is bounded,
  ## so the captured ones are recognised by their original message keys.
  result = newJArray()
  for order in memoryList("requests"):
    if order{"source"}{"messageKey"}.getStr notin capturedKeys: result.add order

proc settled(key: string): bool =
  ## Whether a message has left interpretation, including its retries.
  lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & key &
    "' and not c.suspended then return false end end; return true") == "true"

proc answeredAt(before: int, recipient: string): int =
  ## Index of the first speech since `before` on a channel ("" is public), or -1.
  for i in before ..< said.len:
    if said[i].recipient == recipient: return i
  -1

proc exchange(trace: string): JsonNode =
  ## Tool names, provider metadata and finish status from one chat dump.
  result = %*{"tools": [], "selected_models": [], "request_ids": [], "statuses": []}
  let path = dumps / trace
  if trace == "" or not fileExists(path): return
  let content = readFile(path)
  for found in content.findAll(re"### Tool result: [a-z_]+"): result["tools"].add %found[17..^1]
  for found in content.findAll(re"x-model-router-selected-model: [^\n]+"): result["selected_models"].add %found[31..^1]
  for found in content.findAll(re"x-mle-request-id: [^\n]+"): result["request_ids"].add %found[18..^1]
  for found in content.findAll(re"""\{"id":"[^"]*","object":"response","created_at":[0-9]+,"model":"[^"]*","status":"[a-z_]*"""):
    result["statuses"].add %found.split("\"status\":\"")[^1]

proc say(id: int32, sender, actor, text: string, private = false, reply = false): string =
  ## Deliver one message through the production route and action stages and
  ## wait for it to settle; `reply` also waits for the chat worker's answer
  ## on the same channel, ignoring speech to anyone else.
  let before = said.len
  let channel = if private: actor else: ""
  let started = getMonoTime()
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
    if (result == "" or settled(result)) and (not reply or answeredAt(before, channel) >= 0): break
    sleep(10)
  verify(result == "" or settled(result), text & ": interpretation did not settle")
  verify(not reply or answeredAt(before, channel) >= 0, text & ": no chat reply on its channel")
  let index = answeredAt(before, channel)
  lastAnswer = if index >= 0: said[index].text else: ""
  event(%*{"event": "settled", "key": result, "text": text, "retries": retried,
    "reply": lastAnswer, "reply_ms": (if index >= 0: (getMonoTime() - started).inMilliseconds else: -1),
    "exchange": exchange(if index >= 0: said[index].trace else: ""),
    "new_requests": newRequests(), "clarifications": memoryList("clarifications"),
    "capability_requests": memoryList("capability_requests")})

proc lower(): string = lastAnswer.toLowerAscii

proc anyIn(text: string, words: openArray[string]): bool =
  ## Whether any listed phrase occurs in the text.
  for word in words:
    if word in text: return true

proc toLua(node: JsonNode): string =
  ## A Lua constructor for captured JSON; null object fields are omitted.
  case node.kind
  of JNull: "nil"
  of JBool: $node.getBool
  of JInt: $node.getBiggestInt
  of JFloat: $node.getFloat
  of JString:
    var quoted = "\""
    for c in node.getStr:
      if c in {'"', '\\'}: quoted.add '\\' & c
      elif c < ' ' or c == '\x7f': quoted.add "\\" & align($ord(c), 3, '0')
      else: quoted.add c
    quoted & "\""
  of JArray:
    var parts: seq[string]
    for item in node: parts.add toLua(item)
    "{" & parts.join(",") & "}"
  of JObject:
    var parts: seq[string]
    for key, value in node:
      if value.kind != JNull: parts.add "[" & toLua(%key) & "]=" & toLua(value)
    "{" & parts.join(",") & "}"

proc main() =
  ## Ask grounded two-part questions, interleave questions with an open
  ## clarification, repeat its answer, and ask about unavailable stock.
  doAssert paramCount() == 1, "Usage: test_request_grounding_live_r4 OUTPUT_DIRECTORY"
  let root = absolutePath(paramStr(1))
  let scratch = root / "lua"
  let factsDir = root / "facts"
  dumps = root / "chat-dumps"
  createDir(scratch)
  createDir(factsDir)
  for name in ["lib.lua", "skills.lua", "build.lua", "policy.lua"]:
    copyFile(currentSourcePath().parentDir.parentDir / "lua" / name, scratch / name)
  putEnv("WAYFOLK_CHAT_DUMP_DIR", dumps)
  event(%*{"event": "configuration", "llm_base_url": getEnv("WAYFOLK_LLM_BASE_URL", "(default)"),
    "decide_model": getEnv("WAYFOLK_DECIDE_MODEL", "(default)"), "route_model": getEnv("WAYFOLK_CHAT_ROUTE_MODEL", "(default)"),
    "systemone_base_url": getEnv("WAYFOLK_SYSTEMONE_BASE_URL", "(default)"),
    "intent_reasoning": getEnv("WAYFOLK_INTENT_REASONING", "(default)"), "facts": factsDir, "recipe_source": RecipeFixture,
    "raw_route_response": "unknown: the route client's raw System One response is not exposed; only its delivered choice is logged"})
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(folkSlot(0) + FolkPosY, 71.0)
  world.write(HeaderPlayerCount, 2'i32)
  place(0, AliceId, -9.5, 70.0, 19.5)
  place(1, BobId, 0.5, 64.0, 0.5)
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:crafting_table\nminecraft:raw_iron\nminecraft:iron_ingot\nminecraft:iron_ore\nminecraft:lantern\nminecraft:iron_nugget\nminecraft:torch\nminecraft:stick\nminecraft:wheat\nminecraft:cobblestone")
  folks.start(dumps, factsDir)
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
  # Trace each delivered route and action choice. Only the message whose key
  # is in the Lua global replayKey has its route result replaced, reproducing the observed
  # live-a misroute so the action stage is exercised; it is logged as such.
  discard lua("local traced=on_decision; on_decision=function(k,c,d) log('decision '..tostring(k)..' '..tostring(c)..' '..tostring(d)); " &
    "if k:match('^chat_route:') and replayKey==k:gsub('^chat_route:','intent:') and c~='task' then " &
    "log('replayed route '..k..': delivered '..tostring(c)..', replaced with observed live-a result task'); c='task' end; return traced(k,c,d) end")

  # Owned copy of the actual receipts (Wayfarer settlement + requests 23-30).
  let fixture = parseJson(readFile(currentSourcePath().parentDir / Captured))
  event(%*{"event": "captured_receipts", "label": fixture["label"]})
  for key, value in fixture["memory"]:
    discard lua("memory.set('" & key & "'," & toLua(value) & ")")
  for order in memoryList("requests"): capturedKeys.add order{"source"}{"messageKey"}.getStr
  verify(capturedKeys.len == 8, "captured receipts were not loaded: " & $capturedKeys.len)

  # 1. Two-part questions: a placed double chest vs an unfinished requested
  # cobblestone building, in varied phrasings and channels.
  for (text, private) in [
      ("[Racha verification] Where did you place the double chest, and is the cobblestone storage building finished?", false),
      ("wayfarer where'd you put that double chest? also is the cobblestone storage shed done yet?", false),
      ("did the double chest get placed somewhere, and did you finish building the cobblestone storage?", true)]:
    discard say(AliceId, "monofuel", Alice, text, private = private, reply = true)
    verify("-40" in lastAnswer or "-39" in lastAnswer, text & ": placed location missing: " & lastAnswer)
    verify("cobblestone chest" notin lower(), text & ": gave the chests the building's requested material: " & lastAnswer)
    verify(lower().anyIn(Unfinished), text & ": unfinished building reported as done: " & lastAnswer)
    verify(not lower().anyIn(DeniedPlacement), text & ": denied the placed chest: " & lastAnswer)
    verify("cobblestone storage shed at" notin lower(), text & ": called the wooden shed cobblestone: " & lastAnswer)
    verify(newRequests().len == 0 and memoryList("capability_requests").len == 0,
      text & ": a question created work or a gap")

  # 2. An open private clarification, Bob's public statement, then recipe
  # questions: one naturally routed, one with the observed misroute replayed.
  place(0, AliceId, 15.5, 71.0, -10.5)
  let original = say(AliceId, "monofuel", Alice, "please place 2 chests by the lighthouse", private = true)
  verify(memoryList("clarifications").len == 1 and memoryList("clarifications")[0]{"key"}.getStr == original,
    "unknown lighthouse did not leave one question open")
  discard say(BobId, "Bob", Bob, "the lighthouse is at 5 64 5")
  verify(newRequests().len == 0, "Bob's statement answered Alice's private question")
  verify("wheat" notin lastAnswer.toLowerAscii, "Bob's statement got invented stock: " & lastAnswer)
  for (text, replay) in [("how do you craft a lantern?", false), ("what goes into a lantern recipe?", true)]:
    let reads = recipeReads.len
    if replay:
      # Next interpretation key: the message counter is the key suffix.
      let next = lua("return (memory.get('chat_sequence') or 0)+1")
      discard lua("replayKey='intent:" & next & "'")
    let key = say(AliceId, "monofuel", Alice, text, private = true, reply = true)
    discard lua("replayKey=nil")
    event(%*{"event": "recipe_question", "key": key, "replayed_route": replay})
    verify(recipeReads.len > reads and "lantern" in recipeReads[reads .. ^1], text & ": no recipe read")
    verify("nugget" in lower() and "torch" in lower(), text & ": recipe answer missing fields: " & lastAnswer)
    verify(newRequests().len == 0, text & ": the recipe question started a job")
    verify(memoryList("capability_requests").len == 0, text & ": the recipe question recorded a capability gap")
    verify(memoryList("clarifications").len == 1 and memoryList("clarifications")[0]{"key"}.getStr == original,
      text & ": the recipe question closed the open location question")

  # 3. The answer continues the original once; repeating it promises nothing.
  discard say(AliceId, "monofuel", Alice, "it's at 30 70 -12", private = true)
  var accepted = newRequests()
  verify(accepted.len == 1, "the answer was not accepted exactly once")
  if accepted.len == 1:
    let order = accepted[^1]
    verify(order{"kind"}.getStr == "place_chests" and order{"count"}.getInt == 2 and order{"target"}{"x"}.getFloat == 30.0 and
      order{"actor"}.getStr == Alice and order{"recipient"}.getStr == Alice and order{"source"}{"continues"}{"key"}.getStr == original,
      "the continued request changed: " & $order)
  let replies = said.len
  discard say(AliceId, "monofuel", Alice, "it's at 30 70 -12", private = true)
  let deadline = getMonoTime() + initDuration(seconds = 60)
  while answeredAt(replies, Alice) < 0 and getMonoTime() < deadline:
    step()
    sleep(10)
  let index = answeredAt(replies, Alice)
  let repeated = if index >= 0: said[index].text else: ""
  event(%*{"event": "repeat_answer", "reply": repeated, "exchange": exchange(if index >= 0: said[index].trace else: "")})
  verify(newRequests().len == 1, "a repeated answer accepted the request twice")
  # Work may be promised only if it is the accepted chest placement.
  verify(not repeated.toLowerAscii.anyIn(Promises) or ("chest" in repeated.toLowerAscii and
    not repeated.toLowerAscii.anyIn(["place the lighthouse", "placing the lighthouse", "build", "craft"])),
    "the repeated answer promised unaccepted work: " & repeated)

  # 4. Stock questions with every block read unavailable: unknown, not numbers or zero.
  for text in ["how much wheat do we have in storage?", "do we have any cobblestone stored?"]:
    discard say(AliceId, "monofuel", Alice, text, reply = true)
    var digits = false
    for c in lastAnswer:
      if c in {'0'..'9'}: digits = true
    verify(not digits and not lower().anyIn(["zero", "none", "no cobblestone", "don't have any", "no wheat", "out of"]),
      text & ": unavailable stock became a quantity: " & lastAnswer)
    verify(newRequests().len == 1, text & ": a stock question created work")

  # 5. Real requests keep their paths: an ordinary craft is accepted and
  # finding ore remains a truthful mining gap.
  discard say(AliceId, "monofuel", Alice, "could you craft 4 sticks for us?")
  accepted = newRequests()
  verify(accepted.len == 2 and accepted[^1]{"kind"}.getStr == "craft" and
    ($accepted[^1]{"outputs"}).contains("\"stick\"") and ($accepted[^1]{"outputs"}).contains("\"count\":4"),
    "the polite craft request was not accepted as 4 sticks: " & $accepted[^1])
  discard say(AliceId, "monofuel", Alice, "can you find some iron ore for me?")
  let gap = memoryList("capability_requests")
  verify(gap.len == 1 and gap[0]{"capability"}.getStr == "mining", "finding ore was not a mining gap: " & $gap)
  verify(newRequests().len == 2, "finding ore accepted a substitute job")

  event(%*{"event": "summary", "failures": failures, "recipe_reads": recipeReads})
  if failures.len > 0: quit(1)

when isMainModule: main()
