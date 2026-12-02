## Ordinary shared Lua skill execution with controlled interpretation and real
## buffer/query boundaries. Physical Minecraft confirmation is tested separately.
import std/[json, strutils], bridge, policy, decide
const PilotPolicy=staticRead("../autopilot.lua")

var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var time:int64
proc step() =
  ## Advance one unchanged policy tick.
  inc time
  w.write(HeaderTick,time)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate a bounded assertion in the real Lua sandbox.
  result=policy.evalLua("Pilot",code)
  doAssert not result.startsWith("error:"),result
proc check(code:string) =
  ## Fail with the actual predicate when an invariant is not met.
  doAssert lua(code)=="true",code & " => " & lua(code)

policy.start("")
setNames(0,"minecraft:air\nminecraft:stone\nminecraft:oak_log\nminecraft:oak_leaves")
setNames(1,"minecraft:air\nminecraft:oak_log\nminecraft:oak_planks\nminecraft:crafting_table\nminecraft:cobblestone\nminecraft:diamond\nminecraft:iron_pickaxe")
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(folkSlot(0)+FolkPosY,64.0)
addFolk("Pilot",7)
doAssert setPolicy("Pilot",PilotPolicy)==""
step()
discard lua("decide=function(key) captured=key;return true end")
discard lua("autopilotControl('goal','Make one crafting table')")
check("memory.get('autopilot').phase=='planning' and tasks.current()==nil")
discard lua("autopilotControl('pause','Manual input'); on_decision(captured,'craft_items',{items={{item='crafting_table',count=1}},malformed=0})")
for _ in 0..3: step()
check("memory.get('autopilot').phase=='paused' and tasks.current()==nil")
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
discard lua("autopilotControl('cancel',''); on_decision(captured,'gather_wood',{items={{item='oak_log',count=4}},malformed=0})")
check("memory.get('autopilot').phase=='cancelled' and tasks.current()==nil")

