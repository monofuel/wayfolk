## R38: a semantically validated action whose required item/quantity
## arguments are missing or invalid is retried as that same action, for the
## same message, without substitution, job loss, duplicate acceptance or
## defeating a later stop. Normal heard -> route -> decision -> queue and the
## real dispatcher; model replies are scripted, then validated by the native
## parser with the exact job Lua requested. No model, network or gameplay claim.
import std/[json, os, strutils, tempfiles], bridge, policy, decide, ownership, memories

var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
const
  Actor="11111111-1111-1111-1111-111111111111"
  FixtureItems="minecraft:air\nminecraft:raw_iron\nminecraft:chest\nminecraft:torch\nminecraft:stick\nminecraft:coal\nminecraft:diamond\nminecraft:cobblestone"
  Incident="The taught mine entrance is at -37.860667414165 69 9.5985907756771. Please mine the original four raw iron there and put the newly mined ore in shared storage."
  # Exact retained production reply: an empty item list, coordinates as name.
  IncidentReply="""{"items":[],"name":"-37.860667414165 69 9.5985907756771","choice":"mine_ore"}"""
  Repaired="""{"choice":"mine_ore","items":[{"item":"raw_iron","count":4}],"name":"-37.860667414165 69 9.5985907756771"}"""
  Stubs="""
decide=function(key,instructions,options,state,extract)
  local all=memory.get('test_asked') or {}
  local keys={}
  for option in pairs(options) do keys[#keys+1]=option end
  table.sort(keys)
  local previous=all[key] or {}
  all[key]={options=table.concat(keys,','),items=extract and extract.items or 0,name=extract and extract.name or false,
    required=extract and extract.requiredItems or false,n=(previous.n or 0)+1}
  memory.set('test_asked',all)
  return true
end
say=function(s) local t=memory.get('test_speech') or {}; t[#t+1]=s; memory.set('test_speech',t) end
notifyRequester=function() end
reply=function() error('no model reply permitted') end
findBlocks=function() return {} end
regionBlocks=function() return {} end
dispatched={}
jobs.register('request',function(p)
  dispatched[#dispatched+1]=p.id
  while true do jobs.checkpoint({phase='preparing'}); coroutine.yield() end
end)
"""

# Native contract: required items are enforced by schema and parser; an
# optional-item decision is unchanged.
let strict=DecisionJob(folk:"Probe",key:"intent:repair",options: @[("mine_ore","mine")],itemSlots:4,requiredItems:true,nameField:true)
let schema=parseJson(requestBody("local","none",strict))["response_format"]["json_schema"]["schema"]
doAssert schema["properties"]["items"]["minItems"].getInt==1
doAssert not schema["properties"]["choice"].hasKey("enum"),"do not reintroduce enum-order choice steering"
for invalid in ["""{"choice":"mine_ore","items":[],"name":""}""",
    """{"choice":"mine_ore","items":[{"item":"Raw Iron","count":4}],"name":""}""",
    """{"choice":"mine_ore","items":[{"item":"raw_iron","count":0}],"name":""}""",
    """{"choice":"mine_ore","items":[{"item":"raw_iron"}],"name":""}""",
    """{"choice":"mine_ore","items":["raw_iron"],"name":""}""",
    """{"choice":"mine_ore","items":[{"item":"raw_iron","count":4.5}],"name":""}""",
    """{"choice":"mine_ore","name":""}""",
    """{"choice":"smelt_iron","items":[{"item":"raw_iron","count":4}],"name":""}"""]:
  var rejected=false
  try: discard strict.parseDecision(invalid)
  except ValueError: rejected=true
  doAssert rejected,"required-item decision accepted: "&invalid
