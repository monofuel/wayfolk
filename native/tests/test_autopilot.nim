## Ordinary shared Lua skill execution with controlled interpretation and real
## buffer/query boundaries. Physical Minecraft confirmation is tested separately.
import std/[json, options, os, strutils, tables], bridge, game_actions, policy
const DefaultPilotPolicy=staticRead("../autopilot.lua")
const RegionFromFixture = """
regionBlocks=function(x1,y1,z1,x2,y2,z2)
 local rows={}
 for x=x1,x2 do for y=y1,y2 do for z=z1,z2 do
  local block=inspectBlock(x,y,z).block
  if block~='air' then rows[#rows+1]={x=x,y=y,z=z,block=block} end
 end end end
 return rows
end
"""
let PilotPolicy=if getEnv("WAYFOLK_AUTOPILOT_POLICY")=="":DefaultPilotPolicy else:readFile(getEnv("WAYFOLK_AUTOPILOT_POLICY"))

var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var time:int64
var simulatedMotion=false
proc step() =
  ## Advance one unchanged policy tick.
  if simulatedMotion:
    for (name,offset) in [("sim_x",FolkPosX),("sim_y",FolkPosY),("sim_z",FolkPosZ)]:
      let value=policy.evalLua("Pilot",name)
      if value!="nil":w.write(folkSlot(0)+offset,parseFloat(value))
  inc time
  w.write(HeaderTick,time)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate a bounded assertion in the real Lua sandbox.
  result=policy.evalLua("Pilot",code)
  doAssert not result.startsWith("error:"),result
proc check(code:string) =
  ## Fail with the actual predicate when an invariant is not met.
  let result = lua(code)
  doAssert result=="true",code & " => " & result

policy.start("")
setNames(0,"minecraft:air\nminecraft:stone\nminecraft:oak_log\nminecraft:oak_leaves")
setNames(1,"minecraft:air\nminecraft:oak_log\nminecraft:oak_planks\nminecraft:crafting_table\nminecraft:cobblestone\nminecraft:diamond\nminecraft:iron_pickaxe\nminecraft:obsidian\nminecraft:dirt\nminecraft:torch\nminecraft:iron_ore")
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(folkSlot(0)+FolkPosY,64.0)
addFolk("Pilot",7)
doAssert setPolicy("Pilot",PilotPolicy)==""
step()
check("""
local step, goal = {item='crafting_table',target=7}, {index=1}
local missing=nativeSettlePilotOutput(step,goal,{crafting_table=6})
assert(type(missing)=='string' and goal.index==1 and step.confirmed==nil)
assert(nativeSettlePilotOutput(step,goal,{crafting_table=7})==nil)
return goal.index==2 and step.confirmed==7 and step.target==7
""")
discard lua("pilotGoal=function(key) captured=key;return true end; agentPending=function(key) return key==captured end")
discard lua("autopilotControl('goal','I already have six crafting tables. Make one more.')")
step()
check("memory.get('autopilot').phase=='planning' and tasks.current()==nil")
discard lua("autopilotControl('pause','Manual input'); on_goal(captured,'craft_items',{items={{item='crafting_table',count=1}},malformed=0})")
for _ in 0..3: step()
check("local r=memory.get('autopilot'); return r.phase=='paused' and r.plan[1].count==1 and tasks.current()==nil")
discard lua("autopilotControl('resume','')")
step()
# The real inventory query must arrive before any promise of crafting.
doAssert pendingQueries()>0
let initial=takeQuery()
doAssert initial.kind=="inventory"
queryResult(initial.id,initial.folk,"""{"ok":true,"items":[]}""")
var recipeSeen=false
for _ in 0..20:
  step()
  while pendingQueries()>0:
    let q=takeQuery()
    if q.kind=="inventory": queryResult(q.id,q.folk,"""{"ok":true,"items":[]}""")
    elif q.kind=="recipe":
      recipeSeen=true
      queryResult(q.id,q.folk,"""{"ok":true,"complete":true,"registered_item":true,"remainders_reported":true,"recipes":[]}""")
for _ in 0..3: step()
doAssert recipeSeen
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').detail:find('recipe')~=nil")
discard lua("autopilotControl('cancel',''); on_goal(captured,'gather_wood',{items={{item='oak_log',count=4}},malformed=0})")
check("memory.get('autopilot').phase=='cancelled' and tasks.current()==nil")

# Reload never resumes physical control; old working goals and actual targets
# remain available for an explicit resume from a fresh snapshot.
discard lua("local r=memory.get('autopilot');r.phase='working';r.plan={{item='oak_log',count=4,target=7}};memory.set('autopilot',r)")
doAssert setPolicy("Pilot",PilotPolicy)==""
for _ in 0..2:step()
check("tasks.current()==nil and memory.get('autopilot').plan[1].target==7")
discard lua("autopilotControl('pause','Reconnected');autopilotControl('remember','Use the west workshop');autopilotControl('forget','1')")
check("#memory.get('autopilot_notes')==0 and memory.get('autopilot').phase=='paused'")
discard lua("pilotGoal=function(key,goal,context,options) captured=key;offered=options;return true end;autopilotControl('goal','Craft planks from carried logs')")
discard lua("on_goal(captured,'craft_items',{items={{item='oak_log',count=4}},malformed=0})")
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').detail:find('outputs')~=nil and tasks.current()==nil")

for (goal, action, item, reason) in [
    ("Make one herb", "craft_items", "herb", "unambiguous item"),
    ("Mine one torch", "mine_resource", "torch", "cannot mine"),
    ("Mine one iron ore block and keep the block", "mine_resource", "iron_ore", "Silk Touch")]:
  discard lua("autopilotControl('goal'," & $newJString(goal) & "); on_goal(captured,'" & action &
    "',{items={{item='" & item & "',count=1}},malformed=0})")
  check("local r=memory.get('autopilot'); return r.goal==" & $newJString(goal) &
    " and r.phase=='blocked' and r.detail:find('" & reason & "',1,true)~=nil and tasks.current()==nil")

