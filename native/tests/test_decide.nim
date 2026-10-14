import std/[monotimes, os, times], decide

start()
proc ask(text: string): string =
  ask(DecisionJob(folk: "Wayfarer", key: "intent",
    instructions: "If the message contains an explicit request to Wayfarer, choose the matching action, even when it includes a greeting or other conversation. Only when there is no action request should observations, discoveries, greetings and conversation choose idle. Do not infer come or follow from someone describing a place they found. Do not interrupt current work unless the speaker actually asks for an action.",
    state: "Chat: <monofuel> " & text,
    options: @[("follow", "keep walking after the speaker wherever they go"),
      ("come", "walk over to the speaker once, then wait there"),
      ("stay", "stop and wait where you are"),
      ("gather_wood", "go chop trees right now and bring the wood back to the chest"),
      ("build_house", "build a house around the crafting table and chest"),
      ("build_farm", "start a small wheat farm beside the house"),
      ("maintain_base", "maintain the shared base, organize storage and keep supplies stocked"),
      ("craft_torches", "make, craft or supply more torches because the speaker needs some"),
      ("use_chest", "the speaker is pointing out or naming a chest to use"),
      ("idle", "no request, just chatting")]))
  let t0 = getMonoTime()
  while true:
    for d in poll():
      doAssert d.error == "", d.error
      echo (getMonoTime() - t0).inMilliseconds, " ms: ", text, " -> ", d.choice
      return d.choice
    doAssert getMonoTime() - t0 < initDuration(seconds = 60), "no decision"
    sleep(10)

doAssert ask("hey Wayfarer, follow me") == "follow"
doAssert ask("Wayfarer, wait here while I grab some iron") == "stay"
doAssert ask("oh wow. I found an underground chasm, I think it goes down to the negative y levels") == "idle"
doAssert ask("I love your wheat farm!") == "idle"
doAssert ask("hey can you please make more torches, I ran out") == "craft_torches"
proc roadSurface(state: string): string =
  ## Verify the road decision backend against both supported surfaces.
  ask(DecisionJob(folk: "Wayfarer", key: "road_surface:fixture",
    instructions: "Choose the practical path surface from observed terrain and supplies. " &
      "Wooden paths need wood and use recessed bottom-half slabs that resist snow. Dirt paths need a shovel " &
      "and exposed soil; snow must be cleared at each tile. Choose the surface that uses available supplies.",
    state: state,
    options: @[("boardwalk", "replace the surface ground with bottom-half wooden slabs"),
      ("dirt_path", "flatten exposed soil with a shovel into a dirt path")]))
  let started = getMonoTime()
  while getMonoTime() - started < initDuration(seconds = 60):
    for decision in poll():
      doAssert decision.error == "", decision.error
      return decision.choice
    sleep(10)
  raise newException(ValueError, "road surface decision timed out")

doAssert roadSurface("Snow covers the route. Community wood: 64 logs and 32 planks. No shovel available.") == "boardwalk"
doAssert roadSurface("Flat exposed soil, no snow. Community wood: zero logs and zero planks. A shovel is ready.") == "dirt_path"
requestQuiescence()
while not quiescent(): sleep(1)
requestStop()
while not stopped(): sleep(1)
shutdown()
echo "ok"
