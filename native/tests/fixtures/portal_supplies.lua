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

local allowed=nativePortalObsidianTools(nil)
assert(#allowed==2 and allowed[1]=='diamond_pickaxe' and allowed[2]=='netherite_pickaxe')
local cut={stage='pickup',before=3}
local work={step={item='obsidian',cut=cut}}
assert(not nativePortalObsidianTools(work))
work.returned=true
assert(#nativePortalObsidianTools(work)==2)
work.returned=nil

local target={x=1.25,y=64,z=-8.75,source='accepted'}
local frame={x=2,y=64,z=-7,lit=false}
local request={target=target,portal=frame,materials={obsidian={fetched=5,used=2}},portalMining=work}
nativeRetainPortalMiningOrigin(request)
request.target={x=3.5,y=65,z=9}
nativeRetainPortalMiningOrigin(request)
assert(request.materialOrigin==target and target.source=='accepted' and request.portal==frame)
local receipt=request.materials.obsidian
nativeRecordPortalMinedStock(request)
assert(receipt.mined==0 and receipt.fetched==5 and receipt.used==2 and work.step.cut==cut)
work.step.harvested=4
nativeRecordPortalMinedStock(request)
nativeRecordPortalMinedStock(request)
assert(receipt.mined==4 and receipt.fetched==5 and receipt.used==2)
work.step.harvested=nil
nativeRecordPortalMinedStock(request)
work.step.item,work.step.harvested='diamond',7
nativeRecordPortalMinedStock(request)
assert(receipt.mined==4 and work.step.cut==cut)

local exhausted='test resource search returned exhausted'
local tool={toolAcquisition={step={item='diamond'},trip={exhausted=true,returned=false}}}
local blocker=nativePortalMiningToolBlocker(exhausted,exhausted,tool)
assert(blocker.reason==exhausted and blocker.notice:find('need a usable',1,true))
tool.toolAcquisition.trip.returned=true
blocker=nativePortalMiningToolBlocker(exhausted,exhausted,tool)
assert(blocker.notice:find("couldn't find enough diamonds",1,true))
blocker=nativePortalMiningToolBlocker('metadata is unavailable',exhausted,tool)
assert(blocker.reason=='metadata is unavailable' and blocker.notice:find('need a usable',1,true))
local ledger={needed=14,baseline=2,mined=4,used=5,fetched=6}
local request={id=35,kind='portal',materials={obsidian=ledger}}
local transfer={direction='withdraw',item='obsidian',count=3,payload={id=35,fetched=6}}
local ok,changed=nativeCreditPortalMaterial(request,transfer,2)
assert(ok and changed and ledger.fetched==8 and ledger.mined==4 and ledger.used==5 and ledger.baseline==2)
ok,changed=nativeCreditPortalMaterial(request,transfer,2)
assert(ok and not changed and ledger.fetched==8)
assert(not nativeCreditPortalMaterial(request,transfer,4))
assert(not nativeCreditPortalMaterial(request,transfer,1))
transfer.payload.id=34
assert(not nativeCreditPortalMaterial(request,transfer,2))
transfer.payload={id=35,fetched=8}
transfer.direction='deposit'
assert(not nativeCreditPortalMaterial(request,transfer,1))
transfer.direction='withdraw'
ok,changed=nativeCreditPortalMaterial(request,transfer,0)
assert(ok and not changed and ledger.fetched==8)
return 'passed'