discard lua("""
local r=memory.get('autopilot')
r.phase='paused';r.action='mine_resource';r.index=1
r.plan={{item='iron_ore',count=1,target=2,extractOnly=true}}
memory.set('autopilot',r)
autopilotControl('resume','')
""")
step()
check("local r=memory.get('autopilot'); return r.phase=='blocked' and r.plan[1].target==2 and r.detail:find('Silk Touch',1,true)~=nil")

# An interrupted pickup is settled before any additional tree block is cut.
discard lua("""
pilotGoal=function(key) captured=key;return true end
autopilotControl('goal','Gather one log')
on_goal(captured,'gather_wood',{items={{item='oak_log',count=1}},malformed=0})
local r=memory.get('autopilot')
r.pointed={x=0,y=64,z=5,block='oak_log'};r.treeVerified=true
r.plan[1].target=3;r.workBlock={x=0,y=64,z=5,item='oak_log',before=2,stage='pickup'}
memory.set('autopilot',r)
local have=2
inspectInventory=function() return {items={{item='oak_log',slot=0,count=have,custom=false}}} end
collectDrops=function(_,_,wanted,source)
 assert(wanted.oak_log and source.x==0.5 and source.z==5.5)
 pickupCalls=(pickupCalls or 0)+1;have=3;return true
end
mineAt=function() error('must finish old pickup before a new break') end
goTo=function() error('must not start another tree approach') end
""")
for _ in 0..2:step()
check("memory.get('autopilot').phase=='done' and pickupCalls==1 and memory.get('autopilot').workBlock==nil and memory.get('autopilot').plan[1].confirmed==3")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua(RegionFromFixture)
discard lua("""
pilotGoal=function(key) captured=key;return true end
local have=0
inspectInventory=function()
 local rows={}
 for i=0,8 do rows[#rows+1]={slot=i,item='stone',count=1,custom=false,maxDamage=0,damage=0} end
 if have>0 then rows[#rows+1]={slot=10,item='oak_log',count=have,custom=false,maxDamage=0,damage=0} end
 return {items=rows}
end
findBlocks=function(pattern)
 if pattern:find('leaves',1,true) then return {{x=5,y=67,z=1}} end
 if harvested then return {{x=1,y=64,z=1}} end
 return {{x=1,y=64,z=1},{x=5,y=64,z=1}}
end
inspectBlock=function(x,y,z)
 if harvested and x==5 and y==64 and z==1 then return {block='air'} end
 if y==64 and z==1 and (x==1 or x==5) then return {block='oak_log',axis='y'} end
 if y==63 then return {block=x==5 and 'dirt' or 'stone'} end
 return {block='air'}
end
goTo=function(x,z)
 assert(x==5.5 and z==1.5,'selected a constructed log column')
 approached=true;sim_x=4.5;sim_y=64;sim_z=1.5;me.x=sim_x;me.y=sim_y;me.z=sim_z;return true
end
mineAt=function(x,y,z) assert(x==5 and y==64 and z==1);harvested=true;return true end
collectDrops=function() have=1;return true end
autopilotControl('goal','Gather one log')
on_goal(captured,'gather_wood',{items={{item='logs',count=1}},malformed=0})
""")
simulatedMotion=true
for _ in 0..20:
  step()
  if lua("memory.get('autopilot').phase")=="done":break
check("memory.get('autopilot').phase=='done' and memory.get('autopilot').pointed==nil and approached and harvested and memory.get('autopilot').goal=='Gather one log' and memory.get('autopilot').tree.x==5 and memory.get('autopilot').plan[1].confirmed==1")
simulatedMotion=false
w.write(folkSlot(0)+FolkPosX,0.0);w.write(folkSlot(0)+FolkPosZ,0.0)
let offered = {"build_structure": "build", "craft_items": "craft"}.toOrderedTable()
let geometry = validateAction("""{"action":"build_structure","items":[{"item":"cobblestone","count":1}],"structure":{"shape":"pyramid","width":5,"height":3,"depth":5}}""", offered, 8)
doAssert geometry.arguments.structure.get().width == 5
for bad in ["""{"action":"build_structure","items":[],"structure":{"shape":"pyramid","width":10,"height":3,"depth":5}}""",
    """{"action":"build_structure","items":[],"structure":{"shape":"sphere","width":5,"height":3,"depth":5}}"""]:
  var refused=false
  try: discard validateAction(bad, offered, 8)
  except ValueError: refused=true
  doAssert refused
