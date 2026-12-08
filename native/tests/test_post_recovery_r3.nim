import
  std/[os, tempfiles],
  bridge, policy,
  policy/logging

# Synthetic receipt/interrupt states only. The separate unchanged GameTest
# proves actual mined-item pickup, movement, axe use and seven-torch conservation.
doAssert paramCount()==1,"provide the frozen four-file Lua candidate"
let runtime=createTempDir("wayfolk-post-receipt-","")
for name in ["lib.lua","skills.lua","build.lua","policy.lua"]:
  copyFile(paramStr(1)/name,runtime/name)
var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks=10_000'i64
let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,1.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
world.write(HeaderTick,ticks)
policy.start(runtime)
policy.addFolk("ReceiptProbe",7)
policy.tick(world,actions)

proc lua(code:string):string =
  ## Surface real protected-Lua failures instead of accepting a helper result.
  result=policy.evalLua("ReceiptProbe",code)
  doAssert result.len<6 or result[0..<6]!="error:",result

discard lua("""
update=function() end
goTo=function() return true end
collectDrops=function() return false end -- adversarial dependency outcome
inspectInventory=function() return {items=inventory} end
Site.scan=function(self)
  self:set(5,1,7,'oak_fence'); self:set(5,2,7,'torch'); return true
end
inspectBlock=function(x,y,z)
  if x==5 and z==7 and y==1 then return {block='oak_fence'} end
  if x==5 and z==7 and y==2 then return {block='torch'} end
  return {block='air'}
end
regionBlocks=function(x1,y1,z1,x2,y2,z2)
  assert(x1==x2 and z1==z2)
  local rows={}
  for y=y1,y2 do
    rows[#rows+1]={x=x1,y=y,z=z1,block=inspectBlock(x1,y,z1).block}
  end
  return rows
end
settlement.planRoad=function() return settlement.get().roads.fixture end
settlement.planWideRoad=function() return true end
settlement.levelRoad=function() return true end
function receiptCase(held,recovery,visible)
  tasks.cancel(); memory.set('__job',nil); memory.set('done',nil); memory.set('failure',nil)
  inventory={{slot=0,item='torch',count=held,custom=false},{slot=1,item='oak_fence',count=1,custom=false}}
  drops=visible and {{item='torch',count=1,x=4.8,y=3,z=7.2}} or {}
  -- The traversal adapter needs the saved lane direction even for this empty
  -- synthetic route. Physical road walking is verified in Forge separately.
  memory.set('settlement',{schema=1,buildings={},roads={fixture={id='fixture',destination='fixture',
    source={x=0,y=1,z=0},target={x=2,y=1,z=0},route='',shoulder='',block='oak_slab',
    width=2,offset={x=0,z=1},state='complete',lit=true,endpointPaved=true}},streetlights={{x=5,y=1,z=6,
    fence='oak_fence',state='complete',relocation={x=5,y=1,z=7,fencePlaced=true,lit=true,recovery=recovery}}}})
  jobs.register('receipt_fixture',function()
    local ok,reason=settlement.buildRoad('fixture')
    memory.set('done',ok); memory.set('failure',reason); return ok
  end)
  jobs.start('receipt_fixture'); update=function() tasks.step() end
end
""")

proc finish() =
  ## Let actual task/checkpoint code run; no real world or model is involved.
  for _ in 0..<100:
    inc ticks
    world.write(HeaderTick,ticks)
    policy.tick(world,actions)
    if lua("memory.get('done')")!="nil": return
  while pendingLogs() > 0: echo takeLog()
  doAssert false,"receipt task failed to return control"

discard lua("receiptCase(11,{torch=12,fence=1},false); assert(storage.reserved('torch')==12)")
finish()
doAssert lua("memory.get('done')")=="false"
doAssert lua("storage.reserved('torch')")=="12","sorting erased the interrupted torch reserve"
doAssert lua("countItem('^torch$')")=="11"

# A later retry must ask only for the one still-unconfirmed old component,
# rather than permanently chasing the pre-interruption eleven carried torches.
discard lua("""
tasks.cancel(); memory.set('__job',nil); memory.set('done',nil)
inventory[1].count=4
local previous=collectDrops
collectDrops=function() inventory[1].count=inventory[1].count+1; return false end
memory.set('test_previous_collector',nil)
jobs.start('receipt_fixture'); update=function() tasks.step() end
""")
finish()
doAssert lua("memory.get('done')")=="true","retry kept chasing an obsolete carried total"
doAssert lua("countItem('^torch$')")=="5"
doAssert lua("settlement.get().streetlights[1].recoveryIssue==nil")=="true"
discard lua("collectDrops=function() return false end")

discard lua("receiptCase(5,{torch=5,fence=1},false)")
finish()
doAssert lua("memory.get('done')")=="true","actual carried receipt did not override false collection return"
doAssert lua("settlement.get().streetlights[1].recoveryIssue==nil")=="true"
doAssert lua("countItem('^torch$')")=="5"

discard lua("receiptCase(4,{torch=12,fence=1,failedAt=tick-6001},false)")
finish()
doAssert lua("memory.get('done')")=="true","unavailable old material trapped physical road completion forever"
doAssert lua("local p=settlement.get().streetlights[1]; return p.relocation==nil and p.unconfirmedTorch==1 and p.recoveryIssue.torchShortfall==1")=="true"
doAssert lua("countItem('^torch$')")=="4","unconfirmed material was fabricated into inventory"

discard lua("receiptCase(4,{torch=12,fence=1,failedAt=tick-6001},true)")
finish()
doAssert lua("memory.get('done')")=="false","a visible recoverable component was retired as unavailable"
doAssert lua("local p=settlement.get().streetlights[1]; return p.relocation~=nil and p.recoveryIssue==nil")=="true"

discard lua("receiptCase(4,nil,false)")
finish()
doAssert lua("memory.get('done')")=="false","legacy uncertainty skipped the recovery grace period"
doAssert lua("memory.get('failure')")=="old torch-post materials still need recovery"
doAssert lua("local p=settlement.get().streetlights[1]; return p.relocation.recovery.failedAt~=nil and p.recoveryIssue==nil")=="true"
discard lua("receiptCase(4,{torch=4,fence=1,unknownTorch=1,unknownFence=1,failedAt=tick-6001},true)")
finish()
doAssert lua("memory.get('done')")=="false","a visible legacy drop was retired as unavailable"
discard lua("receiptCase(4,{torch=4,fence=1,unknownTorch=1,unknownFence=1,failedAt=tick-6001},false)")
finish()
doAssert lua("memory.get('done')")=="true","legacy uncertainty could not return control after an actual absent-drop revisit"
doAssert lua("local p=settlement.get().streetlights[1]; return p.unconfirmedTorch==1 and p.unconfirmedFence==1 and p.recoveryIssue.torchShortfall==1 and p.recoveryIssue.fenceShortfall==1")=="true"
doAssert lua("countItem('^torch$')")=="4"
policy.shutdown()
removeDir(runtime)
