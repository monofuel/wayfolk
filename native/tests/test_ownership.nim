import
  std/[json, os, strutils],
  bridge, policy, folks, decide, ownership, memories

const
  Owner = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Friend = "b295befa-6919-4161-a29f-f3baf7b7cb77"
  Stranger = "00000000-0000-0000-0000-0000000000aa"
  BotUuid = "a44001ee-6471-32c4-b628-70325d0bc0b6"

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

proc writeOne(ok = true): seq[Completion] =
  ## Act as the host IO thread for one queued ownership write.
  doAssert ownership.pendingWrites() == 1, "exactly one ownership write is in flight"
  let write = parseJson(ownership.takeWrite())
  if ok: memories.persist(write["path"].getStr, parseJson(write["contents"].getStr))
  ownership.complete(write["ack"].getStr, ok, if ok: "" else: "disk unavailable")

proc settle(): seq[Completion] =
  ## Complete every queued ownership write successfully.
  while ownership.pendingWrites() > 0: result.add writeOne()

proc checkStore() =
  ## Check durable ownership, one-bot-per-player and delegation authority rules.
  let dir = getTempDir() / ("wayfolk-ownership-" & $getCurrentProcessId())
  removeDir(dir)
  defer: removeDir(dir)
  ownership.load(dir)
  doAssert ownership.authority("Wayfarer", Stranger) == auUnowned

  # Changes never write on the calling thread; they wait for the host's write.
  let assigned = ownership.assign("Wayfarer", BotUuid, Owner, "monofuel")
  doAssert assigned.ok and assigned.pending and assigned.message == ""
  doAssert not fileExists(dir / "ownership.json"), "assignment must not write on the server thread"
  doAssert ownership.authority("Wayfarer", Stranger) == auNone, "an unsaved owner already restricts strangers"
  doAssert ownership.authority("Wayfarer", Owner) == auUnowned, "owner priority waits for the durable write"
  doAssert not ownership.quiescent()
  var exported = true
  try: discard ownership.exportState()
  except ValueError: exported = false
  doAssert not exported, "reload snapshots wait for unsaved ownership"
  let done = settle()
  doAssert done.len == 1 and done[0].ok and done[0].ticket == assigned.ticket and "belongs to monofuel" in done[0].message
  doAssert ownership.quiescent() and fileExists(dir / "ownership.json")
  doAssert ownership.authority("Wayfarer", Owner) == auOwner

  doAssert not ownership.assign("Other", "", Owner, "monofuel").ok, "a player may own one bot"
  doAssert not ownership.assign("Wayfarer", BotUuid, Friend, "treeform").ok, "assignment must not steal a bot"
  doAssert ownership.assign("Treebot", "", Friend, "treeform").ok
  discard settle()
  doAssert ownership.ownedBot(Friend) == "Treebot"
  doAssert ownership.authority("Wayfarer", Friend) == auNone
  doAssert ownership.authority("Wayfarer", "") == auNone, "an unauthenticated sender has no authority"
  doAssert ownership.authority("Wayfarer", "monofuel") == auNone, "names are not identities"
  doAssert not ownership.grant("Wayfarer", Owner, "nobody").ok, "unknown players cannot be resolved"
  ownership.notePlayer(Friend, "treeform")
  doAssert not ownership.grant("Wayfarer", Friend, "treeform").ok, "only the owner can delegate"

  # A grant takes effect only once durable; a failed write leaves nothing granted.
  doAssert ownership.grant("Wayfarer", Owner, "Treeform").pending
  doAssert ownership.authority("Wayfarer", Friend) == auNone, "an unsaved grant gives no authority"
  let failed = writeOne(ok = false)
  doAssert failed.len == 1 and not failed[0].ok and "still not taking tasks from treeform" in failed[0].message
  doAssert ownership.authority("Wayfarer", Friend) == auNone and ownership.quiescent()
  doAssert ownership.grant("Wayfarer", Owner, "Treeform").pending
  discard settle()
  doAssert ownership.authority("Wayfarer", Friend) == auDelegate
  doAssert ownership.authority("Treebot", Owner) == auNone, "delegation is per bot"
  doAssert ownership.voiceTarget(Friend, "") == ("Treebot", ""), "the default voice target is the player's own bot"
  doAssert ownership.voiceTarget(Friend, "Wayfarer") == ("Wayfarer", ""), "a delegate may pair with the bot"
  doAssert ownership.voiceTarget(Stranger, "Wayfarer").bot == "", "a stranger may not pair with an owned bot"
  doAssert ownership.voiceTarget(Stranger, "").bot == "", "a player without a bot has no default target"
  doAssert ownership.voiceTarget(Owner, "Loner").bot == "", "unowned bots stay text-only"

  ownership.reset()
  ownership.load(dir)
  doAssert ownership.authority("Wayfarer", Friend) == auDelegate, "delegation must survive restart"
  doAssert ownership.authority("Treebot", Friend) == auOwner, "ownership must survive restart"
  ownership.notePlayer(Stranger, "stranger")
  doAssert not ownership.revoke("Wayfarer", Friend, "treeform").ok, "a delegate cannot revoke"

  # A revocation denies at once; a failed write restores the saved delegate and
  # discards the changes queued behind it.
  doAssert ownership.revoke("Wayfarer", Owner, "treeform").pending
  doAssert ownership.authority("Wayfarer", Friend) == auNone, "an unsaved revocation already denies"
  doAssert ownership.grant("Wayfarer", Owner, "stranger").pending
  doAssert ownership.pendingWrites() == 1 and not ownership.quiescent(), "only one write is in flight"
  let rolledBack = writeOne(ok = false)
  doAssert rolledBack.len == 2 and not rolledBack[0].ok and not rolledBack[1].ok
  doAssert "treeform can still give me tasks" in rolledBack[0].message
  doAssert ownership.authority("Wayfarer", Friend) == auDelegate and ownership.authority("Wayfarer", Stranger) == auNone
  doAssert ownership.quiescent() and ownership.pendingWrites() == 0
  doAssert ownership.revoke("Wayfarer", Owner, "treeform").pending
  discard settle()
  doAssert ownership.authority("Wayfarer", Friend) == auNone
  doAssert ownership.voiceTarget(Friend, "Wayfarer").bot == "", "a revoked delegate may not pair"

  let snapshot = ownership.exportState()
  ownership.reset()
  ownership.importState(snapshot)
  doAssert ownership.authority("Treebot", Friend) == auOwner
  doAssert ownership.grant("Wayfarer", Owner, "stranger").ok, "known players survive snapshots"
  discard settle()
  doAssert ownership.clear("Treebot").pending
  doAssert ownership.authority("Treebot", Stranger) == auNone, "clearing an owner opens the bot only once saved"
  discard settle()
  ownership.reset()
  ownership.load(dir)
  doAssert ownership.authority("Treebot", Friend) == auUnowned
  writeFile(dir / "ownership.json", "{\"schema\":1,\"bots\":[{\"identity\":\"x\"}]}")
  var rejected = false
  try: ownership.load(dir)
  except CatchableError: rejected = true
  doAssert rejected, "an unreadable store must not silently drop every owner"
  ownership.reset()

