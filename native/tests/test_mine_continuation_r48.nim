## A retained accepted mining request resumes through actual saved legs.
## Movement/observations here are synthetic; the physical controller rehearsal
## remains separate and is required before live adoption.
import std/[os, osproc, strutils], bridge, policy, fixture_action
const
  Cases=["continue","at_center","blocked","priority","reload","stop","history"]
  Alice="11111111-1111-1111-1111-111111111111"
  Recipes=staticRead("craft_recipes.lua")
if paramCount()==0:
  for name in Cases:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit()
    child.close()
    doAssert code==0,"mine continuation failed: " & name
  quit(0)
let scenario=paramStr(1)
doAssert scenario in Cases
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
const Fixture="""
 local old=memory.get('continuation_fixture')
 if not old then tasks.cancel() end
pos={x=20.5,y=69,z=0.5}
inv={{slot=0,item='stone_pickaxe',count=1},{slot=1,item='raw_iron',count=3},{slot=2,item='raw_iron',count=2,custom=true}}
walks,rejected,held,released={},0,false,false
if old then pos,inv,walks,rejected,released=old.pos,old.inv,old.walks,old.rejected,true end
if scenario=='at_center' and not old then pos={x=0.5,y=51,z=0.5} end
survival.poll=function() end
survival.guard=function() end
survival.refresh=function() return {dimension='minecraft:overworld'} end
tools.observe=function() return true end
tools.carried=function(s)
  return {item=s.item,count=s.count,custom=s.custom==true,damage=0,maxDamage=s.item=='stone_pickaxe' and 131 or 0}
end
say=function() end
decide=function(key) captured=key;return true end
commandAccess=function(actor) return actor==actorA and 'owner' or 'none' end
local function floorAt(x)
 if x>=-6 and x<=18 then return 51+x end
 if x>=19 and x<=23 then return 69 end
end
local function blockAt(x,y,z)
 local floor=floorAt(x)
 return floor and z==0 and y>=floor and y<=floor+2 and 'air' or 'stone'
end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 local rows={}
 for x=x0,x1 do
  for y=y0,y1 do for z=z0,z1 do rows[#rows+1]={x=x,y=y,z=z,block=blockAt(x,y,z)} end end
  coroutine.yield()
 end
 return rows
end
inspectBlock=function(x,y,z) return {block=blockAt(x,y,z)} end
storage.loadedIngredients=function() return {} end
lookupRecipe=function(item) return item=='clock' and clock or {complete=true,recipes={}} end
findCraftingTable=function() return {x=21,y=69,z=1} end
goTo=function(x,z,dist,timeout,groundY,targetY)
 if targetY and math.abs(targetY-pos.y)>12 then rejected=rejected+1;return false end
 local floor=floorAt(math.floor(x))
 if not floor or math.abs(z-0.5)>0.1 or (targetY and math.abs(targetY-floor)>0.6) then return false end
 walks[#walks+1]={x=x,y=floor,z=z}
 if scenario=='blocked' and floor==57 then return false end
 if (scenario=='reload' or scenario=='stop') and floor==66 and not released then
  held=true
  while not released do jobs.checkpoint({phase='held recorded approach'});coroutine.yield() end
 end
 coroutine.yield()
 pos.x,pos.y,pos.z=x,floor,z
 me.x,me.y,me.z=x,floor,z
 if scenario=='priority' and floor==66 then
  local rows=memory.get('requests')
  if #rows==2 then
   rows[#rows+1]={id=3,kind='craft',status='queued',actor=actorA,sender='Alice',recipient=actorA,source={key='fixture-priority'},
    outputs={{item='clock',count=1,delivered=0}}}
   memory.set('requests',rows)
  end
 end
 return true
end
local updateProduction=update
update=function()
 inventory,drops=inv,{}
 me.x,me.y,me.z,me.onGround=pos.x,pos.y,pos.z,true
 updateProduction()
end
"""
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,20.5)
w.write(folkSlot(0)+FolkPosY,69.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(folkSlot(0)+FolkHealth,20'f32)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosY,69.0)
setNames(1,"minecraft:air\nminecraft:stone_pickaxe\nminecraft:raw_iron\nminecraft:clock\nminecraft:gold_ingot\nminecraft:redstone")
policy.start(if paramCount()>1:paramStr(2) else:"")
addFolk("Probe",7)
step()
discard lua("scenario='" & scenario & "';actorA='" & Alice & "'")
discard lua(Recipes)
discard lua(Fixture)
discard lua("""
memory.set('mode','idle');memory.set('job',nil);memory.set('__job',nil)
local visits={}
for x=18,0,-3 do visits[#visits+1]={x=x,y=51+x,z=0} end
if scenario=='history' then visits={};for x=18,-5,-1 do visits[#visits+1]={x=x,y=51+x,z=0} end end
local last=visits[#visits]
memory.set('requests',{
 {id=1,kind='mine_ore',status='blocked',retryAt=0,blockedAt=1,noProgress=1,item='raw_iron',family='iron',unit='items',count=4,
  actor=actorA,sender='Alice',recipient=actorA,source={key='fixture-accepted-mine'},
  target={x=18.5,y=69,z=0.5},dimension='minecraft:overworld',yield={},stored={},minedBlocks=0,original={raw_iron=3},
  returnedFromMine=true,explore={center={x=last.x,y=last.y,z=last.z},visited=visits,
   blocked={{x=4,y=55,z=6}},hops=#visits-1,workHops=6}},
 {id=2,kind='craft',status='done',recipient='private-B',source={key='other-receipt'},outputs={{item='torch',count=4,delivered=4}}}
})
""")
var restored=false
var stopped=false
for _ in 0..<5000:
  step()
  if scenario=="reload" and not restored and lua("held")=="true":
    policy.requestCheckpoint()
    step()
    discard lua("memory.set('continuation_fixture',{pos=pos,inv=inv,walks=walks,rejected=rejected})")
    let snapshot=policy.exportState()
    policy.shutdown()
    policy.importState(snapshot)
    while not policy.restoreStep():discard
    discard lua("scenario='reload';actorA='" & Alice & "'")
    discard lua(Recipes)
    discard lua(Fixture)
    restored=true
  if scenario=="stop" and not stopped and lua("held")=="true":
    heardPrivate("Probe",42,"Alice","Please stop here.",Alice)
    step()
    let key=lua("memory.get('pending_chats')[1].key")
    deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
    step()
    deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"stay"))
    step()
    stopped=true
    break
  if scenario=="priority":
    if lua("local r=memory.get('requests');return #r==3 and r[3].status~='queued'")=="true":break
  elif lua("return #walks>0 and memory.get('requests')[1].status=='blocked'")=="true":break