doAssert setPolicy("Pilot",PilotPolicy)==""
check("#assert(goalSkills.geometry({shape='pyramid',width=5,height=3,depth=5}))==35")
check("goalSkills.geometry({shape='pyramid',width=4,height=3,depth=4})==nil")
check("""
local material='cobblestone'
local carried={{slot=0,item=material,count=2,custom=true},{slot=2,item=material,count=35,custom=false}}
local supply=nativeStructureInventory(carried,material,0)
assert(supply.count==35 and not supply.selected and nativeStructureInventory(carried,material,2).selected)
local cell,plan={before=35},{placed=0}
assert(not nativeSettleStructurePlacement(plan,cell,material,{block='stone'},34,true))
assert(cell.before==35 and plan.placed==0)
assert(nativeSettleStructurePlacement(plan,cell,material,{block='air'},35,true) and not cell.before)
cell.before=35
assert(nativeSettleStructurePlacement(plan,cell,material,{block=material},34,true))
assert(cell.placed and not cell.before and plan.placed==1)
assert(not nativeSettleStructurePlacement(plan,cell,material,{block=material},34,true))
return plan.placed==1
""")
check("""
local shape={shape='pyramid',width=5,height=3,depth=5}
local candidate=nativeStructureSiteCandidates({x=-1.5,y=64,z=-1.5},shape)[1]
local origin,bounds=candidate.origin,candidate.bounds
local observed={}
for x=bounds[1],bounds[4] do for z=bounds[3],bounds[6] do observed[x..',63,'..z]='stone' end end
local protection={roads={},buildings={},farms={}}
local plan=nativeClearStructurePlan(candidate,shape,observed,protection)
assert(plan and #plan.cells==35 and plan.cells[1].x==origin.x and plan.cells[35].y==66)
local key=origin.x..',64,'..origin.z
observed[key]='torch'
assert(not nativeClearStructurePlan(candidate,shape,observed,protection))
observed[key]=nil
protection.farms={{x0=origin.x,x1=origin.x,z0=origin.z,z1=origin.z}}
return not nativeClearStructurePlan(candidate,shape,observed,protection)
""")
check("""
local function recipe(item)
 return {id=item,type='minecraft:smelting',output_count=1,cooking_ticks=200,ingredients_complete=true,
 slots={{constraint={item=item},candidates={item}}}}
end
local selected,input=goalSkills.cooking({recipes={recipe('iron_ore'),recipe('raw_iron')}},{raw_iron=3})
return selected.id=='raw_iron' and input=='raw_iron'
""")
const BuildStubs="""
pilotGoal=function(key) captured=key;return true end
lookupRecipe=function() return {building_block=true} end
inspectInventory=function() return {items={{slot=0,item='cobblestone',count=2,custom=true},
 {slot=1,item='cobblestone',count=memory.get('fixture_stock'),custom=false}}} end
inspectBlock=function(x,y,z) return {block=(memory.get('fixture_cells') or {})[x..','..y..','..z] or (y==63 and 'stone' or 'air')} end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 local cells={}
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do
  local n=inspectBlock(x,y,z).block
  if n~='air' then cells[#cells+1]={x=x,y=y,z=z,block=n} end
 end end end
 return cells
end
goTo=function(x,z,_,_,_,y) me.x,me.y,me.z=x,y,z;return true end
placeAt=function(site,x,y,z,pattern,options)
 assert(options.slot==1,'custom stock selected')
 local cells=memory.get('fixture_cells') or {};assert(not cells[x..','..y..','..z],'duplicate placement')
 cells[x..','..y..','..z]='cobblestone';memory.set('fixture_cells',cells)
 memory.set('fixture_stock',memory.get('fixture_stock')-1)
 coroutine.yield();return true
end
"""
discard lua("memory.set('fixture_stock',35);memory.set('fixture_cells',{})")
discard lua(BuildStubs)
discard lua("autopilotControl('goal','Make a pyramid of cobblestone');on_goal(captured,'build_structure',{items={{item='cobblestone',count=1}},structure={shape='pyramid',width=5,height=3,depth=5},malformed=0})")
for _ in 0..8:
  step()
  if lua("memory.get('fixture_stock')")=="34":break
check("memory.get('fixture_stock')==34 and memory.get('autopilot').structurePlan.cells[1].before==35")
discard lua("autopilotControl('pause','manual takeover during placement')")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua(BuildStubs)
discard lua("""
local origin=memory.get('autopilot').origin
local scan,walk=regionBlocks,goTo
local needsReturn=true
regionBlocks=function(...)
  if needsReturn then return nil end
  return scan(...)
end
goTo=function(x,z,...)
  if needsReturn then
    assert(x==origin.x and z==origin.z,'must return to the original site before surveying')
    needsReturn=false
    fixtureSiteReturns=(fixtureSiteReturns or 0)+1
  end
  return walk(x,z,...)
end
""")
discard lua("autopilotControl('resume','')")
for _ in 0..300:step()
check("memory.get('autopilot').phase=='done' and memory.get('autopilot').goal=='Make a pyramid of cobblestone' and memory.get('fixture_stock')==0 and memory.get('autopilot').structurePlan.placed==35 and fixtureSiteReturns==1")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("""
pilotGoal=function(key) captured=key;return true end
inspectInventory=function() return {items={{slot=0,item='diamond',count=1,custom=false}}} end
findBlocks=function() return {} end
regionBlocks=function() return nil end
autopilotControl('goal','Mine one diamond')
on_goal(captured,'mine_resource',{items={{item='diamond',count=1}},malformed=0})
local r=memory.get('autopilot');r.plan[1].target=1;memory.set('autopilot',r)
""")
for _ in 0..4:step()
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').goal=='Mine one diamond' and memory.get('autopilot').plan[1].extractOnly and memory.get('autopilot').plan[1].harvested==0")
discard lua("autopilotControl('goal','Mine some diamonds');on_goal(captured,'mine_resource',{items={{item='diamonds',count=8}},malformed=0})")
check("memory.get('autopilot').plan[1].item=='diamond' and memory.get('autopilot').plan[1].count==8")
discard lua("autopilotControl('pause','retained old spelling');local r=memory.get('autopilot');r.plan[1].item='diamonds';r.plan[1].target=8;memory.set('autopilot',r)")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("inspectInventory=function() return {items={}} end;findBlocks=function() return {} end;regionBlocks=function() return nil end;pilotGoal=function() error('must not reinterpret accepted goal') end;autopilotControl('resume','')")
for _ in 0..4:step()
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').plan[1].item=='diamond' and memory.get('autopilot').plan[1].count==8 and memory.get('autopilot').plan[1].target==8 and memory.get('autopilot').goal=='Mine some diamonds'")
doAssert setPolicy("Pilot",PilotPolicy)==""
simulatedMotion=true
discard lua("""
pilotGoal=function(key) captured=key;return true end
sim_x,sim_y,sim_z=0,64,0
local have,cut=0,false
inspectInventory=function() return {items={{slot=0,item='oak_log',count=have,custom=false,damage=0,maxDamage=0}}} end
findBlocks=function(pattern)
 if math.abs(me.x-20)>12 or math.abs(me.z)>12 then return {} end
 if pattern:find('leaves',1,true) then return {{x=20,y=67,z=0}} end
 return {{x=20,y=64,z=0}}
end
inspectBlock=function(x,y,z)
 if x==20 and z==0 and y==64 and not cut then return {block='oak_log',axis='y'} end
 return {block=y==63 and 'dirt' or 'air'}
end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 local out={}
 if y0<=63 and y1>=63 then for x=x0,x1 do for z=z0,z1 do out[#out+1]={x=x,y=63,z=z,block='dirt'} end end end
 return out
end
goTo=function(x,z,_,_,_,y)
 assert(math.abs(x-me.x)<=12 and math.abs(z-me.z)<=12 and math.abs((y or 64)-me.y)<=4,'search issued an out-of-bound walk')
 sim_x,sim_y,sim_z=x,y or 64,z;me.x,me.y,me.z=sim_x,sim_y,sim_z
 walkedSearch=(walkedSearch or 0)+1;return true
end
mineAt=function(x,y,z) assert(x==20 and y==64 and z==0);cut=true;return true end
collectDrops=function() have=1;return true end
autopilotControl('goal','Gather one log without me finding the tree')
on_goal(captured,'gather_wood',{items={{item='logs',count=1}},malformed=0})
""")
for _ in 0..600:
  step()
  if lua("memory.get('autopilot').phase")=="done":break
