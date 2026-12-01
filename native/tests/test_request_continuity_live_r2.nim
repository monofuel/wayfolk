## Opt-in production-model check of taught places and mining intent: the
## unchanged configured route, action and chat clients and budgets, an owned
## isolated fact store and native snapshot, and no Minecraft world or main chat.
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

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
  failures: seq[string]
  said: seq[FolkReply]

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

proc step() =
  ## Advance the isolated snapshot; read tools observe nothing from a world.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)
  while policy.pendingQueries() > 0:
    let query = policy.takeQuery()
    policy.queryResult(query.id, query.folk, $(%*{"ok": false, "complete": false,
      "error": "isolated check: no world observation is available"}))
  while folks.pendingReplies() > 0:
    let reply = folks.takeReply()
    said.add reply
    event(%*{"event": "bot_said", "text": reply.text, "recipient": reply.recipient, "error": reply.isError})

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

proc requests(): JsonNode =
  ## Accepted request receipts in the isolated snapshot.
  result = policy.exportState()["folks"][0]["memory"]{"requests"}
  if result.isNil: result = newJArray()

proc settled(key: string): bool =
  ## Whether a message has left interpretation, including its retries.
  lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & key &
    "' and not c.suspended then return false end end; return true") == "true"

proc say(id: int32, sender, actor, text: string, private = false, reply = false): string =
  ## Deliver one message through the production route and action stages and
  ## wait for it to settle; `reply` also waits for the chat worker's answer.
  let before = said.len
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
    if (result == "" or settled(result)) and (not reply or said.len > before): break
    sleep(10)
  verify(result == "" or settled(result), text & ": interpretation did not settle")
  verify(not reply or said.len > before, text & ": no chat reply")
  event(%*{"event": "settled", "key": result, "retries": retried, "requests": requests()})

proc gaps(): JsonNode =
  ## Remembered capability gaps in the isolated snapshot.
  result = policy.exportState()["folks"][0]["memory"]{"capability_requests"}
  if result.isNil: result = newJArray()

proc lastSaid(): string =
  ## The bot's latest delivered speech.
  if said.len > 0: said[^1].text else: ""

proc facts(directory: string): JsonNode =
  ## The owned isolated fact store as persisted.
  parseJson(readFile(directory / (Folk & ".json")))["facts"]

proc reset() =
  ## Clear interpretation state between scenarios.
  discard lua("memory.set('pending_chats',nil); memory.set('requests',nil); memory.set('clarifications',nil); memory.set('capability_requests',nil)")

