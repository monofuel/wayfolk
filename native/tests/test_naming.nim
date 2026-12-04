import
  std/[json, os, strutils],
  bridge, policy, decide, folks

const Alice="11111111-1111-1111-1111-111111111111"

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the actual policy and its queued name request.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)

proc intent(name:string,choice="choose_name") =
  ## Request a private rename through the production decision callback.
  policy.heardPrivate("Probe",42,"Alice","please choose a name",Alice)
  step()
  let key=evalLua("Probe","memory.get('pending_chats')[1].key")
  deliverDecision(Decision(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
  step()
  deliverDecision(Decision(folk:"Probe",key:key,choice:choice,payload:payloadFromJson($(%*{"name":name,"items":[]}))))
  step()

proc answerName(expected,response:string) =
  ## Exercise the asynchronous server boundary without fabricating chat success.
  for _ in 0..<100:
    while pendingQueries()>0:
      let query=takeQuery()
      if query.kind=="survival":
        queryResult(query.id,query.folk,$(%*{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}))
        continue
      doAssert query.folk=="Probe" and query.kind=="chooseName" and query.name==expected
      queryResult(query.id,query.folk,response)
      step()
      return
    step()
  doAssert false,"name request never reached the server boundary"

proc main() =
  ## Verify stable state, private acknowledgements, refusal and renamed prompts.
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
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkPosY,64.0)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  policy.start("")
  defer: policy.shutdown()
  policy.addFolk("Probe",7,"Wayfarer")
  step()
  discard evalLua("Probe","memory.set('naming_marker','kept')")
  intent("Alder")
  answerName("Alder","""{"ok":true,"name":"Alder"}""")
  for _ in 0..<5: step()
  doAssert evalLua("Probe","memory.get('display_name')")=="Alder"
  doAssert evalLua("Probe","me.name..':'..me.displayName")=="Probe:Alder"
  doAssert evalLua("Probe","memory.get('requests')[1].status")=="done"
  let accepted=folks.takeReply()
  doAssert accepted.text=="Call me Alder." and accepted.recipient==Alice and accepted.folk=="Probe"
  intent("Reserved","set_name")
  answerName("Reserved","""{"ok":false,"error":"that name belongs to a whitelisted human player"}""")
  for _ in 0..<5: step()
  doAssert evalLua("Probe","memory.get('display_name')")=="Alder"
  doAssert evalLua("Probe","memory.get('requests')[1].status..':'..memory.get('requests')[2].status")=="done:rejected"
  let refused=folks.takeReply()
  doAssert "another player" in refused.text and refused.recipient==Alice
  intent("bad name")
  while pendingQueries()>0:
    let query=takeQuery()
    doAssert query.kind=="survival","invalid name reached an action boundary: " & query.kind
    queryResult(query.id,query.folk,$(%*{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}))
  doAssert pendingQueries()==0
  doAssert "1-16" in folks.takeReply().text
  doAssert evalLua("Probe","memory.get('naming_marker')")=="kept"
  policy.heardPrivate("Probe",42,"Alice","hello Alder",Alice)
  step()
  let chatKey=evalLua("Probe","memory.get('pending_chats')[1].key")
  deliverDecision(Decision(folk:"Probe",key:chatKey.replace("intent:","chat_route:"),choice:"chat"))
  step()
  let replyJob=folks.exportState()["jobs"][^1]
  doAssert "You are Alder," in replyJob["systemPrompt"].getStr
  doAssert replyJob["folk"].getStr=="Probe" and replyJob["recipient"].getStr==Alice
  requestCheckpoint()
  for _ in 0..<100:
    step()
    if checkpointsReady(): break
  doAssert checkpointsReady()
  let snapshot=policy.exportState()
  policy.shutdown()
  policy.importState(snapshot)
  while not restoreStep(): discard
  doAssert evalLua("Probe","memory.get('display_name')")=="Alder"
  doAssert evalLua("Probe","memory.get('naming_marker')")=="kept"

when isMainModule: main()
