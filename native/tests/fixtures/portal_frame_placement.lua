local bottom={x=5,y=64,z=7,item='obsidian',placed=true}
local upper={x=8,y=68,z=7,item='obsidian'}
local receipt={baseline=2,fetched=10,mined=4,used=1,needed=14}
local r={id=35,kind='portal',portal={x=5,y=64,z=7,cells={bottom,upper}},materials={obsidian=receipt,dirt={baseline=3}}}

local i,cell=nativeNextPortalFrameCell(r,0)
assert(i==1 and cell==bottom)
local work,reason=nativeAdmitPortalFrameCell(r,1,{block='obsidian'})
assert(work and not work.step and work.checkpoint.cell==1 and not reason)
work,reason=nativeAdmitPortalFrameCell(r,1,{block='gold_block'})
assert(not work and reason:find('confirmed portal block changed',1,true))
work,reason=nativeAdmitPortalFrameCell(r,2,nil,'the frame read is missing')
assert(not work and reason=='the frame read is missing')

i,cell=nativeNextPortalFrameCell(r,i)
assert(i==2 and cell==upper and not nativeNextPortalFrameCell(r,i))
work=nativeAdmitPortalFrameCell(r,i,{block='air'})
assert(work.step.lift==3 and #work.step.approaches==2
  and work.step.approaches[1].x==8.5 and work.checkpoint.cell==2)
local step=work.step
assert(step.approaches[1].z==5.5 and step.approaches[2].z==9.5)
assert(step.bounds.x0==6 and step.bounds.y0==67 and step.bounds.z0==5
  and step.bounds.x1==10 and step.bounds.y1==70 and step.bounds.z1==9)
local read,clear=nativeNextPortalScaffoldRead(step,{x=8.65,z=5.2})
assert(read.x==8 and read.y==64 and read.z==5 and not clear)
for _,seen in ipairs({{}, {block=false}, {block='water'}, {block='glass'}}) do
  local nextCell,admitted=nativeNextPortalScaffoldRead(step,{x=8.65,z=5.2},read,seen)
  assert(not nextCell and not admitted)
end
read,clear=nativeNextPortalScaffoldRead(step,{x=8.5,z=9.5})
for y=64,69 do
  assert(read.x==8 and read.y==y and read.z==9 and not clear)
  read,clear=nativeNextPortalScaffoldRead(step,{x=8.5,z=9.5},read,{block=y==64 and 'snow' or 'air'})
end
assert(not read and clear)
read,clear=nativeNextPortalScaffoldRead({baseY=64,lift=0},{x=8.5,z=9.5})
assert(not read and clear)
assert(nativePortalScaffoldDirtReserve(r,2,1)==3 and nativePortalScaffoldDirtReserve(r,4,2)==4
  and nativePortalScaffoldDirtReserve(r,4,5)==5)
