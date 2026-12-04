import std/[json, strutils], bridge, policy, fixture_action
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var tick:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc tick
  w.write(HeaderTick,tick)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=policy.evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,11.5)
w.write(playerSlot(0)+PlayerPosY,69.0)
w.write(playerSlot(0)+PlayerPosZ,13.5)
setNames(1,"minecraft:air\nminecraft:chest\nminecraft:oak_planks")
policy.start("")
policy.addFolk("Probe",7)
step()
discard lua("update=function() end; decide=function() return true end; say=function(t) said=t end")
doAssert lua("local o,u=crafting.requested({items={{item='double_chest',count=2}}}); return #u==0 and o[1].item=='chest' and o[1].count==4")=="true"
policy.heard(42,"Alice","Please place a double chest here by the crafting table.","11111111-1111-1111-1111-111111111111")
step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
step()
w.write(playerSlot(0)+PlayerPosX,99.0)
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"place_chests",payload:fixtureArguments("""{"items":[{"item":"chest","count":2}],"name":""}""")))
step()
doAssert lua("local r=memory.get('requests'); return #r==1 and r[1].kind=='place_chests' and r[1].count==2 and r[1].target.x==11.5 and r[1].target.y==69 and r[1].nearTable")=="true"
doAssert lua("storage.requestedOutstanding('chest')")=="2"
# Resolve a real placement-shaped receipt, including fresh decoded memory,
# then resolve again to prove confirmation cannot double count.
discard lua("local r=memory.get('requests'); r[1].chestPlan={cells={{x=4,y=69,z=5,beforeHave=3}}}; r[1].chestConsumed=0; memory.set('requests',r); inventory={{item='chest',count=2,slot=0}}; inspectBlock=function() return {block='chest',containerSlots=27,items={}} end")
doAssert lua("return storage.resolveRequestedChestPlacement({id=1,index=1})")=="true"
doAssert lua("memory.get('requests')[1].chestConsumed")=="1"
doAssert lua("return storage.resolveRequestedChestPlacement({id=1,index=1})")=="true"
doAssert lua("memory.get('requests')[1].chestConsumed")=="1"
# Unknown/new ownership never silently becomes a confirmed placement.
discard lua("local r=memory.get('requests'); r[1].chestPlan.cells[1]={x=4,y=69,z=5,beforeHave=3}; memory.set('requests',r); inspectBlock=function() return {block='chest',containerSlots=54,items={}} end")
doAssert lua("local ok=storage.resolveRequestedChestPlacement({id=1,index=1}); return ok")=="false"
doAssert lua("memory.get('requests')[1].chestConsumed")=="1"
# A final lone chest is a single container; quantity is never truncated to a pair.
doAssert lua("local o,u=crafting.requested({items={{item='chest',count=5}}}); return #u==0 and o[1].count==5")=="true"
# An ambiguous chest stays held in its request; it must not freeze unrelated
# physical jobs at the common reconciliation entry point.
discard lua("memory.set('__job',{schema=1,kind='request',payload={id=1},plan={},progress={},temporary={},excavations={},pending={kind='requested chest placement',id=1,index=1}}); jobs.register('unrelated',function() memory.set('independent_progress',true); return true end); jobs.start('unrelated')")
for _ in 0..5:
  discard lua("tasks.step()")
  step()
doAssert lua("local j=memory.get('__job'); return memory.get('independent_progress')==true and (not j or j.pending==nil) and memory.get('requests')[1].chestPlan.cells[1].beforeHave==3")=="true"
doAssert lua("""
  local room={}
  for x=-6,6 do for z=-6,6 do room[x..',63,'..z]='stone' end end
  local anchor={x=0.5,y=64,z=0.5}
  local roads={{x=3,y=63,z=2}}
  local entrances={{x=2,y=64,z=-2}}
  local farms={{x0=-3,x1=-2,z0=2,z1=3,floorY=63}}
  local missing,reason=nativeChestSites(room,anchor,2,true,roads,entrances,farms,1.62,4.5)
  assert(not missing and reason:find('crafting table',1,true))
  room['-1,64,-2']='crafting_table'
  room['-3,65,-2']='cobblestone'
  room['3,64,4']='chest'
  local candidates=nativeChestSites(room,anchor,2,true,roads,entrances,farms,1.62,4.5)
  assert(#candidates>0)
  for _,candidate in ipairs(candidates) do
    local a,b=candidate.cells[1],candidate.cells[2]
    assert(#candidate.cells==2 and math.abs(a.x-b.x)+math.abs(a.z-b.z)==1)
    for _,cell in ipairs(candidate.cells) do
      assert(not (cell.x==3 and cell.z==2))
      assert(not (math.abs(cell.x-2)<=1 and math.abs(cell.z+2)<=1))
      assert(not (cell.x>=-3 and cell.x<=-2 and cell.z>=2 and cell.z<=3))
      assert(not (cell.x==-3 and cell.z==-2))
      assert(math.abs(cell.x-3)+math.abs(cell.z-4)>1)
    end
  end
  return true
""")=="true"
policy.shutdown()
