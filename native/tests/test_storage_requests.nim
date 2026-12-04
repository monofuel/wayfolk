## Dispatch/retry smoke check for the existing storage builder; no live server.
import std/[os, strutils], bridge, policy, fixture_action

var worldBytes=newSeq[byte](WorldBufferSize)
var actionBytes=newSeq[byte](ActionBufferSize)
let world=cast[Buffer](worldBytes[0].addr)
let actions=cast[Buffer](actionBytes[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc ask():string =
  ## Submit the ordinary storage building request through the fixture conversation.
  heard(42,"treeform","would you kindly make a new storage building here?","b295befa-6919-4161-a29f-f3baf7b7cb77")
  step()
  result=lua("memory.get('pending_chats')[1].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result.replace("intent:","chat_route:"),choice:"task"))
  step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result,choice:"build_storage"))
  step()
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,64.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
world.write(HeaderPlayerCount,1'i32)
world.write(playerSlot(0)+PlayerEntityId,42'i32)
world.write(playerSlot(0)+PlayerPosX,12.5)
world.write(playerSlot(0)+PlayerPosY,64.0)
world.write(playerSlot(0)+PlayerPosZ,10.5)
policy.start(if paramCount()>0:paramStr(1) else:"")
addFolk("Probe",7)
step()
discard lua("productionUpdate=update; update=function() end; said={}; say=function(text) said[#said+1]=text end; decide=function() return true end; on_decision('intent','stay')")
discard ask()
doAssert lua("#memory.get('requests')")=="1"
doAssert lua("local r=memory.get('requests')[1]; return r.kind=='storage_building' and r.target.x==12.5 and r.target.y==64 and r.target.z==10.5")=="true"
doAssert lua("memory.get('mode')")=="idle","a supported new request stayed behind the waiting mode"
discard ask()
doAssert lua("#memory.get('requests')")=="1","a repeated unfinished building request duplicated the job"
discard lua("settlement.work=function(id,target) builderCalls=(builderCalls or 0)+1; builderId=id; builderTarget=target; return false,'need more shared wood for the building' end")
discard lua("productionUpdate()")
for _ in 0..<5: step(); discard lua("productionUpdate()")
doAssert lua("memory.get('requests')[1].status")=="blocked"
doAssert lua("memory.get('requests')[1].buildingId")=="requested_store_1"
doAssert lua("builderTarget.x")=="12.5"
discard lua("settlement.work=function(id,target) builderCalls=builderCalls+1; local v=settlement.get(); v.buildings[id]={purpose='storage shed',state='complete',entrance={x=12,y=64,z=10}}; memory.set('settlement',v); return true end; settlement.buildRoad=function() roadCalls=(roadCalls or 0)+1; return false,'need slabs for its road' end")
discard ask()
for _ in 0..<5: step(); discard lua("productionUpdate()")
doAssert lua("#memory.get('requests')")=="1"
doAssert lua("memory.get('requests')[1].status")=="blocked","construction reported done before its road"
doAssert lua("memory.get('requests')[1].phase")=="connecting road"
discard lua("settlement.buildRoad=function() roadCalls=roadCalls+1; return true end")
discard ask()
for _ in 0..<5: step(); discard lua("productionUpdate()")
doAssert lua("memory.get('requests')[1].status")=="done"
doAssert lua("builderCalls")=="2","retry did not continue the same building exactly once"
doAssert lua("roadCalls")=="2"
doAssert lua("local r=memory.get('requests')[1]; return r.error==nil and r.notice==nil and r.retryAt==nil and r.blockedAt==nil")=="true","completed work retained a stale blocked message"
discard lua("""
nearBuilding=true; loaded=false
inspectBlock=function() if not nearBuilding then return nil,'outside observation range' end; return {block=loaded and 'chest' or 'air'} end
preparedChests=0; chestBatches=0; productionCraftItem=craftItem
countItem=function(pattern) if pattern=='^oak_sign$' then return 2 elseif pattern=='^chest$' then return preparedChests end; return loaded and pattern=='^spruce_planks$' and 16 or 0 end
craftItem=function(item,wanted) assert(item=='chest' and wanted==2); preparedChests=wanted; chestBatches=chestBatches+1; return true end
storage.fetch=function() nearBuilding=false; loaded=true; return true end
goTo=function() nearBuilding=true; return true end
labelStorage=function(_,chest) assert(chest and (chest.x==11 or chest.x==13),'furnishing revisited unrelated chests'); return true end
jobs.checkpoint=function() end
local entry={id='remote_fixture',purpose='storage',plan={x0=10,x1=14,z0=10,z1=14,doorX=12,doorZ=10,floorY=63,planks='spruce_planks',log='spruce_log'},entrance={x=12,y=64,z=9},furniture={{x=11,y=64,z=11,item='chest',category='wood'},{x=13,y=64,z=11,item='chest',category='wood'}}}
local ok,reason=settlement.furnish(entry); assert(ok,reason)
assert(chestBatches==1,'prepared each chest separately')
craftItem=productionCraftItem
countItem=function() return 0 end
findCraftingTable=function() return {x=11,y=64,z=11} end
memory.set('settlement',{schema=1,buildings={remote_fixture={footprint={x0=10,x1=14,z0=10,z1=14},entrance={x=12,y=64,z=9}}},roads={}})
goTo=function() return false end
craftCalls=0; craft=function() craftCalls=craftCalls+1 end
waitUntil=function() return false end
assert(not craftItem('chest',1)); assert(craftCalls==1,'craft retried after a failed station approach')
""")
echo "Storage dispatch/retry, remote furnishing return and unreachable workstation checks passed."
policy.shutdown()