local owned={}
nativeRememberPortalScaffoldBlock(owned,8,64,9,'dirt')
assert(owned['8,64,9'].block=='dirt' and nativePillarTop(owned,{x=8.5,y=65,z=9.5}).y==64)
local descent=nativePortalScaffoldOutcome(step,false,true,'placement failed')
assert(not descent.placed and not descent.collect and descent.problem=='the owned portal scaffold still needs recovery')
descent=nativePortalScaffoldOutcome(step,true,false,'placement failed')
assert(not descent.placed and descent.collect and descent.problem=='placement failed')
descent=nativePortalScaffoldOutcome(step,true,false)
assert(not descent.placed and descent.collect and not descent.problem)
descent=nativePortalScaffoldOutcome(step,true,true)
assert(descent.placed and descent.collect and not descent.problem)
local approach=nativeNextPortalFrameApproach(step)
assert(approach.side==1 and approach.position.z==5.5 and not approach.collect)
local alternate=nativeNextPortalFrameApproach(step,approach.side)
assert(alternate.side==2 and alternate.position.z==9.5 and not alternate.collect)
local exhausted=nativeNextPortalFrameApproach(step,alternate.side)
assert(not exhausted.position and exhausted.problem:find('cannot reach a safe visible face',1,true))
local reclaimed=nativeNextPortalFrameApproach(step,approach.side,true,false)
assert(reclaimed.collect and reclaimed.side==2 and reclaimed.position.z==9.5)
local held=nativeNextPortalFrameApproach(step,approach.side,false,true)
assert(not held.position and not held.collect and held.problem=='the owned portal scaffold still needs recovery')
local refused=nativeNextPortalFrameApproach(step,approach.side,true,false,'placement failed')
assert(not refused.position and refused.collect and refused.problem=='placement failed')
local finished=nativeNextPortalFrameApproach(step,approach.side,true,true)
assert(not finished.position and finished.collect and not finished.problem)
assert(not nativePortalFrameHeld(r,false) and not nativePortalFrameHeld(r,2) and nativePortalFrameHeld(r,3)==2)
assert(not nativeStagePortalFramePlacement(r,1,0,3))
assert(not nativeStagePortalFramePlacement(r,2,nil,3))
local placement=nativeStagePortalFramePlacement(r,2,0,3)
local wrong={id=35,kind='portal',buildingId='changed',portal=r.portal,materials=r.materials}
assert(not nativeStagePortalFramePlacement(wrong,2,0,3,r,upper))
assert(not nativeStagePortalFramePlacement(r,2,0,3,r,bottom))
assert(nativeStagePortalFramePlacement(r,2,0,3,r,upper).cell.x==8)
local pending=placement.pending
assert(placement.slot==0 and placement.cell.x==8 and placement.cell.y==68 and placement.held==2)
assert(pending.kind=='portal placement' and pending.id==35 and pending.index==2 and pending.before==3)
assert(pending.cell.x==8 and pending.cell.y==68 and pending.cell.z==7)
assert(not upper.placed and receipt.used==1)

local legacy={kind=pending.kind,id=pending.id,index=pending.index,before=pending.before}
local read=nativeBeginPortalPlacementRead(r,legacy,35)
assert(read.cell.x==8 and not read.settled and not read.problem)
assert(nativeBeginPortalPlacementRead(r,pending,36).problem)
assert(nativeBeginPortalPlacementRead(nil,pending,35).problem)
local settled,changed,issue=nativeSettlePortalPlacement(r,legacy,35,read.cell,nil,3,'not loaded')
assert(not settled and not changed and issue=='not loaded')
settled,changed,issue=nativeSettlePortalPlacement(r,pending,35,read.cell,{block='gold_block'},2)
assert(not settled and not changed and issue:find('changed before confirmation',1,true))
upper.x=7
assert(nativeBeginPortalPlacementRead(r,pending,35).problem)
settled,changed,issue=nativeSettlePortalPlacement(r,legacy,35,read.cell,{block='obsidian'},2)
assert(not settled and not changed and issue=='the accepted portal frame cell changed during observation')
upper.x=8
settled,changed=nativeSettlePortalPlacement(r,legacy,35,read.cell,{block='air'},3)
assert(settled and not changed)
local outcome=nativePortalFrameOutcome(r,2,1,'the ordinary block supply changed')
assert(outcome.retry==2 and not outcome.placed)
outcome=nativePortalFrameOutcome(r,2,2,'the ordinary block supply changed')
assert(not outcome.retry and outcome.problem=='the ordinary obsidian changed before placement')
assert(not nativePortalFrameOutcome(r,2,1,'cannot reach the support').retry)
assert(not nativePortalFrameOutcome(r,2,1).problem)

settled,changed=nativeSettlePortalPlacement(r,pending,35,read.cell,{block='obsidian'},2)
assert(settled and changed and upper.placed and receipt.used==2 and receipt.fetched==10 and receipt.mined==4)
outcome=nativePortalFrameOutcome(r,2,2,'the ordinary block supply changed')
assert(outcome.placed and not outcome.retry and not outcome.problem)
assert(nativeBeginPortalPlacementRead(r,pending,35).settled)
settled,changed=nativeSettlePortalPlacement(r,pending,35,read.cell,nil,nil)
assert(settled and not changed and receipt.used==2)

