## Recovery-branch and passage-exploration unit fixtures over a synthetic
## world. Physical positive-path evidence is the separately retained
## production-conversation Minecraft mining rehearsal.
import std/strutils, bridge, policy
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
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
step()
doAssert lua("dropsComplete")=="true"
w.write(folkSlot(0)+FolkDropCount,MaxDrops.int32)
step()
doAssert lua("dropsComplete")=="false","a saturated existing snapshot was called complete"
w.write(folkSlot(0)+FolkDropCount,0'i32)
step()
doAssert lua("dropsComplete")=="true"
discard lua("""
update=function() end
say=function() end
survival.refresh=function() return {dimension='minecraft:overworld'} end
tools.observe=function() return true end
tools.carried=function(stack) return {item=stack.item,count=stack.count,custom=false} end
inspectBlock=function() return {block='air'} end
mining.collect=function() return false end
jobs.transfer=function() error('pending or lost loot was incorrectly sent to storage') end
memory.set('mode','idle')
memory.set('requests',{{id=1,kind='mine_ore',status='working',item='raw_iron',family='iron',unit='items',count=4,
 target={x=0,y=64,z=0},sender='Alice',yield={raw_iron=2},stored={},minedBlocks=2,
 active={x=0,y=64,z=0,block='iron_ore',broken=true,items={'raw_iron'},baseline={raw_iron=2}}}})
update=function()
 inventory={{slot=0,item='raw_iron',count=2}}
 drops={{item='raw_iron',count=1,x=.5,y=64,z=.5}}
 tasks.step()
end
jobs.start('request',{id=1})
""")
for _ in 0..15: step()
doAssert lua("local r=memory.get('requests')[1];return r.status=='blocked' and r.active.baseline.raw_iron==2 and r.yield.raw_iron==2 and (r.stored.raw_iron or 0)==0")=="true"

# A persisted block-count goal cannot become Done with zero delivered loot
# merely because the blocks were once broken before an inventory loss.
discard lua("""
memory.set('__job',nil)
memory.set('requests',{{id=2,kind='mine_ore',status='working',item='iron_ore',family='iron',unit='blocks',count=1,
 target={x=0,y=64,z=0},sender='Alice',yield={raw_iron=1},stored={},minedBlocks=1}})
update=function() inventory={}; drops={}; tasks.step() end
jobs.start('request',{id=2})
""")
for _ in 0..8: step()
doAssert lua("local r=memory.get('requests')[1];return r.status=='blocked' and r.lost.raw_iron==1 and r.yield.raw_iron==0 and r.error=='collected ore is no longer carried'")=="true"

# Plain starting stock/collected old ground must not mask missing fresh yield,
# or be spent as replacement mining output after an inventory loss.
discard lua("""
memory.set('__job',nil)
memory.set('requests',{{id=3,kind='mine_ore',status='working',item='raw_iron',family='iron',unit='items',count=4,
 target={x=0,y=64,z=0},sender='Alice',yield={raw_iron=1},stored={},minedBlocks=1,
 original={raw_iron=2},preexisting={raw_iron=3}}})
update=function() inventory={{slot=0,item='raw_iron',count=4}}; drops={}; tasks.step() end
jobs.start('request',{id=3})
""")
for _ in 0..8: step()
doAssert lua("local r=memory.get('requests')[1];return r.status=='blocked' and r.error=='starting or pre-existing ore is no longer carried' and (r.stored.raw_iron or 0)==0")=="true"
doAssert lua("storage.requestedOutstanding('raw_iron',true)")=="6"

# Passage exploration. The entrance survey sees no exposed ore; a corridor
# with a single-block down-step leads beyond the survey radius to four iron
# ores. A water hole guards a side branch with safe-looking ore, a sealed
# dead end hides buried ore and one ore sits under sand. Movement and world
# reads are synthetic; frontier, survey, receipt and delivery logic are real.
discard lua("""
memory.set('__job',nil)
tasks.cancel()
world={}
local function carve(x0,x1,y0,y1,z0,z1)
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do world[x..','..y..','..z]='air' end end end
end
carve(1,3,65,67,5,7)
carve(4,9,65,66,6,6)
carve(10,10,64,66,6,6)
carve(11,15,64,65,6,6)
-- Keep the exact old foot-level/solid overhang scene. R51 gains lower target
-- aiming; the original unchanged-production negative stays in its retained
-- source1 control. No wall/support cell is removed to obtain visibility.
for x=12,15 do world[x..',65,7']='iron_ore' end
world['14,65,5']='iron_ore'; world['14,66,5']='sand'
carve(11,11,64,65,1,5)
world['11,63,4']='water'; world['11,64,0']='iron_ore'
carve(6,6,65,66,7,9)
world['6,65,11']='iron_ore'
function cellAt(x,y,z) return world[x..','..y..','..z] or 'stone' end
local footSite=Site.new()
footSite.bounds={10,62,3,17,68,8}
for x=10,17 do for y=62,68 do for z=3,8 do footSite:set(x,y,z,cellAt(x,y,z)) end end end
for x=12,15 do footSite:set(x,64,7,'iron_ore');footSite:set(x,65,7,'stone') end
for x=14,15 do
 local spots=mining.spots(footSite,x,64,7,settlement.get())
 assert(#spots>0,'old foot-level ore still has no supported aiming cell')
 for _,spot in ipairs(spots) do assert(spot.aimY==64.1,'foot-level aiming lost its actual lower target point') end
end
regionBlocks=function(x1,y1,z1,x2,y2,z2)
 local out={}
 for x=x1,x2 do
  for y=y1,y2 do for z=z1,z2 do
   local name=cellAt(x,y,z)
   if name~='air' then out[#out+1]={x=x,y=y,z=z,block=name} end
  end end
  coroutine.yield()
 end
 return out
end
inspectBlock=function(x,y,z)
 local name=cellAt(x,y,z)
 if name=='iron_ore' then
  return {block=name,ore=true,oreKinds={'iron'},oreDrops={'raw_iron'},oreItem='iron_ore',harvestTools={'stone_pickaxe'},
   fluidAdjacent=false,fallingAbove=cellAt(x,y+1,z)=='sand',neighborsStable=true}
 end
 return {block=name}
end
survival.guard=function() end
tools.carried=function(stack)
  return {item=stack.item,count=stack.count,custom=stack.custom==true,damage=0,maxDamage=stack.item=='stone_pickaxe' and 131 or 0}
end
mining.hold=function() return true,0 end
events,walks,frontierTries={},{},{}
mining.breakBlock=function(x,y,z)
 events[#events+1]='break '..x..','..y..','..z
 world[x..','..y..','..z]='air'
 return true
end
mining.collect=function()
 local stack
 for _,s in ipairs(inv) do if s.item=='raw_iron' and not s.custom then stack=s end end
 if not stack then stack={slot=5,item='raw_iron',count=0}; inv[#inv+1]=stack end
 stack.count=stack.count+1
 return true
end
stored=0
jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot)
 assert(handler=='mining_delivery' and direction=='deposit' and item=='raw_iron')
 for i,s in ipairs(inv) do
  if s.slot==fromSlot then
   assert(not s.custom,'personal ore was deposited')
   local moved=math.min(count,s.count)
   s.count=s.count-moved
   if s.count==0 then table.remove(inv,i) end
   stored=stored+moved
   jobs.transfers[handler]({direction='deposit',item=item,target=target,payload=payload},moved)
   return moved
  end
 end
 return 0,'no carried stack'
end
holdFrontier,releaseWalk,heldWalk=true,false,false
pos={x=2.5,y=65,z=6.5}
goTo=function(x,z,dist,timeout,groundY,targetY)
 walks[#walks+1]={x=x,z=z,y=targetY}
 local currentRequest=memory.get('requests')[1]
 local pending=currentRequest.explore and currentRequest.explore.pending
 local frontier=pending and x==pending.x+0.5 and z==pending.z+0.5 and targetY==pending.y
 events[#events+1]=frontier and 'frontier' or 'walk'
 if frontier then
  local r=memory.get('requests')[1]
  frontierTries[#frontierTries+1]=r.explore and r.explore.pending and r.explore.pending.tries or 0
  if holdFrontier then
   holdFrontier,heldWalk=false,true
   while not releaseWalk do coroutine.yield() end
  end
 end
 pos.x,pos.z=x,z
 if targetY then pos.y=targetY end
 me.x,me.y,me.z=pos.x,pos.y,pos.z
 return true
end
inv={{slot=0,item='stone_pickaxe',count=1},{slot=1,item='raw_iron',count=2,custom=true},{slot=2,item='raw_iron',count=1}}
local originalReach=mining.reachable
mining.reachable=function(site)
 local reach=originalReach(site)
 local n=0;for _ in pairs(reach) do n=n+1 end
 local x,y,z=math.floor(me.x),math.floor(me.y+0.5),math.floor(me.z)
 lastReachTrace='at='..me.x..','..me.y..','..me.z..' root='..x..','..y..','..z..' reach='..n..
  ' body='..tostring(site:get(x,y,z))..' head='..tostring(site:get(x,y+1,z))..' floor='..tostring(site:get(x,y-1,z))..
  ' standable='..tostring(mining.standable(site,x,y,z))
 return reach
end
update=function()
 inventory=inv; drops={}
 me.x,me.y,me.z=pos.x,pos.y,pos.z
 tasks.step()
end
storage.loadedDestinations=function() return {{x=0,y=65,z=6}} end
memory.set('requests',{{id=4,kind='mine_ore',status='working',item='raw_iron',family='iron',unit='items',count=4,
 target={x=2.5,y=65,z=6.5},placeName='mine entrance',sender='Alice',harvestTools={'stone_pickaxe'}}})
jobs.start('request',{id=4})
""")
var interrupted=false
for _ in 0..6000:
  step()
  # Stop the job while it walks to the first frontier, then resume it like an
  # interruption or Lua reload would: the saved approach must be retried.
  if not interrupted and lua("local r=memory.get('requests')[1];return heldWalk==true and r.explore~=nil and r.explore.pending~=nil")=="true":
    discard lua("tasks.cancel(); releaseWalk=true; jobs.start('request',{id=4})")
    interrupted=true
  if lua("memory.get('requests')[1].status")!="working": break
doAssert interrupted,"the frontier approach was never interrupted"
const explored="""
local r=memory.get('requests')[1]
local plain,custom=0,0
for _,s in ipairs(inv) do if s.item=='raw_iron' then if s.custom then custom=custom+s.count else plain=plain+s.count end end end
local breaks=0
for _,e in ipairs(events) do if e:match('^break') then breaks=breaks+1 end end
local crossed=false
for _,w in ipairs(walks) do if math.floor(w.x)==11 and math.floor(w.z)<=4 then crossed=true end end
return r.status=='done' and r.minedBlocks==4 and r.yield.raw_iron==4 and r.stored.raw_iron==4 and r.original.raw_iron==1 and
 r.count==4 and r.item=='raw_iron' and r.unit=='items' and r.placeName=='mine entrance' and
 r.target.x==2.5 and r.target.y==65 and r.target.z==6.5 and r.explore==nil and stored==4 and plain==1 and custom==2 and
 breaks==4 and not crossed and #frontierTries==2 and frontierTries[1]==1 and frontierTries[2]==2 and
 cellAt(12,65,7)=='air' and cellAt(15,65,7)=='air' and cellAt(11,64,0)=='iron_ore' and cellAt(11,63,4)=='water' and
 cellAt(14,65,5)=='iron_ore' and cellAt(14,66,5)=='sand' and cellAt(6,65,11)=='iron_ore' and memory.get('__transfer')==nil
"""
doAssert lua(explored)=="true",lua("local r=memory.get('requests')[1];return tostring(r.status)..' '..tostring(r.error)..' '..table.concat(events,';')..' '..tostring(lastReachTrace)")

# The first break happens only after the bot reached the passage frontier.
doAssert lua("""
local walked=false
for _,e in ipairs(events) do
 if e:match('^break') then return walked end
 if e=='frontier' then walked=true end
end
return false
""")=="true"

# With the reachable ore gone, the same entrance explores once, refuses the
# ore across the water hole and blocks truthfully without editing anything.
discard lua("""
memory.set('__job',nil)
tasks.cancel()
events,walks,frontierTries={},{},{}
pos={x=2.5,y=65,z=6.5}
exhaustedSurveys,exhaustedUnsafeObserved={},false
local observeSurvey=mining.survey
mining.survey=function(target)
 local found,counts,site=observeSurvey(target)
 exhaustedSurveys[#exhaustedSurveys+1]={y=target.y,counts=counts}
 return found,counts,site
end
local observeBlock=inspectBlock
inspectBlock=function(x,y,z)
 local seen=observeBlock(x,y,z)
 if x==14 and y==65 and z==5 and seen.fallingAbove then exhaustedUnsafeObserved=true end
 return seen
end
memory.set('requests',{{id=5,kind='mine_ore',status='working',item='raw_iron',family='iron',unit='items',count=1,
 target={x=2.5,y=65,z=6.5},placeName='mine entrance',sender='Alice',harvestTools={'stone_pickaxe'}}})
jobs.start('request',{id=5})
""")
for _ in 0..6000:
  step()
  if lua("memory.get('requests')[1].status")!="working": break
const exhausted="""
local r=memory.get('requests')[1]
local crossed=false
for _,w in ipairs(walks) do if math.floor(w.x)==11 and math.floor(w.z)<=4 then crossed=true end end
-- The last summary is now from the returned junction, not the earlier room.
-- Retain that room's actual refusal observation independently of the final
-- center and require the physical unsafe cells/stock to remain unchanged.
local refused=false
for _,s in ipairs(exhaustedSurveys) do if s.y==64 and s.counts.unreachable==1 then refused=true end end
local plain,custom=0,0
for _,s in ipairs(inv) do if s.item=='raw_iron' then if s.custom then custom=custom+s.count else plain=plain+s.count end end end
return r.status=='blocked' and r.error:find('1 passage hops',1,true)~=nil and refused and exhaustedUnsafeObserved and
 r.notice:find('I followed the open passages from mine entrance',1,true)~=nil and
 r.retryAt>tick and r.explore and r.explore.hops==1 and #r.explore.visited==2 and r.explore.visited[2].y==64 and
 r.explore.center.y==65 and r.explore.pathSchema==1 and #r.explore.route==1 and
 (r.minedBlocks or 0)==0 and r.count==1 and #frontierTries==1 and not crossed and
 stored==4 and plain==1 and custom==2 and
 #events==#walks and cellAt(11,64,0)=='iron_ore' and cellAt(11,63,4)=='water' and cellAt(14,65,5)=='iron_ore' and cellAt(14,66,5)=='sand'
"""
doAssert lua(exhausted)=="true",lua("local r=memory.get('requests')[1];local views={};for _,s in ipairs(exhaustedSurveys) do views[#views+1]=s.y..':'..s.counts.unreachable end;return tostring(r.status)..' '..tostring(r.error)..' views='..table.concat(views,',')..' unsafeSeen='..tostring(exhaustedUnsafeObserved)..' center='..r.explore.center.y..' route='..#r.explore.route..' totalRaw='..countItem('^raw_iron$')")
policy.shutdown()
