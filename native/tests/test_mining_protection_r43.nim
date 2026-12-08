## R43: mining protection checks scale with a grown settlement registry, and
## an accepted request whose executor raises becomes truthfully blocked with
## a bounded retry instead of restarting every tick.
##
## Synthetic metadata fixture: nine buildings and nine roads with 423 recorded
## route, shoulder and retained tiles, a sugar-cane patch and farm plots. It
## is not gameplay state. World reads and movement are synthetic; protection,
## survey, reachability, frontier, receipt, delivery, failure settlement and
## dispatch logic are the real policy code under the normal instruction
## budget. Physical evidence is the opt-in MiningRehearsalTests passage case.
import std/strutils, bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
const Actor="11111111-1111-1111-1111-111111111111"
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
proc consumeLogs():string =
  ## Drain policy diagnostics for the fixture's real dispatcher checks.
  while pendingLogs()>0: result.add takeLog() & "\n"
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
step()

# The registry shape of a grown settlement. One road and one building lie
# beside the passage mine, one road crosses an open survey region, and the
# rest are far away. Some tiles name their block; others use the fallback.
discard lua("""
policyUpdate=update
update=function() end
say=function() end
notes={}
notifyRequester=function(id,text) notes[#notes+1]=id..':'..text end
local function rows(points)
 local t={}
 for i,p in ipairs(points) do t[i]=p[1]..','..p[2]..','..p[3]..(p[4] and (','..p[4]) or '') end
 return table.concat(t,';')
end
local function line(x0,z0,dx,dz,n,y,block)
 local p={}
 for i=0,n-1 do p[#p+1]={x0+dx*i,y,z0+dz*i,(block and i%3==0) and block or nil} end
 return p
end
local function road(id,route,shoulder,retained)
 return {id=id,destination=id,state='complete',width=2,block='oak_planks',steps={},
  route=rows(route),shoulder=rows(shoulder),retained=rows(retained)}
end
local function building(id,x0,z0,x1,z1)
 local plan=housePlan(x0,z0,x1,z1,64,'oak','east')
 return {id=id,purpose='synthetic fixture metadata',plan=plan,state='existing',
  footprint={x0=x0,x1=x1,z0=z0,z1=z1,y0=64,y1=68},entrance={x=x1+1,y=65,z=plan.doorZ}}
end
local value={schema=1,buildings={},roads={}}
value.roads.fixture_near=road('fixture_near',line(-6,-2,0,1,17,64,'oak_slab'),line(-5,0,0,1,5,64),{{9,64,4}})
value.roads.fixture_open=road('fixture_open',line(84,95,1,0,34,63,'spruce_slab'),line(84,96,1,0,12,63),line(84,97,1,0,4,63))
value.buildings.fixture_near=building('fixture_near',-20,0,-15,5)
for i=1,7 do
 local x=300+i*60
 value.roads['fixture_far_'..i]=road('fixture_far_'..i,line(x,300,1,0,34,70,'oak_slab'),line(x,301,1,0,12,70),line(x,302,1,0,4,70))
end
for i=1,8 do value.buildings['fixture_far_'..i]=building('fixture_far_'..i,300+i*60,360,305+i*60,365) end
memory.set('settlement',value)
memory.set('sugar_cane_patch',{cells={{x=-10,y=64,z=20},{x=-10,y=64,z=21}}})
memory.set('farm',{x0=400,x1=404,z0=400,z1=404,floorY=64})
memory.set('farm_plots',{{x0=-2,x1=0,z0=20,z1=22,floorY=64}})
""")
doAssert lua("""
local r=settlement.get()
local roads,nodes,buildings=0,0,0
for _,road in pairs(r.roads) do roads=roads+1; nodes=nodes+#settlement.recordedRoadNodes(road) end
for _ in pairs(r.buildings) do buildings=buildings+1 end
return roads==9 and nodes==423 and buildings==9
""")=="true","fixture registry shape changed"

