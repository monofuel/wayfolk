import
  std/[json, monotimes, net, os, strutils, times],
  bridge, policy, folks

var
  ports: Channel[int]
  sent: Channel[int]
  changed: Channel[bool]
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks: int64
  wheat=38
  available=true

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc fakeModel() {.thread.} =
  ## Exercise complete tool exchanges and inspect the SDK follow-up requests.
  let listener=newSocket()
  listener.bindAddr(Port(0),"127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for round in 0..<24:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine().startsWith("POST /v1/responses ")
    var size=0
    while true:
      let line=client.recvLine()
      if line.strip.len==0: break
      if line.toLowerAscii.startsWith("content-length:"): size=parseInt(line.split(':')[1].strip)
    var body=""
    while body.len<size: body.add client.recv(size-body.len)
    let request=parseJson(body)
    var tools:seq[string]
    for tool in request["tools"]: tools.add tool["name"].getStr
    doAssert tools== @["inspect_storage","inspect_farm","inspect_self","inspect_villagers",
      "inspect_settlement","lookup_recipe","lookup_minecraft_fact"]
    doAssert request["tool_choice"].getStr==(if (round<9 and round mod 2==0) or (round in [9,11,13]) or (round>=16 and round mod 2==0):"required" else:"auto")
    var output=newJArray()
    if round>=16:
      if round mod 2==0:
        let args=case round
          of 16: "{\"item\":\"wheat\"}"
          of 18: "{\"item\":\"wheat\",\"include_containers\":true}"
          of 20: "{\"item\":\"\",\"include_containers\":false}"
          else: "{\"item\":\"wheat\",\"include_containers\":\"yes\"}"
        output.add %*{"type":"function_call","name":"inspect_storage","call_id":"stock-details","arguments":args}
      else:
        let storage=parseJson(request["input"][^1]["output"].getStr)
        if round==23:
          doAssert not storage["ok"].getBool and "include_containers" in storage["error"].getStr
        else:
          if round==17:
            doAssert not storage["complete"].getBool and storage["counts"].kind==JNull
            doAssert storage["known_counts"]["wheat"].getInt==23
            doAssert not storage.hasKey("containers") and not storage.hasKey("unobserved_by_storage_category")
            doAssert storage["observation_limits"].len==1
            for reason,count in storage["observation_limits"]:
              doAssert "24 blocks" in reason and "not a pathfinding or reachability result" in reason
              doAssert count.getInt==1
          else:
            doAssert storage["counts"]["wheat"].getInt==23 and storage["complete"].getBool
            doAssert storage["containers"][0]["position"]["x"].getInt==7
            doAssert storage["containers"][0]["free_slots"].getInt==26
            doAssert storage["containers"][0]["label_observed"].getBool
            doAssert storage["containers"][0]["label"].getStr=="North grain"
        output.add %*{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Verified stock details " & $round}]}
    elif round==13:
      output.add %*{"type":"function_call","name":"inspect_self","call_id":"work","arguments":"{}"}
    elif round>=14:
      let observation=parseJson(request["input"][^1]["output"].getStr)
      if round==14:
        doAssert observation["pending_interpretations"].len==1
        doAssert observation["requests"].len==0
        sent.send(round)
        doAssert changed.recv()
      else:
        doAssert observation["pending_interpretations"].len==0
        doAssert observation["requests"][0]["status"].getStr=="queued"
        doAssert observation["requests"][0]["outputs"][0]["count"].getInt==2
      output.add %*{"type":"message","role":"assistant","content":[{"type":"output_text","text":(if round==14:"An older activity answer." else:"I'm checking base supplies, with two chests queued.")} ]}
    elif round==8:
      output.add %*{"type":"message","role":"assistant","content":[{"type":"output_text","text":"There are 12 mature plants."}]}
    elif round>=9:
      if round mod 2==1:
        output.add %*{"type":"function_call","name":"lookup_recipe","call_id":"recipe","arguments":"{\"item\":\"iron_pickaxe\"}"}
      else:
        let recipe=parseJson(request["input"][^1]["output"].getStr)
        doAssert recipe["recipes"][0]["ingredients"][0]["count"].getInt==3
        doAssert recipe["recipes"][0]["ingredients"][1]["count"].getInt==2
        doAssert recipe["recipes"][0]["output_count"].getInt==(if round==10:1 else:2)
        output.add %*{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Verified recipe " & $round}]}
    elif round mod 2==0:
      output.add %*{"type":"function_call","name":if round==6:"give_items" else:"inspect_storage",
        "call_id":"storage","arguments":"{\"category\":\"food\",\"item\":\"wheat\"}"}
      if round==0:
        output.add %*{"type":"function_call","name":"inspect_farm","call_id":"farm","arguments":"{}"}
    else:
      let input=request["input"]
      let storage=parseJson(input[if round==1: input.len-2 else:input.len-1]["output"].getStr)
      if round==1:
        doAssert storage["counts"]["wheat"].getInt==38
        let farm=parseJson(input[^1]["output"].getStr)
        doAssert farm["planted_wheat"].getInt==8 and farm["mature_wheat"].getInt==0
      elif round==3: doAssert storage["counts"]["wheat"].getInt==17
      elif round==5: doAssert storage["counts"].kind==JNull and not storage["complete"].getBool
      else: doAssert not storage["ok"].getBool
      output.add %*{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Verified reply " & $round} ]}
    let response= $(%*{"output":output})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " & $response.len & "\r\n\r\n" & response)
    client.close()
    if round!=14: sent.send(round)
  listener.close()

proc step() =
  ## Run the host dispatcher and answer its block reads without altering jobs.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)
  while policy.pendingQueries()>0:
    let query=policy.takeQuery()
    if query.kind=="survival":
      policy.queryResult(query.id,query.folk,$(%*{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}))
      continue
    if query.kind=="recipe":
      let item=parseJson(query.name)["item"].getStr
      if item=="wheat":
        policy.queryResult(query.id,query.folk,$(%*{"ok":true,"registered_item":true,"recipes":[]}))
        continue
      doAssert item=="iron_pickaxe"
      let iron= %*{"constraint":{"item":"minecraft:iron_ingot"}}
      let stick= %*{"constraint":{"item":"minecraft:stick"}}
      policy.queryResult(query.id,query.folk,$(%*{"ok":true,"complete":true,"recipes":[{"output_count":wheat,"slots":[iron,iron,iron,stick,stick]}]}))
      continue
    doAssert query.kind in ["inspect","inspectSharedStorage"]
    let position=parseJson(query.name)
    let response=if position["x"].getInt==7:
        doAssert position["labelSide"].getStr=="east"
        if available: %*{"ok":true,"block":"chest","containerSlots":27,"items":[{"item":"wheat","count":wheat}],
          "chestLabel":"North grain","chestLabelObserved":true}
        else: %*{"ok":false,"error":"unavailable chest"}
      elif position["x"].getInt==99: %*{"ok":false,"error":"block unavailable or outside observation range"}
      elif position["x"].getInt==14 and position["z"].getInt==0: %*{"ok":true,"block":"water"}
      else: %*{"ok":true,"block":"wheat","age":3,"maxAge":7}
    policy.queryResult(query.id,query.folk,$response)

proc receive(expected: string) =
  ## Keep advancing the game while the chat worker waits for observations.
  let deadline=getMonoTime()+initDuration(seconds=10)
  while folks.pendingReplies()==0:
    doAssert getMonoTime()<deadline,"tool exchange timed out"
    step()
    sleep(1)
  let response=folks.takeReply()
  doAssert not response.isError,response.text
  doAssert response.text==expected,response.text
  doAssert policy.evalLua("Wayfarer","memory.get('job')")=="homestead"
  doAssert policy.evalLua("Wayfarer","memory.get('__job').phase")=="preserved"

ports.open(); sent.open(); changed.open()
var server: Thread[void]
createThread(server,fakeModel)
let port=ports.recv()
putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:" & $port & "/v1")
let dumpDir=getTempDir()/("wayfolk-chat-tools-" & $getCurrentProcessId())
createDir(dumpDir)
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
policy.addFolk("Wayfarer",7)
step()
discard policy.evalLua("Wayfarer","""
update=function() end
memory.set('job','homestead'); memory.set('__job',{phase='preserved'})
memory.set('storage',{food={{x=7,y=71,z=-2}}})
memory.set('storage_signs',{['7,71,-2']={x=8,y=71,z=-2}})
memory.set('farm',{x0=13,x1=15,z0=-1,z1=1,floorY=70})
""")
folks.start(dumpDir)
folks.addFolk("Wayfarer")
folks.reply("Wayfarer","Use observations.","How much wheat do we have?",false,true)
doAssert sent.recv()==0
sleep(20)
folks.requestQuiescence()
doAssert not folks.quiescent()
receive("Verified reply 1")
while not folks.quiescent(): sleep(1)
folks.resume()
wheat=17
folks.reply("Wayfarer","Use fresh observations.","How much wheat now?",false,true)
receive("Verified reply 3")
available=false
folks.reply("Wayfarer","Use observations.","Can you check the chest?",false,true)
receive("Verified reply 5")
folks.reply("Wayfarer","Use read tools only.","What is there?",false,true)
# Only an unknown tool failed, so nothing was observed to answer from.
receive("I couldn't check that just now.")
folks.reply("Wayfarer","Use observations.","How many plants are mature?",false,true)
receive("I couldn't check that just now.")
wheat=1
folks.reply("Wayfarer","Use the active recipe manager.","How do I craft an iron pickaxe?",false,true)
receive("Verified recipe 10")
wheat=2
folks.reply("Wayfarer","Use the active recipe manager again.","How many pickaxes does that recipe make now?",false,true)
receive("Verified recipe 12")
discard policy.evalLua("Wayfarer","""
memory.set('requests',{})
memory.set('pending_chats',{{key='intent:kit',sender='monofuel',receivedAt=tick,stage='action'}})
""")
folks.reply("Wayfarer","Use current work and pending requests.","What are you doing?",false,true)
let workDeadline=getMonoTime()+initDuration(seconds=10)
var waiting=true
while waiting:
  doAssert getMonoTime()<workDeadline,"status request did not reach its observation"
  step()
  let event=sent.tryRecv()
  if event.dataAvailable and event.msg==14: waiting=false
  sleep(1)
discard policy.evalLua("Wayfarer","""
memory.set('pending_chats',nil)
memory.set('requests',{{id=77,kind='craft',status='queued',outputs={{item='chest',count=2,delivered=0}}}})
""")
changed.send(true)
receive("I'm checking base supplies, with two chests queued.")
available=true
wheat=23
discard policy.evalLua("Wayfarer","memory.set('storage',{food={{x=7,y=71,z=-2}},stone={{x=99,y=71,z=0}}})")
folks.reply("Wayfarer","Read actual quantities.","How much wheat is stored?",false,true)
receive("Verified stock details 17")
discard policy.evalLua("Wayfarer","memory.set('storage',{food={{x=7,y=71,z=-2}}})")
folks.reply("Wayfarer","Read actual container locations.","Where is that wheat?",false,true)
receive("Verified stock details 19")
folks.reply("Wayfarer","Read actual capacity.","Is that chest full?",false,true)
receive("Verified stock details 21")
folks.reply("Wayfarer","Read actual quantities.","Check the wheat again.",false,true)
receive("I couldn't check that just now.")
doAssert policy.evalLua("Wayfarer","memory.get('requests')[1].outputs[1].count")=="2"
folks.requestQuiescence()
while not folks.quiescent(): sleep(1)
folks.requestStop()
while not folks.stopped(): sleep(1)
folks.shutdown()
policy.shutdown()
joinThread(server)
ports.close(); sent.close(); changed.close()
var dumps=0
for path in walkFiles(dumpDir/"*.md"):
  let content=readFile(path)
  doAssert "Round 1" in content
  if "## Chat text\n\nI couldn't check that just now.\n" in content:
    doAssert "Round 2" notin content or "\"ok\": false" in content
  else: doAssert "Round 2" in content and "Tool result" in content
  if "An older activity answer." in content:
    doAssert "Activity changed while answering" in content and "Round 3" in content
  doAssert "inspect_storage" in content and "Exact request JSON" in content and "Exact response JSON" in content
  inc dumps
  removeFile(path)
doAssert dumps==12
removeDir(dumpDir)
for _ in 0..<3:
  folks.start(dumpDir)
  folks.requestQuiescence()
  while not folks.quiescent(): sleep(1)
  folks.requestStop()
  while not folks.stopped(): sleep(1)
  folks.shutdown()
