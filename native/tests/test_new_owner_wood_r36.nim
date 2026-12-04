## Actual native heard/decision/request execution, specific blocked status and restore.
import std/[strutils,os,json], bridge, policy, fixture_action
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc hear(text:string):string =
  ## Deliver an addressed player message and return the resulting pending conversation key.
  heard(42,"Alice",text,"11111111-1111-1111-1111-111111111111")
  step()
  result=lua("local c=memory.get('pending_chats');return c[#c].key")
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,14.5)
w.write(playerSlot(0)+PlayerPosY,71.0)
w.write(playerSlot(0)+PlayerPosZ,14.5)
setNames(1,"minecraft:air\nminecraft:oak_log\nminecraft:oak_sapling\nminecraft:iron_axe")
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
if paramCount()>0 and paramStr(1)=="query":
  while pendingQueries()>0:discard takeQuery()
  discard lua("tasks.cancel();update=function() end;on_query=function(_,r) memory.set('query_count',#r) end")
  let original=lua("query.findBlocks('*_log',99)")
  let first=takeQuery()
  doAssert $first.id==original and first.name=="*_log" and first.radius==24
  queryResult(first.id,"Probe","1,64,2;3,65,4");step()
  doAssert lua("memory.get('query_count')")=="2"
  let id=lua("query.findBlocks('*_wall_sign',24,'1,64,-2')")
  let page=takeQuery();let args=parseJson(page.name)
  doAssert $page.id==id and page.radius==24 and page.folk=="Probe"
  doAssert args["pattern"].getStr=="*_wall_sign" and args["after"].getStr=="1,64,-2"
  queryResult(page.id,"Probe","3,64,4");step()
  doAssert lua("memory.get('query_count')")=="1"
  for invalid in ["{}","'1,2'","'1,64,nope'","'2147483648,64,1'"]:
    doAssert evalLua("Probe","query.findBlocks('*_wall_sign',24," & invalid & ")").startsWith("error:")
    doAssert pendingQueries()==0,"invalid cursor queued a query"
  policy.shutdown();echo "PASS legacy/paged bounded block query binding and malformed-cursor refusals";quit(0)
if paramCount()>0 and paramStr(1).startsWith("farm"):
  discard lua("failCane=" & (if paramStr(1)=="farm-unknown":"true" else:"false"))
  discard lua("farmRows=" & (if paramStr(1)=="farm-cap":"9" elif paramStr(1)=="farm-empty":"0" else:"4"))
  discard lua("""
  tasks.cancel();update=function() end
  memory.set('farm',nil);memory.set('observed_farms',nil);memory.set('village_farm_observed',nil);memory.set('sugar_cane_patch',nil)
  if failCane then memory.set('observed_farms',{{x0=-9,x1=-9,z0=9,z1=9,floorY=70,state='observed',original=true}}) end
  local crops={wheat={},sugar_cane={}}
  for z=1,farmRows do for x=1,9 do crops.wheat[#crops.wheat+1]={x=x,y=71,z=z*2+1} end end
  for x=11,21,2 do for z=3,9,3 do for y=71,73 do crops.sugar_cane[#crops.sugar_cane+1]={x=x,y=y,z=z} end end end
  cropQueries={}
  findBlocks=function(name,radius,after)
   assert(radius==24)
   cropQueries[name]=(cropQueries[name] or 0)+1
   if failCane and name=='sugar_cane' and cropQueries[name]==2 then return nil end
   local list=crops[name] or {};local start=1
   for i,p in ipairs(list) do if p.x..','..p.y..','..p.z==after then start=i%#list+1;break end end
   local page={}
   for i=1,math.min(16,#list) do page[i]=list[(start+i-2)%#list+1] end
   return page
  end
  inspectBlock=function(x,y) return {block=x<=9 and 'farmland' or y==70 and 'dirt' or 'sugar_cane'} end
  local function scan()
   local c=coroutine.create(function() return storage.discoverFarms() end)
   local ok,why=coroutine.resume(c);assert(ok,why);return why
  end
  local original=failCane
  if failCane then
   assert(scan()==false and memory.get('village_farm_observed')==nil and memory.get('sugar_cane_patch')==nil,'unknown page was published as completed farm discovery')
   local old=memory.get('observed_farms');assert(#old==1 and old[1].original and old[1].x0==-9,'failed discovery replaced retained observations')
   failCane=false;cropQueries={}
  end
  assert(scan())
  local cells=0
  for _,p in ipairs(memory.get('observed_farms') or {}) do cells=cells+(p.x1-p.x0+1)*(p.z1-p.z0+1) end
  assert(cells==math.min(64,farmRows*9)+(original and 1 or 0),'farm survey omitted observed crop rows or exceeded64 cells: '..cells)
  assert(#memory.get('sugar_cane_patch').cells==18,'farm survey omitted observed cane roots')
  assert(cropQueries.wheat<=4 and cropQueries.sugar_cane<=4,'survey exceeded its existing64-crop observation budget')
  """)
  policy.shutdown();echo "PASS bounded crop discovery: ",paramStr(1),";16 results per query and64 observations per crop retained";quit(0)