# 1. The lookup agrees with settlement.protected over every cell of the near
# features, a column band of the open region, rectangles, fractional plans,
# exception ids (building and non-building) and bounded/unbounded lookups.
# Explicit probes pin each source's margin so the comparison is meaningful.
discard lua("""
compare={checked=0,protected=0,mismatches={},done=false}
local near={x0=-6,z0=-2,x1=10,z1=14}
local variants={{nil,nil},{nil,near},{'fixture_near',nil},{'human_home',near}}
local function plan(x0,z0,x1,z1) return {x0=x0,x1=x1 or x0,z0=z0,z1=z1 or z0} end
local function check(lookup,p,except,registry)
 local fast=settlement.protectedBy(lookup,p)
 local slow=settlement.protected(p,except,registry)
 compare.checked=compare.checked+1
 if fast then compare.protected=compare.protected+1 end
 if fast~=slow and #compare.mismatches<8 then
  compare.mismatches[#compare.mismatches+1]=tostring(except)..' '..p.x0..','..p.z0..'..'..p.x1..','..p.z1..' fast='..tostring(fast)
 end
 coroutine.yield()
 return fast
end
task('protection_compare',function()
 local registry=settlement.get()
 local seed=12345
 local function rand(n) seed=(seed*1103515245+12345)%2147483648; return seed%n end
 for _,v in ipairs(variants) do
  local except,bounds=v[1],v[2]
  local lookup=settlement.protection(registry,except,bounds)
  for x=-24,12 do for z=-4,24 do check(lookup,plan(x,z),except,registry) end end
  for x=82,118,3 do for z=92,100 do check(lookup,plan(x,z),except,registry) end end
  for _=1,60 do
   local x0,z0=rand(40)-26,rand(32)-6
   check(lookup,plan(x0,z0,x0+rand(7),z0+rand(7)),except,registry)
  end
  check(lookup,plan(-5.5,9.5,-4.5,10.5),except,registry)
  check(lookup,plan(8.5,3,9.5,4),except,registry)
  check(lookup,plan(-30,-10,30,30),except,registry)
 end
 local default=settlement.protection(registry,nil,nil)
 local bounded=settlement.protection(registry,nil,near)
 local except=settlement.protection(registry,'fixture_near',nil)
 local other=settlement.protection(registry,'human_home',nil)
 local expected={
  {default,-13,0,true},{default,-12,0,false},{except,-13,0,false},{other,-13,0,true},
  {default,-5,10,true},{except,-5,10,false},{except,-6,10,true},{default,-4,10,false},
  {default,-4,2,true},{except,-4,2,false},{except,-5,2,true},{default,-3,2,false},
  {default,10,5,true},{default,10,6,false},{default,11,4,false},{except,10,5,false},{except,9,4,true},
  {default,-11,21,true},{except,-11,21,true},{default,-12,20,false},
  {default,2,20,true},{except,2,20,true},{default,3,20,false},
  {bounded,10,5,true},{bounded,10,6,false},{bounded,-5,10,true},{bounded,-4,10,false},{bounded,-13,0,true},{bounded,-11,21,true},
 }
 compare.probes=0
 for _,e in ipairs(expected) do
  local fast=settlement.protectedBy(e[1],plan(e[2],e[3]))
  if fast~=e[4] then compare.mismatches[#compare.mismatches+1]='probe '..e[2]..','..e[3]..' expected '..tostring(e[4]) end
  compare.probes=compare.probes+1
 end
 if settlement.protectedBy(default,{x0=-5,x1=-3,z0=9,z1=10})~=true or settlement.protectedBy(except,{x0=-5,x1=-3,z0=9,z1=10})~=false then
  compare.mismatches[#compare.mismatches+1]='rectangle road margin'
 end
 compare.lookupKind=default.kind
 compare.done=true
 return true
end)
update=function() tasks.step() end
""")
for _ in 0..12000:
  step()
  if lua("compare.done or tasks.current()==nil")=="true": break
