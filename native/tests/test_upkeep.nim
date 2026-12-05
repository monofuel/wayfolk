import
  std/strutils,
  bridge, policy

proc main() =
  ## Verify allocated workshop supplies survive sorting and stale batches recover.
  var
    worldBytes=newSeq[byte](WorldBufferSize)
    actionBytes=newSeq[byte](ActionBufferSize)
    tick:int64
  let
    world=cast[Buffer](worldBytes[0].addr)
    actions=cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkPosY,64.0)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  policy.start("")
  defer: policy.shutdown()
  addFolk("Probe",7)
  policy.tick(world,actions)
  let fixture= """
update=function() tasks.step() end
memory.set('storage',{metals={{x=2,y=64,z=0}},wood={{x=10,y=64,z=0}},stone={{x=20,y=64,z=0}}})
memory.set('house',{wood='spruce'})
memory.set('furnace',{x=3,y=64,z=0})
chests={['2,64,0']={},['10,64,0']={},['20,64,0']={}}
furnace={}; heat=0; visits={}; metalStores=0
local labels={[2]='Metals',[10]='Wood',[20]='Stone & Building',[30]='Food & Seeds',[40]='Drop Off'}
storage.loadedDestinations=function()
  local destinations={}
  for x,label in pairs(labels) do
    if chests[x..',64,0'] then destinations[#destinations+1]={x=x,y=64,z=0,labels={label}} end
  end
  return destinations
end
storage.loadedIngredients=function()
  local rows={}
  for key,items in pairs(chests) do
    local x=assert(tonumber(key:match('^(-?%d+),')))
    rows[#rows+1]={x=x,y=64,z=0,items=items}
  end
  return nativeIngredientCensus(rows,me)
end
inspectSurvival=function() return {dimension='minecraft:overworld'} end
function carry(item,n)
  for i,s in ipairs(inventory) do
    if s.item==item then s.count=s.count+n; if s.count==0 then table.remove(inventory,i) end; return end
  end
  if n>0 then inventory[#inventory+1]={slot=#inventory,item=item,count=n} end
end
-- These controlled stacks are ordinary supplies. Report their current slots
-- through the same observation API the executor uses to protect custom stock.
inspectInventory=function()
  local items={}
  for _,s in ipairs(inventory) do
    items[#items+1]={slot=s.slot,item=s.item,count=s.count,custom=false}
  end
  return {items=items}
end
local function view(items)
  local stacks={}
  local names={}
  for item,n in pairs(items) do if n>0 then names[#names+1]=item end end
  table.sort(names)
  for _,item in ipairs(names) do
    stacks[#stacks+1]={slot=#stacks,item=item,count=items[item],maxCount=64,custom=false}
  end
  return {block='chest',items=stacks,containerSlots=27}
end
approachContainer=function(x,y,z) visits[#visits+1]=x; me.x,me.z=x,z; return true end
ensureFurnace=function() return memory.get('furnace') end
inspectBlock=function(x,y,z)
  if x~=3 then return view(assert(chests[x..','..y..','..z])) end
  if furnace[0] and furnace[0].count>0 then
    if heat<2 and furnace[1] and furnace[1].count>0 then furnace[1].count=furnace[1].count-1; heat=heat+3 end
    if heat>=2 then
      heat=heat-2; furnace[0].count=furnace[0].count-1
      furnace[2]=furnace[2] or {item='copper_ingot',count=0}; furnace[2].count=furnace[2].count+1
    end
  end
  local items={}
  for slot,s in pairs(furnace) do if s.count>0 then items[#items+1]={slot=slot,item=s.item,count=s.count,custom=false} end end
  return {block='furnace',items=items}
end
interactBlock=function(action,x,y,z,r)
  assert(action=='transfer')
  local moved
  if x==3 then
    local s=furnace[r.slot]
    if r.direction=='deposit' then
      assert(not s or s.count==0 or s.item==r.item)
      moved=math.min(r.count,countItem('^'..r.item..'$'))
      furnace[r.slot]={item=r.item,count=(s and s.count or 0)+moved}; carry(r.item,-moved)
    else
      moved=math.min(r.count,s and s.count or 0); carry(r.item,moved); s.count=s.count-moved
    end
  else
    local c=assert(chests[x..','..y..','..z])
    if r.direction=='deposit' and r.item=='copper_ingot' then metalStores=metalStores+1 end
    moved=math.min(r.count,r.direction=='withdraw' and (c[r.item] or 0) or countItem('^'..r.item..'$'))
    local delta=r.direction=='withdraw' and -moved or moved
    c[r.item]=(c[r.item] or 0)+delta; carry(r.item,-delta)
  end
  return {ok=true,moved=moved}
end
inventory={{slot=0,item='raw_copper',count=10},{slot=1,item='spruce_planks',count=9},{slot=2,item='copper_ingot',count=3}}
memory.set('metal_batch',{input='raw_copper',fuel='spruce_planks',output='copper_ingot',inputRemaining=8,fuelRemaining=6,collected=2})
assert(storage.sortInventory())
assert(countItem('^raw_copper$')==8 and countItem('^spruce_planks$')==6 and countItem('^copper_ingot$')==2)
assert(chests['2,64,0'].raw_copper==2 and chests['2,64,0'].copper_ingot==1 and chests['10,64,0'].spruce_planks==3)
assert(table.concat(visits,',')=='2,2,10','sorting alternated storage categories: '..table.concat(visits,','))
chests['1,64,0']={spruce_planks=5}
me.x,me.z=0,0
local spruce=assert(storage.loadedIngredients()).spruce_planks
assert(spruce.count==8 and spruce.chests[1].x==1,'nearby unlabeled ordinary supplies were ignored')
chests['1,64,0']=nil
inventory={{slot=0,item='torch',count=4}}
metalStores=0
chests['2,64,0']={raw_copper=8}; chests['10,64,0']={spruce_planks=6}
memory.set('metal_batch',{furnace={x=3,y=64,z=0},input='raw_copper',output='copper_ingot',remaining=0,inputRemaining=8,fuel='spruce_planks',fuelRemaining=6,collected=0})
jobs.register('upkeep_fixture',function()
  local ok,reason=smeltSuppliedMetals()
  memory.set('result',{ok=ok,reason=reason})
  return true
end)
jobs.start('upkeep_fixture',{})
"""
  let result=evalLua("Probe",fixture)
  doAssert not result.startsWith("error:"),result
  for _ in 0..<1000:
    inc tick
    world.write(HeaderTick,tick)
    policy.tick(world,actions)
    if evalLua("Probe","memory.get('result')~=nil")=="true": break
  let actual=evalLua("Probe","local r=memory.get('result'); return r and tostring(r.ok)..':'..tostring(r.reason) or 'pending'")
  doAssert actual=="true:nil",actual
  doAssert evalLua("Probe","chests['2,64,0'].copper_ingot")=="8"
  doAssert evalLua("Probe","chests['2,64,0'].raw_copper..':'..chests['10,64,0'].spruce_planks")=="0:0"
  doAssert evalLua("Probe","memory.get('metal_batch')==nil and memory.get('__transfer')==nil")=="true"
  doAssert evalLua("Probe","countItem('^torch$')")=="4"
  doAssert evalLua("Probe","metalStores")=="1","completed ingots were not stored as one batch"
  let startupReserve=evalLua("Probe","""
inventory={{slot=0,item='copper_ingot',count=4}}
memory.set('metal_batch',{startup=true,output='copper_ingot',remaining=0,collected=1})
memory.set('requests',{{id=99,kind='craft',status='blocked',outputs={{item='clock',count=1,ingredientReserve={copper_ingot=3}}}}})
assert(storage.reserved('copper_ingot')==4,'startup output and other ingredients overlap')
assert(storage.sortInventory())
assert(countItem('^copper_ingot$')==4 and chests['2,64,0'].copper_ingot==8,'sorting moved allocated startup or request supplies')
memory.set('metal_batch',nil);memory.set('requests',nil)
return true
""")
  doAssert startupReserve=="true",startupReserve
  let meals=evalLua("Probe","""
inventory={{slot=0,item='bread',count=2}}
memory.set('survival_food',{bread=2})
memory.set('storage',{food={{x=30,y=64,z=0}},inbox={{x=40,y=64,z=0}}})
chests['30,64,0']={};chests['40,64,0']={cooked_beef=6,chicken=2,nautilus_shell=1}
assert(storage.sortDropOff())
assert(chests['30,64,0'].cooked_beef==6,'supported cooked meals were left unsorted in Drop Off')
assert((chests['40,64,0'].cooked_beef or 0)==0 and chests['40,64,0'].chicken==2 and chests['40,64,0'].nautilus_shell==1,'unsafe or unknown supplies were reclassified')
assert(countItem('^bread$')==2 and not chests['30,64,0'].bread,'reserved expedition food moved')
memory.set('survival_food',nil)
memory.set('storage',{metals={{x=2,y=64,z=0}},wood={{x=10,y=64,z=0}},stone={{x=20,y=64,z=0}}})
return true
""")
  doAssert meals=="true",meals
  let search=evalLua("Probe","""
inventory={{slot=0,item='oak_sapling',count=1}}; me.x,me.z=0,0
local moves=0
findBlocks=function() return {{x=moves==0 and 4 or -12,y=64,z=0}} end
goTo=function(x,z) moves=moves+1; me.x,me.z=x,z; return true end
forestry.inspect=function(x,y,z)
  if x==4 then return nil,'protected building column' end
  return {x=x,y=y,z=z,species='oak',cells={{x=x,y=y,z=z}},height=4}
end
forestry.need=function() return 1,'oak_sapling' end
forestry.fell=function() carry('oak_log',5); return 5,nil,false,false,true end
forestry.scavenge=function() return 0 end
forestry.audit=function() end
forestry.short=function() return false end
forestry.settle=function() return true end
assert(upkeep.chopRound(5,'sparse',{x=0,z=0}))
assert(moves==1 and countItem('^oak_log$')==5,'sparse architectural logs stopped the bounded search')
inventory={}; moves=0; me.x,me.z=0,0
findBlocks=function() return {} end
assert(not upkeep.chopRound(5,'empty',{x=0,z=0}))
assert(moves==2,'an empty wood search exceeded its two nearby vantages')
return true
""")
  doAssert search=="true",search

  let maintenance=evalLua("Probe","""
local p=housePlan(30,0,36,6,63,'oak','west')
local entry={id='workshop',purpose='test workshop',state='complete',plan=p,entrance={x=29,y=64,z=3}}
memory.set('settlement',{schema=1,buildings={workshop=entry},roads={}})
local cells=houseCells(p)
local intact={}
for _,cell in ipairs(cells) do
  intact[#intact+1]={x=cell.x,y=cell.y,z=cell.z,block='oak_planks'}
end
for y=64,65 do intact[#intact+1]={x=p.doorX,y=y,z=p.doorZ,block='oak_door'} end
local mode='intact'
regionBlocks=function(x1,y1,z1,x2,y2,z2)
  if mode=='unloaded' then return nil end
  local visible={}
  for i,cell in ipairs(intact) do
    if (i~=1 or mode~='damaged') and cell.x>=x1 and cell.x<=x2 and cell.y>=y1 and cell.y<=y2 and cell.z>=z1 and cell.z<=z2 then
      visible[#visible+1]=cell
    end
  end
  return visible
end
local walks=0
goTo=function() walks=walks+1;return false end
me.x,me.z=0,0
assert(settlement.captureBaseline('workshop'))
local ok,why=settlement.maintain('workshop')
assert(ok and walks==0,'loaded intact inspection walked toward the building: '..walks..'; '..tostring(why))
assert(memory.get('building_maintenance').inspected.workshop==tick)
for _,kind in ipairs({'unloaded','damaged'}) do
  mode=kind;walks=0
  local repaired=settlement.maintain('workshop')
  assert(not repaired and walks==1,kind..' upkeep skipped or faked the physical approach')
end
return true
""")
  doAssert maintenance=="true",maintenance

when isMainModule: main()