let woodSearch = lua("""
local r=memory.get('autopilot')
if r.phase=='done' and r.origin.x==0 and r.tree.x==20 and walkedSearch>2 and r.plan[1].confirmed==1
    and #r.searches['wood:logs'].visited>2 then return true end
return r.phase..': '..tostring(r.detail)..', reached '..tostring(walkedSearch)..' walking actions'
""")
if woodSearch != "true":
  var diagnostics: seq[string]
  while pendingLogs() > 0: diagnostics.add takeLog()
  doAssert false, woodSearch & "\n" & diagnostics.join("\n")
const ReturnRouteFixture = """
local nodes={a={x=0,y=64,z=0},b={x=10,y=61,z=0},c={x=20,y=58,z=0},d={x=30,y=55,z=0},fork={x=20,y=58,z=10}}
local function route()
 return {travel={nodes=nodes,edges={a={b=true},b={a=true,c=true},c={b=true,d=true,fork=true},d={c=true},fork={c=true}}}}
end
local r=route();me.x,me.y,me.z,me.onGround=30,55,0,true
local calls=0
local function walk(x,z,_,remaining,_,y)
 assert(math.abs(me.x-x)<=12 and math.abs(me.y-y)<=4 and math.abs(me.z-z)<=12)
 if math.abs(me.x-x)<.2 and math.abs(me.y-y)<.2 and math.abs(me.z-z)<.2 then return true end
 calls=calls+1;me.x,me.y,me.z=x,y,z;return true
end
"""

# Return routing follows the recorded edges across a fork.
check(ReturnRouteFixture & """
assert(goalSkills.walk(r,function() end,walk,0,0,.2,120,nil,64))
assert(me.x==0 and me.y==64 and calls==3)
return true
""")

# The route keeps its original common deadline when a leg overruns.
check(ReturnRouteFixture & """
local initial=tick
local function slow(...)
 assert(tick<initial+60,'late path request')
 local before=calls
 local ok=walk(...);if calls>before then tick=tick+50 end;return ok
end
assert(not goalSkills.walk(route(),function() end,slow,0,0,.2,60,nil,64) and calls==2)
tick=initial
return true
""")

check(ReturnRouteFixture & """
me.x,me.y,me.z=90,20,90;calls=0
assert(not goalSkills.walk(route(),function() end,walk,0,0,.2,120,nil,64) and calls==0)
assert(goalSkills.searchInside({x=0,y=64,z=0},{x=95,y=0,z=0}))
assert(not goalSkills.searchInside({x=0,y=64,z=0},{x=97,y=64,z=0}))
return true
""")

check(ReturnRouteFixture & """
local stair={travel={nodes={a={x=12.5,y=64,z=1.5},b={x=7.5,y=61,z=1.5},c={x=8.5,y=60,z=1.5}},edges={a={b=true},b={a=true,c=true},c={b=true}}}}
me.x,me.y,me.z=12.5,64,1.5;calls=0
local function supported(...)
 local x,z,r,t,g,y=...
 assert(math.abs(me.y-y)<=3,'endpoint lacks support/headroom in the +/-4 survey')
 return walk(...)
end
assert(goalSkills.walk(stair,function() end,supported,8.5,1.5,.2,120,nil,60) and calls==2 and me.y==60)
assert(goalSkills.routeSupport(stair,8,59,1) and not goalSkills.routeSupport(stair,8,58,1))
calls=0
findBlocks=function() return {{x=8,y=59,z=1}} end
inspectBlock=function() error('a known return support must be rejected before tool preparation or cuts') end
local ok,why,kind=goalSkills.extract(stair,{item='raw_iron',count=1,patterns={'*iron_ore'}},function() end,function() return true end,function() calls=calls+1;return true end)
assert(not ok and kind=='source_missing' and calls==0)
return true
""")

