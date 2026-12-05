## Farm/homestead executors with controlled crop and loaded-container reads.
## This is conservation/dispatch evidence; real walking is checked separately.
import std/[os, osproc, strutils], bridge, policy

if paramCount()==0:
  for name in ["full-harvest", "full-replant", "reopened", "ordinary", "new-expansion", "menu-full", "menu-replant",
      "menu-stocked","menu-stocked-replant","menu-stocked-cane","menu-below","menu-custom","menu-unknown","menu-reserved","menu-owned-cane","menu-owned-expansion","menu-target","menu-zero","menu-stale-cane","menu-stale-expansion","menu-unobserved-crop","menu-travel-replant","menu-travel-blocked","named-output","named-only","unknown-output","split-output","changed-output","fallback-output"]:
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
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
discard lua("""
tasks.cancel();update=function() inventory=inv;tasks.step() end
inv={{slot=0,item='wheat',count=8},{slot=1,item='wheat_seeds',count=6},
 {slot=2,item='raw_iron',count=4},{slot=3,item='iron_ingot',count=2,customName='preserved'}}
inventory=inv
inspectInventory=function()
 local rows={}
 for _,s in ipairs(inv) do rows[#rows+1]={slot=s.slot,item=s.item,count=s.count,custom=s.custom==true or s.customName~=nil} end
 return {items=rows}
end
memory.set('requests',{{id=99,kind='mine_ore',status='blocked',actor='other-owner',recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={},retryAt=100000}})
memory.set('farm',{x0=0,x1=1,z0=0,z1=0,floorY=63})
memory.set('settlement',{schema=1,buildings={home={footprint={x0=0,x1=5,z0=0,z1=5}}},roads={}})
chest={x=2,y=64,z=0}
storage.loadedDestinations=function() return {chest} end
harvested,planted,stored=0,0,0;room=false;empty=false;done=false
local function carry(item,delta)
 for _,s in ipairs(inventory) do if s.item==item then s.count=s.count+delta;return end end
 error('unexpected stock '..item)
end
local crops={[0]='wheat',[1]='wheat'}
inspectBlock=function(x,y,z)
 if x==2 or fallbackChest and x==fallbackChest.x then
  local rows=stockRows or {};if not room then for i=1,27 do rows[i]={slot=i-1,item='wheat',count=64,maxCount=64,custom=false} end end
  return {block='chest',containerSlots=27,items=rows}
 end
 if y==63 then return {block='farmland'} end
 return {block=(empty and x==1 and planted==0) and 'air' or crops[x],age=7,maxAge=7}
end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 local observed={}
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do
   local block=(inspectBlock(x,y,z) or {}).block
   if block and block~='air' then observed[#observed+1]={x=x,y=y,z=z,block=block} end
 end end end
 return observed
end
approachContainer=function() return true end
goTo=function() return true end
lookAt=function(x,y,z) aimX=math.floor(x);me.look={face=1} end
lookingAt=function() me.look={face=1};return true end
toHotbar=function() return 1 end;selectSlot=function() end
collectDrops=function() end
interactBlock=function(action,x,y,z,args)
 if action=='placeOrdinaryBlock' then
  assert(args.placement.item=='wheat_seeds' and args.placement.slot==1 and inspectBlock(x,y,z).block=='air')
  crops[x]='wheat';carry('wheat_seeds',-1);planted=planted+1
  return {block='wheat'}
 end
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
of "named-output", "named-only", "unknown-output", "split-output", "changed-output", "fallback-output":
  discard lua("""
  room=true;memory.set('storage_capacity_needed',{})
  inv[1].slot=4
  inv[#inv+1]={slot=0,item='wheat',count=5,custom=true}
  inspectInventory=function()
    local rows={}
    for _,s in ipairs(inv) do rows[#rows+1]={slot=s.slot,item=s.item,count=s.count,custom=s.custom==true} end
    return {items=rows}
  end
  interactBlock=function(action,x,y,z,args)
    assert(action=='transfer' and args.direction=='deposit' and args.item=='wheat')
    local selected
    if changeSource and args.requirePlain then return nil,'the selected ordinary source changed; stock was left in place' end
    for _,s in ipairs(inv) do
      if s.item==args.item and s.count>0 and (args.fromSlot==nil or s.slot==args.fromSlot) and
          (not args.requirePlain or s.custom~=true) and (not selected or s.slot<selected.slot) then selected=s end
    end
    local moved=selected and math.min(args.count,selected.count) or 0
    if selected then selected.count=selected.count-moved end
    stored=stored+moved;return {moved=moved}
  end
  """)
  case scenario
  of "named-only":discard lua("inv[1].count=0")
  of "unknown-output":discard lua("inspectInventory=function() return nil,'inventory unavailable' end")
  of "split-output":discard lua("inv[#inv+1]={slot=6,item='wheat',count=3,custom=false}")
  of "changed-output":discard lua("changeSource=true")
  of "fallback-output":discard lua("fallbackChest={x=3,y=64,z=0};storage.loadedDestinations=function() return {chest,fallbackChest} end;approachContainer=function(x) return x~=2 end")
  else:discard
else:discard
if scenario.startsWith("menu-"):
  discard lua("""
  scenario=SCENARIO
  local travel=scenario=='menu-travel-replant' or scenario=='menu-travel-blocked'
  empty=travel or scenario=='menu-replant' or scenario=='menu-stocked-replant'
  memory.set('job','homestead');memory.set('house',{wood='oak'})
  memory.set('drop_off',{state='complete'});memory.set('storage_expansion_blocked',{food={tick=tick,reason='no safe site'}})
  setupStorage=function() return true end
  local realStock=storage.stock
  storage.stock=function(category,pattern,enough,ordinary,nearOnly)
    if travel and pattern=='_log$' then
      if nearOnly then return nil,'the timber chest is outside observation range' end
      me.x=40
    end
    if category=='food' and stockRows then
      local n,why=realStock(category,pattern,enough,ordinary)
      if ordinary and pattern=='^wheat$' then wheatSeen=n end
      return n,why
    end
    return pattern=='_log$' and 64 or 32
  end
  storage.loadedIngredients=function()
    local observed,unknown={},{}
    for _,row in ipairs(stockRows or {}) do
      local entry=observed[row.item] or {count=0}
      observed[row.item]=entry
      if row.custom==false then entry.count=entry.count+row.count
      elseif row.custom==nil then unknown[row.item]=true end
    end
    for item in pairs(unknown) do observed[item]=nil end
    wheatSeen=observed.wheat and observed.wheat.count
    return observed
  end
  tools.upkeepNeeds=function() return {},'healthy fixture' end
  bestTool=function() return nil end
  farmExpansionDue=function() return true end
  settlement.get=function() return {buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}} end
  settlement.summary=function() return 'fixture buildings' end
  expandFarm=function() expanded=true;return true end
  chooseHomesteadChore=function(options)
    offered=options
    if (travel or scenario=='menu-stocked-replant') and options.farm then return 'farm' end
    if scenario=='menu-unobserved-crop' and not cropVisible and options.organize then return 'organize' end
  end
  if scenario~='menu-full' and scenario~='menu-replant' then
    room=true;memory.set('storage_capacity_needed',{})
    stockRows={}
    for _,item in ipairs({'wheat','sugar_cane'}) do
      for _,n in ipairs({64,64,32}) do stockRows[#stockRows+1]={slot=#stockRows,item=item,count=n,custom=false} end
    end
    stockRows[#stockRows+1]={slot=#stockRows,item='wheat_seeds',count=32,custom=false}
    if scenario=='menu-below' then stockRows[2].count=1;stockRows[3].count=1 end
    if scenario=='menu-target' then memory.set('stock_targets',{wheat=256}) end
    if scenario=='menu-zero' then memory.set('stock_targets',{wheat=0,sugar_cane=0}) end
    if scenario=='menu-custom' or scenario=='menu-unknown' then
      for i=1,3 do stockRows[i].custom=scenario=='menu-custom' and true or nil end
    end
    if scenario=='menu-reserved' then
      local r=memory.get('requests');r[#r+1]={id=100,kind='craft',status='blocked',retryAt=100000,recipient='private-other',
        outputs={{item='bread',count=32,delivered=0,ingredientReserve={wheat=64}}}}
      memory.set('requests',r)
    end
    if scenario=='menu-stocked-cane' or scenario=='menu-owned-cane' or scenario=='menu-stale-cane' then
      inspectSugarCane=function() return {roots=3,upper=2} end
      maintainSugarCane=function() caneRuns=(caneRuns or 0)+1;done=true;return true end
    end
    if scenario=='menu-owned-cane' then memory.set('sugar_cane_harvest',{beforeHave=2,expected=4,stored=1}) end
    if scenario=='menu-owned-expansion' then memory.set('farm_expansion',{state='reserved',original=true}) end
    if scenario=='menu-stale-cane' or scenario=='menu-stale-expansion' then
      local first=scenario=='menu-stale-cane' and 4 or 1
      stockRows[first+1].count=1;stockRows[first+2].count=1
      local checkpoint=jobs.checkpoint
      jobs.checkpoint=function(p)
        checkpoint(p)
        if p and p.phase=='starting base chore' then
          stockRows[first].count=64;stockRows[first+1].count=64;stockRows[first+2].count=32
        end
      end
    end
    if scenario=='menu-unobserved-crop' then
      stockRows={{slot=0,item='wheat_seeds',count=32,custom=false}}
      local request=memory.get('requests')[1]
      request.toolPreparation={reserve={iron_ingot=2}}
      memory.set('requests',{request})
      local inspect=inspectBlock
      inspectBlock=function(x,y,z)
        if x==1 and y==64 and not cropVisible then return nil,'out of inspection range' end
        return inspect(x,y,z)
      end
    end
    if travel then
      local inspect=inspectBlock
      inspectBlock=function(x,y,z)
        if x<2 and me.x>23 then return nil,'crop is outside observation range' end
        return inspect(x,y,z)
      end
      goTo=function(x,z)
        if me.x>23 and x<2 then
          returned=(returned or 0)+1
          if scenario=='menu-travel-blocked' then return false end
        end
        me.x,me.z=x,z
        return true
      end
    end
  end
  update=function() inventory=inv;tasks.step();if not tasks.current() and not offered and not expanded then jobs.start('homestead') end end
  """.replace("SCENARIO", "'"&scenario&"'"))
else:
  discard lua("""
  jobs.register('farm_capacity_fixture',function()
    if SCENARIO=='new-expansion' then
      -- Restore the actual executor after the transfer-only test stub.
      local ok,why=expandFarm();memory.set('result',{ok=ok,reason=why})
    elseif (SCENARIO):find('output',1,true) or SCENARIO=='named-only' then
      local ok,why=maintainAllFarms(false);memory.set('result',{ok=ok,reason=why})
    else
      local ok,why=maintainFarm(memory.get('farm'),true);memory.set('result',{ok=ok,reason=why})
    end
    done=true;return true
  end)
  jobs.start('farm_capacity_fixture')
  """.replace("SCENARIO", "'"&scenario&"'"))
for _ in 0..<200:
  step()
  if scenario=="menu-unobserved-crop":
    if lua("memory.get('last_chore')=='organize'")=="true":break
  elif scenario in ["menu-stocked-replant", "menu-travel-replant", "menu-travel-blocked"]:
    if lua("memory.get('last_chore')=='farm'")=="true":break
  elif lua("done or offered~=nil or expanded==true")=="true":break
echo scenario,": ",lua("return 'harvested='..harvested..'; planted='..planted..'; wheat='..countItem('^wheat$')..'; seeds='..countItem('^wheat_seeds$')..'; expanded='..tostring(expanded)..'; farmOption='..tostring(offered and offered.farm)..'; reason='..tostring((memory.get('result') or {}).reason)")
case scenario
of "menu-stocked", "menu-stocked-cane", "menu-zero":
  doAssert lua("offered~=nil and not offered.farm and not offered.expand_farm and not expanded and (caneRuns or 0)==0")=="true","stocked reserves still caused autonomous food production/expansion"
of "menu-stocked-replant":
  doAssert lua("memory.get('last_chore')=='farm' and harvested==0 and planted==1 and not expanded and countItem('^wheat_seeds$')==5")=="true","reserve target suppressed replanting or harvested more mature crops"
of "menu-travel-replant":
  doAssert lua("memory.get('last_chore')=='farm' and harvested==0 and planted==1 and returned==1 and countItem('^wheat_seeds$')==5")=="true",
    "the timber trip lost observed farm work or failed to return and plant"
of "menu-travel-blocked":
  doAssert lua("memory.get('last_chore')=='farm' and (memory.get('homestead_status') or ''):find('reach the farm') and harvested==0 and planted==0 and returned==1 and countItem('^wheat_seeds$')==6")=="true",
    "an obstructed farm return caused mutation or lost its blocker"
of "menu-unobserved-crop":
  doAssert lua("stored==8 and countItem('^wheat$')==0 and harvested==0 and planted==0 and not expanded and offered.organize and not offered.farm and not offered.expand_farm")=="true",
    "one unobserved wheat cell prevented storing known surplus or caused unsafe wheat work"
  discard lua("cropVisible=true;offered=nil")
  for _ in 0..<200:
    step()
    if lua("expanded==true")=="true":break
  doAssert lua("expanded==true and stored==8 and harvested==0 and planted==0")=="true",
    "the next complete observation did not restore the existing wheat expansion decision"
of "menu-below", "menu-custom", "menu-unknown", "menu-reserved", "menu-owned-expansion", "menu-target":
  doAssert lua("expanded==true")=="true","needed production or reserved expansion was suppressed"
  if scenario=="menu-custom":doAssert lua("wheatSeen==0 and stockRows[1].custom==true")=="true"
  if scenario=="menu-unknown":doAssert lua("wheatSeen==nil and stockRows[1].custom==nil")=="true"
  if scenario=="menu-reserved":doAssert lua("memory.get('requests')[2].outputs[1].ingredientReserve.wheat==64")=="true"
of "menu-owned-cane":
  doAssert lua("caneRuns==1 and memory.get('sugar_cane_harvest').expected==4 and memory.get('sugar_cane_harvest').stored==1")=="true","stock targets discarded already collected cane custody"
of "menu-stale-cane", "menu-stale-expansion":
  doAssert lua("(caneRuns or 0)==0 and not expanded and memory.get('upkeep_metrics').completed==0 and memory.get('upkeep_metrics').waits>=1")=="true","a stale plan overproduced or counted skipped work as completion"
of "full-harvest":doAssert lua("done and harvested==0 and planted==0 and countItem('^wheat$')==8 and countItem('^wheat_seeds$')==6")=="true","full output storage still produced crops"
of "full-replant":doAssert lua("done and harvested==0 and planted==1 and countItem('^wheat_seeds$')==5")=="true","blocked output prevented replanting or harvested more"
of "ordinary", "reopened":doAssert lua("done and harvested==2 and planted==2 and countItem('^wheat$')==10 and countItem('^wheat_seeds$')==6")=="true","usable capacity did not restore ordinary harvest"
of "new-expansion":doAssert lua("local r=memory.get('result');return done and r.ok==false and r.reason=='need usable food storage before expanding the farm' and memory.get('farm_expansion')==nil")=="true","known full storage began another farm expansion"
of "named-output", "fallback-output":doAssert lua("done and memory.get('result').ok and harvested==0 and stored==8 and inventory[5].count==5 and countItem('^wheat$')==5")=="true","ordinary farm storage moved named wheat or failed to deposit plain wheat"
of "named-only":doAssert lua("done and memory.get('result').ok and stored==0 and inventory[5].count==5 and not memory.get('storage_capacity_needed').food")=="true","named-only stock moved or created false capacity pressure"
of "split-output":doAssert lua("done and memory.get('result').ok and stored==11 and inventory[5].count==5 and countItem('^wheat$')==5")=="true","split ordinary stacks were lost or custom stock moved"
of "unknown-output", "changed-output":doAssert lua("done and not memory.get('result').ok and stored==0 and inventory[5].count==5 and countItem('^wheat$')==13 and not memory.get('storage_capacity_needed').food")=="true","unknown/changed source was moved or called full storage"
of "menu-full":doAssert lua("offered~=nil and not offered.farm and not offered.expand_farm and not expanded")=="true","normal homestead still offered more production with full output storage"
of "menu-replant":doAssert lua("offered~=nil and offered.farm~=nil and not offered.expand_farm and not expanded")=="true","normal homestead lost replanting or expanded despite blocked output"
else:quit("unknown case")
doAssert lua("local r=memory.get('requests')[1];return r.id==99 and r.status=='blocked' and r.actor=='other-owner' and r.yield.raw_iron==4 and r.retryAt==100000 and inventory[3].count==4 and inventory[4].count==2 and inventory[4].customName=='preserved' and memory.get('__transfer')==nil")=="true","other request or protected stock changed"
echo "PASS ",scenario
policy.shutdown()
