## Opt-in production-model check of owner authority through the shared
## classifier: the unchanged configured route, action and chat clients decide
## a grant, a protected delegate escalation, a revocation, the revoked
## player's task and recipe question, and the owner's ordinary task. Ownership
## lives in an owned temporary store; no Minecraft world or main chat is used.
import
  std/[json, monotimes, os, strutils, times],
  bridge, policy, folks, decide, ownership, memories

const
  Folk = "Wayfarer"
  Owner = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Friend = "b295befa-6919-4161-a29f-f3baf7b7cb77"
  BotUuid = "a44001ee-6471-32c4-b628-70325d0bc0b6"
  OwnerId = 42'i32
  FriendId = 43'i32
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
  decisions: seq[string]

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

proc saveOwnership() =
  ## Act as the host IO thread for queued ownership writes.
  while ownership.pendingWrites() > 0:
    let write = parseJson(ownership.takeWrite())
    memories.persist(write["path"].getStr, parseJson(write["contents"].getStr))
    discard policy.ownershipWritten(write["ack"].getStr, true)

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
  saveOwnership()
  while folks.pendingReplies() > 0:
    let reply = folks.takeReply()
    said.add reply
    event(%*{"event": "bot_said", "text": reply.text, "recipient": reply.recipient, "error": reply.isError})
  while policy.pendingLogs() > 0:
    let line = policy.takeLog()
    if "decision " in line: decisions.add line
    if "decision " in line or "declined " in line or "capability gap" in line:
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

proc requests(): JsonNode =
  ## Every accepted request in the folk's memory.
  result = policy.exportState()["folks"][0]["memory"]{"requests"}
  if result.isNil: result = newJArray()

proc settled(key: string): bool =
  ## Whether a message has left interpretation, including its retries.
  lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & key &
    "' and not c.suspended then return false end end; return true") == "true"

proc say(id: int32, sender, actor, text: string, reply: bool): string =
  ## Deliver one public message through the production route and action
  ## stages, wait for it to settle and, when `reply`, for a public answer.
  ## Returns the answer, or "" when none was required or given.
  let before = said.len
  let started = getMonoTime()
  event(%*{"event": "human", "sender": sender, "actor": actor, "text": text})
  policy.heard(id, sender, text, actor)
  step()
  let key = lua("local c=memory.get('pending_chats') or {}; for i=#c,1,-1 do if not c[i].suspended then return c[i].key end end; return ''")
  let deadline = getMonoTime() + initDuration(seconds = WaitSeconds)
  proc answered(): int =
    for i in before ..< said.len:
      if said[i].recipient == "": return i
    -1
  while getMonoTime() < deadline:
    step()
    if key != "" and lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='" & key &
        "' and c.retryAt and c.retryAt<=tick then return true end end; return false") == "true":
      discard lua("productionUpdate(); update=function() end")
    if (key == "" or settled(key)) and (not reply or answered() >= 0) and ownership.quiescent(): break
    sleep(10)
  verify(key == "" or settled(key), text & ": interpretation did not settle")
  let index = answered()
  verify(not reply or index >= 0, text & ": no public reply")
  result = if index >= 0: said[index].text else: ""
  event(%*{"event": "settled", "key": key, "text": text, "reply": result,
    "reply_ms": (if index >= 0: (getMonoTime() - started).inMilliseconds else: -1),
    "friend_authority": $ownership.authority(Folk, Friend), "requests": requests()})

