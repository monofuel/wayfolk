local bottom={x=5,y=64,z=7,item='obsidian',placed=true}
local upper={x=8,y=68,z=7,item='obsidian'}
local receipt={baseline=2,fetched=10,mined=4,used=1,needed=14}
local r={id=35,portal={x=5,y=64,z=7,cells={bottom,upper}},materials={obsidian=receipt,dirt={baseline=3}}}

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
assert(not nativePortalFrameHeld(r,false) and not nativePortalFrameHeld(r,2) and nativePortalFrameHeld(r,3)==2)
assert(not nativeStagePortalFramePlacement(r,1,0,3))
assert(not nativeStagePortalFramePlacement(r,2,nil,3))
local placement=nativeStagePortalFramePlacement(r,2,0,3)
local pending=placement.pending
assert(placement.slot==0 and placement.cell.x==8 and placement.cell.y==68 and placement.held==2)
assert(pending.kind=='portal placement' and pending.id==35 and pending.index==2 and pending.before==3)
assert(not upper.placed and receipt.used==1)

local settled,changed=nativePortalPlacement(r.materials,upper,'air',pending.before,3)
assert(settled and not changed)
local outcome=nativePortalFrameOutcome(r,2,1,'the ordinary block supply changed')
assert(outcome.retry==2 and not outcome.placed)
outcome=nativePortalFrameOutcome(r,2,2,'the ordinary block supply changed')
assert(not outcome.retry and outcome.problem=='the ordinary obsidian changed before placement')
assert(not nativePortalFrameOutcome(r,2,1,'cannot reach the support').retry)
assert(not nativePortalFrameOutcome(r,2,1).problem)

settled,changed=nativePortalPlacement(r.materials,upper,'obsidian',pending.before,2)
assert(settled and changed and upper.placed and receipt.used==2 and receipt.fetched==10 and receipt.mined==4)
outcome=nativePortalFrameOutcome(r,2,2,'the ordinary block supply changed')
assert(outcome.placed and not outcome.retry and not outcome.problem)
settled,changed=nativePortalPlacement(r.materials,upper,'obsidian',pending.before,2)
assert(settled and not changed and receipt.used==2)
return 'passed'
