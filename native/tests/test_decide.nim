import
  std/[monotimes, os, times],
  decide

start()
proc ask(text: string): string =
  ask(DecisionJob(folk: "Wayfarer", key: "intent:fixture",
    instructions: "The human explicitly requested a physical game action from Wayfarer, choose the matching action, even when it includes a greeting or other conversation. Use unsupported_request when none of the offered actions can fulfill it. Match the requested action, not just the item: planting supplied cane cannot fulfill finding or gathering wild cane. Do not substitute a loosely related chore.",
    state: "Chat: <monofuel> " & text,
    options: @[("follow", "keep walking after the speaker wherever they go"),
      ("come", "walk over to the speaker once, then wait there"),
      ("stay", "stop and wait where you are"),
      ("gather_wood", "go chop trees right now and bring the wood back to the chest"),
      ("build_house", "build a house around the crafting table and chest"),
      ("build_farm", "start a small wheat farm beside the house"),
      ("maintain_base", "maintain the shared base, organize storage and keep supplies stocked"),
      ("craft_torches", "make, craft or supply more torches because the speaker needs some"),
      ("smelt_iron", "smelt supplied raw iron or iron ore into iron ingots and store them"),
      ("craft_iron_pickaxe", "craft one iron pickaxe for the speaker from shared ingots and sticks, then store it in Tools"),
      ("plant_sugar_cane", "plant supplied sugar cane beside existing nearby water on suitable dirt or sand; this only plants cane already in shared supplies, and cannot find or gather wild cane"),
      ("use_chest", "the speaker is pointing out or naming a chest to use"),
      ("unsupported_request", "a physical game task none of the offered actions can fulfill, such as finding sugar cane; do not substitute a different chore")]))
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
doAssert ask("hey can you please make more torches, I ran out") == "craft_torches"
doAssert ask("would you kindly smelt the iron") == "smelt_iron"
doAssert ask("would you kindly make me an iron pickaxe?") == "craft_iron_pickaxe"
doAssert ask("could we plant the sugar cane?") == "plant_sugar_cane"
doAssert ask("please find some sugar cane") == "unsupported_request"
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

ask(DecisionJob(folk:"Wayfarer",key:"homestead_plan:fixture",
  instructions:"Plan the next useful job around the shared Minecraft base. Use the observed stocks and available skills. " &
    "Organize carried supplies before gathering; finish an owned furnace batch before starting unrelated construction. " &
    "Gather only when below the target. The human requested two-wide roads; prioritize those improvements when offered and supplies are available. " &
    "Choose wait when there is no useful work.",
  state:"Shared stocks meet their targets: 64 logs, 32 planks, 32 torches, eight seeds. " &
    "An owned charcoal batch is in the furnace with four logs remaining and still needs fuel. " &
    "Wood and sticks are available. No mature crops or sorting work. Road widening is ready with supplied slabs.",
  options: @[("finish_charcoal","finish the owned charcoal batch already in the furnace; collect and store the fuel"),
    ("roads","widen the existing paths to two lanes while preserving buildings and crops")]))
let furnaceDeadline=getMonoTime()+initDuration(seconds=60)
var furnaceChoice=""
while furnaceChoice=="":
  doAssert getMonoTime()<furnaceDeadline,"furnace priority decision timed out"
  for decision in poll():
    doAssert decision.error=="",decision.error
    furnaceChoice=decision.choice
  sleep(10)
doAssert furnaceChoice=="finish_charcoal",furnaceChoice

doAssert roadSurface("Snow covers the route. Community wood: 64 logs and 32 planks. No shovel available.") == "boardwalk"
doAssert roadSurface("Flat exposed soil, no snow. Community wood: zero logs and zero planks. A shovel is ready.") == "dirt_path"
requestQuiescence()
while not quiescent(): sleep(1)
requestStop()
while not stopped(): sleep(1)
shutdown()
echo "ok"