proc main() =
  ## Exercise owner, delegate, revoked and unknown senders through the Lua request loop.
  checkStore()
  let dir = getTempDir() / ("wayfolk-ownership-loop-" & $getCurrentProcessId())
  removeDir(dir)
  defer: removeDir(dir)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:9/v1")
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
  let world = cast[Buffer](worldBytes[0].addr)
  let actions = cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 64.0)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  setNames(1, "minecraft:air\nminecraft:compass\nminecraft:clock")
  policy.start(dir / "lua")
  defer: policy.shutdown()
  policy.addFolk("Probe", 7)
  doAssert ownership.assign("Probe", "", Owner, "monofuel").pending
  template step() =
    inc ticks
    world.write(HeaderTick, ticks)
    policy.tick(world, actions)
  proc drainLogs(): seq[string] =
    while policy.pendingLogs() > 0: result.add policy.takeLog()
  proc drain(): seq[FolkReply] =
    while folks.pendingReplies() > 0: result.add folks.takeReply()
  proc saveOwnership(ok = true) =
    ## Act as the Java IO thread: write, then acknowledge on the server thread.
    while ownership.pendingWrites() > 0:
      let write = parseJson(ownership.takeWrite())
      if ok: memories.persist(write["path"].getStr, parseJson(write["contents"].getStr))
      discard policy.ownershipWritten(write["ack"].getStr, ok, if ok: "" else: "disk unavailable")
  saveOwnership()
  policy.playerIdentity(Friend, "treeform")
  step()

  # Capture the key for a chat turn without guessing which tool it will use.
  proc toAction(sender, actor, text: string, private = true): string =
    if private: policy.heardPrivate("Probe", 42, sender, text, actor)
    else: policy.heard(43, sender, text, actor)
    step()
    let keys = evalLua("Probe", "local out={} for _,c in ipairs(memory.get('pending_chats') or {}) do out[#out+1]=c.key end return table.concat(out,',')").split(',')
    result = keys[^1]
  proc deliverAction(action: Decision) =
    ## Exercise the game-thread boundary even for actions not offered to the player.
    let args = if action.details.len > 0: parseJson(action.details) else: newJObject()
    policy.deliverDecision(Decision(folk: action.folk, key: action.key.replace("intent:", "agent:"),
      details: $(%*{"action":"execute", "choice":action.choice, "arguments":args})))
  proc requestCount(): string = evalLua("Probe", "return tostring(#(memory.get('requests') or {}))")

  # A stranger's physical request is refused privately and never queued.
  let strangerKey = toAction("stranger", Stranger, "please craft a compass")
  deliverAction(Decision(folk: "Probe", key: strangerKey, choice: "craft_items",
    details: """{"items":[{"item":"compass","count":1}]}"""))
  step()
  var replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == Stranger and "I take tasks from monofuel" in replies[0].text, $replies.len
  doAssert requestCount() == "0"

  # A stranger's factual question still reaches the normal read-only reply path.
  policy.heardPrivate("Probe", 42, "stranger", "how is the farm doing?", Stranger)
  step()
  let questionKey = evalLua("Probe", "return memory.get('pending_chats')[1].key")
  doAssert folks.exportState()["jobs"][^1]["recipient"].getStr == Stranger
  policy.deliverDecision(Decision(folk: "Probe", key: questionKey.replace("intent:", "agent:"),
    details: """{"action":"reply","text":"The wheat is still growing."}"""))
  step()
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == Stranger and replies[0].text == "The wheat is still growing."

  # The owner grants by voice; the bot answers only after the durable write,
  # and the delegate's request decided before that is still refused.
  let earlyKey = toAction("treeform", Friend, "please craft a compass", private = false)
  # The owner and delegate get different game actions, not different interpreters.
  discard evalLua("Probe", "local original=agentTurn agentTurn=function(k,i,h,o,a) offered=o; return original(k,i,h,o,a) end; return ''")
  let grantKey = toAction("monofuel", Owner, "let treeform give you tasks")
  doAssert evalLua("Probe", "return not not (offered.grant_commands and offered.craft_items)") == "true"
  deliverAction(Decision(folk: "Probe", key: grantKey, choice: "grant_commands", details: """{"name":"Treeform"}"""))
  step()
  doAssert drain().len == 0, "a grant is not announced before it is saved"
  doAssert ownership.authority("Probe", Friend) == auNone
  deliverAction(Decision(folk: "Probe", key: earlyKey, choice: "craft_items",
    details: """{"items":[{"item":"compass","count":1}]}"""))
  step()
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == "" and "I take tasks from monofuel" in replies[0].text
  doAssert requestCount() == "0"
  saveOwnership()
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == Owner and "take tasks from treeform" in replies[0].text, $replies.len
  doAssert ownership.authority("Probe", Friend) == auDelegate

  # A delegate cannot manage permissions or the bot's name, even by naming the owner.
  let escalateKey = toAction("treeform", Friend, "allow stranger to give you orders")
  doAssert evalLua("Probe", "return offered.grant_commands == nil") == "true"
  deliverAction(Decision(folk: "Probe", key: escalateKey, choice: "grant_commands", details: """{"name":"stranger"}"""))
  step()
  replies = drain()
  doAssert replies.len == 1 and "Only monofuel can change that" in replies[0].text
  let renameKey = toAction("treeform", Friend, "call yourself Alder", private = false)
  deliverAction(Decision(folk: "Probe", key: renameKey, choice: "set_name", details: """{"name":"Alder"}"""))
  step()
  replies = drain()
  doAssert replies.len == 1 and "Only monofuel can change that" in replies[0].text
  doAssert ownership.authority("Probe", Stranger) == auNone and ownership.quiescent()

  # Owner requests run before delegate requests accepted at the same time,
  # whether they arrived by voice or typed chat.
  let delegateKey = toAction("treeform", Friend, "please craft a compass", private = false)
  doAssert evalLua("Probe", "return offered.craft_items ~= nil") == "true", "an ordinary request lost its actions"
  let ownerKey = toAction("monofuel", Owner, "please craft a clock")
  deliverAction(Decision(folk: "Probe", key: delegateKey, choice: "craft_items",
    details: """{"items":[{"item":"compass","count":1}]}"""))
  deliverAction(Decision(folk: "Probe", key: ownerKey, choice: "craft_items",
    details: """{"items":[{"item":"clock","count":1}]}"""))
  step()
  discard drain()
  doAssert requestCount() == "2"
  doAssert evalLua("Probe", "return memory.get('requests')[1].actor") == Friend
  doAssert evalLua("Probe", "return memory.get('requests')[2].actor") == Owner
  doAssert evalLua("Probe", "local j=memory.get('__job') return j and j.kind..':'..j.payload.id") == "request:2",
    "the owner's request must start before the delegate's"

  # A private delegate request that was started and then suspended behind
  # other work, as jobs.suspend leaves it.
  let suspendedKey = toAction("treeform", Friend, "please craft a clock")
  deliverAction(Decision(folk: "Probe", key: suspendedKey, choice: "craft_items",
    details: """{"items":[{"item":"clock","count":1}]}"""))
  step()
  discard drain()
  doAssert requestCount() == "3"
  doAssert evalLua("Probe", "local r=memory.get('requests') r[3].status='working' memory.set('requests',r) " &
    "memory.set('background_job',{schema=1,id='Probe:suspended',kind='request',payload={id=3},plan={id=3},phase='crafting',progress={},temporary={},excavations={}}) " &
    "return r[3].actor..':'..r[3].recipient") == Friend & ":" & Friend

  # A delegate request waiting at the model boundary is refused when its
  # decision arrives after the owner's revocation, even before that is saved.
  let pendingKey = toAction("treeform", Friend, "please craft a clock", private = false)
  let revokeKey = toAction("monofuel", Owner, "stop taking orders from treeform")
  deliverAction(Decision(folk: "Probe", key: revokeKey, choice: "revoke_commands", details: """{"name":"treeform"}"""))
  step()
  doAssert drain().len == 0, "a revocation is announced after it is saved"
  doAssert ownership.authority("Probe", Friend) == auNone, "an unsaved revocation already denies"
  deliverAction(Decision(folk: "Probe", key: pendingKey, choice: "craft_items",
    details: """{"items":[{"item":"clock","count":1}]}"""))
  step()
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == "" and "I take tasks from monofuel" in replies[0].text
  doAssert requestCount() == "3"
  doAssert evalLua("Probe", "local r=memory.get('requests') return r[1].status..','..r[3].status") == "queued,working",
    "requests are parked only once the revocation is saved"
  saveOwnership()
  replies = drain()
  doAssert replies.len == 1 and "stop taking tasks from treeform" in replies[0].text

  # The owner's request that is running keeps running after the revocation.
  doAssert evalLua("Probe", "local j=memory.get('__job') return j and j.kind..':'..j.payload.id") == "request:2"

  # At the next dispatch the delegate's queued and suspended requests are
  # parked, not erased, each with a notice on its original route; they stop
  # counting as queued work.
  discard evalLua("Probe", "local r=memory.get('requests') r[2].status='done' memory.set('requests',r) tasks.cancel() memory.set('__job',nil) return ''")
  step()
  replies = drain()
  doAssert replies.len == 2, $replies.len
  doAssert replies[0].recipient == "" and "monofuel no longer lets me take your requests, so I won't start a compass" in replies[0].text, replies[0].text
  doAssert replies[1].recipient == Friend and "I've stopped working on a clock" in replies[1].text, replies[1].text
  doAssert evalLua("Probe", "local r=memory.get('requests') return r[1].status..','..r[1].parkedFrom..','..r[3].status..','..r[3].parkedFrom") ==
    "parked,queued,parked,working"
  doAssert requestCount() == "3", "parked requests stay recorded"
  for _ in 0..<5: step()
  doAssert drain().len == 0, "a parked request is announced once"
  doAssert evalLua("Probe", "local j=memory.get('__job') return j and j.kind=='request' and tostring(j.payload.id) or 'none'") notin ["1", "3"],
    "a revoked delegate's request must not start"

  # Parked work does not hold queue slots: with the queue full of parked and
  # finished records, the owner's ordinary craft is accepted and starts.
  discard evalLua("Probe", "local r=memory.get('requests') for i=4,9 do local c={} for k,v in pairs(r[1]) do c[k]=v end " &
    "c.id=100+i r[#r+1]=c end memory.set('requests',r) return ''")
  doAssert requestCount() == "9"
  proc ids(): string =
    evalLua("Probe", "local ids={} for _,r in ipairs(memory.get('requests')) do ids[#ids+1]=tostring(r.id) end return table.concat(ids,',')")
  proc ownerCraft(item: string): seq[FolkReply] =
    let key = toAction("monofuel", Owner, "please craft a " & item)
    deliverAction(Decision(folk: "Probe", key: key, choice: "craft_items",
      details: $(%*{"items": [{"item": item, "count": 1}]})))
    step()
    drain()
  proc finishActive() =
    discard evalLua("Probe", "local r=memory.get('requests') for _,v in ipairs(r) do if v.status=='working' or v.status=='queued' or v.status=='blocked' then v.status='done' end end " &
      "memory.set('requests',r) tasks.cancel() memory.set('__job',nil) return ''")
  replies = ownerCraft("compass")
  for reply in replies: doAssert "queue is full" notin reply.text, reply.text
  let ownerId = evalLua("Probe", "local r=memory.get('requests') return tostring(r[#r].id)")
  doAssert evalLua("Probe", "local r=memory.get('requests') return r[#r].actor") == Owner
  doAssert ids() == "1,3,104,105,106,107,108,109," & ownerId,
    "only finished work leaves while the queue has active room; stopped work stays recorded"
  doAssert evalLua("Probe", "local j=memory.get('__job') return j and j.kind..':'..j.payload.id") == "request:" & ownerId,
    "the owner's ordinary craft proceeds after the delegate's work is parked"
  doAssert evalLua("Probe", "local r for _,v in ipairs(memory.get('requests')) do if v.id==3 then r=v end end " &
    "return r.status..','..r.parkedFrom..','..r.outputs[1].item") == "parked,working,clock",
    "the suspended parked request keeps its record"

  # Stopped work with accepted progress survives many unrelated owner
  # requests and never reserves supplies; never-started parked records make room.
  discard evalLua("Probe", "local r=memory.get('requests') for _,v in ipairs(r) do if v.id==104 then " &
    "v.outputs={{item='torch',count=16,delivered=8,craftTarget=24,planDelivered=0,carriedAtStop=8}} v.kind='craft' end end " &
    "memory.set('requests',r) return ''")
  doAssert evalLua("Probe", "return tostring(storage.requestedOutstanding('torch'))") == "0",
    "a stopped craft must not keep reserving its undelivered outputs"
  discard evalLua("Probe", "local r=memory.get('requests') for _,v in ipairs(r) do if v.id==104 then v.status='blocked' end end memory.set('requests',r) return ''")
  doAssert evalLua("Probe", "return tostring(storage.requestedOutstanding('torch'))") == "8", "active craft work reserves its outputs"
  discard evalLua("Probe", "local r=memory.get('requests') for _,v in ipairs(r) do if v.id==104 then v.status='parked' end end memory.set('requests',r) return ''")
  for item in ["clock", "compass", "bucket", "shears", "clock", "compass", "bucket", "shears", "clock", "compass"]:
    finishActive()
    replies = ownerCraft(item)
    for reply in replies: doAssert "queue is full" notin reply.text, reply.text
  doAssert ("," & ids() & ",").contains(",3,") and ("," & ids() & ",").contains(",104,"),
    "unrelated owner requests evicted stopped work with receipts: " & ids()
  doAssert parseInt(requestCount()) <= 10, "request records must stay bounded: " & ids()
  doAssert evalLua("Probe", "local r for _,v in ipairs(memory.get('requests')) do if v.id==104 then r=v end end " &
    "return r.outputs[1].delivered..','..r.outputs[1].carriedAtStop") == "8,8", "stopped receipts changed"

  # Active work alone fills the queue; the limit is unchanged.
  finishActive()
  for item in ["clock", "compass", "bucket", "shears", "clock", "compass", "bucket", "shears"]:
    discard evalLua("Probe", "local r=memory.get('requests') r[#r+1]={id=900+#r,kind='craft',status='queued',sender='monofuel',actor='" & Owner &
      "',delivered=0,outputs={{item='" & item & "',count=1,delivered=0}}} memory.set('requests',r) return ''")
  replies = ownerCraft("clock")
  var refused = false
  for reply in replies: refused = refused or "queue is full" in reply.text
  doAssert refused, "eight active requests must still fill the queue"
  discard evalLua("Probe", "local r=memory.get('requests') for i=#r,1,-1 do if r[i].id>=900 then table.remove(r,i) end end memory.set('requests',r) return ''")

  # Stopped work with accepted progress is never retired to make room: nine
  # more unreferenced records with partial deliveries, carried output and a
  # building receipt all stay, unchanged, while the owner's request proceeds
  # and no stopped record reserves supplies.
  discard evalLua("Probe", "local r=memory.get('requests') for i=1,9 do r[#r+1]={id=700+i,kind='craft',status='parked',parkedFrom='blocked'," &
    "sender='treeform',actor='" & Friend & "',delivered=0,outputs={{item='torch',count=4,delivered=i%4,craftTarget=8,planDelivered=0,carriedAtStop=i}}} end " &
    "r[#r].kind,r[#r].buildingId,r[#r].outputs='storage_building','site-709',nil memory.set('requests',r) return ''")
  discard drainLogs()
  finishActive()
  replies = ownerCraft("compass")
  for reply in replies: doAssert "queue is full" notin reply.text, reply.text
  doAssert evalLua("Probe", "local j=memory.get('__job') return j and j.kind..':'..j.payload.id") ==
    "request:" & evalLua("Probe", "local r=memory.get('requests') return tostring(r[#r].id)"),
    "the owner's request proceeds beside retained stopped history"
  let afterOwner = "," & ids() & ","
  for id in [3, 104, 701, 702, 703, 704, 705, 706, 707, 708, 709]:
    doAssert afterOwner.contains("," & $id & ","), "stopped work was retired: " & $id & " in " & afterOwner
  doAssert evalLua("Probe", "local n=0 for _,r in ipairs(memory.get('requests')) do if r.status=='parked' and " &
    "(r.parkedFrom=='working' or r.buildingId or (r.outputs and r.outputs[1].delivered>0 or r.outputs and r.outputs[1].carriedAtStop)) then n=n+1 end end return tostring(n)") == "11",
    "every stopped record with progress must stay: " & afterOwner
  doAssert evalLua("Probe", "local s={} for _,r in ipairs(memory.get('requests')) do if r.id>700 and r.id<709 then " &
    "s[#s+1]=r.actor..':'..r.outputs[1].delivered..'/'..r.outputs[1].carriedAtStop end end return table.concat(s,',')") ==
    (block:
      var parts: seq[string]
      for i in 1..8: parts.add Friend & ":" & $(i mod 4) & "/" & $i
      parts.join(",")),
    "stopped receipts changed"
  doAssert evalLua("Probe", "local r for _,v in ipairs(memory.get('requests')) do if v.id==709 then r=v end end return r.kind..':'..r.buildingId") ==
    "storage_building:site-709"
  doAssert evalLua("Probe", "return tostring(storage.requestedOutstanding('torch'))") == "0",
    "stopped work must not reserve its undelivered outputs"
  for line in drainLogs(): doAssert "retired stopped request" notin line, line
  discard evalLua("Probe", "memory.set('__transfer',nil) local r=memory.get('requests') for _,v in ipairs(r) do if v.status=='working' or v.status=='queued' or v.status=='blocked' then v.status='done' end end " &
    "memory.set('requests',r) tasks.cancel() memory.set('__job',nil) memory.set('background_job',nil) return ''")

  # Owner movement holds against a delegate's later movement request.
  let regrantKey = toAction("monofuel", Owner, "let treeform give you commands again")
  deliverAction(Decision(folk: "Probe", key: regrantKey, choice: "grant_commands", details: """{"name":"treeform"}"""))
  step()
  saveOwnership()
  discard drain()
  let stayKey = toAction("monofuel", Owner, "Stay right where you are.")
  deliverAction(Decision(folk: "Probe", key: stayKey, choice: "stay"))
  step()
  discard drain()
  doAssert evalLua("Probe", "return memory.get('mode')") == "stay"
  let followKey = toAction("treeform", Friend, "follow me")
  deliverAction(Decision(folk: "Probe", key: followKey, choice: "follow"))
  step()
  replies = drain()
  doAssert replies.len == 1 and "keeping to monofuel's instruction" in replies[0].text, replies[0].text
  doAssert evalLua("Probe", "return memory.get('mode')") == "stay"

  # A failed revocation write is reported and the delegate keeps permission.
  let failKey = toAction("monofuel", Owner, "stop taking orders from treeform")
  deliverAction(Decision(folk: "Probe", key: failKey, choice: "revoke_commands", details: """{"name":"treeform"}"""))
  step()
  saveOwnership(ok = false)
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == Owner and "treeform can still give me tasks" in replies[0].text
  doAssert ownership.authority("Probe", Friend) == auDelegate
  let pendingQuestion = toAction("treeform", Friend, "How many seeds are nearby?")
  policy.heardPrivate("Probe", 42, "monofuel", "stop", Owner)
  step()
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == Owner
  doAssert evalLua("Probe", "return memory.get('pending_chats')[1].key") == pendingQuestion,
    "an owner's stop dropped a different player's pending private question"
  policy.deliverDecision(Decision(folk: "Probe", key: pendingQuestion.replace("intent:", "agent:"),
    details: """{"action":"reply","text":"We have 12 wheat seeds."}"""))
  step()
  replies = drain()
  doAssert replies.len == 1 and replies[0].recipient == Friend and replies[0].text == "We have 12 wheat seeds."

  # Private facts stay with the player who taught them; a delegate's private
  # conversation cannot read the owner's.
  let facts = dir / "facts"
  discard memories.execute(facts, "Probe", Owner, "monofuel", true, "remember", "remember_fact",
    %*{"key": "door code", "value": "1234", "scope": "private"})
  let ownerView = memories.execute(facts, "Probe", Owner, "monofuel", true, "", "recall_memory", %*{"query": "door"})
  let delegateView = memories.execute(facts, "Probe", Friend, "treeform", true, "", "recall_memory", %*{"query": "door"})
  doAssert ownerView["facts"].len == 1 and delegateView["facts"].len == 0

  # Ownership survives a native reload snapshot.
  policy.requestCheckpoint()
  for _ in 0..<1000:
    step()
    if policy.checkpointsReady(): break
  doAssert policy.checkpointsReady()
  let snapshot = policy.exportState()
  policy.shutdown()
  doAssert ownership.authority("Probe", Owner) == auUnowned
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  doAssert ownership.authority("Probe", Owner) == auOwner
  doAssert evalLua("Probe", "local n=0 for _,r in ipairs(memory.get('requests')) do if r.status=='parked' and (r.id==3 or r.id==104 or r.id>700) then n=n+1 end end return tostring(n)") == "11",
    "stopped records must survive the native reload snapshot"
  doAssert ownership.authority("Probe", Friend) == auDelegate

when isMainModule: main()
