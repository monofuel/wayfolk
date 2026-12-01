## Registered farm/homestead executors with controlled crop/container reads.
## This is conservation/dispatch evidence; real walking is checked separately.
import std/[os, osproc, strutils], bridge, policy

if paramCount()==0:
  for name in ["full-harvest", "full-replant", "reopened", "ordinary", "new-expansion", "menu-full", "menu-replant"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    if code!=0:quit(code)
  quit(0)
let scenario=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
discard lua("""
tasks.cancel();update=function() inventory=inv;tasks.step() end
inv={{slot=0,item='wheat',count=8},{slot=1,item='wheat_seeds',count=6},
 {slot=2,item='raw_iron',count=4},{slot=3,item='iron_ingot',count=2,customName='preserved'}}
inventory=inv
memory.set('requests',{{id=99,kind='mine_ore',status='blocked',actor='other-owner',recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={},retryAt=100000}})
memory.set('farm',{x0=0,x1=1,z0=0,z1=0,floorY=63})
memory.set('settlement',{schema=1,buildings={home={footprint={x0=0,x1=5,z0=0,z1=5}}},roads={}})
chest={x=2,y=64,z=0};storage.register('food',chest)
harvested,planted,stored=0,0,0;room=false;empty=false;done=false
local function carry(item,delta)
 for _,s in ipairs(inventory) do if s.item==item then s.count=s.count+delta;return end end
 error('unexpected stock '..item)
end
local crops={[0]='wheat',[1]='wheat'}
inspectBlock=function(x,y,z)
 if x==2 then
  local rows={};if not room then for i=1,27 do rows[i]={slot=i-1,item='wheat',count=64} end end
  return {block='chest',containerSlots=27,items=rows}
 end
 if y==63 then return {block='farmland'} end
 return {block=(empty and x==1 and planted==0) and 'air' or crops[x],age=7,maxAge=7}
end
approachContainer=function() return true end
goTo=function() return true end
lookAt=function(x,y,z) aimX=math.floor(x);me.look={face=1} end
lookingAt=function() me.look={face=1};return true end
toHotbar=function() return 1 end;selectSlot=function() end
collectDrops=function() end
interactBlock=function(action,x,y,z,args)
 if action=='transfer' then
  assert(args.direction=='deposit' and args.item=='wheat')
  local moved=room and math.min(args.count,countItem('^wheat$')) or 0
  carry('wheat',-moved);stored=stored+moved;return {moved=moved}
 end
 assert(action=='harvest' and crops[x]=='wheat');crops[x]='air';harvested=harvested+1
 carry('wheat',1);carry('wheat_seeds',1);return {harvested=1}
end
use=function()
 assert(countItem('^wheat_seeds$')>0)
 crops[aimX]='wheat';carry('wheat_seeds',-1);planted=planted+1
end
blocks.name=function(dx,dy,dz) return crops[math.floor(me.x)+dx] end
storage.expand=function() return false,'known full storage is cooling down' end
-- Establish pressure through the real zero-transfer path, not an invented
-- capacity result. It must remain intact while the destination is full.
assert(storage.transfer(chest,'wheat','deposit',1)==0)
assert(memory.get('storage_capacity_needed').food)
say=function() end
""")
case scenario
of "ordinary":discard lua("memory.set('storage_capacity_needed',{});room=true")
of "reopened":discard lua("room=true;storage.observeCapacity('food',chest,inspectBlock(2,64,0));assert(not memory.get('storage_capacity_needed').food)")
of "full-replant":discard lua("empty=true")
of "new-expansion":discard lua("ensureTool=function() return false,'fixture tool check' end")
else:discard
if scenario.startsWith("menu-"):
  discard lua("""
  empty=SCENARIO=='menu-replant'
  memory.set('job','homestead');memory.set('house',{wood='oak'})
  memory.set('drop_off',{state='complete'});memory.set('storage_expansion_blocked',{food={tick=tick,reason='no safe site'}})
  setupStorage=function() return true end
  storage.stock=function(category,pattern) return pattern=='_log$' and 64 or 32 end
  tools.upkeepNeeds=function() return {},'healthy fixture' end
  bestTool=function() return nil end
  farmExpansionDue=function() return true end
  settlement.get=function() return {buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}} end
  settlement.summary=function() return 'fixture buildings' end
  expandFarm=function() expanded=true;return true end
  decide=function(key,instructions,options) offered=options;return true end
  update=function() inventory=inv;tasks.step();if not tasks.current() and not offered and not expanded then jobs.start('homestead') end end
  """.replace("SCENARIO", "'"&scenario&"'"))
else:
  discard lua("""
  jobs.register('farm_capacity_fixture',function()
    if SCENARIO=='new-expansion' then
      -- Restore the actual executor after the transfer-only test stub.
      local ok,why=expandFarm();memory.set('result',{ok=ok,reason=why})
    else
      local ok,why=maintainFarm(memory.get('farm'),true);memory.set('result',{ok=ok,reason=why})
    end
    done=true;return true
  end)
  jobs.start('farm_capacity_fixture')
  """.replace("SCENARIO", "'"&scenario&"'"))
for _ in 0..<200:
  step()
  if lua("done or offered~=nil or expanded==true")=="true":break
echo scenario,": ",lua("return 'harvested='..harvested..'; planted='..planted..'; wheat='..countItem('^wheat$')..'; seeds='..countItem('^wheat_seeds$')..'; expanded='..tostring(expanded)..'; farmOption='..tostring(offered and offered.farm)..'; reason='..tostring((memory.get('result') or {}).reason)")
case scenario
of "full-harvest":doAssert lua("done and harvested==0 and planted==0 and countItem('^wheat$')==8 and countItem('^wheat_seeds$')==6")=="true","full output storage still produced crops"
of "full-replant":doAssert lua("done and harvested==0 and planted==1 and countItem('^wheat_seeds$')==5")=="true","blocked output prevented replanting or harvested more"
of "ordinary", "reopened":doAssert lua("done and harvested==2 and planted==2 and countItem('^wheat$')==10 and countItem('^wheat_seeds$')==6")=="true","usable capacity did not restore ordinary harvest"
of "new-expansion":doAssert lua("local r=memory.get('result');return done and r.ok==false and r.reason=='need usable food storage before expanding the farm' and memory.get('farm_expansion')==nil")=="true","known full storage began another farm expansion"
of "menu-full":doAssert lua("offered~=nil and not offered.farm and not offered.expand_farm and not expanded")=="true","normal homestead still offered more production with full output storage"
of "menu-replant":doAssert lua("offered~=nil and offered.farm~=nil and not offered.expand_farm and not expanded")=="true","normal homestead lost replanting or expanded despite blocked output"
else:quit("unknown case")
doAssert lua("local r=memory.get('requests')[1];return r.id==99 and r.status=='blocked' and r.actor=='other-owner' and r.yield.raw_iron==4 and r.retryAt==100000 and inventory[3].count==4 and inventory[4].count==2 and inventory[4].customName=='preserved' and memory.get('__transfer')==nil")=="true","other request or protected stock changed"
echo "PASS ",scenario
policy.shutdown()