doAssert lua("compare.done")=="true","the protection comparison task failed"
doAssert lua("#compare.mismatches")=="0",lua("table.concat(compare.mismatches,'; ')")
doAssert lua("compare.checked>4000 and compare.protected>300 and compare.probes==29 and compare.lookupKind=='protection'")=="true",
  lua("compare.checked..' checked, '..compare.protected..' protected'")
# Nothing transient is saved to gameplay memory.
doAssert lua("""
for _,key in ipairs(memory.keys and memory.keys() or {}) do
 local v=memory.get(key)
 if type(v)=='table' and v.kind=='protection' then return false end
end
return true
""")=="true"

# 2. An ordinary open region: a wide observed floor with scattered exposed
# ore, crossed by a recorded road. The real survey, reachability and
# frontier scans finish inside the normal per-tick budget, and every result
# still honours the existing protection semantics.
discard lua("""
world={}
for x=84,116 do for z=82,100 do world[x..',63,'..z]='stone' end end
for x=94,106,3 do for z=84,98,2 do world[x..',64,'..z]='iron_ore' end end
function cellAt(x,y,z)
 local name=world[x..','..y..','..z]
 if name then return name end
 if x>=84 and x<=116 and z>=82 and z<=100 and y>=64 then return 'air' end
 return 'stone'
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
pos={x=100.5,y=64,z=89.5}
update=function() me.x,me.y,me.z=pos.x,pos.y,pos.z; tasks.step() end
open={done=false}
task('open_region',function()
 local target={x=100.5,y=64,z=89.5}
 local found,counts,site=mining.survey(target)
 local reach=mining.reachable(site)
 local frontiers=mining.frontiers(site,reach,{visited={{x=100,y=64,z=89}},blocked={},hops=0},target,settlement.get())
 open.found,open.counts,open.frontiers=#found,counts,#frontiers
 local registry=settlement.get()
 open.bad=0
 local spots=0
 for _,c in ipairs(found) do
  if settlement.protected({x0=c.x,x1=c.x,z0=c.z,z1=c.z},nil,registry) then open.bad=open.bad+1 end
  for _,s in ipairs(c.spots) do
   spots=spots+1
   if settlement.protected({x0=s.x,x1=s.x,z0=s.z,z1=s.z},nil,registry) then open.bad=open.bad+1 end
   coroutine.yield()
  end
 end
 open.spots=spots
 for _,f in ipairs(frontiers) do
  if settlement.protected({x0=f.x,x1=f.x,z0=f.z,z1=f.z},nil,registry) then open.bad=open.bad+1 end
  coroutine.yield()
 end
 local b=site.bounds
 open.excludedEdges=0
 for _,c in pairs(reach) do
  if (c.z>=b[6]-1) and settlement.protected({x0=c.x,x1=c.x,z0=c.z,z1=c.z},nil,registry) then open.excludedEdges=open.excludedEdges+1 end
  coroutine.yield()
 end
 local protectedOre=0
 for key,name in pairs(site.cells) do
  if name=='iron_ore' then
   local x,_,z=key:match('^(-?%d+),(-?%d+),(-?%d+)$')
   if settlement.protected({x0=tonumber(x),x1=tonumber(x),z0=tonumber(z),z1=tonumber(z)},nil,registry) then protectedOre=protectedOre+1 end
   coroutine.yield()
  end
 end
 open.protectedOre=protectedOre
 open.done=true
 return true
end)
""")
for _ in 0..8000:
  step()
  if lua("open.done or tasks.current()==nil")=="true": break
doAssert lua("open.done")=="true","the open-region survey exceeded its budget or failed"
doAssert lua("""open.bad==0 and open.found>10 and open.spots>100 and open.frontiers>0 and open.excludedEdges>0 and
 open.counts.protected>0 and open.counts.protected==open.protectedOre and open.counts.exposed==open.counts.ores""")=="true",
  lua("'found='..open.found..' spots='..tostring(open.spots)..' frontiers='..open.frontiers..' excluded='..open.excludedEdges..' protected='..open.counts.protected..'/'..open.protectedOre..' bad='..open.bad")