let good=strict.parseDecision(Repaired)
doAssert good.choice=="mine_ore" and parseJson(good.details)["items"][0]["count"].getInt==4
doAssert parseJson(good.details)["name"].getStr=="-37.860667414165 69 9.5985907756771"
# A partly malformed list reaches the action's own validator with its count.
let partial=parseJson(strict.parseDecision("""{"choice":"mine_ore","items":[{"item":"raw_iron","count":4},{"item":"??","count":1}],"name":""}""").details)
doAssert partial["items"].len==1 and partial["malformed"].getInt==1
var unslotted=false
try: discard requestBody("local","none",DecisionJob(key:"intent:x",options: @[("mine_ore","mine")],requiredItems:true))
except ValueError: unslotted=true
doAssert unslotted,"required items without item slots must be refused"
let optional=DecisionJob(key:"intent:optional",options: @[("stay","stop"),("mine_ore","mine")],itemSlots:4,nameField:true)
doAssert not parseJson(requestBody("local","none",optional))["response_format"]["json_schema"]["schema"]["properties"]["items"].hasKey("minItems")
doAssert parseJson(optional.parseDecision("""{"choice":"stay","items":[],"name":""}""").details)["items"].len==0
doAssert parseJson(optional.parseDecision("""{"choice":"mine_ore","items":[{"item":"Raw Iron","count":4}],"name":""}""").details)["malformed"].getInt==1

