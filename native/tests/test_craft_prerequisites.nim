import
  bridge, policy

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)

proc main() =
  ## Verify bounded recipe chains conserve materials and reject incomplete plans.
  let
    world = cast[Buffer](worldBytes[0].addr)
    actions = cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 64.0)
  policy.start("")
  defer: policy.shutdown()
  addFolk("Probe", 7)
  policy.tick(world, actions)
  let result = evalLua("Probe", """
local remembered={x=3,y=64,z=2}
local farther={x=36,y=64,z=4}
local unknown=nativeTableObservation(remembered,nil,remembered)
assert(unknown.present==nil and not unknown.forget)
local replaced=nativeTableObservation(remembered,"air",remembered)
assert(replaced.present==false and replaced.forget)
local choice=nativeChooseTable(remembered,nil,{farther})
assert(choice.remember and choice.cell.x==36)
assert(nativeChooseTable(remembered,nil,{}).cell.x==3)
assert(nativeChooseTable(remembered,false,{}).cell==nil)
assert(#nativeAlternateTables(remembered,{remembered,farther,farther})==1)
assert(nativeRecoverStation("crafting_table","crafting_table",true,false)=="stationConfirmed")
assert(nativeRecoverStation("crafting_table",nil,true,false)=="stationUnconfirmed")
assert(nativeRecoverStation("crafting_table","crafting_table",false,true,2,1)=="stationConfirmed")
assert(nativeRecoverStation("crafting_table","air",false,true,2,2)=="stationRetry")
assert(nativeRecoverStation("crafting_table","air",false,true,nil,2)=="stationUnconfirmed")
assert(nativeRecoverStation("furnace","furnace",false,true,2,2)=="stationUnconfirmed")
assert(nativeRecoverStation("furnace","air",false,true,2,1)=="stationUnconfirmed")
assert(nativeRecoverStation("furnace","air",false,true,2,false)=="stationUnconfirmed")

do
  local cell={x=3,y=64,z=2}
  local elsewhere={x=4,y=64,z=2}
  local pending={before=2}
  local prior={stick=2}
  local work={cell=cell,pending=pending,prior=prior}
  local area=nativeStationSurveyWindow({x=-1.2,y=63.98,z=2.5})
  assert(area.x0==-5 and area.x1==1 and area.y0==63 and area.y1==66 and area.z0==-1 and area.z1==5)
  assert(not nativeStageStation(work,elsewhere,2) and work.pending==pending)
  assert(not nativeStageStation(work,cell,nil) and work.pending==pending)
  assert(nativeStageStation(work,cell,2) and work.pending.before==2 and work.pending.x==nil)
  pending=work.pending
  assert(nativeSettleStation(work,'crafting_table',elsewhere,'crafting_table',1)=='stationUnconfirmed')
  assert(nativeSettleStation(work,'crafting_table',cell,'crafting_table',2)=='stationUnconfirmed')
  assert(nativeSettleStation(work,'crafting_table',cell,'air',2)=='stationRetry' and work.pending==pending)
  assert(work.position==nil and work.prior==prior)
  assert(nativeSettleStation(work,'crafting_table',cell,'crafting_table',1)=='stationConfirmed')
  assert(work.position==cell and work.pending==nil and work.prior==prior)
  assert(nativeSettleStation(work,'crafting_table',cell,'crafting_table')=='stationConfirmed')

  local client={pending={x=3,y=64,z=2,before=1},acquire={target=1}}
  local chosen={x=3,y=64,z=2,order=1}
  assert(nativeStageStation(client,chosen,1) and client.pending==chosen)
  assert(chosen.before==1 and chosen.order==1)
  assert(nativeSettleStation(client,'crafting_table',cell,'crafting_table',0)=='stationConfirmed')
  assert(client.position.x==3 and client.position.before==nil and client.pending==nil and client.acquire.target==1)
  local station={cell=cell,pending={before=1}}
  local metal={station=station,prior=prior}
  assert(nativeSettleStation(station,'furnace',cell,'furnace',0,{station={}})=='stationUnconfirmed')
  assert(station.pending~=nil)
  assert(nativeSettleStation(station,'furnace',cell,'furnace',0,metal)=='stationConfirmed')
  assert(metal.furnace==cell and metal.prior==prior and station.position==nil and station.pending==nil)
  local held=nativeStationReserves({stick=2,iron_ingot=1},{iron_ingot=3,furnace=1})
  assert(held.stick==2 and held.iron_ingot==4 and held.furnace==1)
  held=nativeStationReserves(prior,nil)
  assert(held~=prior and held.stick==2 and prior.iron_ingot==nil)
end

local function ingredient(item,n)
  local result={}
  for _=1,n do result[#result+1]={constraint={item='minecraft:'..item},candidates={'minecraft:'..item},remainders={}} end
  return result
end
local function recipe(item,count,slots)
  return {id='minecraft:'..item,type='minecraft:crafting',output_count=count,ingredients_complete=true,slots=slots}
end
local recipes={
  spruce_planks=recipe('spruce_planks',4,ingredient('spruce_log',1)),
  stick=recipe('stick',4,ingredient('spruce_planks',2)),
  chest=recipe('chest',1,ingredient('spruce_planks',8)),
  stone_hoe=recipe('stone_hoe',1,ingredient('cobblestone',2)),
  furnace=recipe('furnace',1,ingredient('cobblestone',8))
}
recipes.paper=recipe('paper',3,ingredient('sugar_cane',3))
recipes.book=recipe('book',1,ingredient('paper',3))
for _,slot in ipairs(ingredient('leather',1)) do table.insert(recipes.book.slots,slot) end
recipes.bookshelf=recipe('bookshelf',1,ingredient('spruce_planks',6))
for _,slot in ipairs(ingredient('book',3)) do table.insert(recipes.bookshelf.slots,slot) end
-- Empty confirmed candidates are not unknown metadata or owned intermediates.
for _,slot in ipairs(recipes.book.slots) do if slot.constraint.item=='minecraft:paper' then slot.candidates={} end end
for _,slot in ipairs(recipes.bookshelf.slots) do if slot.constraint.item=='minecraft:book' then slot.candidates={} end end
for _,slot in ipairs(ingredient('stick',2)) do table.insert(recipes.stone_hoe.slots,slot) end
lookupRecipe=function(item,candidates)
  assert(#candidates>0)
  return {complete=true,remainders_reported=true,recipes=recipes[item] and {recipes[item]} or {}}
end
craftRecipe=function() error('planning attempted to craft') end
local supply={spruce_log=2}
local candidates=crafting.candidates(supply)
local plan=crafting.plan(recipes.chest,1,supply,true,'chest')
local steps,left=crafting.chain(plan,supply,candidates,'chest')
assert(#steps==2 and steps[1].item=='spruce_planks' and steps[1].batches==2)
assert(steps[2].item=='chest' and left.spruce_log==0 and left.spruce_planks==0 and left.chest==1)
assert(supply.spruce_log==2 and supply.spruce_planks==nil)
local bamboo=recipe('stick_from_bamboo',4,ingredient('bamboo',2))
local alternatives={complete=true,remainders_reported=true,recipes={bamboo,recipes.stick}}
local preferred=crafting.choose(alternatives,8,supply,'stick',true)
assert(preferred.recipe=='minecraft:stick_from_bamboo')
local stock,remaining=crafting.chain(preferred,supply,candidates,'stick',nil,nil,nil,false,alternatives,8)
assert(#stock==2 and stock[1].item=='spruce_planks' and stock[1].batches==1)
assert(stock[2].source==recipes.stick and stock[2].batches==2 and remaining.stick==8 and remaining.spruce_log==1)
assert(supply.spruce_log==2 and supply.stick==nil)
assert(crafting.chain(preferred,supply,candidates,'stick',nil,nil,{remaining=1},false,alternatives,8)==nil)
local library={spruce_planks=16,sugar_cane=21,leather=8}
local shelfPlan=crafting.plan(recipes.bookshelf,2,library,true,'bookshelf')
local librarySteps,libraryLeft=crafting.chain(shelfPlan,library,crafting.candidates(library),'bookshelf')
assert(#librarySteps==3 and librarySteps[1].item=='paper' and librarySteps[2].item=='book' and librarySteps[3].item=='bookshelf')
assert(libraryLeft.bookshelf==2 and libraryLeft.sugar_cane==3 and libraryLeft.leather==2 and libraryLeft.spruce_planks==4)
assert(libraryLeft.paper==0 and libraryLeft.book==0 and library.sugar_cane==21 and library.book==nil)
local shortLibrary={spruce_planks=16,sugar_cane=17,leather=8}
assert(crafting.chain(shelfPlan,shortLibrary,crafting.candidates(shortLibrary),'bookshelf')==nil)
assert(shortLibrary.sugar_cane==17 and shortLibrary.leather==8)
local oldComplete=recipes.paper.ingredients_complete
recipes.paper.ingredients_complete=false
assert(crafting.chain(shelfPlan,library,crafting.candidates(library),'bookshelf')==nil)
recipes.paper.ingredients_complete=oldComplete
local toolMaterials={spruce_log=2,cobblestone=2}
steps,left=crafting.chain(crafting.plan(recipes.stone_hoe,1,toolMaterials,true,'stone_hoe'),
  toolMaterials,crafting.candidates(toolMaterials),'stone_hoe')
assert(#steps==3 and steps[1].item=='spruce_planks' and steps[2].item=='stick' and steps[3].item=='stone_hoe')
assert(left.spruce_log==1 and left.spruce_planks==2 and left.stick==2 and left.cobblestone==0 and left.stone_hoe==1)
local missing={spruce_log=2,cobblestone=7}
assert(crafting.chain(crafting.plan(recipes.furnace,1,missing,true,'furnace'),missing,crafting.candidates(missing),'furnace')==nil)
assert(missing.cobblestone==7 and missing.spruce_log==2)
recipes.spruce_planks=recipe('spruce_planks',4,ingredient('stick',2))
assert(crafting.chain(plan,supply,candidates,'chest')==nil)
recipes.spruce_planks.ingredients_complete=false
assert(crafting.chain(plan,supply,candidates,'chest')==nil)
memory.set('crafting_table',{x=1,y=64,z=1})
inspectBlock=function() return {block='air'} end
findBlocks=function() return {{x=3,y=64,z=3,block='crafting_table'}} end
local station=findCraftingTable()
assert(station.x==3 and memory.get('crafting_table').x==3)
recipes.spruce_planks=recipe('spruce_planks',4,ingredient('spruce_log',1))
recipes.crafting_table=recipe('crafting_table',1,ingredient('spruce_planks',4))
memory.set('settlement',{buildings={workshop={furniture={{item='crafting_table',x=5,y=64,z=5}}}}})
inventory={}
tools.observe=function() return true end
crafting.plainCount=function() return 0 end
local following=crafting.plan(recipes.chest,1,{spruce_planks=8},true,'chest')
following.item='chest'
local ok,stationResult=pcall(crafting.ensureStation,{spruce_planks={count=8}},following)
assert(ok and not stationResult,'station preparation without enough output stock: '..tostring(stationResult))
memory.set('building_edits',{cells={['5,64,5']='workshop|break|1'}})
tools.observe=function() error('an edited station cell should refuse before supply preparation') end
ok,stationResult=pcall(crafting.ensureStation,{spruce_planks={count=12}},following)
assert(ok and not stationResult,'station preparation for an edited cell: '..tostring(stationResult))
memory.set('building_edits',nil)
local whole={spruce_log=3}
local stationSteps,afterStation=crafting.chain(crafting.plan(recipes.crafting_table,1,whole,true,'crafting_table'),whole,crafting.candidates(whole),'crafting_table')
afterStation.crafting_table=afterStation.crafting_table-1
local chestSteps,afterChest=crafting.chain(crafting.plan(recipes.chest,1,afterStation,true,'chest'),afterStation,crafting.candidates(whole),'chest')
assert(#stationSteps==2 and #chestSteps==2 and afterChest.spruce_log==0 and afterChest.chest==1)
memory.set('house',{floorY=64})
bestTool=function() return {item='stone_pickaxe'} end
gatherCobblestone=function() error('read-only planning attempted to gather') end
local probe=crafting.candidates({spruce_log=2})
local hasStone=false
for _,item in ipairs(probe) do if item=='cobblestone' then hasStone=true end end
assert(hasStone,'recipe probes omitted gatherable cobblestone for a tagged stone ingredient')
recipes.stone_hoe.slots[1]={constraint={tag='minecraft:stone_tool_materials'},candidates={'minecraft:cobblestone'},remainders={}}
recipes.stone_hoe.slots[2]=recipes.stone_hoe.slots[1]
steps,left=crafting.chain(crafting.plan(recipes.stone_hoe,1,{spruce_log=2},true,'stone_hoe'),{spruce_log=2},probe,'stone_hoe')
assert(#steps==4 and steps[1].gather==2 and steps[2].item=='spruce_planks' and steps[3].item=='stick' and steps[4].item=='stone_hoe')
local originalLookup=lookupRecipe
lookupRecipe=function(item,candidates)
  local result=originalLookup(item,candidates)
  if item=='stick' then table.insert(result.recipes,1,recipe('stick_from_bamboo_item',1,ingredient('bamboo',2))) end
  return result
end
steps,left=crafting.chain(crafting.plan(recipes.stone_hoe,1,{spruce_log=2},true,'stone_hoe'),{spruce_log=2},probe,'stone_hoe')
assert(#steps==4 and steps[3].recipe=='minecraft:stick' and left.stone_hoe==1,'an unavailable bamboo recipe hid the usable logs-to-planks-to-sticks route')
assert(crafting.chain(plan,supply,candidates,'chest',0,{}, {remaining=0})==nil)
return 'ok'
""")
  doAssert result == "ok", result

when isMainModule: main()
