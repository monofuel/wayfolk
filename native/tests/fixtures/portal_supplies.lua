local observed={items={
  {item='flint_and_steel',slot=0,count=1,custom=false,damage=62,maxDamage=64},
  {item='flint_and_steel',slot=1,count=1,custom=false,damage=63,maxDamage=64},
  {item='flint_and_steel',slot=2,count=1,custom=true,damage=0,maxDamage=64},
  {item='flint_and_steel',slot=3,count=1,damage=0,maxDamage=64},
  {item='flint_and_steel',slot=4,count=1,custom=false,damage=0},
  {item='iron_pickaxe',slot=5,count=1,custom=false,damage=0,maxDamage=256},
}}
assert(nativePortalIgnitionCount(observed)==1 and nativePortalIgnitionSlot(observed.items,0).toolDamage==62)
assert(not nativePortalIgnitionSlot(observed.items,1) and not nativePortalIgnitionCount({}))
observed.items[1].count=nil
assert(not nativePortalIgnitionCount(observed))

local previous={needed=14,used=2,fetched=5,baseline=3,mined=4,owner='retained'}
local materials={obsidian=previous}
local reserve=nativePortalSupplyReserve(6,10)
local plan,created=nativePreparePortalMaterial(materials,{item='obsidian',count=14},7,reserve)
assert(not created and materials.obsidian==previous and previous.fetched==5 and previous.mined==4
  and previous.owner=='retained' and plan.target==15 and plan.deficit==8 and plan.keepStored==3)
plan,created=nativePreparePortalMaterial(materials,{item='dirt',count=3},2,6)
assert(created and materials.dirt.baseline==2 and materials.obsidian==previous
  and plan.target==5 and plan.deficit==3 and plan.keepStored==4)
assert(nativePortalSupplyDeficit(15,16)==-1 and not nativePortalSupplyDeficit(15,false))

local first=nativeNextPortalObsidianPass('readSupplies',16,2)
local second=nativeNextPortalObsidianPass('readSupplies',16,10,first)
assert(first.quantity==14 and second.quantity==6 and second.attempts==2)
local complete=nativeNextPortalObsidianPass('readSupplies',16,16,second)
assert(not complete.quantity and not complete.problem and not complete.exhausted)
assert(nativeNextPortalObsidianPass('readSupplies',16,12,second).problem:find('bounded',1,true))
assert(nativeNextPortalObsidianPass('readSupplies',16,10,second).problem:find('not confirmed',1,true))
assert(nativeNextPortalObsidianPass('readSupplies',16,nil,first).problem:find('unavailable',1,true))
local restock=nativeNextPortalObsidianPass('restockAfterReturn',16,15)
assert(restock.exhausted and not restock.quantity)
assert(not nativeNextPortalObsidianPass('restockAfterReturn',16,16).exhausted)
return 'passed'
