import
  std/[json, os, strutils],
  bridge, policy, folks, decide, observations, chattools

const
  Alice = "00000000-0000-0000-0000-000000000001"
  Bob = "00000000-0000-0000-0000-000000000002"

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

proc main() =
  ## Check private history, decision routing, request recovery and observation isolation.
  putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:9/v1")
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
  folks.onChat("Alice","PUBLIC_GREETING")
  folks.onPrivateChat("Probe",Alice,"Alice","ALICE_PRIVATE_SECRET")
  folks.onPrivateChat("Probe",Bob,"Bob","BOB_PRIVATE_SECRET")
  folks.reply("Probe","",recipient=Alice)
  folks.reply("Probe","",recipient=Bob)
  folks.reply("Probe","")
  let chat=folks.exportState()
  doAssert "ALICE_PRIVATE_SECRET" in chat["jobs"][0]["transcript"].getStr
  doAssert "BOB_PRIVATE_SECRET" notin chat["jobs"][0]["transcript"].getStr
  doAssert "PUBLIC_GREETING" notin chat["jobs"][0]["transcript"].getStr
  doAssert chat["jobs"][0]["context"]["recipient"].getStr == "Alice"
  doAssert "Alice" notin chat["jobs"][0]["systemPrompt"].getStr
  doAssert chat["jobs"][1]["context"]["recipient"].getStr == "Bob"
  doAssert chat["jobs"][2]["context"]["recipient"].getStr == ""
  doAssert "BOB_PRIVATE_SECRET" in chat["jobs"][1]["transcript"].getStr
  doAssert "PRIVATE_SECRET" notin chat["jobs"][2]["transcript"].getStr
  doAssert "PRIVATE_SECRET" notin $chat["history"]
  let legacy=chat.copy()
  for job in legacy["jobs"]:
    for field in ["recipient","actor","memoryAccess","source","message","allowQuestions","requireObservation"]: job.delete(field)
  folks.importState(legacy)
  let upgraded=folks.exportState()["jobs"][^1]
  doAssert upgraded["actor"].getStr=="" and upgraded["memoryAccess"].getStr==""
  doAssert upgraded["allowQuestions"].getBool
  folks.say("Probe","private answer",Alice)
  doAssert folks.takeReply().recipient==Alice
  doAssert "private answer" notin $folks.exportState()["history"]
  let world=cast[Buffer](worldBytes[0].addr)
  let actions=cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkPosY,64.0)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  setNames(1,"minecraft:air\nminecraft:compass")
  policy.start("")
  defer: policy.shutdown()
  policy.addFolk("Probe",7)
  template step() =
    inc ticks
    world.write(HeaderTick,ticks)
    policy.tick(world,actions)
  step()
  policy.heardPrivate("Probe",42,"Alice","please craft a compass",Alice)
  step()
  # A delayed agent turn has not accepted any work.
  for _ in 0..<220: step()
  while folks.pendingReplies()>0:
    doAssert "still working out" notin folks.takeReply().text,"an unrouted message was called a request"
  let key=evalLua("Probe","memory.get('pending_chats')[1].key")

  var waitingNotices=0
  for _ in 0..<3: step()
  while folks.pendingReplies()>0:
    let notice=folks.takeReply()
    doAssert notice.recipient==Alice,"a delayed private request notice leaked into public chat"
    if "still working out" in notice.text: inc waitingNotices
  doAssert waitingNotices==0,"reasoning time must not produce vague timer chatter"
  doAssert evalLua("Probe","memory.get('pending_chats')[1].text")=="please craft a compass"
  # Execute the selected handler; the scoped end-to-end companion test covers
  # the worker mailbox and actual tool results in the model conversation.
  discard evalLua("Probe", "local emit=say; say=function() end; on_agent_action('" & key &
    "','craft_items',{items={{item='compass',count=1}}}); say=emit")
  policy.deliverDecision(Decision(folk:"Probe",key:key.replace("intent:","agent:"),
    details:"""{"text":"I'll craft one compass."}"""))
  step()
  doAssert folks.pendingReplies()>0
  while folks.pendingReplies()>0: doAssert folks.takeReply().recipient==Alice
  doAssert evalLua("Probe","memory.get('requests')[1].recipient")==Alice
  doAssert evalLua("Probe","memory.get('requests')[1].actor")==Alice
  policy.requestCheckpoint()
  for _ in 0..<1000:
    step()
    if policy.checkpointsReady(): break
  doAssert policy.checkpointsReady()
  let snapshot=policy.exportState()
  policy.shutdown()
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  doAssert evalLua("Probe","memory.get('requests')[1].recipient")==Alice
  doAssert evalLua("Probe","memory.get('requests')[1].actor")==Alice
  world.write(HeaderPlayerCount,1'i32)
  world.write(playerSlot(0)+PlayerEntityId,42'i32)
  world.write(playerSlot(0)+PlayerPosX,17.5)
  world.write(playerSlot(0)+PlayerPosY,64.0)
  world.write(playerSlot(0)+PlayerPosZ,-3.5)
  policy.heard(42,"Alice","please remember this location",Alice)
  step()
  let queued=folks.exportState()["jobs"][^1]
  doAssert queued["actor"].getStr==Alice
  doAssert queued["canEditMemory"].getBool
  let captured = parseJson(queued["speakerAt"].getStr)
  doAssert captured["x"].getFloat == 17.5 and captured["y"].getFloat == 64.0 and captured["z"].getFloat == -3.5
  let memoryKey=evalLua("Probe","memory.get('pending_chats')[1].key")
  policy.deliverDecision(Decision(folk:"Probe",key:memoryKey.replace("intent:","agent:"),
    details:"""{"action":"reply","text":"I remembered this location."}"""))
  step()
  let memory= %*{"requests":[{"id":1,"recipient":Alice,"source":{"text":"ALICE_PRIVATE_SECRET"}},
    {"id":2,"recipient":Bob,"source":{"text":"BOB_PRIVATE_SECRET"}},{"id":3,"kind":"public"}]}
  let publicRead=beginObservation(ToolRequest(name:"inspect_self",arguments:"{}"),memory,%*[],%*{},0)
  doAssert "PRIVATE_SECRET" notin $publicRead.context
  let privateRead=beginObservation(ToolRequest(name:"inspect_self",arguments:"{}",recipient:Alice),memory,%*[],%*{},0)
  doAssert "ALICE_PRIVATE_SECRET" in $privateRead.context
  doAssert "BOB_PRIVATE_SECRET" notin $privateRead.context

  # Exercise native keyed speech, not a Lua say stub: the pending recipient
  # must remain available until the normal activity callback emits its answer.
  while folks.pendingReplies()>0: discard folks.takeReply()
  for privateReply in [false,true]:
    if privateReply: policy.heardPrivate("Probe",42,"Alice","What are you working on?",Alice)
    else: policy.heard(42,"Alice","What are you working on?",Alice)
    step()
    let activityKey=evalLua("Probe","memory.get('pending_chats')[1].key")
    policy.deliverDecision(Decision(folk:"Probe",key:activityKey.replace("intent:","agent:"),
      details:"""{"action":"reply","text":"I'm working on your request."}"""))
    step()
    doAssert folks.pendingReplies()==1,"normal activity route lost its native chat delivery: count=" & $folks.pendingReplies() &
      "; key=" & activityKey & "; pending=" & evalLua("Probe","local c=memory.get('pending_chats') or {}; return #c..':'..(c[1] and c[1].key or 'none')")
    let answer=folks.takeReply()
    doAssert answer.recipient==(if privateReply:Alice else:""),"activity reply changed public/private recipient"
    doAssert answer.text.len>0 and "permission" notin answer.text
    doAssert evalLua("Probe","#(memory.get('pending_chats') or {})")=="0"

when isMainModule: main()