doAssert lua("rejected==0")=="true","recorded approach exceeded the real native vertical bound"
if scenario in ["continue","at_center","reload"]:
  doAssert lua("local e=memory.get('requests')[1].explore;local lower=false;for i,p in ipairs(e and e.visited or {}) do if i>7 and p.y>=45 and p.y<51 then for _,w in ipairs(walks) do if w.y==p.y and math.abs(w.x-p.x-0.5)<0.1 and math.abs(w.z-p.z-0.5)<0.1 then lower=true end end end end;return e and lower and e.hops>6 and e.workHops<=6 and #e.visited>7 and e.visited[1].x==18")=="true","recorded legs or remaining work budget did not continue retained survey"
  if scenario=="reload":doAssert restored
elif scenario=="blocked":
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;return r.status=='blocked' and e.center.y==51 and #e.visited==7 and e.hops==6 and #e.blocked==1 and e.approachBlocked and e.approachBlocked.y==57 and r.error:find('recorded approach',1,true)~=nil")=="true","blocked leg discarded or falsely completed the saved center"
elif scenario=="priority":
  doAssert lua("local r=memory.get('requests');return r[1].status=='working' and r[1].explore.hops==6 and r[1].explore.approachNext==3 and r[3].source.key=='fixture-priority'")=="true","a queued priority craft lost the unfinished approach"
elif scenario=="stop":
  doAssert stopped
  let calls=lua("#walks")
  for _ in 0..<30:step()
  # Ordinary stay retains the unfinished receipt and gates it by movement
  # mode. Parking is the separate persisted-revocation contract.
  doAssert lua("memory.get('requests')[1].status=='working' and memory.get('mode')=='stay'")=="true",
    "owner stop did not retain paused accepted work: " & lua("return tostring(memory.get('mode'))..'/'..memory.get('requests')[1].status")
  doAssert lua("#walks")==calls,"parked approach kept moving"
elif scenario=="history":
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;if #e.visited~=24 or e.hops~=23 or e.workHops~=6 or #e.route~=18 or e.route[18]~=18 or e.center.x~=1 or e.center.y~=52 or pos.x~=1.5 or pos.y~=52 or not me.onGround then return false end;for i,p in ipairs(e.visited) do if p.x~=19-i or p.y~=70-i or p.z~=0 then return false end end;return e.backtrack==nil and r.status=='blocked'")=="true",
    "full history must retain every covered cell while charging six actual known-parent arrivals: " & lua("local e=memory.get('requests')[1].explore;return 'visited='..#e.visited..'/work='..e.workHops..'/route='..#e.route..'/center='..e.center.x..','..e.center.y..'/feet='..pos.x..','..pos.y")
doAssert lua("local r=memory.get('requests');return r[1].count==4 and r[1].source.key=='fixture-accepted-mine' and r[1].recipient==actorA and r[1].target.x==18.5 and r[1].target.y==69 and r[1].original.raw_iron==3 and r[1].minedBlocks==0 and next(r[1].yield)==nil and next(r[1].stored)==nil and r[2].outputs[1].delivered==4 and r[2].recipient=='private-B'")=="true","continuation changed the domain, request or custody"
doAssert lua("inv[1].count==1 and inv[2].count==3 and inv[3].custom and inv[3].count==2")=="true"
echo "Synthetic accepted mine continuation: ",scenario," passed (no physical movement claim)."
policy.shutdown()