check("""
local previousRoutes,previousTick=memory.get('autopilot_routes'),tick
local edge={x=4.570520349008197,y=61,z=-5.5}
local anchor={x=6.5,y=63,z=-3.5}
local home={x=16.5,y=64,z=1.5}
local work={travel={nodes={edge=edge,anchor=anchor,home=home},
 edges={edge={anchor=true},anchor={edge=true,home=true},home={anchor=true}}}}
me.x,me.y,me.z=edge.x,edge.y,edge.z
local legs={}
local function drift(x,z,radius,remaining,_,y)
 if (me.x-x)^2+(me.z-z)^2<=radius^2 and me.y==y then return true end
 legs[#legs+1]={x=x,y=y,z=z,remaining=remaining}
 if #legs==1 then
   assert(x==home.x and math.abs(me.x-x)<=12)
   me.x=4.4995755265888
   tick=tick+7
   assert(math.abs(me.x-x)>12)
   return false,'outside the navigation window'
 end
 assert(math.abs(me.x-x)<=12 and math.abs(me.z-z)<=12 and math.abs(me.y-y)<=3)
 me.x,me.y,me.z=x,y,z
 return true
end
assert(goalSkills.walk(work,function() end,drift,home.x,home.z,.25,120,nil,home.y))
assert(#legs==3 and legs[2].x==anchor.x and legs[2].y==anchor.y and legs[3].x==home.x)
assert(legs[1].remaining==120 and legs[2].remaining==113 and legs[3].remaining==113)
memory.set('autopilot_routes',previousRoutes)
tick=previousTick
return true
""")

check(ReturnRouteFixture & """
local boundary={travel={nodes={a={x=4.5,y=61,z=-5.5}},edges={a={}}}}
me.x,me.y,me.z=3.5,61,-5.5;calls=0
local home={x=16.5,y=64,z=1.5}
assert(goalSkills.walk(boundary,function() end,walk,home.x,home.z,.25,120,nil,home.y))
assert(calls==2 and me.x==home.x and me.y==home.y)
return true
""")

check("""
local graph={nodes={near={x=23,y=64,z=0},edge={x=12,y=64,z=0},
  room={x=22,y=64,z=0},inside={x=11.6,y=64,z=0}},
  edges={near={edge=true,inside=false},edge={near=true},room={inside=true},inside={room=true}}}
local feet={x=24.5,y=64,z=0}
local target={x=0,y=64,z=0}
assert(table.concat(nativeRecordedReturn(graph,feet,target),',')=='room,inside')
graph.edges.room={}
assert(table.concat(nativeRecordedReturn(graph,feet,target),',')=='near,edge')
assert(nativeLastLocalWaypoint(graph,{'near','edge'},1,feet)==1)
assert(nativeLastLocalWaypoint(graph,{'near','edge'},1,{x=23,y=64,z=0})==2)
local actual={x=-.5,y=64.98,z=-.5,grounded=true}
local target={x=-.5,y=65,z=-.5}
assert(nativeRouteKey(actual)=='-1,65,-1' and nativeReachedRouteEndpoint(actual,target,.2,true))
assert(not nativeReachedRouteEndpoint({x=-.5,y=66,z=-.5,grounded=true},target,.2,true))
assert(not nativeRememberWalkedLeg(graph,feet,{x=-.5,y=65,z=-.5,grounded=false}))
assert(graph.nodes['-1,65,-1']==nil and graph.edges['-1,65,-1']==nil)
assert(nativeRememberWalkedLeg(graph,feet,actual))
assert(graph.nodes['-1,65,-1']==actual and graph.edges['-1,65,-1']['24,64,0'] and graph.edges['24,64,0']['-1,65,-1'])
return true
""")

const DenseRouteFixture = """
local previousRoutes,previousTick=memory.get('autopilot_routes'),tick
local function denseRoute()
 local travel={nodes={},edges={}}
 for x=0,25 do
   local key=tostring(x)
   travel.nodes[key]={x=x,y=64,z=0}
   travel.edges[key]={[tostring(x-1)]=true,[tostring(x+1)]=true}
 end
 return {travel=travel}
end
me.x,me.y,me.z=25,64,0
local denseStart=tick
local denseLegs={}
local excluded={x=20,y=63,z=1}
local function denseWalk(x,z,radius,remaining,_,y,_,_,_,avoid)
 assert(avoid==excluded and y==64 and z==0 and math.abs(me.x-x)<=12)
 if math.abs(me.x-x)<=radius then return true end
 denseLegs[#denseLegs+1]={x=x,remaining=remaining}
 tick=tick+18
 if remaining<=18 then return false end
 me.x=x
 return true
end
"""

check(DenseRouteFixture & """
assert(goalSkills.walk(denseRoute(),function() end,denseWalk,0,0,.25,60,nil,64,nil,nil,nil,excluded))
assert(me.x==0 and tick==denseStart+54 and #denseLegs==3)
assert(denseLegs[1].x==14 and denseLegs[2].x==11 and denseLegs[3].remaining==24)
memory.set('autopilot_routes',previousRoutes)
tick=previousTick
return true
""")

check(DenseRouteFixture & """
local refused=false
local function fallback(x,...)
 if x==14 and not refused then refused=true;tick=tick+7;return false,'route changed' end
 assert(math.abs(me.x-x)<=1 or x==0,'a refused shortcut must follow recorded adjacent waypoints')
 return denseWalk(x,...)
end
assert(goalSkills.walk(denseRoute(),function() end,fallback,0,0,.25,600,nil,64,nil,nil,nil,excluded))
assert(refused and me.x==0 and denseLegs[1].x==24 and denseLegs[#denseLegs].x==0)
memory.set('autopilot_routes',previousRoutes)
tick=previousTick
return true
""")