# 3. An accepted passage-mining request beside the grown settlement. Its
# executor raises twice before mining, as the budget failure did. Each time
# it becomes blocked with its route, receipts and quantities intact, one
# plain notice and a bounded cooldown; the real dispatcher does not restart
# it early. A stale checkpoint of another request never supplies the payload.
# Then the same request resumes and mines four fresh iron through the
# passage, keeping starting and custom stock, the hazard negatives and an
# exposed ore inside the near road's protected margin.
discard lua("""
tasks.cancel()
world={}
local function carve(x0,x1,y0,y1,z0,z1)
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do world[x..','..y..','..z]='air' end end end
end
carve(1,3,65,67,5,7)
carve(4,9,65,66,6,6)
carve(10,10,64,66,6,6)
carve(11,15,64,65,6,6)
for x=12,15 do world[x..',65,7']='iron_ore' end
world['14,65,5']='iron_ore'; world['14,66,5']='sand'
carve(11,11,64,65,1,5)
world['11,63,4']='water'; world['11,64,0']='iron_ore'
carve(6,6,65,66,7,9)
world['6,65,11']='iron_ore'
world['9,65,5']='iron_ore'
function cellAt(x,y,z) return world[x..','..y..','..z] or 'stone' end
inspectBlock=function(x,y,z)
 local name=cellAt(x,y,z)
 if name=='iron_ore' then
  return {block=name,ore=true,oreKinds={'iron'},oreDrops={'raw_iron'},oreItem='iron_ore',harvestTools={'stone_pickaxe'},
   fluidAdjacent=false,fallingAbove=cellAt(x,y+1,z)=='sand',neighborsStable=true}
 end
 return {block=name}
end
survival.refresh=function() return {dimension='minecraft:overworld'} end
survival.guard=function() end
tools.observe=function() return true end
pickDamage=0
tools.carried=function(stack)
  local pick=stack.item=='stone_pickaxe'
  return {item=stack.item,count=stack.count,custom=stack.custom==true,damage=pick and pickDamage or 0,maxDamage=pick and 131 or 0}
end
inspectInventory=function()
 local items={}
 for _,stack in ipairs(inv) do
  local observed=tools.carried(stack)
  observed.slot=stack.slot
  items[#items+1]=observed
 end
 return {items=items}
end
mining.hold=function() return true,0 end
events,walks,frontierTries={},{},{}
mining.breakBlock=function(x,y,z,block,timeout,harvest,aimY,phase,validate,beforeSwing)
 if beforeSwing then
  local bound,why=beforeSwing(0)
  assert(bound,why)
 end
 events[#events+1]='break '..x..','..y..','..z
 world[x..','..y..','..z]='air'
 pickDamage=pickDamage+1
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
storage.loadedDestinations=function() return {{x=0,y=65,z=6}} end
jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot)
 assert(handler=='mining_delivery' and direction=='deposit' and item=='raw_iron')
 assert(target.x==0 and target.y==65 and target.z==6)
 for i,s in ipairs(inv) do
  if s.slot==fromSlot then
   assert(not s.custom,'personal ore was deposited')
   local moved=math.min(count,s.count)
   s.count=s.count-moved
   if s.count==0 then table.remove(inv,i) end
   stored=stored+moved
   jobs.transfers[handler]({handler=handler,direction='deposit',item=item,target=target,payload=payload},moved)
   return moved
  end
 end
 return 0,'no carried stack'
end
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
 end
 pos.x,pos.z=x,z
 if targetY then pos.y=targetY end
 me.x,me.y,me.z=pos.x,pos.y,pos.z
 return true
end
inv={{slot=0,item='stone_pickaxe',count=1},{slot=1,item='raw_iron',count=2,custom=true},{slot=2,item='raw_iron',count=1}}
surveys=0
local realSurvey=mining.survey
mining.survey=function(target)
 surveys=surveys+1
 if surveys<=2 then error('fixture survey failure '..surveys..': Lua instruction budget or deadline exceeded (instructions)') end
 return realSurvey(target)
end
dispatched={}
local resume=jobs.resumers.request
jobs.resumers.request=function(p,progress) dispatched[#dispatched+1]=p.id; return resume(p,progress) end
source={kind='chat',text='Please mine four raw iron at the mine entrance.'}
memory.set('requests',{
 {id=10,kind='mine_ore',status='queued',item='raw_iron',family='iron',unit='items',count=4,
  target={x=2.5,y=65,z=6.5},placeName='mine entrance',sender='Alice',actor='"""&Actor&"""',recipient='"""&Actor&"""',
  source=source,harvestTools={'stone_pickaxe'}},
 {id=11,kind='mine_ore',status='blocked',item='coal',family='coal',unit='items',count=2,
  target={x=40,y=65,z=40},placeName='coal seam',sender='Bob',error='fixture B waits',notice='fixture B notice',
  retryAt=1000000,blockedAt=1}})
memory.set('__job',{schema=1,id='stale',kind='request',payload={id=11},plan={},phase='mining',progress={},temporary={},excavations={}})
update=function()
 inventory=inv; drops={}
 me.x,me.y,me.z=pos.x,pos.y,pos.z
 policyUpdate()
end
""")
const blockedOnce="""
local r=memory.get('requests')
local a,b=r[1],r[2]
return a.status=='blocked' and a.failures==%FAILURES% and a.error=='the work stopped unexpectedly' and
 a.retryAt-a.blockedAt==%COOLDOWN% and a.retryAt>tick and a.actor=='""" & Actor & """' and a.recipient=='""" & Actor & """' and
 a.sender=='Alice' and a.source.kind=='chat' and a.source.text==source.text and a.count==4 and a.item=='raw_iron' and
 a.target.x==2.5 and a.target.z==6.5 and a.placeName=='mine entrance' and (a.minedBlocks or 0)==0 and
 a.notice:find('paused it with its progress kept',1,true)~=nil and
 b.status=='blocked' and b.retryAt==1000000 and b.failures==nil and b.notice=='fixture B notice' and b.error=='fixture B waits' and
 #notes==1 and notes[1]:match('^10[%.0]*:Alice, I couldn')~=nil and not notes[1]:find('fixture',1,true) and not notes[1]:find('instruction',1,true) and
 memory.get('__job')==nil and tasks.current()==nil and memory.get('__transfer')==nil and stored==0
"""
for _ in 0..200:
  step()
  if lua("memory.get('requests')[1].status")=="blocked": break