local window=nativePortalIgnitionWindow(nil,100)
assert(window.deadline==140 and window.remaining==40)
window=nativePortalIgnitionWindow(window.deadline,139)
assert(window.deadline==140 and window.remaining==1)
assert(not nativePortalIgnitionWindow(window.deadline,140).remaining)
local changedTool='the ordinary ignition tool changed'
local failedFrame='the confirmed portal frame changed; leaving it untouched'
assert(nativePortalIgnitionOutcome(1,nil,changedTool).retry==2)
assert(nativePortalIgnitionOutcome(2,nil,changedTool).problem==changedTool)
assert(nativePortalIgnitionOutcome(1,nil,failedFrame).problem==failedFrame)
assert(nativePortalIgnitionOutcome(2,{}).verify)
local first={id=35,kind='portal',buildingId='portal-35',portal={x=5,y=64,z=7,cells={}}}
local latest={id=35,kind='portal',buildingId='portal-35',
  portal={x=5,y=64,z=7,cells=first.portal.cells},materials=r.materials,notice='keep'}
local lighting=nativePortalConstruction(first.portal)
local ordinary={item='flint_and_steel',custom=false,slot=4,damage=7,maxDamage=64}
local action=nativePortalIgnitionSlot({ordinary},4,first.portal)
assert(action.ignitionSlot==4 and action.toolDamage==7 and action.toolMaxDamage==64 and #action.frame==14)
assert(not nativePortalIgnitionSlot({ordinary},4).frame)
local target=lighting.ignition
assert(nativeTopUseHit({x=target.x,y=target.y,z=target.z,face=1},target.x,target.y,target.z))
assert(not nativeTopUseHit({x=target.x,y=target.y,z=target.z,face=2},target.x,target.y,target.z))
assert(not nativeTopUseHit({x=target.x+1,y=target.y,z=target.z,face=1},target.x,target.y,target.z))
assert(not nativeTopUseHit(nil,target.x,target.y,target.z))
local blocks={}
for _,c in ipairs(lighting.frame) do
  c.placed=true
  first.portal.cells[#first.portal.cells+1]=c
  blocks[c.x..','..c.y..','..c.z]='obsidian'
end
assert(nativeCheckPortalConstruction(first.portal,nil,true).issue:find('observation is unavailable'))
local unlit=nativeCheckPortalConstruction(first.portal,blocks,true)
assert(unlit.issue=='the portal is not confirmed lit' and not nativeCommitPortalLit(first,latest,unlit))
assert(not latest.portal.lit)
local obsidian=latest.materials.obsidian
obsidian.used=13
local framed,issue=nativeCommitPortalFramed(first,latest,blocks)
assert(not framed and issue=='the portal frame\'s ordinary obsidian debits are unconfirmed')
obsidian.used=14
assert(not nativeCommitPortalFramed(first,latest,nil))
local frameKey=lighting.frame[1].x..','..lighting.frame[1].y..','..lighting.frame[1].z
blocks[frameKey]='gold_block'
framed,issue=nativeCommitPortalFramed(first,latest,blocks)
assert(not framed and issue:find('frame changed',1,true))
blocks[frameKey]='obsidian'
latest.id=36
assert(not nativeCommitPortalFramed(first,latest,blocks) and not latest.portal.framed)
latest.id=35
framed=nativeCommitPortalFramed(first,latest,blocks)
assert(framed.issue=='' and not framed.lit and latest.portal.framed and not first.portal.framed)
assert(obsidian.used==14 and obsidian.mined==4 and obsidian.fetched==10 and latest.notice=='keep')
for x=6,7 do for y=65,67 do blocks[x..','..y..',7']='nether_portal' end end
local lit=nativeCheckPortalConstruction(first.portal,blocks,true)
assert(lit.lit and lit.issue=='')
latest.id=36
assert(not nativeCommitPortalLit(first,latest,lit) and not latest.portal.lit)
latest.id=35
latest.portal.x=8
assert(not nativeCommitPortalLit(first,latest,lit) and not latest.portal.lit)
latest.portal.x=5
assert(nativeCommitPortalLit(first,latest,lit) and latest.portal.lit and not first.portal.lit
  and latest.materials==r.materials and latest.notice=='keep')
return 'passed'
