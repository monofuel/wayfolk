## Normal policy scheduling and checkpoint/resumer tests over synthetic
## observations/movement. Native vertical path-query bounds are preserved in
## the fixture. Actual movement/crafting acceptance is a separate GameTest.
import std/[os, osproc, strutils], bridge, policy

const Cases = ["legacy", "recorded", "home", "ledge", "none", "dimension", "blocked", "active", "parked_active", "transfer", "interrupted", "stale", "legacy_stale", "craft_blocked"]
if paramCount() == 0:
  for name in Cases:
    let child = startProcess(getAppFilename(), args=[name], options={poParentStreams})
    let code = child.waitForExit()
    child.close()
    doAssert code == 0, "mine return scenario failed: " & name
  quit(0)
let scenario = paramStr(1)
doAssert scenario in Cases
var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks: int64

proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)

proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0)+FolkEntityId, 7'i32)
w.write(folkSlot(0)+FolkPosX, 0.5)
w.write(folkSlot(0)+FolkPosY, 51.0)
w.write(folkSlot(0)+FolkPosZ, 0.5)
w.write(folkSlot(0)+FolkHealth, 20'f32)
w.write(folkSlot(0)+FolkOnGround, 1'u8)
policy.start(if paramCount() > 1: paramStr(2) else: "")
addFolk("Probe", 7)
step()
discard lua("scenario='" & scenario & "'")
discard lua("""
tasks.cancel()
pos={x=0.5,y=51,z=0.5}
inv={{slot=0,item='stone_pickaxe',count=1},{slot=1,item='raw_iron',count=2,custom=true},{slot=2,item='raw_iron',count=3}}
calls,moved,verticalRejected,stockRead=0,0,0,false
notices={}
notifyRequester=function(id,text) notices[#notices+1]={id=id,text=text} end
walks={}
held,released,interrupted=false,false,false
survival.poll=function() end
survival.guard=function() end
survival.refresh=function() return {dimension=scenario=='dimension' and 'minecraft:the_nether' or 'minecraft:overworld'} end
local productionUpdate=update
update=function()
 inventory=inv
 me.x,me.y,me.z,me.onGround=pos.x,pos.y,pos.z,true
 productionUpdate()
end
local function floorAt(x)
 if x>=0 and x<=18 then return 51+x end
 if x>=19 and x<=23 then return 69 end
 return nil
end
local function blockAt(x,y,z)
 local floor=floorAt(x)
 return z==0 and floor and y>=floor and y<=floor+2 and 'air' or 'stone'
end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 local rows={}
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do
  rows[#rows+1]={x=x,y=y,z=z,block=blockAt(x,y,z)}
  if #rows%128==0 then coroutine.yield() end
 end end end
 return rows
end
goTo=function(x,z,dist,timeout,groundY,targetY)
 calls=calls+1
 if math.abs(x-pos.x)+math.abs(z-pos.z)<0.05 and (not targetY or math.abs(targetY-pos.y)<0.05) then return true end
 if scenario=='ledge' and pos.z>1 and not targetY then return false end
 local floor=floorAt(math.floor(x))
 if targetY and math.abs(targetY-pos.y)>12 then verticalRejected=verticalRejected+1;return false end
 if not targetY and (not floor or math.abs(floor-pos.y)>6) then return false end
 if not floor or math.abs(z-0.5)>0.1 or (targetY and math.abs(floor-targetY)>0.6) then return false end
 walks[#walks+1]={x=x,y=floor,z=z}
 if (scenario=='blocked' or scenario=='craft_blocked') and floor==57 then return false end
 if (scenario=='stale' and floor==57) or (scenario=='legacy_stale' and floor==55) then
  memory.set('mine_exit',{schema=1,request=99,at=999,dimension='minecraft:overworld',entrance={x=22.5,y=69,z=0.5},points={{x=22.5,y=69,z=0.5}},next=1})
  return false
 end
 if scenario=='interrupted' and floor==57 and not released then
  held=true
  while not released do coroutine.yield() end
 end
 coroutine.yield()
 if math.abs(x-pos.x)+math.abs(floor-pos.y)+math.abs(z-pos.z)>0.1 then moved=moved+1 end
 pos.x,pos.y,pos.z=x,floor,z
 me.x,me.y,me.z=x,floor,z
 return true
end
-- A real retained home has its own occupied floor. A historic chest on the
-- ledge must not satisfy the return even when the actor can reach it.
if scenario=='home' then
 memory.set('house',{x0=19,x1=23,z0=-1,z1=2,floorY=68,wood='oak',door='west'})
 inspectBlock=function(x,y,z) return {block=blockAt(x,y,z)} end
elseif scenario=='ledge' then
 memory.set('storage',{wood={{x=11,y=69,z=2}}})
end
storage.loadedIngredients=function()
 stockRead=true
 memory.set('job',nil)
 return nil,'synthetic observation complete'
end
memory.set('requests',{
 {id=1,kind='mine_ore',item='raw_iron',count=4,source={key='isolated-accepted-mine'},recipient='private-A',
  status='blocked',retryAt=10000000,blockedAt=1,dimension='minecraft:overworld',target={x=18.5,y=69,z=0.5},
  minedBlocks=0,yield={},stored={},original={raw_iron=3}},
 {id=2,kind='craft',status='done',source={key='isolated-other-request'},recipient='private-B',
  outputs={{item='torch',count=4,delivered=4}},delivered=0}
})
if scenario~='legacy' and scenario~='none' and scenario~='legacy_stale' then
 memory.set('mine_exit',{schema=1,request=1,at=1,dimension='minecraft:overworld',entrance={x=18.5,y=69,z=0.5},
  points={{x=18.5,y=69,z=0.5},{x=12.5,y=63,z=0.5},{x=6.5,y=57,z=0.5},{x=0.5,y=51,z=0.5}},next=4})
end
if scenario=='home' or scenario=='none' then pos={x=20.5,y=69,z=0.5} end
if scenario=='ledge' then
 pos={x=10.5,y=69,z=2.5}
 memory.set('mine_exit',{schema=1,request=1,at=1,dimension='minecraft:overworld',entrance={x=18.5,y=69,z=0.5},
  points={{x=18.5,y=69,z=0.5},{x=12.5,y=63,z=0.5},{x=10.5,y=69,z=2.5}},next=3})
end
if scenario=='none' then memory.set('requests',{}) end
if scenario=='active' then
 local r=memory.get('requests');r[1].active={x=1,y=51,z=1,broken=true,baseline={raw_iron=3}};memory.set('requests',r)
end
if scenario=='parked_active' then
 local rows=memory.get('requests');rows[1].status='parked';rows[1].active={x=1,y=51,z=1,broken=true,baseline={raw_iron=3}}
 memory.set('requests',rows)
end
if scenario=='transfer' then memory.set('__transfer',{handler='mining_delivery',payload={id=1},count=1,beforeHave=3,retryAt=10000000}) end
if scenario=='craft_blocked' then
 local rows=memory.get('requests')
 rows[#rows+1]={id=3,kind='craft',status='queued',sender='Alice',recipient='private-A',source={key='isolated-new-craft'},
  outputs={{item='chest',count=1,delivered=0}}}
 memory.set('requests',rows)
end
memory.set('job','homestead')
memory.set('mode','idle')
""")
var resumed = false
for _ in 0..1600:
  step()
  if scenario == "interrupted" and not resumed and lua("return held") == "true":
    # A task cancellation is immediate. The persisted cursor still names the
    # unfinished leg; ordinary resumption starts it again instead of skipping it.
    let before = lua("return memory.get('mine_exit').next")
    discard lua("tasks.cancel(); memory.set('job',nil)")
    let movesBefore = lua("return moved")
    for _ in 0..20: step()
    doAssert lua("return moved") == movesBefore, "cancelled return kept moving"
    doAssert lua("return memory.get('mine_exit').next") == before
    discard lua("released=true;memory.set('job','homestead');jobs.start('homestead')")
    resumed = true
  if scenario == "transfer":
    if ticks > 25: break
  elif scenario == "craft_blocked":
    if lua("return memory.get('requests')[3].status=='blocked'") == "true": break
  elif lua("return stockRead or memory.get('homestead_status')~=nil") == "true": break

let succeeds = scenario in ["legacy", "recorded", "home", "ledge", "none", "parked_active", "interrupted"]
if succeeds:
  doAssert lua("return stockRead") == "true", "base work never resumed through the mine exit: " & lua("return tostring(memory.get('homestead_status'))")
  let returnedX = if scenario in ["home", "none"]: "20.5" else: "18.5"
  doAssert lua("return pos.y==69 and pos.x==" & returnedX) == "true"
  doAssert lua("return memory.get('mine_exit')==nil") == "true"
  doAssert lua("return verticalRejected==0") == "true", "legacy fallback sent an unsupported >12Y path query"
else:
  doAssert lua("return not stockRead") == "true"
if scenario in ["home", "none", "dimension", "active", "transfer"]:
  doAssert lua("return moved==0") == "true", "unrelated, already-home or custody-bound return moved"
if scenario == "dimension":
  doAssert lua("return (memory.get('homestead_status') or ''):find('another dimension',1,true)~=nil") == "true"
if scenario == "blocked":
  doAssert lua("return memory.get('mine_exit').next==3") == "true", "blocked return lost/skipped its unfinished leg"
if scenario in ["stale", "legacy_stale"]:
  doAssert lua("return memory.get('mine_exit').request==99 and memory.get('mine_exit').at==999") == "true", "stale task overwrote another return"
if scenario == "interrupted": doAssert resumed
if scenario == "ledge":
  doAssert lua("local descended=false;for _,p in ipairs(walks) do if p.y==63 then descended=true end end;return descended") == "true", "same-height ledge discarded its useful return instead of following it"
if scenario == "craft_blocked":
  doAssert lua("local r=memory.get('requests')[3];return r.status=='blocked' and r.outputs[1].count==1 and r.outputs[1].delivered==0 and r.recipient=='private-A' and #notices==1 and notices[1].id==3 and notices[1].text:find('mine',1,true)~=nil") == "true", "blocked new craft lost quantity/private failure routing"
doAssert lua("return inv[1].item=='stone_pickaxe' and inv[1].count==1 and inv[2].custom and inv[2].count==2 and inv[3].count==3") == "true"
if scenario != "none":
  doAssert lua("local r=memory.get('requests');return r[1].status==(scenario=='parked_active' and 'parked' or 'blocked') and r[1].retryAt==10000000 and r[1].count==4 and r[1].minedBlocks==0 and next(r[1].yield)==nil and next(r[1].stored)==nil and r[1].original.raw_iron==3 and r[1].recipient=='private-A' and r[2].status=='done' and r[2].recipient=='private-B' and r[2].outputs[1].delivered==4") == "true", "return changed accepted work/custody/recipient"
if scenario == "parked_active": doAssert lua("return memory.get('requests')[1].active.baseline.raw_iron==3") == "true", "return replayed or discarded a stopped mine receipt"
echo "Synthetic normal-dispatch mine return: ", scenario, " passed (no physical movement claim)."
policy.shutdown()
