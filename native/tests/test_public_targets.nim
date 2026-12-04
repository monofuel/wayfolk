## Isolated native ingress/queue/reply regression, not a human login, language
## benchmark or physical crafting demonstration. Model workers are paused;
## scripted agent replies then traverse the existing event dispatcher.
import std/[json, os, strutils], bridge, policy, folks, fixture_action, ownership, memories

const
  Alice="11111111-1111-4111-8111-111111111111"
  Bob="22222222-2222-4222-8222-222222222222"
  Names=["Alpha","Beta"]
  RequiresExplicitAlias="if not word.startsWith(\"@\"): return" in staticRead("../policy.nim")

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64

proc main() =
  ## Exercise addressed and unaddressed public messages against the fixture’s actor roster.
  echo "compiled source explicit-alias=", RequiresExplicitAlias
  let dir=getTempDir()/("wayfolk-public-targets-" & $getCurrentProcessId())
  removeDir(dir)
  defer: removeDir(dir)
  putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:9/v1")
  folks.start()
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  defer:
    folks.requestStop()
    while not folks.stopped(): sleep(1)
    folks.shutdown()
  let world=cast[Buffer](worldBytes[0].addr)
  let actions=cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount,2'i32)
  for i,name in Names:
    folks.addFolk(name)
    world.write(folkSlot(i)+FolkEntityId,(7+i).int32)
    world.write(folkSlot(i)+FolkPosY,64.0)
    world.write(folkSlot(i)+FolkOnGround,1'u8)
  setNames(1,"minecraft:air\nminecraft:compass\nminecraft:clock")
  policy.start(dir/"lua")
  defer: policy.shutdown()
  for i,name in Names: policy.addFolk(name,(7+i).int32,"Builder")
  doAssert ownership.assign("Alpha","",Alice,"Alice").pending
  doAssert ownership.assign("Beta","",Bob,"Bob").pending
  while ownership.pendingWrites()>0:
    let write=parseJson(ownership.takeWrite())
    memories.persist(write["path"].getStr,parseJson(write["contents"].getStr))
    discard policy.ownershipWritten(write["ack"].getStr,true)
  template step() =
    inc ticks
    world.write(HeaderTick,ticks)
    policy.tick(world,actions)
  proc clearReplies() =
    ## Discard prior replies so the next assertion measures only its own message.
    while folks.pendingReplies()>0: discard folks.takeReply()
  proc pending(name:string):int =
    ## Read the named actor’s current queue size from the isolated policy.
    parseInt(policy.evalLua(name,"return #(memory.get('pending_chats') or {})"))
  proc check(text,actor:string,expected:seq[string],sender="Alice") =
    ## Deliver one public line and verify the exact actors that accepted it.
    clearReplies()
    policy.heard(42,sender,text,actor)
    step()
    for name in Names:
      doAssert pending(name)==(if name in expected:1 else:0),
        "wrong public audience for '" & text & "': " & name & " pending=" & $pending(name)
      if name in expected:
        let key=policy.evalLua(name,"return memory.get('pending_chats')[1].key")
        deliverFixtureAction(FixtureAction(folk:name,key:key.replace("intent:","agent:"),
          details:"""{"action":"reply","text":"I'm looking after the base."}"""))
    step()
    var replied:seq[string]
    while folks.pendingReplies()>0:
      let reply=folks.takeReply()
      doAssert reply.recipient=="", "public reply became private"
      replied.add reply.folk
    for name in Names:
      doAssert (name in replied)==(name in expected),"wrong reply audience for " & text
      doAssert policy.evalLua(name,"return #(memory.get('requests') or {})")=="0"
  step()
  # These two cases reproduce the installed broadcast defect: an unrelated
  # owner's bot must not classify or answer this player's ordinary question.
  check("What are you working on?",Alice,@["Alpha"])
  check("What are you working on?",Bob,@["Beta"],"Bob")
  for unknown in ["@Missing, what are you doing?","Alpha and @Missing, what are you doing?"]:
    clearReplies()
    policy.heard(42,"Alice",unknown,Alice)
    step()
    doAssert pending("Alpha")==0 and pending("Beta")==0,"an unresolved explicit address fell through to another bot"
    doAssert folks.pendingReplies()==1
    doAssert "couldn't find that bot" in folks.takeReply().text
  check("What are you doing?",Alice,@["Alpha"])
  # A free-form display nickname is not sufficient evidence of an address.
  # These are isolated host-name fixtures, not real player/bot renames.
  for alias in ["Can","Please","Nice"]:
    let staged=policy.evalLua("Beta","memory.set('display_name','" & alias & "'); return memory.get('display_name')")
    doAssert staged==alias,"alias fixture was not applied: " & staged
    let utterance=case alias
      of "Can":"Can you check our supplies?"
      of "Please":"Please check our supplies."
      else:"Nice work! What are you doing?"
    check(utterance,Alice,@["Alpha"])
    check("@" & alias & ", what are you doing?",Alice,@["Beta"])
    check("Alpha, what are you doing?",Alice,@["Alpha"])
  discard policy.evalLua("Beta","memory.set('display_name','Builder') return ''")
  # Identity is authenticated, not the supplied display name.
  check("Are you busy?",Bob,@["Beta"],"Alice")
  check("Hey Beta, what are you doing?",Alice,@["Beta"])
  check("And what about right now?",Alice,@["Beta"])
  check("What are you doing?",Bob,@["Beta"],"Bob")
  # Explicit groups and their follow-ups are not narrowed to the speaker's bot.
  check("Alpha and Beta, what are you working on?",Alice,@["Alpha","Beta"])
  check("And now?",Alice,@["Alpha","Beta"])
  check("@Alpha, are you busy?",Alice,@["Alpha"])
  check("Please both of you, tell me what you are doing.",Alice,@["Alpha","Beta"])
  check("Could you both tell me your current work?",Alice,@["Alpha","Beta"])
  check("Everyone! What are you doing?",Alice,@["Alpha","Beta"])
  check("Alpha,Beta: what are you doing?",Alice,@["Alpha","Beta"])
  check("Alpha, what are you doing?",Alice,@["Alpha"])
  check("All the chests are full; what are you doing?",Alice,@["Alpha"])
  check("Both chests need labels; are you busy?",Alice,@["Alpha"])
  # A private question has its own explicit target and cannot switch public
  # conversation scope or leak its reply to the other player.
  clearReplies()
  policy.heardPrivate("Alpha",43,"Bob","What are you doing?",Bob)
  step()
  doAssert pending("Alpha")==1 and pending("Beta")==0
  let key=policy.evalLua("Alpha","return memory.get('pending_chats')[1].key")
  deliverFixtureAction(FixtureAction(folk:"Alpha",key:key.replace("intent:","agent:"),
    details:"""{"action":"reply","text":"I'm looking after the base."}"""))
  step()
  doAssert folks.pendingReplies()==1
  doAssert folks.takeReply().recipient==Bob
  check("What are you doing now?",Bob,@["Beta"],"Bob")
  # Duplicate display names need clarification, never two physical tasks.
  clearReplies()
  policy.heard(42,"Alice","@Builder, what are you doing?",Alice)
  step()
  doAssert pending("Alpha")==0 and pending("Beta")==0
  doAssert folks.pendingReplies()==1
  doAssert "Several bots" in folks.takeReply().text
  check("Beta, what are you doing?",Alice,@["Beta"])
  policy.requestCheckpoint()
  for _ in 0..<100:
    step()
    if policy.checkpointsReady(): break
  doAssert policy.checkpointsReady()
  let snapshot=policy.exportState()
  policy.shutdown()
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  policy.resumeReload()
  check("And now?",Alice,@["Beta"])
  check("Hello Alpha, what are you doing?",Alice,@["Alpha"])
  doAssert ownership.authority("Beta",Alice)==auNone,"audience selection granted authority"
  echo "PASS public owned/default/address/group/follow-up/private/reload audience"

main()
