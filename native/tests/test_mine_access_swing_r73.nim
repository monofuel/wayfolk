## Real Lua input continuity with an unchanged execution budget. The synthetic
## block needs twelve consecutive mine inputs; real vanilla breaking is checked
## separately in the physical ordinary-request fixture, not simulated here.
import std/strutils, bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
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
w.write(folkSlot(0)+FolkSelectedSlot,2'i32)
for kind in ["small","grown","building","route","shoulder","retained","cane","farm","farChange","duringRefresh"]:
  policy.start("")
  addFolk("Probe",7)
  step()
  if kind=="small":
    doAssert lua("""
    local registry={buildings={workshop={footprint={x0=1,x1=2,z0=0,z1=2}}},roads={road={route='1,63,2'}}}
    local before=nativeProtectionInputs(registry,nil,{})
    registry.buildings.workshop.purpose='changed description'
    assert(nativeProtectionInputs(registry,nil,{})==before)
    registry.buildings.workshop.footprint.x0=1.0000000000000002
    assert(nativeProtectionInputs(registry,nil,{})~=before)
    registry.buildings.workshop.footprint.x0=1
    registry.roads.road.shoulder=''
    assert(nativeProtectionInputs(registry,nil,{})~=before)
    return true
    """)=="true"
  discard lua("""
  tasks.cancel();update=function() end;say=function() end
  accessCase='%CASE%';changed=false;refreshInFlight=false
  local value={schema=1,buildings={},roads={}}
  if accessCase~='small' then
   local function rows(x,z,n)
    local out={};for i=1,n do out[#out+1]=(x+i)..',63,'..z end
    return table.concat(out,';')
   end
   for i=1,9 do
    local x=400+i*40
    value.buildings['far'..i]={footprint={x0=x,x1=x+5,z0=420,z1=425}}
    value.roads['far'..i]={block='oak_planks',route=rows(x,400,34),shoulder=rows(x,401,9),retained=rows(x,402,4)}
   end
  end
  memory.set('settlement',value)
  accessSite=Site.new();accessSite.bounds={-3,61,-3,3,68,3}
  for x=-3,3 do for y=61,68 do for z=-3,3 do accessSite:set(x,y,z,'bedrock') end end end
  accessSite:set(0,64,0,'air');accessSite:set(0,65,0,'air');accessSite:set(1,65,0,'granite')
  local tool={slot=2,item='stone_pickaxe',count=1}
  inventory={tool};mining.carriedTool=function() return tool end;mining.hold=function() return true,2 end
  tools.carried=function(s)
   return {item=s.item,count=s.count,custom=false,damage=0,maxDamage=131}
  end
  storage.requestedOutstanding=function() return 0 end
  blocks.name=function(dx,dy,dz) return accessSite:get(math.floor(me.x)+dx,math.floor(me.y)+dy,math.floor(me.z)+dz) end
  lookAt=function(x,y,z)
   local cell=accessSite:get(math.floor(x),math.floor(y),math.floor(z))
   me.look=cell=='granite' and {x=math.floor(x),y=math.floor(y),z=math.floor(z),block=cell} or nil
  end
  survival.guard=function() end
  local checkpoint=jobs.checkpoint
  jobs.checkpoint=function(p)
   checkpoint(p)
   if p.phase~='opening a visible mine face' or changed or accessCase=='small' or accessCase=='grown' or accessCase=='duringRefresh' then return end
   changed=true
   local v=settlement.get()
   if accessCase=='building' then v.buildings.far1.footprint={x0=1,x1=1,z0=0,z1=0}
   elseif accessCase=='route' or accessCase=='shoulder' or accessCase=='retained' then v.roads.far1[accessCase]=v.roads.far1[accessCase]..';1,65,0'
   elseif accessCase=='cane' then memory.set('sugar_cane_patch',{cells={{x=1,z=0}}})
   elseif accessCase=='farm' then memory.set('farm',{x0=1,x1=1,z0=0,z1=0,floorY=64})
   elseif accessCase=='farChange' then v.roads.far1.route=v.roads.far1.route..';999,63,999' end
   memory.set('settlement',v)
  end
  local protection=mining.protection
  local protectionCalls=0
  mining.protection=function(...)
   protectionCalls=protectionCalls+1
   if accessCase=='duringRefresh' and protectionCalls==2 then refreshInFlight=true end
   local found=protection(...)
   refreshInFlight=false
   return found
  end
  accessDone,accessOpened,accessReason=false,false,nil
  jobs.register('access_swing',function()
   local point={x=1,y=65,z=0,aimY=65.5,block='granite',key='1,65,0'}
   accessOpened,accessReason=mining.openProspect(point,{x=.5,y=64,z=.5},accessSite)
   accessDone=true
   return accessOpened
  end)
  update=function()
   me.x,me.y,me.z=.5,64,.5;me.onGround=true;me.slot=2;inventory={tool}
   if refreshInFlight and not changed then
    local v=settlement.get();v.buildings.far1.footprint={x0=1,x1=1,z0=0,z1=0}
    memory.set('settlement',v);changed=true
   end
   tasks.step()
  end
  jobs.start('access_swing',{})
  """.replace("%CASE%",kind))
  var streak,maxStreak,interruptions,swings:int
  for _ in 0..<500:
    step()
    if a.read[:uint8](ActionMine)!=0:
      inc swings
      inc streak
      maxStreak=max(maxStreak,streak)
      if streak==12: discard lua("accessSite:set(1,65,0,'air')")
    else:
      if streak>0:inc interruptions
      streak=0
    if lua("accessDone")=="true":break
  echo "access continuity case=",kind," opened=",lua("accessOpened"),
    " maxStreak=",maxStreak," interruptions=",interruptions," swings=",swings," reason=",lua("accessReason")
  if kind in ["small","grown","farChange"]:
    doAssert lua("accessDone and accessOpened")=="true" and maxStreak>=12,
      "yielding protection refresh repeatedly cancelled the existing mining input"
  else:
    doAssert lua("accessDone and not accessOpened and changed and accessSite:get(1,65,0)=='granite'")=="true" and swings==0,
      "changed protection inputs allowed an unsafe or stale swing: "&kind
  policy.shutdown()
echo "PASS continuity and changed building/road/shoulder/retained/cane/farm inputs, including refresh race (synthetic only)."
