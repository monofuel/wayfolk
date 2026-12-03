## Opt-in check of the configured production factual client (endpoint, model,
## budgets and timeouts unchanged) on the retained voice-trial cases:
## an unknown plural item name, three general Minecraft questions without a
## sourced note (one held out) and a partly observed storage search. World reads come from
## owned fixtures; no live world, request or job is touched. Prints one JSON
## receipt per question.

import
  std/[json, monotimes, os, strutils, times],
  bridge, policy, folks

const
  Owner = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  ReplyDeadlineSeconds = 130

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
  failures: seq[string]

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)
  dumpDir = getEnv("WAYFOLK_CHAT_DUMP_DIR", "chat-dumps/voice-facts-live-" & $getCurrentProcessId())

proc step() =
  ## Answer registry and chest reads from owned fixtures.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)
  while policy.pendingQueries() > 0:
    let query = policy.takeQuery()
    if query.kind == "recipe":
      let item = parseJson(query.name)["item"].getStr
      policy.queryResult(query.id, query.folk, $(%*{"ok": true, "complete": true, "recipes": [],
        "registered_item": item in ["diamond", "wheat_seeds", "beetroot_seeds", "wheat"]}))
    elif query.kind == "inspectSharedStorage":
      let x = parseJson(query.name)["x"].getInt
      let response =
        if x == 7: %*{"ok": true, "block": "chest", "containerSlots": 27, "items": [
          {"item": "wheat_seeds", "count": 12}, {"item": "wheat", "count": 9}, {"item": "beetroot_seeds", "count": 3}]}
        elif x == 10: %*{"ok": true, "block": "chest", "containerSlots": 27, "items": [{"item": "cobblestone", "count": 64}]}
        else: %*{"ok": false, "error": "block unavailable or outside observation range"}
      policy.queryResult(query.id, query.folk, $response)

proc verify(condition: bool, detail: string) =
  ## Keep every failed expectation and fail after all questions ran.
  if not condition:
    failures.add detail
    stderr.writeLine("voice facts check failed: " & detail)

proc ask(message: string): string =
  ## Ask through the private factual path and print a receipt.
  let started = getMonoTime()
  folks.onPrivateChat("Wayfarer", Owner, "monofuel", message)
  folks.reply("Wayfarer", "Answer using focused read tools: inspect_storage for stored supplies. " &
    "Use lookup_minecraft_fact for other version-specific Minecraft knowledge.", message, false, true, Owner, Owner)
  let deadline = started + initDuration(seconds = ReplyDeadlineSeconds)
  while folks.pendingReplies() == 0:
    doAssert getMonoTime() < deadline, "factual worker did not return"
    step()
    sleep(2)
  let reply = folks.takeReply()
  result = reply.text
  echo $(%*{"input": message, "reply": result, "elapsed_ms": (getMonoTime() - started).inMilliseconds,
    "trace": reply.trace, "error": reply.isError})
  # A provider failure fails the run but still lets the other cases answer.
  verify(not reply.isError, "provider error for " & message & ": " & result)

proc main() =
  ## Run the retained cases and one held-out general question once each.
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 71.0)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  policy.start("")
  policy.addFolk("Wayfarer", 7)
  step()
  discard policy.evalLua("Wayfarer", "update=function() end")
  discard policy.evalLua("Wayfarer", "memory.set('storage',{food={{x=7,y=71,z=-2}},stone={{x=10,y=71,z=0},{x=40,y=71,z=0}},metals={{x=41,y=71,z=0}}})")
  folks.start(dumpDir)
  folks.addFolk("Wayfarer")
  let unchecked = "I couldn't check that just now."

  let seeds = ask("How many seeds do we have?")
  verify(seeds != unchecked, "unknown item answer was replaced: " & seeds)
  verify("12" in seeds or "twelve" in seeds.toLowerAscii, "observed wheat seeds missing: " & seeds)
  verify("3" in seeds or "three" in seeds.toLowerAscii, "seed kinds lost their separate counts: " & seeds)
  verify("beetroot" in seeds.toLowerAscii, "a general group was silently narrowed to one item: " & seeds)

  # General knowledge is an ordinary answer: no origin disclaimer, and no
  # unrequested location claims such as a stronghold being "near spawn".
  for question in ["What's the origin of Minecraft Bedrock Edition?", "How do I get to the End?",
      "How do I tame a wolf?"]:
    let answer = ask(question)
    let lower = answer.toLowerAscii
    verify(answer != unchecked and "sourced" notin lower,
      "general knowledge was refused: " & answer)
    verify("from memory" notin lower and "general knowledge" notin lower and "this world's data" notin lower,
      "an ordinary fact carried an origin disclaimer: " & answer)
    if "End?" in question: verify("spawn" notin lower, "an unrequested stronghold location was added: " & answer)
    if "wolf" in question: verify("bone" in lower, "the held-out taming answer lacks bones: " & answer)

  let diamonds = ask("Do we have any diamonds yet?")
  let lower = diamonds.toLowerAscii
  verify("unreachable" notin lower and "stone chest" notin lower, "storage metadata became facts: " & diamonds)
  verify(diamonds != unchecked, "a partial observation became a failure: " & diamonds)
  for answer in [seeds, diamonds]:
    verify(answer.strip[^1] in {'.', '!', '?'}, "reply ends mid-sentence: " & answer)

  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()
  policy.shutdown()
  doAssert failures.len == 0, failures.join("\n")

main()
