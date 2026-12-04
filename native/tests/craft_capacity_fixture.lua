-- A 36-slot inventory with real stack limits; compasses do not stack and own
-- copies are distinguishable, like a renamed item.
stackLimit=function(item) return unstackable[item] and 1 or 64 end
local function sorted() table.sort(inventory,function(a,b) return a.slot<b.slot end) end
local function free()
  local used={}
  for _,s in ipairs(inventory) do used[s.slot]=true end
  for slot=0,35 do if not used[slot] then return slot end end
end
function carry(item,delta,own)
  sorted()
  local added=0
  while delta>0 do
    local target
    for _,s in ipairs(inventory) do
      if s.item==item and not s.own and not own and s.count<stackLimit(item) then target=s; break end
    end
    if not target then
      local slot=free()
      if not slot then sorted(); return added end
      target={slot=slot,item=item,count=0,own=own}
      inventory[#inventory+1]=target
    end
    local n=math.min(delta,stackLimit(item)-target.count)
    target.count,delta,added=target.count+n,delta-n,added+n
  end
  while delta<0 do
    for i,s in ipairs(inventory) do
      if s.item==item then
        local n=math.min(-delta,s.count)
        s.count,delta=s.count-n,delta+n
        if s.count==0 then table.remove(inventory,i) end
        break
      end
    end
  end
  sorted()
  return added
end
local function chestAt(x,y,z) for _,c in pairs(chests) do if c.x==x and c.y==y and c.z==z then return c end end end
storage.chests=function(category) local c=chests[category]; return c and {c} or {} end
storage.census=function()
  local supplies={}
  for _,c in pairs(chests) do
    for item,count in pairs(c.items) do
      if count>0 then supplies[item]={count=count,chests={{x=c.x,y=c.y,z=c.z,count=count}}} end
    end
  end
  return supplies,{}
end
storage.loadedIngredients=function()
  local observed={}
  for _,chest in pairs(chests) do observed[#observed+1]=chest end
  return nativeIngredientCensus(observed,me)
end
storage.transfer=function(chest,item,direction,count)
  local c=chestAt(chest.x,chest.y,chest.z)
  local moved=carry(item,math.min(count,c.items[item] or 0))
  c.items[item]=(c.items[item] or 0)-moved
  return moved
end
approachContainer=function() return true end
inspectBlock=function(x,y,z)
  if x==2 and y==64 and z==2 then return {ok=true,block='crafting_table'} end
  local c=chestAt(x,y,z);if not c then return nil,'fixture source unavailable' end
  local names,items={},{}
  for item,count in pairs(c.items) do if count>0 then names[#names+1]=item end end
  table.sort(names)
  for _,item in ipairs(names) do
    local left=c.items[item]
    while left>0 do local n=math.min(64,left);items[#items+1]={slot=#items,item=item,count=n,custom=false};left=left-n end
  end
  return {ok=true,block='chest',items=items}
end
interactBlock=function(action,x,y,z,request)
  local c=chestAt(x,y,z)
  local moved=0
  sorted()
  assert(not request.requirePlain or request.fromSlot~=nil,'ordinary transfer needs a source slot')
  while moved<request.count and (c.capacity or 1e9)>0 do
    local source,index
    for i,s in ipairs(inventory) do
      if s.item==request.item and (request.fromSlot==nil or s.slot==request.fromSlot) then source,index=s,i;break end
    end
    if not source then break end
    if request.requirePlain and source.own then return nil,'the selected ordinary source changed' end
    if source.own then ownDelivered=true end
    source.count=source.count-1
    if source.count==0 then table.remove(inventory,index) end
    c.items[request.item]=(c.items[request.item] or 0)+1
    c.capacity=c.capacity and c.capacity-1
    moved=moved+1
  end
  local history=memory.get('fixtureTransferLedger') or {}
  history[#history+1]='moved='..moved..',stored='..(c.items[request.item] or 0)..',carried='..countItem('^'..request.item..'$')..',wasDelivered='..memory.get('requests')[1].outputs[1].delivered..',drop='..tostring(dropReply)
  memory.set('fixtureTransferLedger',history)
  if dropReply then dropReply=false; return nil,"world request timed out" end
  return {ok=true,moved=moved}
end
findCraftingTable=function() return {x=2,y=64,z=2} end
goTo=function() return true end
swapSlots=function(from,to)
  local a,b
  for _,s in ipairs(inventory) do if s.slot==from then a=s elseif s.slot==to then b=s end end
  if a then a.slot=to end
  if b then b.slot=from end
  sorted()
end
lookupRecipe=function() return compass end
-- Snapshot metadata describes these simulated stacks just as the live bridge
-- does. Owned copies remain distinct; missing metadata is not assumed plain.
inspectInventory=function()
  -- The real world query yields before its atomic snapshot. Do not run an
  -- entire inventory-load crafting batch inside one fake server tick.
  waitTicks(1)
  local items={}
  for _,s in ipairs(inventory) do items[#items+1]={slot=s.slot,item=s.item,count=s.count,custom=s.own==true,damage=0,maxDamage=0} end
  return {ok=true,items=items}
end
crafts=0
craftRecipe=function(recipe,output,use)
  assert(recipe=='minecraft:compass' and use.iron_ingot>=4 and use.redstone>=1,'craft exceeded the planned allowance')
  assert(countItem('^iron_ingot$')>=4 and countItem('^redstone$')>=1,'craft used missing ingredients')
  local simulated=false
  for _,s in ipairs(inventory) do
    if (s.item=='redstone' and s.count==1) or (s.item=='iron_ingot' and s.count==4) then simulated=true end
  end
  local slot=free()
  if not slot and not simulated then return nil,'no inventory space for the crafted items' end
  carry('iron_ingot',-4); carry('redstone',-1)
  if carry(output,1)~=1 then error('fixture lost a crafted item') end
  crafts=crafts+1
  return {ok=true,crafted=1}
end
said={}
say=function(m) said[#said+1]=m end