check("""
me.x,me.y,me.z,me.onGround=.5,64,.5,true
goTo=function() error('unsafe/unknown access must not move') end
local function noTool() error('unsafe/unknown access must not prepare tools') end
inspectBlock=function() return nil end
assert(not goalSkills.prospectLeg({origin={x=.5,y=64,z=.5}},{},function() end,noTool))
inspectBlock=function() return {block='stone',fluidAdjacent=true,fallingAbove=false,neighborsStable=true} end
assert(not goalSkills.prospectLeg({origin={x=.5,y=64,z=.5}},{},function() end,noTool))
return true
""")
doAssert setPolicy("Pilot",PilotPolicy)==""
check("""
local available={}
local probed=false
lookupRecipe=function(item,candidates)
 if item~='stone_pickaxe' then return {complete=true,recipes={}} end
 for _,name in ipairs(candidates) do if name=='cobblestone' then probed=true end end
 local slot={constraint={tag='minecraft:stone_tool_materials'},candidates=probed and {'minecraft:cobblestone'} or {}}
 return {complete=true,recipes={{id='stone_pickaxe',type='minecraft:crafting',output_count=1,ingredients_complete=true,requires_crafting_table=true,slots={slot,slot,slot}}}}
end
local chain,after,why,permanent,plan=goalSkills.recipePlan('stone_pickaxe',1,available)
return probed and not chain and plan.missing[1].accepted.cobblestone and plan.missing[1].count==3 and available.cobblestone==nil
""")
check("""
me.x,me.y,me.z,me.onGround=.5,64,.5,true
findBlocks=function() return {{x=1,y=64,z=0}} end
inspectBlock=function() return {block='iron_ore',fluidAdjacent=false,fallingAbove=false,neighborsStable=true,harvestTools={'stone_pickaxe'}} end
local returns=0
goTo=function(x,z,r,t,g,y)
 assert(x==.5 and z==.5 and y==64 and t<=900)
 returns=returns+1;return false,'changed return leg'
end
local r,s={}, {item='raw_iron',count=1,patterns={'*iron_ore'}}
local function prepare() me.x,me.y,me.z=30,70,0;return true end
local ok,why=goalSkills.extract(r,s,function() end,function() return true end,prepare)
assert(not ok and why=='changed return leg' and returns==1 and s.sourceApproach.feet.x==.5 and s.harvested==0 and not s.cut)
findBlocks=function() error('must restore the retained source approach before searching elsewhere') end
ok,why=goalSkills.extract(r,s,function() end,function() return true end,prepare)
return not ok and why=='changed return leg' and returns==2 and s.sourceApproach.feet.y==64
""")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua(RegionFromFixture)
discard lua("sim_x,sim_y,sim_z=.5,64,.5")
step()
discard lua("""
pilotGoal=function(key) captured=key;return true end
inspectInventory=function() return {items={}} end
findBlocks=function(pattern) return {{x=5,y=pattern:find('leaves',1,true) and 67 or 64,z=0}} end
inspectBlock=function(x,y,z) return {block=y==63 and 'dirt' or x==5 and y==64 and z==0 and 'oak_log' or 'air',axis='y'} end
minecraftPath=function() coroutine.yield();coroutine.yield();return nil,'controlled path wait' end
autopilotControl('goal','Gather one log')
on_goal(captured,'gather_wood',{items={{item='oak_log',count=1}},malformed=0})
""")
step()
discard lua("sim_x=2.5")
step()
check("memory.get('autopilot').walkedSupports['2,63,0']==true and goalSkills.routeSupport(memory.get('autopilot'),2,63,0)")
discard lua("autopilotControl('pause','Manual control');sim_x=3.5")
step()
check("memory.get('autopilot').phase=='paused' and memory.get('autopilot').walkedSupports['3,63,0']==nil")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("""
pilotGoal=function(key) captured=key;return true end
fixtureObsidian,fixtureResourceCalls=0,0
inspectInventory=function()
 return {items=fixtureObsidian>0 and {{slot=0,item='obsidian',count=fixtureObsidian,custom=false,damage=0,maxDamage=0}} or {}}
end
goalSkills.extract=function(_,step,_,matches)
 assert(step.item=='obsidian' and step.count==1 and step.patterns[1]=='obsidian')
 assert(matches({block='obsidian',ore=false,oreKinds={}}),'client cannot require private server loot tables or an ore tag')
 assert(not matches({block='stone',ore=false,oreKinds={}}))
 fixtureResourceCalls=fixtureResourceCalls+1;fixtureObsidian=1;step.harvested=1;return true
end
autopilotControl('goal','Mine one obsidian')
on_goal(captured,'mine_resource',{items={{item='obsidian',count=1}},malformed=0})
""")
for _ in 0..<8:step()
check("local r=memory.get('autopilot');return r.phase=='done' and r.goal=='Mine one obsidian' and r.plan[1].item=='obsidian' and r.plan[1].count==1 and r.plan[1].target==1 and fixtureResourceCalls==1")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("""
pilotGoal=function(key) captured=key;return true end
dirtHave,dirtBreaks,dirtRecipes,dirtMoves,dug=13,0,0,0,{}
inspectInventory=function() return {items={{slot=0,item='dirt',count=dirtHave,damage=0,maxDamage=0,custom=false},{slot=1,item='dirt',count=2,custom=true,damage=0,maxDamage=0}}} end
findBlocks=function(pattern) local found={};if pattern=='grass_block' then for x=4,9 do if not dug[x] then found[#found+1]={x=x,y=63,z=0} end end end;return found end
inspectBlock=function(x) return {block=dug[x] and 'air' or 'grass_block',visible=true,requiresTool=false,fluidAdjacent=false,fallingAbove=false,neighborsStable=true} end
local scanned=Site.new
Site.new=function() return {scan=function() return true end} end
mining.spots=function() return {{x=0,y=64,z=0,aimY=63.9}} end
local support=goalSkills.routeSupport
goalSkills.routeSupport=function(r,x,y,z) return x==4 and dirtMoves>0 or support(r,x,y,z) end
goTo=function() dirtMoves=dirtMoves+1;return true end
mineAt=function(x,y,z,timeout,block,aimY) assert(x~=4 and not dug[x] and aimY==63.9,'walked support, repeated cut or lost observed aim');dug[x]=true;dirtBreaks=dirtBreaks+1;return true end
collectDrops=function(_,_,wanted) assert(wanted.dirt);dirtHave=13+dirtBreaks;return true end
lookupRecipe=function() dirtRecipes=dirtRecipes+1;return {recipes={}} end
selectSlot=function() end
autopilotControl('goal','Harvest three dirt')
on_goal(captured,'mine_resource',{items={{item='dirt',count=3}},malformed=0})
""")
for _ in 0..<100:
  step()
  if lua("memory.get('autopilot').phase") in ["done","blocked"]:break