doAssert lua("surveys==1 and #dispatched==1 and dispatched[1]==10")=="true",lua("surveys..' '..table.concat(dispatched,',')")
doAssert lua(blockedOnce.replace("%FAILURES%","1").replace("%COOLDOWN%","1200"))=="true",
  lua("local a=memory.get('requests')[1];return tostring(a.status)..' '..tostring(a.error)..' '..tostring(a.retryAt)..' '..tostring(a.blockedAt)..' '..#notes")
# No tight restart during the cooldown.
for _ in 0..300: step()
doAssert lua("surveys==1 and #dispatched==1 and memory.get('requests')[1].status=='blocked'")=="true","the failed request restarted during its cooldown"
# The cooldown elapses; the same request runs again and fails again, with a
# doubled cooldown and no repeated notice.
ticks+=1200
for _ in 0..200:
  step()
  if lua("surveys==2 and memory.get('requests')[1].status=='blocked'")=="true": break
doAssert lua("#dispatched==2 and dispatched[2]==10")=="true",lua("table.concat(dispatched,',')")
doAssert lua(blockedOnce.replace("%FAILURES%","2").replace("%COOLDOWN%","2400"))=="true",
  lua("local a=memory.get('requests')[1];return tostring(a.status)..' '..tostring(a.retryAt)..' '..tostring(a.blockedAt)..' '..#notes")