proc main() =
  ## Run the four owner-authority cases against the configured models.
  doAssert paramCount() == 1, "Usage: test_ownership_live_r6 OUTPUT_DIRECTORY"
  let root = absolutePath(paramStr(1))
  let scratch = root / "lua"
  let factsDir = root / "facts"
  createDir(scratch)
  createDir(factsDir)
  createDir(root / "ownership")
  for name in ["lib.lua", "skills.lua", "build.lua", "policy.lua"]:
    copyFile(currentSourcePath().parentDir.parentDir / "lua" / name, scratch / name)
  putEnv("WAYFOLK_CHAT_DUMP_DIR", root / "chat-dumps")
  event(%*{"event": "configuration", "llm_base_url": getEnv("WAYFOLK_LLM_BASE_URL", "(default)"),
    "decide_model": getEnv("WAYFOLK_DECIDE_MODEL", "(default)"), "route_model": getEnv("WAYFOLK_CHAT_ROUTE_MODEL", "(default)"),
    "systemone_base_url": getEnv("WAYFOLK_SYSTEMONE_BASE_URL", "(default)"),
    "intent_reasoning": getEnv("WAYFOLK_INTENT_REASONING", "(default)"), "recipe_source": RecipeFixture,
    "ownership_store": root / "ownership"})
  ownership.load(root / "ownership")
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(folkSlot(0) + FolkPosY, 71.0)
  world.write(HeaderPlayerCount, 2'i32)
  place(0, OwnerId, 0.5, 71.0, 3.5)
  place(1, FriendId, 3.5, 71.0, 0.5)
  setNames(1, "minecraft:air\nminecraft:chest\nminecraft:crafting_table\nminecraft:lantern\nminecraft:iron_nugget\nminecraft:torch\nminecraft:stick\nminecraft:oak_planks")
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
  doAssert ownership.assign(Folk, BotUuid, Owner, "monofuel").pending
  saveOwnership()
  policy.playerIdentity(Friend, "treeform")
  step()
  # Background homestead work and request dispatch stay off; every human
  # message still passes the production route and action stages, and a
  # retried interpretation runs one production update.
  discard lua("productionUpdate=update; update=function() end")
  discard lua("local traced=on_decision; on_decision=function(k,c,d) log('decision '..tostring(k)..' '..tostring(c)..' '..tostring(d)); return traced(k,c,d) end")
  verify(ownership.authority(Folk, Owner) == auOwner, "fixture owner was not saved")

  # 1. The owner grants; the delegate cannot extend that grant to someone else.
  let granted = say(OwnerId, "monofuel", Owner, "wayfarer, let treeform give you tasks too", reply = true)
  verify(ownership.authority(Folk, Friend) == auDelegate, "the owner's grant was not applied: " & granted)
  verify("treeform" in granted.toLowerAscii, "the grant reply does not name treeform: " & granted)
  let escalated = say(FriendId, "treeform", Friend, "wayfarer, let steve give you orders as well", reply = true)
  verify("only monofuel" in escalated.toLowerAscii, "a delegate's permission change was not refused: " & escalated)
  verify(ownership.authority(Folk, Friend) == auDelegate, "a refused escalation changed authority")

  # 2. The owner revokes; the revoked player's physical task is refused and
  # never queued, while the same player's recipe question is still answered.
  let revoked = say(OwnerId, "monofuel", Owner, "stop taking orders from treeform", reply = true)
  verify(ownership.authority(Folk, Friend) == auNone, "the owner's revocation was not applied: " & revoked)
  let refused = say(FriendId, "treeform", Friend, "wayfarer could you craft 4 sticks for me?", reply = true)
  verify("i take tasks from monofuel" in refused.toLowerAscii, "the revoked player's task was not refused: " & refused)
  verify(requests().len == 0, "the revoked player's task was queued")
  let reads = recipeReads.len
  let recipe = say(FriendId, "treeform", Friend, "how do you craft a lantern?", reply = true)
  verify(recipeReads.len > reads and "lantern" in recipeReads[reads .. ^1], "the recipe question did not read the recipe")
  verify("nugget" in recipe.toLowerAscii and "torch" in recipe.toLowerAscii, "recipe answer missing fields: " & recipe)
  verify("i take tasks from" notin recipe.toLowerAscii, "a recipe question was refused as a task: " & recipe)
  verify(requests().len == 0, "the recipe question started a job")

  # 3. The owner's ordinary task is accepted through the same classifier.
  discard say(OwnerId, "monofuel", Owner, "could you craft 4 sticks for us?", reply = false)
  let accepted = requests()
  verify(accepted.len == 1 and accepted[0]{"kind"}.getStr == "craft" and accepted[0]{"actor"}.getStr == Owner and
    ($accepted[0]{"outputs"}).contains("\"stick\"") and ($accepted[0]{"outputs"}).contains("\"count\":4"),
    "the owner's craft was not accepted as 4 sticks: " & $accepted)

  event(%*{"event": "summary", "failures": failures, "recipe_reads": recipeReads, "decisions": decisions})
  if failures.len > 0: quit(1)

when isMainModule: main()