proc main() =
  ## Teach, refer to and protect named places; contrast mining and smelting.
  doAssert paramCount() == 1, "Usage: test_request_continuity_live_r2 OUTPUT_DIRECTORY"
  let root = absolutePath(paramStr(1))
  let scratch = root / "lua"
  let factsDir = root / "facts"
  createDir(scratch)
  createDir(factsDir)
  for name in ["lib.lua", "skills.lua", "build.lua", "policy.lua"]:
    copyFile(currentSourcePath().parentDir.parentDir / "lua" / name, scratch / name)
  # Two remembered towers make "the tower" ambiguous.
  writeFile(factsDir / (Folk & ".json"), $(%*{"schema": 1, "facts": [
    {"key": "north_tower", "value": "the tower at 10 80 10", "scope": "shared", "owner": Alice, "source": "monofuel"},
    {"key": "south_tower", "value": "the tower at 10 80 -90", "scope": "shared", "owner": Alice, "source": "monofuel"}]}))
  putEnv("WAYFOLK_CHAT_DUMP_DIR", root / "chat-dumps")
  event(%*{"event": "configuration", "llm_base_url": getEnv("WAYFOLK_LLM_BASE_URL", "(default)"),
    "decide_model": getEnv("WAYFOLK_DECIDE_MODEL", "(default)"), "route_model": getEnv("WAYFOLK_CHAT_ROUTE_MODEL", "(default)"),
    "systemone_base_url": getEnv("WAYFOLK_SYSTEMONE_BASE_URL", "(default)"),
    "intent_reasoning": getEnv("WAYFOLK_INTENT_REASONING", "(default)"), "facts": factsDir})
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(folkSlot(0) + FolkPosY, 71.0)
  world.write(HeaderPlayerCount, 2'i32)
  place(0, AliceId, -37.860667414165, 69.0, 9.5985907756771)
  place(1, BobId, 0.5, 64.0, 0.5)
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:crafting_table\nminecraft:raw_iron\nminecraft:iron_ingot\nminecraft:iron_ore\nminecraft:lantern")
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

  # 1. Teach a place by standing there: the actual remember tool must store
  # the server-captured speaker position, not literal text.
  discard say(AliceId, "monofuel", Alice, "please remember this is our mine entrance", reply = true)
  var taught: JsonNode
  for fact in facts(factsDir):
    if "mine" in fact["key"].getStr.toLowerAscii and fact{"location"} != nil: taught = fact
  verify(taught != nil and taught["location"]["source"].getStr == "captured speaker position" and
    abs(taught["location"]["x"].getFloat + 37.860667414165) < 1e-9 and abs(taught["location"]["z"].getFloat - 9.5985907756771) < 1e-9,
    "taught mine entrance did not store the captured speaker position: " & $facts(factsDir))
  event(%*{"event": "facts_after_teach", "facts": facts(factsDir)})

  # 2. A normal request elsewhere refers to the taught name.
  reset()
  place(0, AliceId, 15.5, 71.0, -10.5)
  discard say(AliceId, "monofuel", Alice, "please place 2 chests by the crafting table inside the mine entrance")
  let placed = requests()
  verify(placed.len == 1 and placed[0]{"kind"}.getStr == "place_chests" and
    abs(placed[0]{"target"}{"x"}.getFloat + 37.860667414165) < 1e-9 and
    placed[0]{"locationSource"}.getStr.startsWith("remembered place"),
    "named mine entrance request did not use the taught place: " & $placed & " said=" & lastSaid())

  # 3. A private place stays private; another player's public request asks.
  reset()
  place(0, AliceId, 100.5, 60.0, 100.5)
  discard say(AliceId, "monofuel", Alice, "remember this spot is my secret stash", private = true, reply = true)
  var stash: JsonNode
  for fact in facts(factsDir):
    if "stash" in fact["key"].getStr.toLowerAscii: stash = fact
  verify(stash != nil and stash["scope"].getStr == "private" and stash{"location"} != nil and
    stash["location"]["x"].getFloat == 100.5, "private stash was not stored privately with the captured position: " & $facts(factsDir))
  discard say(BobId, "Bob", Bob, "please place 2 chests at the secret stash")
  verify(requests().len == 0, "another player's request used a private place: " & $requests())
  verify("secret stash" in lastSaid().toLowerAscii and "remembered location" in lastSaid(), "unknown place did not ask: " & lastSaid())

  # 4. An ambiguous name asks instead of choosing one.
  reset()
  discard say(AliceId, "monofuel", Alice, "please place 2 chests by the tower")
  verify(requests().len == 0, "ambiguous tower was guessed: " & $requests())
  verify("more than one place" in lastSaid(), "ambiguous place did not ask: " & lastSaid())

  # 5. Gathering iron is mining, with or without a quantity; never smelting.
  for text in ["can you gather iron please?", "please gather 12 iron for the anvil"]:
    reset()
    discard say(AliceId, "monofuel", Alice, text)
    verify(requests().len == 0, text & ": accepted a substitute job: " & $requests())
    let gap = gaps()
    verify(gap.len == 1 and gap[0]{"capability"}.getStr == "mining", text & ": mining gap not recorded: " & $gap)
    verify("can't mine ore" in lastSaid(), text & ": reply was not truthful: " & lastSaid())

  # 6. Smelting supplied raw iron is still accepted (isolated; nothing runs).
  reset()
  discard say(AliceId, "monofuel", Alice, "please smelt the raw iron in the chest")
  verify(requests().len == 1 and requests()[0]{"kind"}.getStr == "smelt_iron", "supplied iron smelting was not accepted: " & $requests())

  # 7. A gathering answer to an open question continues the original request.
  reset()
  let original = say(AliceId, "monofuel", Alice, "please craft 3 thingamajigs")
  let asked = lua("#(memory.get('clarifications') or {})") == "1"
  event(%*{"event": "clarification", "open": asked, "said": lastSaid()})
  if asked:
    discard say(AliceId, "monofuel", Alice, "I mean gather 3 iron")
    let gap = gaps()
    verify(requests().len == 0, "follow-up accepted a substitute job: " & $requests())
    verify(gap.len == 1 and gap[0]{"capability"}.getStr == "mining" and gap[0]{"continues"}{"key"}.getStr == original,
      "follow-up mining gap did not continue the original request: " & $gap)
  else:
    event(%*{"event": "note", "detail": "model did not leave a clarification open; follow-up scenario skipped"})

  event(%*{"event": "summary", "failures": failures})
  if failures.len > 0: quit(1)

when isMainModule: main()