for _ in 0..300: step()
doAssert lua("surveys==2 and #dispatched==2")=="true","the failed request restarted during its second cooldown"
ticks+=2400
for _ in 0..6000:
  step()
  if lua("memory.get('requests')[1].status")=="done": break
  if lua("(memory.get('requests')[1].failures or 0)>2")=="true": break
const explored="""
local r=memory.get('requests')
local a,b=r[1],r[2]
local plain,custom=0,0
for _,s in ipairs(inv) do if s.item=='raw_iron' then if s.custom then custom=custom+s.count else plain=plain+s.count end end end
local breaks=0
for _,e in ipairs(events) do if e:match('^break') then breaks=breaks+1 end end
local crossed=false
for _,w in ipairs(walks) do if math.floor(w.x)==11 and math.floor(w.z)<=4 then crossed=true end end
local nodes=0
for _,road in pairs(settlement.get().roads) do nodes=nodes+#settlement.recordedRoadNodes(road) end
return a.status=='done' and a.failures==2 and a.minedBlocks==4 and a.yield.raw_iron==4 and a.stored.raw_iron==4 and a.original.raw_iron==1 and
 a.count==4 and a.item=='raw_iron' and a.unit=='items' and a.placeName=='mine entrance' and a.actor=='""" & Actor & """' and
 a.recipient=='""" & Actor & """' and a.source.text==source.text and a.target.x==2.5 and a.target.y==65 and a.target.z==6.5 and
 a.explore==nil and a.active==nil and stored==4 and plain==1 and custom==2 and breaks==4 and pickDamage==4 and not crossed and
 #frontierTries==1 and frontierTries[1]==1 and surveys>=4 and #dispatched==3 and dispatched[3]==10 and
 cellAt(12,65,7)=='air' and cellAt(15,65,7)=='air' and cellAt(11,64,0)=='iron_ore' and cellAt(11,63,4)=='water' and
 cellAt(14,65,5)=='iron_ore' and cellAt(14,66,5)=='sand' and cellAt(6,65,11)=='iron_ore' and cellAt(9,65,5)=='iron_ore' and
 memory.get('__transfer')==nil and b.status=='blocked' and b.retryAt==1000000 and b.failures==nil and nodes==423 and #notes==1
"""
doAssert lua(explored)=="true",lua("local r=memory.get('requests')[1];return tostring(r.status)..' '..tostring(r.error)..' '..tostring(r.failures)..' '..table.concat(events,';')..' notes='..#notes") & "\n" & consumeLogs()
# The first break happens only after the bot reached the passage frontier.
doAssert lua("""
local walked=false
for _,e in ipairs(events) do
 if e:match('^break') then return walked end
 if e=='frontier' then walked=true end
end
return false
""")=="true"
# 4. REAL instruction-hook exhaustion, not error() with a budget-like string.
# Keep the actual default runtime allowance and use the ordinary dispatcher.
# First observe a fresh request without pending custody; then an explicit
# synthetic recovery snapshot with one carried yield and an unconfirmed
# transfer/owned block. Those are controlled INPUTS, not claimed new harvest.
discard consumeLogs()
discard lua("""
tasks.cancel()
memory.set('__job',nil)
local rows=memory.get('requests')
rows[#rows+1]={id=12,kind='mine_ore',status='queued',item='raw_iron',family='iron',unit='items',count=4,
 target={x=2.5,y=65,z=6.5},placeName='mine entrance',sender='Alice',actor='"""&Actor&"""',recipient='"""&Actor&"""',
 source={kind='chat',text='Real hook case'},harvestTools={'stone_pickaxe'}}
memory.set('requests',rows)
realHookAttempts=0
mining.survey=function()
 realHookAttempts=realHookAttempts+1
 local total=0
 for i=1,1000000 do total=total+i end
 error('real hook did not fire')
end
""")
for _ in 0..60: step()
let hookLogs=consumeLogs()
doAssert hookLogs.contains("Lua instruction budget or deadline exceeded (instructions)"),hookLogs
doAssert lua("""
local rows=memory.get('requests');local r=rows[3]
return r.id==12 and r.status=='blocked' and r.retryAt>tick and r.failures==1 and realHookAttempts==1 and
 r.count==4 and r.item=='raw_iron' and r.source.text=='Real hook case' and r.actor=='"""&Actor&"""' and
 r.recipient=='"""&Actor&"""' and (r.minedBlocks or 0)==0 and memory.get('__transfer')==nil and
 rows[1].status=='done' and rows[1].stored.raw_iron==4 and rows[2].notice=='fixture B notice' and rows[2].failures==nil and
 #notes==2 and notes[2]:match('^12[%.0]*:Alice, I couldn')~=nil and not notes[2]:find('instruction',1,true)
""")=="true",lua("local r=memory.get('requests')[3];return tostring(r.status)..' '..tostring(r.retryAt)..' attempts='..realHookAttempts..' task='..tostring(tasks.current())")

