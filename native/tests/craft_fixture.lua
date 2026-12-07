storage.chests=function(category) local c=chests[category]; return c and {c} or {} end
storage.loadedIngredients=function()
  local observed={}
  for _,chest in pairs(chests) do observed[#observed+1]=chest end
  return nativeIngredientCensus(observed,me)
end
function carry(item,delta)
  for i,s in ipairs(inventory) do
    if s.item==item then s.count=s.count+delta; if s.count==0 then table.remove(inventory,i) end; return end
  end
  if delta>0 then
    local used={}
    for _,s in ipairs(inventory) do used[s.slot]=true end
    local slot=0
    while used[slot] do slot=slot+1 end
    inventory[#inventory+1]={slot=slot,item=item,count=delta}
  end
end
local function chestAt(x,y,z) for _,c in pairs(chests) do if c.x==x and c.y==y and c.z==z then return c end end end
-- These fixture source maps contain explicitly plain items. Model the actual
-- bridge's slot/custom fields; absent production metadata remains unknown.
local function chestItems(c)
  local names,items={},{}
  for item,count in pairs(c.items) do if count>0 then names[#names+1]=item end end
  table.sort(names)
  for _,item in ipairs(names) do
    local left=c.items[item]
    while left>0 do local n=math.min(64,left);items[#items+1]={slot=#items,item=item,count=n,custom=false};left=left-n end
  end
  return items
end
inspectBlock=function(x,y,z)
  if x==2 and y==64 and z==2 then return {ok=true,block='crafting_table'} end
  local c=chestAt(x,y,z);if not c then return nil,'fixture source unavailable' end
  return {ok=true,block='chest',items=chestItems(c),containerSlots=27}
end
storage.transfer=function(chest,item,direction,count)
  local c=chestAt(chest.x,chest.y,chest.z)
  local moved=math.min(count,c.items[item] or 0)
  c.items[item]=(c.items[item] or 0)-moved
  carry(item,moved)
  return moved
end
approachContainer=function() return true end
interactBlock=function(action,x,y,z,request)
  assert(action=='transfer')
  local c=chestAt(x,y,z)
  if request.direction=='withdraw' then
    assert(request.requirePlain and request.slot~=nil,'ordinary withdrawal needs the observed slot')
    local stack=chestItems(c)[request.slot+1]
    if not stack or stack.item~=request.item then return {ok=true,moved=0} end
    local moved=math.min(request.count,stack.count)
    c.items[stack.item]=c.items[stack.item]-moved
    carry(stack.item,moved)
    return {ok=true,moved=moved}
  end
  assert(request.direction=='deposit')
  if c.full then return {ok=true,moved=0} end
  local moved=0
  assert(not request.requirePlain or request.fromSlot~=nil,'ordinary transfer needs a source slot')
  for i,stack in ipairs(inventory) do
    if stack.item==request.item and (request.fromSlot==nil or stack.slot==request.fromSlot) then
      if request.requirePlain and stack.custom then return nil,'the selected ordinary source changed' end
      moved=math.min(request.count,stack.count)
      stack.count=stack.count-moved
      if stack.count==0 then table.remove(inventory,i) end
      break
    end
  end
  c.items[request.item]=(c.items[request.item] or 0)+moved
  return {ok=true,moved=moved}
end
findCraftingTable=function() return {x=2,y=64,z=2} end
goTo=function() return true end
swapSlots=function() end
lookupRecipe=function(item,candidates)
  assert(#candidates>0,'recipe lookup omitted observed candidates')
  if item=='compass' then return compass end
  if item=='clock' then return clock end
  return {complete=true,remainders_reported=true,recipes={}}
end
-- The simulated inventory supplies the same explicit plain/custom metadata
-- as the live bridge; missing production metadata is never assumed plain.
inspectInventory=function()
  waitTicks(1)
  local items={}
  for _,s in ipairs(inventory) do items[#items+1]={slot=s.slot,item=s.item,count=s.count,custom=s.custom==true,damage=0,maxDamage=0} end
  return {ok=true,items=items}
end
crafts={}
craftRecipe=function(recipe,output,use)
  local spec=recipe=='minecraft:compass' and {iron_ingot=4,redstone=1} or {gold_ingot=4,redstone=1}
  for item,n in pairs(spec) do
    assert((use[item] or 0)>=n,'craft exceeded the planned allowance')
    assert(countItem('^'..item..'$')>=n,'craft used missing ingredients')
  end
  for item,n in pairs(spec) do carry(item,-n) end
  carry(output,1)
  crafts[#crafts+1]=recipe
  return {ok=true,crafted=1}
end
said={}
say=function(m) said[#said+1]=m end