var ticks:int64
proc step() =
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc sequenceKey():string = lua("return 'intent:'..memory.get('chat_sequence')")
proc route(key:string) =
  deliverDecision(Decision(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
proc hear(text:string):string =
  heard(42,"Alice",text,Actor);step()
  result=sequenceKey();route(result)
proc whisper(text:string):string =
  heardPrivate("Probe",42,"Alice",text,Actor);step()
  result=sequenceKey();route(result)
proc asked(key,expr:string):string =
  lua("local a=(memory.get('test_asked') or {})['"&key&"'] or {};return "&expr)
proc chat(key,expr:string):string =
  lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='"&key&"' then return "&expr&" end end return 'missing'")
proc spoke(fragment:string):bool =
  lua("for _,s in ipairs(memory.get('test_speech') or {}) do if s:find('"&fragment&"',1,true) then return true end end return false")=="true"
# Validates a scripted model reply with the job Lua actually requested, then
# delivers it as the decision worker does (validation error or provider error).
proc modelReply(key,content:string) =
  var job=DecisionJob(folk:"Probe",key:key,itemSlots:parseInt(asked(key,"tostring(math.tointeger(a.items) or 0)")),
    requiredItems:asked(key,"tostring(a.required==true)")=="true",nameField:asked(key,"tostring(a.name==true)")=="true")
  for option in asked(key,"a.options or ''").split(','):
    if option!="": job.options.add((option,""))
  doAssert job.options.len>0,"no recorded decision request for "&key
  var d=Decision(folk:"Probe",key:key)
  try:
    let parsed=job.parseDecision(content)
    d.choice=parsed.choice;d.payload=payloadFromJson(parsed.details)
  except CatchableError as e:
    d.error=e.msg;d.payload=payloadFromJson($(%*{"validation_error":e.msg}))
  deliverDecision(d);step()
proc steps(n:int) =
  for _ in 0..<n: step()
proc requestCount():string = lua("return #(memory.get('requests') or {})")

w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,14.5)
w.write(playerSlot(0)+PlayerPosY,71.0)
w.write(playerSlot(0)+PlayerPosZ,14.5)
setNames(1,FixtureItems)
policy.start("");addFolk("Probe",7);step()
discard lua(Stubs)

# 1. A busy kit with exact quantities is accepted and dispatched.
let kit=hear("Please craft a chest and four torches.")
doAssert asked(kit,"tostring(a.required)")=="false"
modelReply(kit,"""{"choice":"craft_items","items":[{"item":"chest","count":1},{"item":"torch","count":4}],"name":""}""")
steps(3)
let kitId=lua("return tostring(memory.get('requests')[1].id)")
const KitExact="""local r=memory.get('requests')[1];local n={};for _,o in ipairs(r.outputs) do n[o.item]=o.count end
 return r.kind=='craft' and #r.outputs==2 and n.chest==1 and n.torch==4"""
doAssert lua(KitExact)=="true"
doAssert lua("return tasks.current()=='request' and #dispatched==1 and tostring(dispatched[1])=='"&kitId&"'")=="true"

# 2. Mine-vs-smelt contrast: an empty mine_ore answer to a smelting request
# is not pinned, so the retry keeps every offered action and smelting wins.
let smelt=hear("Please smelt the four raw iron we already have in storage.")
modelReply(smelt,"""{"choice":"mine_ore","items":[],"name":""}""")
doAssert chat(smelt,"tostring(c.argumentChoice)")=="nil"
doAssert requestCount()=="1"
steps(21)
doAssert asked(smelt,"tostring(a.n==2 and a.required==false and (','..a.options..','):find(',smelt_iron,',1,true)~=nil and (','..a.options..','):find(',mine_ore,',1,true)~=nil)")=="true"
modelReply(smelt,"""{"choice":"smelt_iron","items":[],"name":""}""")
doAssert lua("local r=memory.get('requests');return #r==2 and r[2].kind=='smelt_iron' and r[2].source.key=='"&smelt&"'")=="true"

# 3. The retained incident, privately routed: the empty reply pins mine_ore for
# the same message; the retry offers only that action and requires items.
let mining=whisper(Incident)
modelReply(mining,IncidentReply)
doAssert requestCount()=="2","no order is accepted from an empty item list"
doAssert chat(mining,"tostring(c.argumentChoice=='mine_ore' and c.invalidAnswers==1 and c.recipient=='"&Actor&"' and c.actor=='"&Actor&"' and not c.suspended)")=="true"
steps(21)
doAssert asked(mining,"tostring(a.n==2 and a.options=='mine_ore' and a.required==true and a.items==4 and a.name==true)")=="true"
# A malformed nonempty list is refused natively under the same bound.
modelReply(mining,"""{"choice":"mine_ore","items":[{"item":"Raw Iron","count":4}],"name":""}""")
doAssert chat(mining,"tostring(c.invalidAnswers==2 and not c.suspended)")=="true"
steps(21)
doAssert asked(mining,"tostring(a.n==3 and a.options=='mine_ore')")=="true"
# A provider failure is not an invalid answer; it retries later, still pinned.
let beforeOutageSpeech=lua("return #(memory.get('test_speech') or {})")
deliverDecision(Decision(folk:"Probe",key:mining,error:"provider timed out"));step()
doAssert chat(mining,"tostring(c.invalidAnswers==2 and c.providerFailures==1 and not c.suspended)")=="true"
doAssert lua("return #(memory.get('test_speech') or {})")==beforeOutageSpeech,"a recoverable provider error interrupted the player"
ticks+=600;step()
doAssert asked(mining,"tostring(a.n==4 and a.options=='mine_ore' and a.required==true)")=="true"
doAssert requestCount()=="2"

# 4. Stop arrives while the repaired reply is still outstanding.
let stop=hear("Stop and wait here while I check our supplies.")
modelReply(stop,"""{"choice":"stay","items":[],"name":""}""")
doAssert lua("return memory.get('mode')=='stay' and memory.get('movement_request').stopSequence=="&stop.replace("intent:","")&"")=="true"
for _ in 0..<20:
  if lua("return tostring(tasks.current())")=="nil": break
  step()
doAssert lua("return tasks.current()==nil and memory.get('requests')[1].status=='queued'")=="true"
let messageKey=chat(mining,"c.messageKey")
doAssert messageKey.startsWith("whisper:")

# 5. Cold policy restore keeps the message key, route, location, retry state,
# stop and busy queue. Nothing is dispatched while stopped.
let snapshot=policy.exportState()
policy.shutdown();policy.start("");policy.importState(snapshot)
while not restoreStep(): discard
discard lua(Stubs)
doAssert chat(mining,"tostring(c.messageKey=='"&messageKey&"' and c.argumentChoice=='mine_ore' and c.recipient=='"&Actor&"' and c.actor=='"&Actor&
  "' and c.target.x==-37.860667414165 and c.target.y==69 and c.target.z==9.5985907756771 and c.invalidAnswers==2 and c.providerFailures==1)")=="true"
doAssert lua(KitExact)=="true" and requestCount()=="2"
steps(3)
doAssert lua("return memory.get('mode')=='stay' and #dispatched==0 and tasks.current()==nil")=="true"

# 6. The late repaired reply is accepted once, with the original quantity,
# location and route, but it is held behind the stop instead of defeating it.
modelReply(mining,Repaired)
doAssert lua("""local r=memory.get('requests')[3];return #memory.get('requests')==3 and r.kind=='mine_ore' and r.item=='raw_iron' and
 r.count==4 and r.target.x==-37.860667414165 and r.target.y==69 and r.target.z==9.5985907756771 and r.status=='queued' and
 r.source.key=='"""&mining&"""' and r.source.messageKey=='"""&messageKey&"""' and r.recipient=='"""&Actor&"""' and r.actor=='"""&Actor&"'")=="true"
doAssert chat(mining,"'present'")=="missing"
doAssert spoke("staying here as you asked")
steps(5)
doAssert lua("return memory.get('mode')=='stay' and #dispatched==0 and tasks.current()==nil")=="true","a late repaired reply defeated stop"
# Duplicate and stale answers for the accepted message change nothing.
modelReply(mining,Repaired)
modelReply(mining,IncidentReply)
doAssert requestCount()=="3","a repeated answer duplicated the job"
doAssert lua("return #(memory.get('clarifications') or {})")=="0"

# 7. A newer request resumes work: the held busy kit is dispatched first and
# the accepted mining order stays queued behind it.
let sticks=hear("Please craft eight sticks.")
modelReply(sticks,"""{"choice":"craft_items","items":[{"item":"stick","count":8}],"name":""}""")
steps(3)
doAssert lua("return memory.get('mode')=='idle' and tostring(dispatched[1])=='"&kitId&"' and memory.get('requests')[3].status=='queued'")=="true",
  lua("return tostring(memory.get('mode'))..' '..tostring(dispatched[1])")

# 8. Craft keeps its existing unpinned missing-output retry: no lexical rule
# proves an empty craft_items answer was the right action.
let torches=hear("Could you make sixteen torches for the shed?")
modelReply(torches,"""{"choice":"craft_items","items":[],"name":""}""")
doAssert chat(torches,"tostring(c.argumentChoice==nil and c.missingOutputs==true and c.invalidAnswers==1)")=="true"
steps(21)
doAssert asked(torches,"tostring(a.n==2 and a.required==false and a.options~='craft_items' and (','..a.options..','):find(',craft_items,',1,true)~=nil)")=="true"
modelReply(torches,"""{"choice":"craft_items","items":[{"item":"torch","count":16}],"name":""}""")
doAssert lua("local r=memory.get('requests');local t=r[#r];return t.kind=='craft' and #t.outputs==1 and t.outputs[1].item=='torch' and t.outputs[1].count==16")=="true"

# 9. Another mining phrasing repairs a missing argument with a namespaced ID.
let coal=hear("Please gather 2 coal from the exposed ore at (-4.5,69,8.25).")
modelReply(coal,"""{"choice":"mine_ore","items":[],"name":""}""")
doAssert chat(coal,"tostring(c.argumentChoice=='mine_ore')")=="true"
steps(21)
doAssert asked(coal,"tostring(a.options=='mine_ore' and a.required==true)")=="true"
modelReply(coal,"""{"choice":"mine_ore","items":[{"item":"minecraft:coal","count":2}],"name":""}""")
doAssert lua("local r=memory.get('requests');local m=r[#r];return m.kind=='mine_ore' and m.item=='coal' and m.count==2 and m.target.x==-4.5 and m.target.z==8.25 and m.source.key=='"&coal&"'")=="true"
let accepted=requestCount()

# 10. Bounded exhaustion: three invalid answers (malformed, empty, unoffered
# substitution) suspend the message and ask truthfully; no job, no more retries.
let diamonds=hear("Could you dig up 3 diamonds near the old quarry for me?")
modelReply(diamonds,"""{"choice":"mine_ore","items":[{"item":"diamond","count":0}],"name":""}""")
doAssert chat(diamonds,"tostring(c.argumentChoice=='mine_ore' and c.invalidAnswers==1)")=="true"
steps(21)
modelReply(diamonds,"""{"choice":"mine_ore","items":[],"name":"old quarry"}""")
steps(21)
doAssert asked(diamonds,"tostring(a.n==3 and a.options=='mine_ore' and a.required==true)")=="true"
modelReply(diamonds,"""{"choice":"craft_items","items":[{"item":"diamond","count":3}],"name":""}""")
doAssert chat(diamonds,"tostring(c.suspended==true and c.invalidAnswers==3)")=="true"
doAssert lua("local t=memory.get('test_speech');return t[#t]")=="Alice, I couldn't reliably plan that task. I haven't started it; please rephrase it."
doAssert lua("local l=memory.get('clarifications');local e=l[#l];return e.key=='"&diamonds&"' and e.choice=='mine_ore' and e.actor=='"&Actor&"'")=="true"
doAssert requestCount()==accepted
ticks+=700;step()
doAssert asked(diamonds,"tostring(a.n==3)")=="true","a suspended message kept retrying"
let fullState=hear("Please mine two coal here.")
let beforePressure=requestCount()
discard lua("local chats=memory.get('pending_chats');for _,c in ipairs(chats) do if c.key=='"&fullState&"' then c.invalidAnswers=2;c.receivedAt=tick-300 end end;memory.set('pending_chats',chats); pressureSpeech=#(memory.get('test_speech') or {}); originalSet=memory.set;memory.set=function(k,v) if k=='pending_chats' then error('fixture state is full') end return originalSet(k,v) end")
for _ in 0..<3:
  modelReply(fullState,"""{"choice":"mine_ore","items":[],"name":""}""")
doAssert lua("return #(memory.get('test_speech') or {})==pressureSpeech")=="true", "failed state persistence repeated feedback before saving its notice flag"
doAssert requestCount()==beforePressure,"failed feedback persistence changed accepted work"
discard lua("memory.set=originalSet")
policy.shutdown()

# A delayed ordinary upkeep decision is also physical work, rather than an
# exception to stop just because it uses the existing background job selector.
setNames(1,FixtureItems)
policy.start("");addFolk("Probe",7);step()
discard lua(Stubs)
let tending=hear("Please tend the farm and keep our shared supplies organized.")
let waitHere=hear("Stop and wait here.")
modelReply(waitHere,"""{"choice":"stay","items":[],"name":""}""")
modelReply(tending,"""{"choice":"maintain_base","items":[],"name":""}""")
doAssert lua("return memory.get('mode')=='stay' and tasks.current()==nil")=="true", "late upkeep interpretation defeated stop: "&lua("return tostring(memory.get('mode'))..':'..tostring(tasks.current())")
doAssert lua("return memory.get('job')=='homestead'")=="true", "late upkeep was discarded instead of retained behind stop"
let continueUpkeep=hear("Please continue tending our base now.")
modelReply(continueUpkeep,"""{"choice":"maintain_base","items":[],"name":""}""")
doAssert lua("return memory.get('mode')=='idle' and tasks.current()=='homestead'")=="true", "a newer upkeep request did not resume normally"
policy.shutdown()

# Real durable ownership/delegation in this isolated store: a delegate can
# ask an otherwise idle bot to wait, but cannot hold back the owner's request.
const Delegate="22222222-2222-2222-2222-222222222222"
let ownerDir=createTempDir("wayfolk-r38-ownership-","")
putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:9/v1")
decide.start()
decide.requestQuiescence()
while not decide.quiescent(): sleep(1)
setNames(1,FixtureItems)
policy.start(ownerDir/"lua");addFolk("Probe",7);step()
discard lua("fixtureNativeDecide=decide")
discard lua(Stubs)
discard lua("local capture=decide;decide=function(...) capture(...);return fixtureNativeDecide(...) end")
discard lua("local dispatch=on_decision;on_decision=function(k,c,d) memory.set('fixture_decision_context',{key=k,choice=c,authority=ownership.authority()});return dispatch(k,c,d) end")
proc saveOwnership() =
  while ownership.pendingWrites()>0:
    let write=parseJson(ownership.takeWrite())
    memories.persist(write["path"].getStr,parseJson(write["contents"].getStr))
    discard policy.ownershipWritten(write["ack"].getStr,true,"")
doAssert ownership.assign("Probe","",Actor,"Alice").pending
saveOwnership();step()
ownership.notePlayer(Delegate,"Bob")
doAssert ownership.grant("Probe",Actor,"Bob").pending
saveOwnership();step()
doAssert ownership.authority("Probe",Actor)==auOwner and ownership.authority("Probe",Delegate)==auDelegate
let ownerMining=whisper(Incident)
modelReply(ownerMining,IncidentReply)
steps(21)
let bridged=decide.exportState()["jobs"]
var strictBridge=false
for queued in bridged:
  if queued["key"].getStr==ownerMining and queued["requiredItems"].getBool:
    strictBridge=true
    doAssert queued["options"].len==1 and queued["options"][0]["key"].getStr=="mine_ore"
doAssert strictBridge,"real Lua/native decision boundary omitted the required item retry"
heardPrivate("Probe",43,"Bob","Stop and wait here.",Delegate);step()
let delegateStop=sequenceKey();route(delegateStop)
modelReply(delegateStop,"""{"choice":"stay","items":[],"name":""}""")
doAssert lua("return memory.get('mode')=='stay'")=="true"
modelReply(ownerMining,Repaired)
if lua("return #(memory.get('requests') or {})")=="0":
  while policy.pendingLogs()>0: echo policy.takeLog()
  echo "pending owner: ", chat(ownerMining,"tostring(c.stage)..':'..tostring(c.validationError)..':'..tostring(c.invalidAnswers)..':'..tostring(c.suspended)")
doAssert lua("local r=memory.get('requests');return memory.get('mode')=='idle' and #r==1 and r[1].actor=='"&Actor&"' and r[1].count==4 and tasks.current()=='request'")=="true", "owner/delegate result: "&lua("local r=memory.get('requests') or {};local c=memory.get('fixture_decision_context') or {};local s=memory.get('test_speech') or {};return tostring(memory.get('mode'))..':'..tostring(tasks.current())..' count='..#r..' role='..tostring(c.authority)..' status='..tostring(r[1] and r[1].status)..' speech='..tostring(s[#s])")
let structureKey=whisper("Please make a pyramid of cobblestone here.")
let structureJob=DecisionJob(folk:"Probe",key:structureKey,itemSlots:4,nameField:true,structureField:true,
  options: @[("build_structure","build the requested geometric structure")])
let structureArgs=structureJob.parseDecision("""{"choice":"build_structure","items":[{"item":"cobblestone","count":1}],"name":"","structure":{"shape":"pyramid","width":5,"height":3,"depth":5}}""")
deliverDecision(Decision(folk:"Probe",key:structureKey,choice:structureArgs.choice,payload:payloadFromJson(structureArgs.details)));step()
echo "structure route: ",lua("local a=memory.get('requests') or {};local r=a[#a] or {};local s=memory.get('test_speech') or {};return #a..':'..tostring(r.kind)..':'..tostring(r.actor)..':'..tostring(r.recipient)..':'..tostring(r.material)..':'..tostring(r.target and r.target.x)..':'..tostring(r.target and r.target.y)..':'..tostring(s[#s])")
doAssert lua("local all=memory.get('requests');local r=all[#all];return r.kind=='structure' and r.actor=='"&Actor&"' and r.recipient=='"&Actor&"' and r.material=='cobblestone' and r.structure.width==5 and r.structure.height==3 and r.structure.depth==5 and r.target.x==14.5 and r.target.y==71 and r.source.key=='"&structureKey&"'")=="true", "ordinary private owner structure request lost its geometry, route or captured location"
policy.shutdown()
removeDir(ownerDir)

# Queued-worker persistence with and without the new field. No network call
# is allowed while the worker is quiescent.
decide.requestStop()
while not decide.stopped(): sleep(1)
decide.shutdown()
decide.start()
decide.requestQuiescence()
while not decide.quiescent(): sleep(1)
decide.importState(%*{"jobs":[{"folk":"Probe","key":"intent:old","instructions":"old","state":"old","options":[{"key":"stay","description":"stop"}],"itemSlots":0,"nameField":false,"generation":1,"stop":false}],"results":[]})
let legacy=decide.exportState()
doAssert legacy["jobs"][0]["requiredItems"].getBool==false
decide.ask(strict)
let saved=decide.exportState()
doAssert saved["jobs"].len==2 and saved["jobs"][1]["requiredItems"].getBool
decide.requestStop()
while not decide.stopped(): sleep(1)
decide.shutdown()
echo "R38 argument recovery: native contract, incident reply, smelt contrast, busy kit, provider error, stop/reload/late reply, dedup, craft retry and bounded clarification passed; no model or physical gameplay claim."
