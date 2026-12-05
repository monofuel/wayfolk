## A retained accepted mine must leave a dead end through known passage legs
## to survey an unvisited branch inside the ORIGINAL domain.
## Movement/observations here are synthetic; the physical controller rehearsal
## remains separate and is required before live adoption.
import std/[os, osproc, strutils], bridge, policy, fixture_action
const
  Cases=["branch","blocked_backtrack","blocked_frontier","reload_backtrack","stop_backtrack","priority_backtrack","return_route","legacy_truncated","lost_route","leaf_backtrack","base_backtrack","displaced_backtrack","full_history_backtrack","full_history_blocked","full_history_reload","full_history_stop","full_history_budget"]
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
arrivals={}
queries={}
closedDeep,badReturn,priorityDeparture=false,0,nil
if old then pos,inv,walks,rejected,released=old.pos,old.inv,old.walks,old.rejected,true end
if old then arrivals=old.arrivals or {} end
if scenario=='at_center' and not old then pos={x=0.5,y=51,z=0.5} end
local leafCase=scenario=='leaf_backtrack' or scenario=='base_backtrack' or scenario=='displaced_backtrack' or scenario:match('^full_history')
if leafCase then
 pos={x=35.5,y=54,z=0.5}
 if scenario=='base_backtrack' then pos={x=0.5,y=69,z=0.5} end
 if scenario=='displaced_backtrack' then pos={x=14.5,y=63,z=0.5} end
end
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
local function floorAt(x,z)
 if leafCase then
  if z==0 and x>=0 and x<=35 then return 69-math.floor((3*x+6)/7) end
  return nil
 end
 if x==12 and z>=1 and z<=12 then return 63 end
 if z==0 and x>=0 and x<=18 then return 51+x end
 if z==0 and x>=19 and x<=23 then return 69 end
end
local function blockAt(x,y,z)
 local floor=floorAt(x,z)
 return floor and y>=floor and y<=floor+2 and 'air' or 'stone'