check("local r=memory.get('autopilot');return r.phase=='done' and r.goal=='Harvest three dirt' and r.plan[1].count==3 and r.plan[1].target==16 and dirtHave==16 and dirtBreaks==3 and dirtRecipes==0")
discard lua("""
dirtHave,dirtBreaks,dirtMoves,dug=13,0,0,{}
goTo=function() dirtMoves=dirtMoves+1;dirtHave=14;return true end
collectDrops=function() return false end
autopilotControl('goal','Harvest one fresh dirt')
on_goal(captured,'mine_resource',{items={{item='dirt',count=1}},malformed=0})
""")
for _ in 0..<100:
  step()
  if lua("memory.get('autopilot').phase") in ["done","blocked"]:break
check("local r=memory.get('autopilot');return r.goal=='Harvest one fresh dirt' and r.phase=='blocked' and r.plan[1].harvested==0 and r.plan[1].cut.stage=='pickup' and dirtHave==14 and dirtBreaks==1")

const FurnaceRecoveryStubs="""
local known={lit=true,progress=8}
local mode=memory.get('furnace_fixture')
local clock=101
wallClock=function() return clock end
waitTicks=function(n) clock=clock+math.ceil(n/20);coroutine.yield() end
crafting.canonical=function(item) return item end
inspectInventory=function() return {items={{slot=1,item='iron_ingot',count=1,custom=false}}} end
goTo=function() return true end
interactBlock=function(action)
 assert(action=='inspect','unconfirmed furnace must not transfer')
 local items={{slot=0,item='raw_iron',count=2,custom=false}}
 if mode=='unknown' then return {items=items} end
 if mode=='unlit' then return {items=items,cooking={lit=false,progress=0}} end
 return {items=items,cooking=known}
end
local batch={position={x=1,y=64,z=0},input='raw_iron',fuel='coal',amount=2,
 inputDeposited=2,fuelDeposited=1,fuelCount=1,collected=0,cookStarted=60,untilAt=100,cookingTicks=200}
if mode=='expired' then batch.recoveryUntilAt=101 end
memory.set('autopilot',{id=41,key='intent:autopilot:41',goal='Make two iron ingots',phase='paused',action='craft_items',
 origin={x=0,y=64,z=0},index=1,plan={{item='iron_ingot',count=2,target=3,smelt=batch}}})
autopilotControl('resume','')
"""
for (mode, reason) in [("unknown","cooking state is unknown"),("unlit","out of burning fuel"),
    ("stalled","not showing cooking progress"),("expired","reached its recovery time limit")]:
  doAssert setPolicy("Pilot",PilotPolicy)==""
  discard lua("memory.set('furnace_fixture','" & mode & "')")
  discard lua(FurnaceRecoveryStubs)
  for _ in 0..<30:
    step()
    if lua("memory.get('autopilot').phase")=="blocked":break
  check("local r=memory.get('autopilot'); local b=r.plan[1].smelt; return r.phase=='blocked' and r.id==41 and r.detail:find('" &
    reason & "',1,true)~=nil and b.cookStarted==60 and b.untilAt==100 and b.collected==0 and b.pending==nil")
  if mode=="expired":
    check("memory.get('autopilot').plan[1].smelt.recoveryUntilAt==101")
  else:
    check("memory.get('autopilot').plan[1].smelt.recoveryUntilAt==nil")
echo "PASS furnace recovery refuses unknown, fuel-starved, stalled and expired observations without rewriting receipts"

doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("""
crafting.canonical=function(item) return item end
inspectInventory=function() return {items={{slot=1,item='iron_ingot',count=1,custom=false}}} end
goTo=function() return true end
interactBlock=function(action)
  assert(action=='inspect','an inconsistent pending deposit must not start another transfer')
  return {items={}}
end
local pending={item='raw_iron',direction='deposit',amount=1,before=1,field='inputDeposited'}
local batch={position={x=1,y=64,z=0},input='raw_iron',fuel='coal',amount=1,
  inputDeposited=0,fuelDeposited=0,fuelCount=1,collected=0,cookingTicks=200,pending=pending}
memory.set('autopilot',{id=42,key='intent:autopilot:42',goal='Make one iron ingot',phase='paused',action='craft_items',
  origin={x=0,y=64,z=0},index=1,plan={{item='iron_ingot',count=1,target=2,smelt=batch}}})
autopilotControl('resume','')
""")
for _ in 0..<30:
  step()
  if lua("memory.get('autopilot').phase")=="blocked":break
check("""
local r=memory.get('autopilot');local batch=r.plan[1].smelt
return r.id==42 and r.phase=='blocked' and r.detail:find('retained furnace supplies changed',1,true)~=nil
  and batch.inputDeposited==0 and batch.fuelDeposited==0 and batch.pending.amount==1
""")

