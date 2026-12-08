## Registered accepted-request executor with real visible-face/swing/receipt
## logic and a synthetic block observer. Physical proof is a separate GameTest.
import std/strutils, bridge, policy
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
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
for kind in ["opened","alreadyOpened","foreignCheckpoint","protected","failedSwing"]:
  policy.start("");addFolk("Probe",7);step()
  discard lua("""
  tasks.cancel();caseKind='%CASE%';say=function() end;notifyRequester=function() end
  update=function() end
  wall=(caseKind=='alreadyOpened' or caseKind=='foreignCheckpoint') and 'air' or 'stone';swings,broken=0,0
  function cellAt(x,y,z)
   if x==0 and z==0 and (y==64 or y==65) then return 'air' end
   if x==1 and y==65 and z==0 then return wall end
   return 'bedrock'
  end
  regionBlocks=function(x0,y0,z0,x1,y1,z1)
   local out={}
   for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do
    local b=cellAt(x,y,z);if b~='air' then out[#out+1]={x=x,y=y,z=z,block=b} end
   end end;coroutine.yield() end
   return out
  end
  inspectBlock=function(x,y,z) return {block=cellAt(x,y,z)} end
  survival.refresh=function() return {dimension='minecraft:overworld'} end
  survival.guard=function() end
  tools.observe=function() return true end
  tools.carried=function(s)
    return {item=s.item,count=s.count,custom=s.custom==true,damage=0,maxDamage=s.item=='stone_pickaxe' and 131 or 0}
  end
  mining.hold=function() return true,0 end
  goTo=function(x,z,d,timeout,groundY,targetY)
   me.x,me.y,me.z=x,targetY or 64,z;me.onGround=true;return true
  end
  blocks.name=function(dx,dy,dz) return cellAt(math.floor(me.x)+dx,math.floor(me.y)+dy,math.floor(me.z)+dz) end
  lookAt=function(x,y,z)
   -- Supply the same block-hit snapshot consumed by the shared break action.
   if math.floor(x)==1 and math.floor(y)==65 and math.floor(z)==0 and wall=='stone' then
    me.look={x=1,y=65,z=0,block=wall}
   else me.look=nil end
  end
  selectSlot=function() end
  mine=function() swings=swings+1;if caseKind~='failedSwing' then wall='air';broken=broken+1 end end
  inv={{slot=0,item='stone_pickaxe',count=1},{slot=1,item='raw_iron',count=2},{slot=2,item='raw_iron',count=2,custom=true}}
  jobs.transfer=function() error('no ore was mined: no stock transfer is authorized') end
  storage.loadedDestinations=function() return {{x=0,y=64,z=0}} end
  if caseKind=='protected' then
   local registry=settlement.get()
   registry.buildings.private={footprint={x0=1,x1=1,z0=0,z1=0,y0=64,y1=66}}
   memory.set('settlement',registry)
  end
  local prior=(caseKind=='alreadyOpened' or caseKind=='foreignCheckpoint') and {attempted={'1,65,0'},opened={'1,65,0'},work=0} or nil
  memory.set('requests',{
   {id=77,kind='mine_ore',status='working',item='raw_iron',family='iron',unit='items',count=4,noProgress=4,
    target={x=.5,y=64,z=.5},sender='Alice',actor='11111111-1111-1111-1111-111111111111',
    recipient='11111111-1111-1111-1111-111111111111',prospect=prior,
    source={kind='chat',key='progress77',text='Mine four iron here and store it.'}},
   {id=78,kind='craft_items',status='blocked',outputs={{item='iron_pickaxe',count=1}},
    sender='Bob',actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
    error='other receipt waits',retryAt=1000000}})
  update=function()
   me.x,me.y,me.z=.5,64,.5;me.onGround=true;me.slot=0;inventory=inv;drops={}
   tasks.step()
  end
  if caseKind=='foreignCheckpoint' then
   memory.set('__job',{schema=1,id='Probe:foreign',kind='request',payload={id=78},
    plan={mining=78,mineStart={blocks=0,opened=0}},progress={},temporary={},excavations={}})
  end
  jobs.start('request',{id=77})
  """.replace("%CASE%",kind))
  var sawBaseline=false
  for _ in 0..2000:
    step()
    if lua("local j=memory.get('__job');return j and j.plan and j.plan.mineStart and j.plan.mineStart.opened==0")=="true":sawBaseline=true
    if lua("memory.get('requests')[1].status")!="working":break
  while policy.pendingLogs()>0:
    let line=policy.takeLog()
    if "task failed:" in line or "failed during work:" in line:
      echo "owned mining failure [",kind,"]: ",line
  echo lua("local r=memory.get('requests')[1];return 'mine work progress: case='..caseKind..'; broken='..broken..'; swings='..swings..'; status='..r.status..'; noProgress='..tostring(r.noProgress)..'; delay='..tostring(r.retryAt-tick)..'; mined='..tostring(r.minedBlocks or 0)..'; reason='..tostring(r.error)")
  if kind=="opened":
    doAssert sawBaseline,"productive-work baseline was not saved on its owned job before yielding"
    doAssert lua("local r=memory.get('requests')[1];return broken==1 and #r.prospect.opened==1 and r.noProgress==0 and r.retryAt-tick==600")=="true",
      "a newly verified access face was treated as zero-progress failure with prolonged backoff"
  else:
    doAssert lua("local r=memory.get('requests')[1];return broken==0 and r.noProgress==5 and r.retryAt-tick==48000")=="true",
      "old receipts or attempted movement/swing incorrectly reset a real blocker"
  doAssert lua("""
  local r,b=table.unpack(memory.get('requests'))
  return r.id==77 and r.status=='blocked' and r.item=='raw_iron' and r.count==4 and r.target.x==.5 and r.target.y==64 and
   r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and r.source.key=='progress77' and
   (r.minedBlocks or 0)==0 and next(r.yield)==nil and next(r.stored)==nil and r.active==nil and
   inv[2].count==2 and inv[3].count==2 and inv[3].custom and memory.get('__transfer')==nil and
   b.status=='blocked' and b.retryAt==1000000 and b.error=='other receipt waits'
  """)=="true","access progress changed ore totals, authority, old stock, custody or another request"
  policy.shutdown()
  echo "PASS bounded access-progress contrast (synthetic world, no physical/main acceptance)."
