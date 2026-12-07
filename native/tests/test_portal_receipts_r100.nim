## Existing registered request resumer/reconciler: forced owned-action boundary.
## Controlled observations only; real construction is the separate Java GameTest.
import std/[os,strutils],bridge,policy
let scenario=if paramCount()>0:paramStr(1) else:"confirmed"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc setup() =
  ## Install the selected portal observations and retained action evidence.
  discard lua("scenario='" & scenario & "'")
  discard lua("""
  say=function() end;decide=function() return true end;survival.poll=function() end
  viewCalls=0;domainCalls=0
  local plain=(scenario=='unchanged' or scenario=='ambiguous') and 1 or 0
  local function carried()
    local items={{slot=0,item='obsidian',count=3,custom=true,maxDamage=0,damage=0}}
    if plain>0 then items[#items+1]={slot=1,item='obsidian',count=plain,custom=false,maxDamage=0,damage=0} end
    return items
  end
  local production=update
  update=function() inventory=carried();production() end
  inspectInventory=function() return {items=carried()} end
  inspectBlock=function()
    viewCalls=viewCalls+1
    if scenario=='unknown' then return nil,'controlled unavailable observation' end
    return {block=scenario=='unchanged' and 'air' or 'obsidian'}
  end
  portal.run=function() domainCalls=domainCalls+1;return false,'controlled domain work remains blocked after reconciliation' end
  """)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step();setup()
discard lua("""
local work={trip={exhausted=true,returned=true},step={item='obsidian'}}
assert(nativePortalSupplyRecovery(nil,nil,nil,nil)=='readSupplies')
assert(nativePortalSupplyRecovery(work,nil,nil,nil)=='restockAfterReturn')
assert(nativePortalSupplyRecovery(work,{},nil,nil)=='resumeObsidian')
assert(nativePortalSupplyRecovery(work,nil,{},nil)=='resumeObsidian')
assert(nativePortalSupplyRecovery(work,nil,nil,{})=='resumeObsidian')
for _,field in ipairs({'cut','sourceApproach'}) do
  work.step[field]={}
  assert(nativePortalSupplyRecovery(work,nil,nil,nil)=='resumeObsidian')
  work.step[field]=nil
end
work.search={dig={pending={}}}
assert(nativePortalSupplyRecovery(work,nil,nil,nil)=='resumeObsidian')
local materials=nativePortalMaterialNeeds()
assert(#materials==3 and materials[1].item=='obsidian' and materials[1].count==14)
local ledger=nativePortalMaterialLedger(materials[1].count,17,16)
ledger.used=2
assert(nativePortalMaterialTarget(ledger)==28 and ledger.baseline==16 and ledger.fetched==0)
""")
discard lua("""
local done=scenario=='replay'
memory.set('requests',{
 {id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,
  actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',source={key='intent:other'},
  outputs={{item='enchanting_table',count=1,delivered=0,ingredientReserve={obsidian=2}}}},
 {id=35,kind='portal',status=scenario=='parked' and 'parked' or 'working',sender='Alice',
  actor='11111111-1111-1111-1111-111111111111',recipient='11111111-1111-1111-1111-111111111111',source={key='intent:portal'},
  target={x=8,y=64,z=8},materials={obsidian={needed=14,used=done and 1 or 0,fetched=1,baseline=0}},
  portal={cells={{x=8,y=64,z=8,item='obsidian',placed=done or nil}}}}
})
memory.set('__job',{schema=1,id='owned:portal',kind='request',payload={id=35},plan={portal=true},phase='building the requested portal frame',
 progress={cell=1},temporary={},excavations={},pending={kind='portal placement',id=scenario=='foreign' and 34 or 35,index=1,before=1}})
""")
let otherClock=lua("tostring(memory.get('requests')[1].retryClock)")
if scenario=="cold":
  let saved=policy.exportState();policy.shutdown();policy.start("");policy.importState(saved)
  while not restoreStep():discard
  setup()
discard lua("jobs.start('request',{id=35});return 'resume same owned request'")
for _ in 0..<80:step()
echo scenario,": ",lua("local r=memory.get('requests')[2];return 'status='..r.status..'; used='..r.materials.obsidian.used..'; views='..viewCalls..'; domain='..domainCalls..'; pending='..tostring((memory.get('__job') or {}).pending~=nil)")
discard lua("otherClock=" & otherClock)
discard lua("""
local other=memory.get('requests')[1];local r=memory.get('requests')[2]
assert(other.id==34 and other.actor=='22222222-2222-2222-2222-222222222222' and other.recipient==other.actor and other.source.key=='intent:other' and other.retryClock==otherClock and other.outputs[1].ingredientReserve.obsidian==2)
assert(r.id==35 and r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and r.source.key=='intent:portal' and r.materials.obsidian.fetched==1)
assert(memory.get('__transfer')==nil)
""")
# Keep the unambiguous conservation assertion separate from Lua precedence.
discard lua("""
assert(countItem('^obsidian$')==((scenario=='unchanged' or scenario=='ambiguous') and 4 or 3))
local r=memory.get('requests')[2];local pending=(memory.get('__job') or {}).pending
if scenario=='ambiguous' or scenario=='unknown' or scenario=='foreign' then
 assert(r.status=='blocked' and not r.portal.cells[1].placed and r.materials.obsidian.used==0 and pending)
 assert(domainCalls==0 and viewCalls<3,'unsettled receipt retried or started replacement work')
 assert(r.retryAt>tick,'unsettled request lost its cooldown')
else
 assert(not pending)
 if scenario=='unchanged' then assert(r.materials.obsidian.used==0 and not r.portal.cells[1].placed)
 else assert(r.materials.obsidian.used==1 and r.portal.cells[1].placed) end
 if scenario=='parked' then assert(r.status=='parked' and domainCalls==0,'owner-paused work resumed')
 else assert(r.status=='blocked' and domainCalls==1 and r.retryAt>tick) end
end
""")
policy.shutdown()
echo "PASS owned portal receipt/recovery/private/custody: ",scenario
