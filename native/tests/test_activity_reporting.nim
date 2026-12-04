import
  std/[json, strutils],
  bridge, policy, observations, chattools, fixture_observation

const Alice = "11111111-1111-1111-1111-111111111111"

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the production policy against the fixture snapshot.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)

proc lua(code: string): string =
  ## Set or inspect fixture state through the protected Lua interface.
  result = policy.evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc receipt(recipient = ""): JsonNode =
  ## Read the same recipient-filtered work evidence sent to the companion agent.
  let memory = policy.exportState()["folks"][0]["memory"]
  let call = ToolRequest(folk: "Probe", name: "inspect_self", arguments: "{}", recipient: recipient)
  parseJson(finishObservation(beginFixtureObservation(call, memory, newJArray(), newJObject(), ticks), ticks))

world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 71.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start("")
policy.addFolk("Probe", 7)
step()
discard lua("update=function() end; memory.set('mode','idle')")
discard lua("memory.set('__job',{kind='request',payload={id=17},phase='moving'}); " &
  "memory.set('requests',{{id=17,kind='craft',status='working',outputs={{item='chest',count=2,delivered=0}}}," &
  "{id=18,kind='craft',status='queued',outputs={{item='furnace',count=1,delivered=0}}}})")
let busy = receipt()
doAssert busy["mode"].getStr == "working" and busy["phase"].getStr == "moving", $busy
doAssert busy["requests"][0]["status"].getStr == "working" and busy["requests"][0]["outputs"][0]["count"].getInt == 2
doAssert busy["requests"][1]["status"].getStr == "queued"
discard lua("memory.set('__job',nil); local r=memory.get('requests'); r[1].status='done'; " &
  "r[1].outputs[1].delivered=2; r[2].status='done'; r[2].outputs[1].delivered=1; memory.set('requests',r)")
let done = receipt()
doAssert done["mode"].getStr == "idle"
doAssert done["requests"][0]["status"].getStr == "done" and done["requests"][0]["outputs"][0]["delivered"].getInt == 2
discard lua("memory.set('__job',{kind='homestead',phase='moving'}); memory.set('active_chore','harvest_cane')")
let cane = receipt()
doAssert cane["mode"].getStr == "working" and cane["chore"].getStr == "harvest_cane"
discard lua("memory.set('active_chore',nil); memory.set('requests',nil); " &
  "memory.set('pending_chats',{{key='intent:kit',sender='Alice',text='craft a kit',receivedAt=tick}})")
let interpreting = receipt()["pending_interpretations"]
doAssert interpreting.len == 1 and interpreting[0]["automatic_retry"].getBool and not interpreting[0]["accepted"].getBool
discard lua("memory.set('__job',nil); memory.set('pending_chats',{{key='intent:failed',sender='Alice',text='craft a private kit'," &
  "recipient='" & Alice & "',suspended=true,invalidAnswers=3}})")
let privateFailed = receipt(Alice)["pending_interpretations"]
doAssert privateFailed.len == 1 and not privateFailed[0]["automatic_retry"].getBool and not privateFailed[0]["accepted"].getBool
doAssert receipt()["pending_interpretations"].len == 0
discard lua("memory.set('pending_chats',nil); memory.set('__job',{kind='request',payload={id=20}}); " &
  "memory.set('requests',{{id=20,kind='craft',status='working',recipient='" & Alice & "',outputs={{item='diamond',count=3,delivered=0}}}})")
let publicView = receipt()
doAssert publicView["mode"].getStr == "working" and publicView["requests"].len == 0 and "diamond" notin $publicView
let privateView = receipt(Alice)
doAssert privateView["requests"][0]["outputs"][0]["item"].getStr == "diamond"
doAssert privateView["requests"][0]["outputs"][0]["count"].getInt == 3
discard lua("memory.set('pending_chats',{}); memory.set('craft_skills',{})")
let emptyLists = receipt()
doAssert emptyLists["pending_interpretations"] == newJArray()
doAssert emptyLists["crafting_routines"] == newJArray()
policy.shutdown()
