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
storage.transfer=function(chest,item,direction,count)
  local c=chestAt(chest.x,chest.y,chest.z)
  local moved=math.min(count,c.items[item] or 0)
  c.items[item]=(c.items[item] or 0)-moved
  carry(item,moved)
  return moved
end
approachContainer=function() return true end
interactBlock=function(action,x,y,z,request)
  assert(action=='transfer' and request.direction=='deposit')
  local c=chestAt(x,y,z)
  if c.full then return {ok=true,moved=0} end
  local moved=math.min(request.count,countItem('^'..request.item..'$'))
  carry(request.item,-moved)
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