# Reload never resumes physical control; old working goals and actual targets
# remain available for an explicit resume from a fresh snapshot.
discard lua("local r=memory.get('autopilot');r.phase='working';r.plan={{item='oak_log',count=4,target=7}};memory.set('autopilot',r)")
doAssert setPolicy("Pilot",PilotPolicy)==""
for _ in 0..2:step()
check("tasks.current()==nil and memory.get('autopilot').plan[1].target==7")
discard lua("autopilotControl('pause','Reconnected');autopilotControl('remember','Use the west workshop');autopilotControl('forget','1')")
check("#memory.get('autopilot_notes')==0 and memory.get('autopilot').phase=='paused'")
discard lua("decide=function(key,instructions,options) captured=key;offered=options;return true end;autopilotControl('goal','Craft planks from carried logs')")
discard lua("on_decision(captured,'craft_items',{items={{item='oak_log',count=4}},malformed=0})")
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').detail:find('outputs')~=nil and tasks.current()==nil")
# An interrupted pickup is settled before any additional tree block is cut.
discard lua("""
decide=function(key) captured=key;return true end
autopilotControl('goal','Gather one log')
on_decision(captured,'gather_wood',{items={{item='oak_log',count=1}},malformed=0})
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
discard lua("""
decide=function(key) captured=key;return true end
local have=0
inspectInventory=function()
 local rows={}
 for i=0,8 do rows[#rows+1]={slot=i,item='stone',count=1,custom=false,maxDamage=0,damage=0} end
 if have>0 then rows[#rows+1]={slot=10,item='oak_log',count=have,custom=false,maxDamage=0,damage=0} end
 return {items=rows}
end
findBlocks=function(pattern)
 if pattern:find('leaves',1,true) then return {{x=5,y=67,z=1}} end
 return {{x=1,y=64,z=1},{x=5,y=64,z=1}}
end
inspectBlock=function(x,y,z)
 if y==64 and (x==1 or x==5) then return {block='oak_log',axis='y'} end
 if y==63 then return {block=x==5 and 'dirt' or 'stone'} end
 return {block='air'}
end
goTo=function(x,z) assert(x==5.5 and z==1.5,'selected a constructed log column');approached=true;return true end
mineAt=function(x,y,z) assert(x==5 and y==64 and z==1);harvested=true;return true end
collectDrops=function() have=1;return true end
autopilotControl('goal','Gather one log')
on_decision(captured,'gather_wood',{items={{item='logs',count=1}},malformed=0})
""")
for _ in 0..6:step()
check("memory.get('autopilot').phase=='done' and memory.get('autopilot').pointed==nil and approached and harvested and memory.get('autopilot').goal=='Gather one log' and memory.get('autopilot').tree.x==5 and memory.get('autopilot').plan[1].confirmed==1")
let structureJob=DecisionJob(key:"intent:structure",itemSlots:1,structureField:true,
  options: @[("build_structure","build"),("craft_items","craft")])
doAssert parseJson(requestBody("local-max","none",structureJob))["response_format"]["json_schema"]["schema"]["properties"].hasKey("structure")
let geometry=structureJob.parseDecision("""{"choice":"build_structure","items":[{"item":"cobblestone","count":1}],"structure":{"shape":"pyramid","width":5,"height":3,"depth":5}}""")
doAssert parseJson(geometry.details)["structure"]["width"].getInt==5
for bad in ["""{"choice":"build_structure","items":[],"structure":{"shape":"pyramid","width":10,"height":3,"depth":5}}""",
    """{"choice":"build_structure","items":[],"structure":{"shape":"sphere","width":5,"height":3,"depth":5}}"""]:
  var refused=false
  try: discard structureJob.parseDecision(bad)
  except ValueError: refused=true
  doAssert refused
doAssert setPolicy("Pilot",PilotPolicy)==""
check("#assert(goalSkills.geometry({shape='pyramid',width=5,height=3,depth=5}))==35")
check("goalSkills.geometry({shape='pyramid',width=4,height=3,depth=4})==nil")
check("""
local function recipe(item)
 return {id=item,type='minecraft:smelting',output_count=1,cooking_ticks=200,ingredients_complete=true,
 slots={{constraint={item=item},candidates={item}}}}
end
local selected,input=goalSkills.cooking({recipes={recipe('iron_ore'),recipe('raw_iron')}},{raw_iron=3})
return selected.id=='raw_iron' and input=='raw_iron'
""")
const BuildStubs="""
decide=function(key) captured=key;return true end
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
discard lua("autopilotControl('goal','Make a pyramid of cobblestone');on_decision(captured,'build_structure',{items={{item='cobblestone',count=1}},structure={shape='pyramid',width=5,height=3,depth=5},malformed=0})")
for _ in 0..8:
  step()
  if lua("memory.get('fixture_stock')")=="34":break
check("memory.get('fixture_stock')==34 and memory.get('autopilot').structurePlan.cells[1].before==35")
discard lua("autopilotControl('pause','manual takeover during placement')")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua(BuildStubs)
discard lua("autopilotControl('resume','')")
for _ in 0..300:step()
check("memory.get('autopilot').phase=='done' and memory.get('autopilot').goal=='Make a pyramid of cobblestone' and memory.get('fixture_stock')==0 and memory.get('autopilot').structurePlan.placed==35")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("""
decide=function(key) captured=key;return true end
inspectInventory=function() return {items={{slot=0,item='diamond',count=1,custom=false}}} end
findBlocks=function() return {} end
autopilotControl('goal','Mine one diamond')
on_decision(captured,'mine_resource',{items={{item='diamond',count=1}},malformed=0})
local r=memory.get('autopilot');r.plan[1].target=1;memory.set('autopilot',r)
""")
for _ in 0..4:step()
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').goal=='Mine one diamond' and memory.get('autopilot').plan[1].extractOnly and memory.get('autopilot').plan[1].harvested==0")
discard lua("autopilotControl('goal','Mine some diamonds');on_decision(captured,'mine_resource',{items={{item='diamonds',count=8}},malformed=0})")
check("memory.get('autopilot').plan[1].item=='diamond' and memory.get('autopilot').plan[1].count==8")
discard lua("autopilotControl('pause','retained old spelling');local r=memory.get('autopilot');r.plan[1].item='diamonds';r.plan[1].target=8;memory.set('autopilot',r)")
doAssert setPolicy("Pilot",PilotPolicy)==""
discard lua("inspectInventory=function() return {items={}} end;findBlocks=function() return {} end;decide=function() error('must not reinterpret accepted goal') end;autopilotControl('resume','')")
for _ in 0..4:step()
check("memory.get('autopilot').phase=='blocked' and memory.get('autopilot').plan[1].item=='diamond' and memory.get('autopilot').plan[1].count==8 and memory.get('autopilot').plan[1].target==8 and memory.get('autopilot').goal=='Mine some diamonds'")
policy.shutdown()
echo "PASS shared Autopilot dispatcher: no-action planning, delayed-result/manual/cancel isolation, actual missing-recipe blocker, retained exact targets and manual reload"