const ReplacementStubs="""
local mode=memory.get('replacement_fixture')
local made,extracted=nil,false
crafting.canonical=function(item) return item end
inspectInventory=function()
 local items={{slot=0,item='cobblestone',count=64,custom=true},
              {slot=1,item='stick',count=2,custom=false},{slot=2,item='oak_planks',count=3,custom=false}}
 if mode~='named_only' then items[#items+1]={slot=3,item='cobblestone',count=3,custom=false} end
 if made then items[#items+1]={slot=4,item=made,count=1,custom=false,damage=0,maxDamage=59} end
 if extracted then items[#items+1]={slot=5,item='raw_iron',count=1,custom=false} end
 return {items=items}
end
findCraftingTable=function() return {x=0,y=64,z=0} end
lookupRecipe=function(item)
 if item~='wooden_pickaxe' and item~='stone_pickaxe' then return {complete=true,recipes={}} end
 local head={constraint={item=item=='wooden_pickaxe' and 'oak_planks' or 'cobblestone'},candidates={}}
 local handle={constraint={item='stick'},candidates={}}
 return {complete=true,recipes={{id=item,type='minecraft:crafting',output_count=1,
  ingredients_complete=true,requires_crafting_table=true,slots={head,head,head,handle,handle}}}}
end
crafting.make=function(item,count,plan)
 assert(count==1 and plan.use.stick==2 and (plan.use.oak_planks or plan.use.cobblestone)==3)
 made=item;replacementMade=item;return true
end
mining.carriedTool=function() return made end
goalSkills.extract=function(_,step,_,_,prepare)
 local allowed=mode=='wood_only' and {'wooden_pickaxe'} or mining.prospectTools
 local ok,why=prepare(allowed)
 if ok then extracted=true;step.harvested=1 end
 return ok,why
end
local step={item='raw_iron',count=1,target=1}
if mode=='pending' then step.tools={wooden_pickaxe={item='wooden_pickaxe',target=1,count=1}} end
memory.set('autopilot',{id=42,key='intent:autopilot:42',goal='Mine one raw iron',phase='paused',
 action='mine_resource',origin={x=0,y=64,z=0},index=1,plan={step}})
autopilotControl('resume','')
"""
for (mode, tool) in [("ordinary","stone_pickaxe"),("named_only","wooden_pickaxe"),
    ("pending","wooden_pickaxe"),("wood_only","wooden_pickaxe")]:
  doAssert setPolicy("Pilot",PilotPolicy)==""
  discard lua("memory.set('replacement_fixture','" & mode & "')")
  discard lua(ReplacementStubs)
  for _ in 0..<10:
    step()
    if lua("memory.get('autopilot').phase") in ["done","blocked"]:break
  check("local r=memory.get('autopilot'); local s=r.plan[1]; return r.phase=='done' and r.id==42 and " &
    "s.item=='raw_iron' and s.count==1 and s.harvested==1 and replacementMade=='" & tool & "'")
echo "PASS mining replacement uses a feasible admitted recipe while retaining owned prerequisites"

const PassageStubs="""
local mode=memory.get('passage_fixture')
local search={flatHops=2,workHops=2,visited={{x=.5,y=64,z=.5}},blocked={}}
if mode~='earlier_fork' then
 search.dig={steps=1,destination={x=.5,y=64,z=.5},opened={{x=1,y=64,z=0,block='stone'}}}
 if mode=='issued_cut' then
   search.dig.cells={{x=2,y=64,z=0}}
   search.dig.pending={x=2,y=64,z=0,block='stone',tool='stone_pickaxe',damage=1}
 end
end
local resources=0
passageWalks,prospectCalls=0,0
crafting.canonical=function(item) return item end
inspectInventory=function()
 return {items=resources==0 and {} or {{slot=0,item='raw_iron',count=resources,custom=false}}}
end
Site.new=function()
 assert(mode~='issued_cut','an issued cut must settle before surveying another passage')
 return {scan=function() return true end}
end
mining.reachable=function() return {} end
mining.frontiers=function() return {{x=8,y=64,z=0}} end
goTo=function(x,z,_,_,_,y)
 assert(x==8.5 and z==.5 and y==64,'must walk the observed fork')
 passageWalks=passageWalks+1;me.x,me.y,me.z=x,y,z;return true
end
goalSkills.prospectLeg=function(_,s)
 prospectCalls=prospectCalls+1
 if mode=='issued_cut' then assert(s.dig.pending.x==2 and #s.dig.opened==1) end
 return false,'the access cut still needs confirmation'
end
goalSkills.extract=function(_,step)
 if passageWalks==1 then resources=1;step.harvested=1;return true end
 return false,'no exposed source here','source_missing'
end
memory.set('autopilot',{id=43,key='intent:autopilot:43',goal='Mine one raw iron',phase='paused',
 action='mine_resource',origin={x=.5,y=64,z=.5},index=1,searches={raw_iron=search},
 plan={{item='raw_iron',count=1,target=1}}})
autopilotControl('resume','')
"""
for mode in ["earlier_fork","settled_step","issued_cut"]:
  doAssert setPolicy("Pilot",PilotPolicy)==""
  discard lua("memory.set('passage_fixture','" & mode & "');sim_x,sim_y,sim_z=.5,64,.5")
  step()
  discard lua(PassageStubs)
  for _ in 0..<15:
    step()
    if lua("memory.get('autopilot').phase") in ["done","blocked"]:break
  if mode=="issued_cut":
    check("local r=memory.get('autopilot'); local s=r.searches.raw_iron; return r.phase=='blocked' and " &
      "s.dig.pending.x==2 and #s.dig.opened==1 and s.workHops==2 and passageWalks==0 and prospectCalls==1")
  else:
    check("local r=memory.get('autopilot'); local s=r.searches.raw_iron; return r.phase=='done' and r.id==43 and " &
      "r.plan[1].count==1 and r.plan[1].harvested==1 and #s.visited==2 and s.workHops==3 and " &
      "not s.dig and passageWalks==1 and prospectCalls==0")
    if mode=="settled_step":
      check("local s=memory.get('autopilot').searches.raw_iron; return #s.access==1 and s.access[1].steps==1 " &
        "and s.access[1].opened[1].block=='stone'")
echo "PASS Autopilot follows an observed passage while retaining issued and settled access work"

policy.shutdown()
echo "PASS shared Autopilot dispatcher: no-action planning, delayed-result/manual/cancel isolation, actual missing-recipe blocker, retained exact targets and manual reload"