discard lua("""
local rows=memory.get('requests');rows[3].retryAt=1000000
rows[#rows+1]={id=13,kind='mine_ore',status='queued',item='raw_iron',family='iron',unit='items',count=4,
 target={x=2.5,y=65,z=6.5},placeName='mine entrance',sender='Alice',actor='"""&Actor&"""',recipient='"""&Actor&"""',
 source={kind='chat',text='Pending custody real hook case'},harvestTools={'stone_pickaxe'},
 original={raw_iron=1},yield={raw_iron=1},stored={},minedBlocks=1}
-- Seed only this isolated recovery baseline; do not count it as harvested.
for _,s in ipairs(inv) do if s.item=='raw_iron' and not s.custom then s.count=2 end end
memory.set('requests',rows)
pendingHookAttempts=0
mining.survey=function()
 pendingHookAttempts=pendingHookAttempts+1
 local j=memory.get('__job')
 assert(j.kind=='request' and j.payload.id==13)
 j.pending={kind='container transfer'}
 j.temporary={fixture_owned={x=3,y=66,z=5,block='oak_planks'}}
 memory.set('__job',j)
 world['3,66,5']='oak_planks'
 memory.set('__transfer',{schema=1,handler='mining_delivery',target={x=0,y=65,z=6},item='raw_iron',direction='deposit',
  count=1,fromSlot=2,beforeHave=4,payload={id=13,item='raw_iron',stored=0},retryAt=tick+1200})
 local total=0
 for i=1,1000000 do total=total+i end
 error('pending real hook did not fire')
end
""")
for _ in 0..60: step()
let pendingHookLogs=consumeLogs()
doAssert pendingHookLogs.contains("Lua instruction budget or deadline exceeded (instructions)"),pendingHookLogs
doAssert lua("""
local rows=memory.get('requests');local r=rows[4];local t=memory.get('__transfer');local j=memory.get('__job')
local plain,custom=0,0
for _,s in ipairs(inv) do if s.item=='raw_iron' then if s.custom then custom=custom+s.count else plain=plain+s.count end end end
return r.id==13 and r.status=='blocked' and r.failures==1 and pendingHookAttempts==1 and
 t and t.retryAt>tick and t.payload.id==13 and t.count==1 and t.beforeHave==4 and t.fromSlot==2 and
 j and j.payload.id==13 and j.pending.kind=='container transfer' and j.temporary.fixture_owned.block=='oak_planks' and
 cellAt(3,66,5)=='oak_planks' and r.original.raw_iron==1 and r.yield.raw_iron==1 and (r.stored.raw_iron or 0)==0 and
 r.source.text=='Pending custody real hook case' and r.actor=='"""&Actor&"""' and r.recipient=='"""&Actor&"""' and
 plain==2 and custom==2 and stored==4 and rows[1].status=='done' and rows[2].notice=='fixture B notice' and rows[2].failures==nil and
 #notes==3 and notes[3]:match('^13[%.0]*:Alice, I couldn')~=nil and not notes[3]:find('instruction',1,true)
""")=="true",lua("local r=memory.get('requests')[4];return tostring(r.status)..' attempts='..pendingHookAttempts..' task='..tostring(tasks.current())")
policy.shutdown()