discard lua("""
local found={{x=1,y=71,z=1},{x=5,y=71,z=1},{x=9,y=71,z=1},{x=13,y=71,z=1}}
findBlocks=function() return found end
inspectBlock=function(x,y,z)
 if z==1 and (x==1 or x==5 or x==9 or x==13) then return {block='oak_wall_sign',facing=x==5 and 'east' or x~=13 and 'north' or nil,front={'Wood','','',''},back=x==1 and {'Private','','',''} or {}} end
 if z==2 and (x==1 or x==5 or x==9) then return {block='chest',items={}} end
 if x==4 and z==1 then return {block='stone'} end
 if x==8 and z==1 then return {block='spruce_door'} end
 if x==10 and z==1 then return {block='chest',items={}} end
 return {block='air'}
end
local c=coroutine.create(function() return storage.discoverLabels() end)
local ok,result=coroutine.resume(c);assert(ok,result)
local list=storage.chests('wood');assert(#list==1 and list[1].x==9 and list[1].z==2,'private backing/elsewhere-supported/unknown-facing sign broadened storage')
-- All directions use the attached face, even with another chest on the
-- opposite side. A display label never grants access to that other chest.
for face,d in pairs({north={0,1},south={0,-1},east={-1,0},west={1,0}}) do
 memory.set('storage',nil)
 findBlocks=function() return {{x=20,y=71,z=20}} end
 inspectBlock=function(x,y,z)
  if x==20 and z==20 then return {block='oak_wall_sign',facing=face,front={'Tools'},back={}} end
  return {block='chest',items={}}
 end
 local c=coroutine.create(function() return storage.discoverLabels() end)
 local ok,why=coroutine.resume(c);assert(ok,why)
 local list=storage.chests('tools');assert(#list==1 and list[1].x==20+d[1] and list[1].z==20+d[2],face..' picked wrong support')
end
memory.set('storage',nil);memory.set('chest',nil)
""")
const CrowdedObservation="""
local signs={}
for i=1,32 do signs[i]={x=(i-1)%8-4,y=71,z=math.floor((i-1)/8)*2+1} end
signs[33]={x=18,y=71,z=1};signs[34]={x=20,y=71,z=1}
findBlocks=function(_,_,after)
 local start=1
 for i,s in ipairs(signs) do if s.x..','..s.y..','..s.z==after then start=i%#signs+1;break end end
 local page={}
 for i=1,math.min(16,#signs) do page[i]=signs[(start+i-2)%#signs+1] end
 return page
end
labelReads=0
inspectBlock=function(x,y,z)
 for _,s in ipairs(signs) do
  if x==s.x and y==s.y and z==s.z then
   labelReads=labelReads+1
   return {block='oak_wall_sign',facing='north',front={x==20 and 'Tools' or 'Wood'},back=x<18 and {'Private'} or {}}
  end
 end
 return {block='chest',items={}}
end
scanLabels=function()
 local c=coroutine.create(function() return storage.discoverLabels() end)
 local ok,why=coroutine.resume(c);assert(ok,why);return why
end
"""
discard lua(CrowdedObservation)
discard lua("memory.set('storage',nil);memory.set('chest',nil);memory.set('storage_label_cursor',nil);assert(not scanLabels() and labelReads==16 and #storage.chests('wood')==0 and #storage.chests('tools')==0,'first slice broadened private storage or its observation budget')")
let crowdedSnapshot=policy.exportState();policy.shutdown();policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));policy.importState(crowdedSnapshot)
while not restoreStep():discard
discard lua(CrowdedObservation)
discard lua("assert(not scanLabels() and labelReads==16 and #storage.chests('wood')==0 and #storage.chests('tools')==0);assert(scanLabels(),'repeated bounded discovery never reached the later shared signs');assert(labelReads==32 and #storage.chests('wood')==1 and storage.chests('wood')[1].x==18 and #storage.chests('tools')==1 and storage.chests('tools')[1].x==20,'continuation chose private/incorrect support or exceeded16 sign reads per call');scanLabels();assert(labelReads==48 and #storage.chests('wood')==1 and #storage.chests('tools')==1,'continuation duplicated a registration');memory.set('storage',nil);memory.set('chest',nil)")
discard lua("decide=function() return true end; say=function(s) memory.set('test_speech',s) end; reply=function() error('failed wood must not generate fictional chatter') end; findBlocks=function() return {} end")
let key=hear("Please gather some trees.")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"gather_wood",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
for _ in 0..<8:step()
doAssert lua("local r=memory.get('requests');return #r==1 and r[1].kind=='wood' and r[1].status=='blocked' and r[1].source.key=='"&key&"' and r[1].actor=='11111111-1111-1111-1111-111111111111'")=="true"
doAssert lua("memory.get('test_speech'):find('Wood storage',1,true)~=nil")=="true"
let snapshot=policy.exportState();policy.shutdown();policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));policy.importState(snapshot)
while not restoreStep(): discard
discard lua("decide=function() return true end; say=function(s) memory.set('test_speech',s) end; reply=function() error('no model reply permitted') end; findBlocks=function() return {} end")
step()
let status=hear("What are you doing right now?")
deliverFixtureAction(FixtureAction(folk:"Probe",key:status.replace("intent:","chat_route:"),choice:"activity"));step()
doAssert lua("memory.get('requests')[1].status")=="blocked"
doAssert lua("memory.get('test_speech'):find('Wood storage',1,true)~=nil and not memory.get('test_speech'):find(\"I'm gathering\",1,true)")=="true"
policy.shutdown()
echo "PASS fresh wood: normal dispatch retains blocked owner/source, actual storage reason survives restore and activity reports it without model chatter."