end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 local r=memory.get('requests') and memory.get('requests')[1]
 local e=r and r.explore
 if e and e.center and e.center.z>=7 and not memory.get('branch_route_probe') then
  memory.set('branch_route_probe',{route=e.route,visited=e.visited,exit=memory.get('mine_exit'),schema=e.pathSchema})
  if scenario=='return_route' then
   closedDeep=true
   local rows=memory.get('requests')
   rows[#rows+1]={id=3,kind='craft',status='queued',actor=actorA,sender='Alice',recipient=actorA,source={key='fixture-priority'},
    outputs={{item='clock',count=1,delivered=0}}}
   memory.set('requests',rows)
  end
 end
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
 queries[#queries+1]={x=x,y=targetY,z=z,from={x=pos.x,y=pos.y,z=pos.z}}
 if targetY and math.abs(targetY-pos.y)>12 then rejected=rejected+1;return false end
 local floor=floorAt(math.floor(x),math.floor(z))
 if not floor or (targetY and math.abs(targetY-floor)>0.6) then return false end
 local r=memory.get('requests') and memory.get('requests')[1]
 local retreat=r and r.explore and r.explore.backtrack
 walks[#walks+1]={x=x,y=floor,z=z}
 if closedDeep then
  local exit=memory.get('mine_exit')
  local job=memory.get('__job')
  if priorityDeparture==nil and job and job.payload and job.payload.id==3 and not exit then
   priorityDeparture=r.returnedFromMine==true and pos.y==69 and me.onGround
  end
  if floor<60 then
   -- The closure persists for all later tasks. Count attempted entry only
   -- while the original mine still owns the exit leg.
   if exit and exit.request==1 then badReturn=badReturn+1 end
   return false
  end
 end
 if scenario=='blocked_frontier' and floor==63 and z>=7 then return false end
 if scenario=='blocked_backtrack' and retreat and floor==54 then return false end
 if scenario=='full_history_blocked' and retreat and floor==57 then return false end
 if scenario=='blocked' and floor==57 then return false end
 if ((scenario=='reload' or scenario=='stop') and floor==66 or
     (scenario=='reload_backtrack' or scenario=='stop_backtrack') and retreat and floor==54 or
     (scenario=='full_history_reload' or scenario=='full_history_stop') and retreat and floor==57) and not released then
  held=true
  while not released do jobs.checkpoint({phase='held recorded approach'});coroutine.yield() end
 end
 coroutine.yield()
 pos.x,pos.y,pos.z=x,floor,z
 me.x,me.y,me.z=x,floor,z
 arrivals[#arrivals+1]={x=x,y=floor,z=z}
 if scenario=='priority' and floor==66 or scenario=='priority_backtrack' and retreat and floor==54 then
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
if scenario=='legacy_truncated' then table.remove(visits,1) end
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
if scenario=='legacy_truncated' then local rows=memory.get('requests');rows[1].explore.hops=12;memory.set('requests',rows) end
if scenario=='lost_route' then local rows=memory.get('requests');rows[1].explore.pathSchema=1;memory.set('requests',rows) end
if scenario=='leaf_backtrack' or scenario=='base_backtrack' or scenario=='displaced_backtrack' or scenario:match('^full_history') then
 local rows=memory.get('requests')
 local r=rows[1]
 r.status,r.returnedFromMine='working',nil
 r.target={x=0.5,y=69,z=0.5}
 local visits,route={},{}
 for i=0,5 do visits[#visits+1]={x=7*i,y=69-3*i,z=0};route[#route+1]=i+1 end
 r.explore={center={x=35,y=54,z=0},visited=visits,route=route,pathSchema=1,blocked={},hops=5,workHops=5}
 if scenario=='base_backtrack' then r.returnedFromMine=true;r.explore.backtrack={from=6,parent=5};r.explore.approachNext=6 end
 if scenario=='displaced_backtrack' then r.explore.backtrack={from=6,parent=5};r.explore.approachNext=3 end
 memory.set('requests',rows)
end
if scenario:match('^full_history') then
 local rows=memory.get('requests');local r=rows[1]
 -- Nonlinear retained coverage: the current reached route is NOT all24
 -- history entries. Earlier branches need not be walking legs of this route.
 local visits={{x=0,y=69,z=0}}
 for row=0,2 do for col=0,5 do
  local x=(row%2==0 and col or 5-col)*6
  visits[#visits+1]={x=x,y=69-#visits,z=8+8*row}
 end end
 local route={1}
 for i=1,5 do visits[#visits+1]={x=7*i,y=69-3*i,z=0};route[#route+1]=#visits end
 assert(#visits==24)
 r.explore={center={x=35,y=54,z=0},visited=visits,route=route,pathSchema=1,blocked={},hops=23,workHops=0}
 r.prospect={attempted={'35,55,0'},opened={'35,55,0'},work=1}
 if scenario=='full_history_budget' then r.explore.workHops=5 end
 memory.set('requests',rows)
end
""")
var restored=false
var stopped=false
for _ in 0..<5000:
  step()
  if scenario in ["leaf_backtrack","base_backtrack","displaced_backtrack"] or scenario.startsWith("full_history"):
    if lua("local e=memory.get('requests')[1].explore;return e and #e.route<6")=="true":break
    if lua("memory.get('requests')[1].status=='blocked'")=="true":break
  if scenario in ["reload","reload_backtrack","full_history_reload"] and not restored and lua("held")=="true":
    policy.requestCheckpoint()
    step()
    discard lua("memory.set('continuation_fixture',{pos=pos,inv=inv,walks=walks,rejected=rejected,arrivals=arrivals})")
    let snapshot=policy.exportState()
    policy.shutdown()
    policy.importState(snapshot)
    while not policy.restoreStep():discard
    discard lua("scenario='" & scenario & "';actorA='" & Alice & "'")
    discard lua(Recipes)
    discard lua(Fixture)
    restored=true
  if scenario in ["stop","stop_backtrack","full_history_stop"] and not stopped and lua("held")=="true":
    heardPrivate("Probe",42,"Alice","Please stop here.",Alice)
    step()
    let key=lua("memory.get('pending_chats')[1].key")
    deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
    step()
    deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"stay"))
    step()
    stopped=true
    break
  if scenario=="return_route":
    if lua("local r=memory.get('requests');return #r==3 and r[3].status=='blocked'")=="true":break
  elif scenario in ["legacy_truncated","lost_route"]:
    if lua("memory.get('requests')[1].status=='blocked' and memory.get('requests')[1].error~=nil")=="true":break
  elif scenario=="priority":
    if lua("local r=memory.get('requests');return #r==3 and r[3].status~='queued'")=="true":break
  elif lua("return #walks>0 and memory.get('requests')[1].status=='blocked'")=="true":break
if scenario in ["leaf_backtrack","base_backtrack","displaced_backtrack"] or scenario.startsWith("full_history"):
  echo "Synthetic ",scenario," query trace: ",lua("local out={};for _,q in ipairs(queries) do out[#out+1]=q.from.x..','..q.from.y..'->'..q.x..','..tostring(q.y) end;return table.concat(out,';')")
doAssert lua("rejected==0")=="true","recorded approach exceeded the real native vertical bound"
if scenario in ["full_history_backtrack","full_history_reload"]:
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;return #queries==1 and queries[1].from.x==35.5 and queries[1].from.y==54 and queries[1].x==28.5 and queries[1].y==57 and #e.visited==24 and e.hops==23 and #e.route==5 and e.route[5]==23 and e.center.x==28 and e.center.y==57 and e.workHops==1 and r.prospect.work==1 and e.workHops+r.prospect.work<=6")=="true",
    "full retained history prevented a bounded walk to its already reached parent: " & lua("local r=memory.get('requests')[1];return r.status..'/'..tostring(r.error)..'/queries='..#queries")
  if scenario=="full_history_reload":doAssert restored
elif scenario=="full_history_blocked":
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;return r.status=='blocked' and #e.visited==24 and e.hops==23 and #e.route==6 and e.center.x==35 and e.workHops==0 and e.backtrack.countWork and e.approachBlocked.y==57")=="true","failed parent walk popped coverage or spent an unconfirmed leg"
elif scenario=="full_history_budget":
  doAssert lua("local e=memory.get('requests')[1].explore;return #queries==0 and #e.visited==24 and #e.route==6 and e.workHops==5 and e.backtrack==nil")=="true","known-leg traversal exceeded the original six-work allowance"
elif scenario=="full_history_stop":
  doAssert stopped
  let calls=lua("#walks")
  for _ in 0..<30:step()
  doAssert lua("local e=memory.get('requests')[1].explore;return memory.get('mode')=='stay' and #e.route==6 and #e.visited==24 and e.workHops==0 and e.backtrack.countWork")=="true","owner stop discarded or completed the pending known leg"
  doAssert lua("#walks")==calls,"owner stop allowed continued traversal"
elif scenario in ["leaf_backtrack","base_backtrack","displaced_backtrack"]:
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;return r.status=='working' and #e.route==5 and e.route[5]==5 and e.center.x==28 and e.center.y==57 and e.backtrack==nil and e.hops==5 and e.workHops==5 and #e.visited==6 and pos.x==28.5 and pos.y==57 and me.onGround")=="true",
    "valid adjacent parent was not reached from the current leaf: " & lua("local r=memory.get('requests')[1];return r.status..'/'..tostring(r.error)..'/queries='..#queries..'/rejected='..rejected")
  if scenario=="leaf_backtrack":
    doAssert lua("return #queries==1 and queries[1].from.x==35.5 and queries[1].from.y==54 and queries[1].x==28.5 and queries[1].y==57")=="true","leaf backtracking queried the entrance instead of the reached parent"
  elif scenario=="base_backtrack":
    doAssert lua("return #queries==5 and queries[1].x==0.5 and queries[1].y==69 and queries[5].x==28.5 and queries[5].y==57")=="true","base re-entry skipped its real reached-prefix legs"
  else:
    doAssert lua("return #queries==3 and queries[1].x==14.5 and queries[1].y==63 and queries[3].x==28.5 and queries[3].y==57")=="true","displaced re-entry used the leaf shortcut instead of its preserved approach cursor"
elif scenario in ["branch","reload_backtrack","priority_backtrack","return_route"]:
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;local reached=false;for _,p in ipairs(walks) do if math.abs(p.x-12.5)<0.1 and p.z>=7 and p.y==63 then reached=true end end;local remembered=false;for _,p in ipairs(e.visited) do if p.x==12 and p.z>=7 and p.y==63 then remembered=true end end;return reached and remembered and e.hops>6 and e.workHops<=6 and #e.visited>7")=="true",
    "known junction branch was never reached: " & lua("local r=memory.get('requests')[1];return r.status..'/'..tostring(r.explore and r.explore.hops)..'/'..#walks")
  doAssert lua("local p=memory.get('branch_route_probe');if not p or p.schema~=1 or not p.route or #p.route>=#p.visited or #p.exit.points~=#p.route or p.exit.next~=#p.route then return false end;for i,index in ipairs(p.route) do local v=p.visited[index];local q=p.exit.points[i];if index>=5 and index<=7 then return false end;if i>1 and (q.x~=v.x+0.5 or q.y~=v.y or q.z~=v.z+0.5) then return false end end;return true")=="true","return route reconstructed closed-branch coverage instead of current reached legs"
  if scenario=="reload_backtrack":doAssert restored
  if scenario in ["priority_backtrack","return_route"]:
    doAssert lua("local r=memory.get('requests');return #r==3 and r[3].source.key=='fixture-priority' and r[3].outputs[1].count==1 and r[3].outputs[1].delivered==0 and r[3].status=='blocked' and badReturn==0")=="true","priority work or custody lost at the branch boundary"
  if scenario=="return_route":
    doAssert lua("priorityDeparture==true and pos.y==69 and memory.get('requests')[1].returnedFromMine and memory.get('mine_exit')==nil")=="true",
      "the priority request left before the original miner returned to base"
elif scenario=="blocked_backtrack":
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;return r.status=='blocked' and e.center.y==51 and e.hops==6 and #e.visited==7 and #e.route==7 and e.backtrack.from==7 and e.backtrack.parent==6 and e.approachBlocked.y==54")=="true","a blocked known parent lost progress or pretended arrival"
elif scenario=="blocked_frontier":
  const BlockedBranch="""
local r=memory.get('requests')[1]
local e=r.explore
local refused,oldBlocked=false,false
for _,p in ipairs(e.blocked) do
 if p.x==12 and p.z>=7 and p.y==63 then refused=true end
 if p.x==4 and p.y==55 and p.z==6 then oldBlocked=true end
end
for i,p in ipairs(e.visited) do
 if p.x==12 and p.z>=7 and p.y==63 then return false end
 if i<=7 then
  if p.x~=18-3*(i-1) or p.y~=69-3*(i-1) or p.z~=0 then return false end
 else
  local reached=false
  for _,a in ipairs(arrivals) do
   if a.x==p.x+0.5 and a.y==p.y and a.z==p.z+0.5 then reached=true end
  end
  if not reached then return false end
 end
end
return r.status=='blocked' and e.hops==#e.visited-1 and e.workHops==e.hops-6 and
 e.workHops<=6 and #e.visited>=7 and refused and oldBlocked and #e.blocked>=2 and
 #e.route==1 and e.center.y==69 and e.backtrack==nil
"""
  doAssert lua(BlockedBranch)=="true","a refused branch lost its blocked record, credited an unreached cell or prevented known-route backtracking: " & lua("local r=memory.get('requests')[1];local e=r.explore;local out={};for _,p in ipairs(e.visited) do out[#out+1]=p.x..','..p.y..','..p.z end;return r.status..'/'..e.hops..'/'..e.workHops..'/'..#e.route..'/'..e.center.y..'/'..table.concat(out,';')")
  echo "Blocked branch retained; actual additional safe arrivals: ",lua("local e=memory.get('requests')[1].explore;local out={};for i=8,#e.visited do local p=e.visited[i];out[#out+1]=p.x..','..p.y..','..p.z end;return table.concat(out,';')")
elif scenario in ["legacy_truncated","lost_route"]:
  doAssert lua("local r=memory.get('requests')[1];return r.status=='blocked' and #walks==0 and r.explore.route==nil and memory.get('mine_exit')==nil and r.error:find('recorded approach',1,true)~=nil")=="true","incomplete route metadata invented a legacy path"
elif scenario in ["continue","at_center","reload"]:
  doAssert lua("local e=memory.get('requests')[1].explore;return e and e.hops>6 and e.workHops<=6 and e.center.y>=45 and e.center.y<51 and #e.visited>7 and e.visited[1].x==18")=="true","recorded legs or remaining work budget did not continue retained survey"
  if scenario=="reload":doAssert restored
elif scenario=="blocked":
  doAssert lua("local r=memory.get('requests')[1];local e=r.explore;return r.status=='blocked' and e.center.y==51 and #e.visited==7 and e.hops==6 and #e.blocked==1 and e.approachBlocked and e.approachBlocked.y==57 and r.error:find('recorded approach',1,true)~=nil")=="true","blocked leg discarded or falsely completed the saved center"
elif scenario=="priority":
  doAssert lua("local r=memory.get('requests');return r[1].status=='working' and r[1].explore.hops==6 and r[1].explore.approachNext==3 and r[3].source.key=='fixture-priority'")=="true","a queued priority craft lost the unfinished approach"
elif scenario in ["stop","stop_backtrack"]:
  doAssert stopped
  let calls=lua("#walks")
  for _ in 0..<30:step()
  # Ordinary stay retains the unfinished receipt and gates it by movement
  # mode. Parking is the separate persisted-revocation contract.
  doAssert lua("memory.get('requests')[1].status=='working' and memory.get('mode')=='stay'")=="true",
    "owner stop did not retain paused accepted work: " & lua("return tostring(memory.get('mode'))..'/'..memory.get('requests')[1].status")
  doAssert lua("#walks")==calls,"parked approach kept moving"
  if scenario=="stop_backtrack":
    doAssert lua("local e=memory.get('requests')[1].explore;return e.backtrack.from==7 and e.backtrack.parent==6 and #e.route==7 and #e.visited==7")=="true","owner stop discarded the owned branch checkpoint"
elif scenario=="history":
  doAssert lua("local e=memory.get('requests')[1].explore;return #e.visited==24 and e.visited[1].x==18 and e.hops==23 and e.workHops==0")=="true","existing history bound evicted return legs"
let targetX=if scenario in ["leaf_backtrack","base_backtrack","displaced_backtrack"] or scenario.startsWith("full_history"):"0.5" else:"18.5"
if scenario.startsWith("full_history"):
  doAssert lua("local r=memory.get('requests')[1];for _,p in ipairs(r.explore.visited) do if not mining.inDomain(r.target,p.x+.5,p.y,p.z+.5) then return false end end;return mining.explore.memory==24 and mining.explore.hops==6 and mining.explore.range==40 and mining.explore.depth==24")=="true","full-history return altered its original domain or limits"
doAssert lua("local r=memory.get('requests');return r[1].count==4 and r[1].source.key=='fixture-accepted-mine' and r[1].recipient==actorA and r[1].target.x==" & targetX & " and r[1].target.y==69 and r[1].original.raw_iron==3 and r[1].minedBlocks==0 and next(r[1].yield)==nil and next(r[1].stored)==nil and r[2].outputs[1].delivered==4 and r[2].recipient=='private-B'")=="true","continuation changed the domain, request or custody"
doAssert lua("inv[1].count==1 and inv[2].count==3 and inv[3].custom and inv[3].count==2")=="true"
echo "Synthetic accepted mine continuation: ",scenario," passed (no physical movement claim)."
policy.shutdown()
