local slots={
  {item='cobblestone',count=3,metadata={custom=false}},
  {item='cobblestone',count=12,metadata={custom=true}},
  {item='cobblestone',count=12},
  {item='furnace',count=1,metadata={custom=true}},
  {item='coal',count=2},
}
local loaded={cobblestone={count=7},iron_ingot={count=2}}
local seen={}
local budget=nativeFieldFurnaceMaterialBudget(slots,loaded,function(item)
  seen[item]=true
  if item=='cobblestone' then return 2 end
  return 5
end)
assert(budget.cobblestone==8 and budget.iron_ingot==0)
assert(seen.cobblestone and seen.iron_ingot and not seen.coal and not seen.furnace)
assert(loaded.cobblestone.count==7 and slots[1].count==3)

local gap={count=3,accepted={cobblestone=true}}
local plan={use={cobblestone=5},missing={gap}}
local needed=nativeFieldFurnacePreparation(nil,plan)
assert(needed.action=='quarryFieldFurnaceStone' and needed.count==3 and needed.heldStone==8)
local furnace={item='furnace',batches=1,output_count=1,table=true,use={cobblestone=8}}
assert(nativeFieldFurnacePreparation({furnace},plan,{}).action=='craftFieldFurnace')
assert(nativeFieldFurnacePreparation({{item='cobblestone',gather=3}},plan).action=='quarryFieldFurnaceStone')
local blocked='fieldFurnaceMaterialsUnavailable'
assert(nativeFieldFurnacePreparation(nil,plan,{}).action==blocked)
assert(nativeFieldFurnacePreparation(nil,nil).action==blocked)
assert(nativeFieldFurnacePreparation(nil,{missing={gap,gap}}).action==blocked)
assert(nativeFieldFurnacePreparation(nil,{incomplete=true,missing={gap}}).action==blocked)
assert(nativeFieldFurnacePreparation(nil,{missing={{count=3,accepted={stone=true}}}}).action==blocked)
assert(nativeFieldFurnacePreparation(nil,{missing={{count=9,accepted={cobblestone=true}}}}).action==blocked)

local source={['4,64,8']={x=4,y=64,z=8,count=0}}
assert(nativeReplanFieldFurnaceSources(source,{},{}))
assert(not nativeReplanFieldFurnaceSources({}, {}, {}))
assert(not nativeReplanFieldFurnaceSources(source,{pending={before=1}},{}))
assert(not nativeReplanFieldFurnaceSources(source,{},{furnace={x=1,y=64,z=4}}))
assert(not nativeReplanFieldFurnaceSources(source,{},{},{direction='withdraw'}))
assert(not nativeReplanFieldFurnaceSources(source,{},{stationStone={returned=false}}))
assert(nativeReplanFieldFurnaceSources(source,{},{stationStone={returned=true}}))

local cell={x=1,y=64,z=4}
local elsewhere={x=1,y=64,z=5}
local station={cell=cell,floor='stone'}
local empty={block='furnace',items={},burnTicks=0}
assert(nativeFieldFurnaceReady(station,cell,nil,'stone',empty))
assert(not nativeFieldFurnaceReady(station,elsewhere,nil,'stone',empty))
assert(not nativeFieldFurnaceReady(station,cell,nil,nil,empty))
assert(not nativeFieldFurnaceReady(station,cell,nil,'dirt',empty))
assert(not nativeFieldFurnaceReady(station,cell,nil,'stone',{block='furnace'}))
assert(not nativeFieldFurnaceReady(station,cell,nil,'stone',{block='furnace',items={{item='raw_iron'}}}))
assert(not nativeFieldFurnaceReady(station,cell,nil,'stone',{block='chest',items={}}))
empty.burnTicks=1
assert(not nativeFieldFurnaceReady(station,cell,{cell=elsewhere},'stone',empty))
assert(nativeFieldFurnaceReady(station,cell,{cell={x=1,y=64,z=4}},'stone',empty))

local output={ingredientReserve={coal=1},preparationBlocker='old blocker'}
local work={station=station,furnace=cell,item='iron_ingot',prior={iron_ingot=1,oak_planks=3}}
local batch={owner=2,furnace=cell,output='iron_ingot',remaining=0,collected=3}
assert(not nativeCommitFieldFurnaceReceipt(output,work,batch,3))
batch.furnace=elsewhere
assert(not nativeCommitFieldFurnaceReceipt(output,work,batch,2))
batch.furnace=cell
batch.output='copper_ingot'
assert(not nativeCommitFieldFurnaceReceipt(output,work,batch,2))
batch.output='iron_ingot'
batch.remaining=1
assert(not nativeCommitFieldFurnaceReceipt(output,work,batch,2))
assert(not work.finished and not output.fieldFurnace and output.ingredientReserve.coal==1)
batch.remaining=0
assert(nativeCommitFieldFurnaceReceipt(output,work,batch,2))
assert(output.fieldFurnace==station and work.finished==3 and not output.preparationBlocker)
assert(output.ingredientReserve.iron_ingot==4 and output.ingredientReserve.oak_planks==3)
assert(nativeCommitFieldFurnaceReceipt(output,work,batch,2) and output.ingredientReserve.iron_ingot==4)
return 'passed'
