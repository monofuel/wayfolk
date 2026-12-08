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

assert(nativePortalWithdrawalIssue(nil,true)=='the portal supply transfer is still pending')
assert(nativePortalWithdrawalIssue('source changed',true)=='source changed')
assert(not nativePortalWithdrawalIssue(nil,false))
assert(nativePortalSupplyContinuation('obsidian',nil).problem)
assert(nativePortalSupplyContinuation('obsidian',2,'source changed').problem=='source changed')
assert(nativePortalSupplyContinuation('obsidian',2).action=='minePortalObsidian')
assert(nativePortalSupplyContinuation('obsidian',-1,'old refusal').action=='portalStockReady')
assert(nativePortalSupplyContinuation('dirt',2).problem=='need 2 more ordinary dirt for the portal scaffold')
assert(nativePortalSupplyContinuation('flint_and_steel',1).action=='craftPortalIgnition')

local r={id=35,kind='portal',status='working',actor='owner',recipient='recipient',buildingId='portal_35',
  target={x=2,y=64,z=5},portal={x=2,y=63,z=5},materials={flint_and_steel={needed=1,baseline=0,used=0}}}
local craft=nativePreparePortalIgnitionOutput(r,r,1)
assert(craft==r.materialCraft and craft.item=='flint_and_steel' and craft.count==1 and craft.delivered==0)
craft.ingredientReserve={iron_ingot=1}
assert(nativePreparePortalIgnitionOutput(r,r,1)==craft and craft.ingredientReserve.iron_ingot==1)
local output,why=nativePortalIgnitionRecipeTarget(craft,nil,2)
assert(not output and why=='need an ordinary usable flint and steel')
craft.blocked='no supported source'
output,why=nativePortalIgnitionRecipeTarget(craft,nil,2)
assert(not output and why=='no supported source')
local recipe={recipe='minecraft:flint_and_steel',batches=1,output_count=1}
assert(nativePortalIgnitionRecipeTarget(craft,recipe,2)==3)
assert(not nativePortalIgnitionRecipeTarget(craft,recipe,nil))
assert(nativeConfirmPortalIgnitionSupply(r,r,1,nil,false)=='the usable ignition tool is not confirmed')
assert(nativeConfirmPortalIgnitionSupply(r,r,1,1,true)=='the portal supply transfer is still pending')
assert(r.materialCraft==craft and craft.ingredientReserve.iron_ingot==1)
assert(not nativeConfirmPortalIgnitionSupply(r,r,1,1,false) and not r.materialCraft)
return 'passed'
