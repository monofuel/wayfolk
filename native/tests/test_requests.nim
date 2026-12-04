import
  std/[json, strutils],
  bridge, policy, fixture_action

const
  Library = staticRead("../lua/lib.lua")
  Skills = staticRead("../lua/skills.lua")
  Build = staticRead("../lua/build.lua")
  Policy = staticRead("../lua/policy.lua")

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the fake snapshot without a Minecraft process.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)

proc check(code, expected: string) =
  ## Inspect observable memory through the protected Lua interface.
  let actual = evalLua("Probe", code)
  doAssert actual == expected, code & " => " & actual

world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 64.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start("")
addFolk("Probe", 7)
step()
heard(42, "monofuel", "please make 16 torches")
step()
check("#memory.get('pending_chats')", "1")
let key = evalLua("Probe", "memory.get('pending_chats')[1].key")

prepareLua($( %*{"lib.lua": Library, "skills.lua": Skills, "build.lua": Build, "policy.lua": Policy}))
while not stageLua(): discard
requestCheckpoint()
step()
doAssert checkpointsReady()
commitLua()
step()
check("#memory.get('pending_chats')", "1")
check("memory.get('chat_sequence')", "1")
check("memory.get('pending_chats')[1].key", key)
discard evalLua("Probe", "log=function() reported=(reported or 0)+1 end; say=function(message) failureAcks=(failureAcks or 0)+1; failureAck=message end")
deliverFixtureAction(FixtureAction(folk: "Probe", key: key, error: "fixture model failure"))
step()
deliverFixtureAction(FixtureAction(folk: "Probe", key: key, error: "fixture duplicate failure"))
step()
check("#memory.get('pending_chats')", "1")
check("reported", "1")
check("failureAcks", "nil")
discard evalLua("Probe", "update=function() end")
discard evalLua("Probe", "memory.set('road_surface_plan',{key='road_surface:1',id='fixture',options={boardwalk='wood',dirt_path='soil'}})")
deliverFixtureAction(FixtureAction(folk: "Probe", key: "road_surface:stale", choice: "boardwalk"))
step()
check("memory.get('road_surface_plan').choice", "nil")
deliverFixtureAction(FixtureAction(folk: "Probe", key: "road_surface:1", choice: "dirt_path"))
step()
check("memory.get('road_surface_plan').choice", "dirt_path")
discard evalLua("Probe", "memory.set('road_surface_plan',{key='road_surface:2',id='fixture',options={boardwalk='wood'}})")
deliverFixtureAction(FixtureAction(folk: "Probe", key: "road_surface:2", choice: "dirt_path"))
step()
check("memory.get('road_surface_plan').error", "road surface model request failed")
deliverFixtureAction(FixtureAction(folk: "Probe", key: key, choice: "craft_torches"))
step()
check("#memory.get('requests')", "1")
check("memory.get('requests')[1].count", "16")
check("memory.get('requests')[1].status", "queued")

requestCheckpoint()
step()
let snapshot = policy.exportState()
policy.shutdown()

policy.start("")
addFolk("Probe",7)
step()
discard evalLua("Probe","""
memory.set('job','homestead')
memory.set('storage_labeled',true); memory.set('storage_label_style','wall')
memory.set('drop_off',{state='complete'})
memory.set('charcoal_batch',{remaining=4,fuelRemaining=8})
inspectInventory=function() return {ok=true,items={}} end
tools.upkeepNeeds=function() return {},"fixture tool stock satisfied" end
setupStorage=function() return true end
storage.stock=function(category,pattern)
  if pattern=='_log$' then return 64 end
  if pattern=='_planks$' or pattern=='^torch$' then return 32 end
  return 8
end
storage.smeltableStock=function() return 0 end
storage.inboxState=function() return {known=0,unknown=0} end
bestTool=function() return {} end
settlement.get=function() return {buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}} end
settlement.summary=function() return 'completed fixture buildings' end
settlement.pendingRoad=function() end; settlement.pendingLighting=function() end
decide=function(key,instructions,options,state)
  assert(options.finish_charcoal and not options.torches and not options.wait)
  on_decision(key,'finish_charcoal')
  return true
end
finishCharcoal=function() memory.set('charcoal_batch',nil); return true end
storage.put=function(category,pattern)
  assert(category=='metals' and pattern=='^charcoal$')
  memory.set('finished_furnace',true)
  return true
end
""")
for _ in 0..60:
  step()
  if evalLua("Probe","memory.get('finished_furnace')")=="true": break
check("memory.get('finished_furnace')","true")
policy.shutdown()
policy.importState(snapshot)
while not restoreStep(): discard
check("#memory.get('requests')", "1")
check("memory.get('requests')[1].status", "queued")
discard evalLua("Probe", "update=function() end")
heard(42, "monofuel", "please make 16 torches")
step()
let second = evalLua("Probe", "memory.get('pending_chats')[1].key")
doAssert second != key
deliverFixtureAction(FixtureAction(folk: "Probe", key: second, choice: "craft_torches"))
step()
check("#memory.get('requests')", "2")
discard evalLua("Probe", "local r=memory.get('requests'); r[1].status='done'; r[1].delivered=16; memory.set('requests',r)")
heard(42,"monofuel","make another 4 torches")
step()
let third=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:third,choice:"craft_torches"))
step()
check("#memory.get('requests')","3")
check("memory.get('requests')[1].status..':'..memory.get('requests')[1].delivered","done:16")
discard evalLua("Probe","local r=memory.get('requests'); for i=4,8 do r[i]={id=100+i,kind='torches',status='queued',count=1} end memory.set('requests',r)")
heard(42,"monofuel","make another 5 torches")
step()
let fourth=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:fourth,choice:"craft_torches"))
step()
check("#memory.get('requests')","8")
check("memory.get('requests')[1].id..':'..memory.get('requests')[7].id..':'..memory.get('requests')[8].count","2:108:5")
discard evalLua("Probe","""
local failed={}
for i=1,16 do failed[i]={key='failed:'..i,sender='monofuel',text='old request '..i,suspended=true} end
memory.set('pending_chats',failed)
decide=function() return true end
log=function(message) archived=message end
say=function(message) failureAck=message end
""")
heard(42,"monofuel","What are you doing?")
step()
check("#memory.get('pending_chats')","16")
check("memory.get('pending_chats')[1].text","What are you doing?")
check("archived:find('failed:1',1,true)~=nil and archived:find('old request 1',1,true)~=nil","true")
let afterOutage=evalLua("Probe","memory.get('pending_chats')[1].key")
for _ in 0..<3:
  deliverFixtureAction(FixtureAction(folk:"Probe",key:afterOutage,error:"fixture unavailable"))
  step()
check("memory.get('pending_chats')[1].validationError","nil")
check("memory.get('pending_chats')[1].providerFailures","3")
check("memory.get('pending_chats')[1].suspended","true")
check("failureAck:find('reasoning service',1,true)~=nil and failureAck:find('message is saved',1,true)~=nil and failureAck:find('valid task',1,true)==nil","true")
heard(42,"monofuel","How is the farm?")
step()
check("memory.get('pending_chats')[1].text","How is the farm?")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
check("local previous=storage.chests; storage.chests=function() error('unnecessary storage visit') end; local ok=storage.fetch('wood','_planks$',0) and storage.put('wood','_planks$',0) and storage.transfer({},'spruce_log','withdraw',0)==0; storage.chests=previous; return ok", "true")
discard evalLua("Probe", """
memory.set("job", "homestead")
memory.set("house", {wood="spruce"})
inspectInventory=function() return {ok=true,items={}} end
tools.upkeepNeeds=function() return {},"fixture tool stock satisfied" end
setupStorage=function() return true end
storage.stock=function(category, pattern)
  if pattern == "_log$" then return 64 end
  if pattern == "_planks$" or pattern == "^torch$" then return 32 end
  if pattern == "^coal$" then return 8 end
  return 0
end
bestTool=function() return {} end
settlement.get=function() return {buildings={workshop={state="complete"},storage_shed={state="complete"}}} end
memory.set("drop_off", {state="complete"})
settlement.summary=function() return "completed fixture buildings" end
decide=function(key, instructions, options, state)
  error('a sole available chore must not invoke the model')
end
labelStorage=function()
  memory.set("storage_labeled", true)
  memory.set("storage_label_style", "wall")
  labelsCompleted=(labelsCompleted or 0)+1
  return true
end
""")
step()
check("memory.get('homestead_plan').choice", "labels")
check("labelsCompleted", "1")
for _ in 0 .. 650: step()
check("memory.get('homestead_plan').choice", "wait")
check("labelsCompleted", "1")
discard evalLua("Probe", """
memory.set("storage_labeled",nil)
memory.set("homestead_plan",nil)
say=function() error("background failure reached player chat") end
labelStorage=function() return false,"fixture label blocker" end
log=function(message) if message:find("homestead chore blocked",1,true) then quietFailures=(quietFailures or 0)+1 end end
""")
for _ in 0 .. 650: step()
check("quietFailures", "1")
check("memory.get('homestead_status')", "fixture label blocker")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
discard evalLua("Probe", """
memory.set("job", "homestead")
inspectInventory=function() return {ok=true,items={}} end
tools.upkeepNeeds=function() return {},"fixture tool stock satisfied" end
setupStorage=function() return true end
storage.stock=function(category,pattern)
  if pattern=="_log$" then return 64 end
  if pattern=="_planks$" or pattern=="^torch$" then return 32 end
  if pattern=="^coal$" then return 8 end
  return 0
end
settlement.get=function() return {buildings={workshop={state="complete"},storage_shed={state="complete"}}} end
settlement.summary=function() return "completed fixture buildings" end
bestTool=function() return nil end
memory.set("drop_off", {state="complete"})
ensureTool=function() return false,"fixture tool materials missing" end
labelStorage=function() return false,"fixture sign materials missing" end
decide=function(key,instructions,options,state)
  planningCalls=(planningCalls or 0)+1
  offeredWait=options.wait~=nil
  on_decision(key,options.labels and "labels" or options.tools and "tools" or "wait")
  return true
end
""")
for _ in 0 .. 1900: step()
check("memory.get('homestead_blocked').labels.choice", "labels")
check("memory.get('homestead_blocked').tools.choice", "tools")
check("memory.get('homestead_plan').choice", "wait")
check("planningCalls", "1")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
discard evalLua("Probe", """
memory.set("job","homestead")
memory.set("house",{wood="spruce"})
inspectInventory=function() return {ok=true,items={}} end
tools.upkeepNeeds=function() return {},"fixture tool stock satisfied" end
memory.set("storage_labeled",true)
memory.set("storage_label_style","wall")
inventory={{slot=0,item="dirt",count=8}}
setupStorage=function() return true end
storage.stock=function(category,pattern)
  if pattern=="_log$" then return 64 end
  if pattern=="_planks$" or pattern=="^torch$" then return 32 end
  return 0
end
bestTool=function() return {} end
settlement.get=function() return {buildings={workshop={state="shell"},storage_shed={state="complete"}},roads={}} end
settlement.summary=function() return "workshop needs a furnace" end
decide=function(key,instructions,options,state)
  assert(options.stone and not options.wait,"missing furnace materials did not offer gathering")
  on_decision(key,"stone")
  return true
end
gatherCobblestone=function(count)
  assert(count==8,"incorrect furnace supply target")
  inventory[#inventory+1]={slot=1,item="cobblestone",count=count}
  return true
end
storage.put=function(category,pattern)
  assert(category=="stone" and pattern=="^cobblestone$")
  memory.set("cobble_stored",countItem(pattern))
  table.remove(inventory)
  return true
end
""")
step()
check("memory.get('cobble_stored')", "8")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
discard evalLua("Probe", """
update=function() end
memory.set("job","homestead")
memory.set("homestead_status","cannot aim at mature wheat")
memory.set("base_facts","Eight wheat cells are planted; no mature crops at the last check.")
reply=function(hint,message,includeStatus,requireObservation)
  lastHint,lastMessage,lastStatus,lastRead=hint,message,includeStatus,requireObservation
end
""")
heard(42,"monofuel","diggy diggy hole!")
step()
let jokeKey=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:jokeKey.replace("intent:","chat_route:"),choice:"chat"))
step()
check("lastMessage","diggy diggy hole!")
check("lastStatus","false")
check("lastHint:find('cannot aim',1,true)==nil and lastHint:find('wheat',1,true)==nil","true")
check("memory.get('job')","homestead")
heard(42,"monofuel","how is the wheat farm doing?")
step()
let statusKey=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:statusKey,choice:"retired_intent"))
step()
check("#memory.get('pending_chats')","1")
check("memory.get('job')","homestead")
deliverFixtureAction(FixtureAction(folk:"Probe",key:statusKey.replace("intent:","chat_route:"),choice:"status"))
step()
check("lastMessage","how is the wheat farm doing?")
check("lastStatus","false")
check("lastHint:find('inspect_storage',1,true)~=nil and lastHint:find('inspect_farm',1,true)~=nil and lastHint:find('Eight wheat cells',1,true)==nil and lastHint:find('cannot aim',1,true)==nil","true")
check("lastRead","true")
check("memory.get('job')","homestead")
heard(42,"monofuel","please find some sugar cane")
step()
let gapKey=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:gapKey.replace("intent:","chat_route:"),choice:"task"))
step()
check("memory.get('pending_chats')[1].stage","action")
deliverFixtureAction(FixtureAction(folk:"Probe",key:gapKey.replace("intent:","chat_route:"),choice:"chat"))
step()
check("#memory.get('pending_chats')","1")
check("#(memory.get('capability_requests') or {})","0")
requestCheckpoint()
step()
let routeSnapshot=policy.exportState()
policy.shutdown()
policy.importState(routeSnapshot)
while not restoreStep(): discard
check("memory.get('pending_chats')[1].stage","action")
discard evalLua("Probe","update=function() end; say=function(message) lastSaid=message end")
deliverFixtureAction(FixtureAction(folk:"Probe",key:gapKey,choice:"unsupported_request"))
step()
check("#memory.get('capability_requests')","1")
check("memory.get('capability_requests')[1].text","please find some sugar cane")
check("memory.get('job')","homestead")
check("#memory.get('pending_chats')","0")
heard(42,"monofuel","please find some sugar cane")
step()
let duplicateKey=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:duplicateKey,choice:"unsupported_request"))
step()
check("#memory.get('capability_requests')","1")
heard(42,"monofuel","hunting for sugar cane")
step()
let reportKey=evalLua("Probe","memory.get('pending_chats')[1].key")
discard evalLua("Probe","reply=function() end")
deliverFixtureAction(FixtureAction(folk:"Probe",key:reportKey.replace("intent:","chat_route:"),choice:"chat"))
step()
check("#memory.get('capability_requests')","1")
check("memory.get('job')","homestead")
discard evalLua("Probe","local gaps=memory.get('capability_requests'); gaps[#gaps+1]={sender='monofuel',text='would you kindly smelt the iron',status='missing'}; memory.set('capability_requests',gaps)")
heard(42,"monofuel","would you kindly smelt the iron")
step()
let ironKey=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:ironKey,choice:"smelt_iron"))
step()
check("memory.get('requests')[1].kind","smelt_iron")
check("memory.get('requests')[1].status","queued")
check("memory.get('requests')[1].delivered","0")
check("memory.get('capability_requests')[2].status","queued")
requestCheckpoint()
step()
let ironSnapshot=policy.exportState()
policy.shutdown()
policy.importState(ironSnapshot)
while not restoreStep(): discard
check("memory.get('requests')[1].kind","smelt_iron")
check("memory.get('requests')[1].status","queued")
check("memory.get('capability_requests')[2].requestId==memory.get('requests')[1].id","true")
discard evalLua("Probe","productionUpdate=update; update=function() end; local g=memory.get('capability_requests'); g[#g+1]={sender='monofuel',text='would you kindly make me an iron pickaxe?',status='missing'}; memory.set('capability_requests',g)")
heard(42,"monofuel","would you kindly make me an iron pickaxe?")
step()
let pickaxeKey=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:pickaxeKey,choice:"craft_iron_pickaxe"))
step()
check("memory.get('requests')[2].kind","iron_pickaxe")
check("memory.get('requests')[2].count","1")
check("memory.get('capability_requests')[3].status","queued")
discard evalLua("Probe","jobs.start=function(kind,payload) selectedRequest=payload.id end; update=productionUpdate")
step()
check("selectedRequest==memory.get('requests')[2].id","true")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
discard evalLua("Probe", """
memory.set("furnace",{x=18,y=71,z=-11})
me.x,me.y,me.z=13.5,71,16.5
furnaceEvents={}
inspectBlock=function(x,y,z)
  if eyeDistance(x+0.5,y+0.5,z+0.5)>24 then furnaceEvents[#furnaceEvents+1]="far inspect"; return nil,"out of range" end
  furnaceEvents[#furnaceEvents+1]="inspect"
  return {block=furnaceBlock}
end
approachContainer=function(x,y,z)
  furnaceEvents[#furnaceEvents+1]="approach"
  if not furnaceReachable then return false end
  me.x,me.y,me.z=x+1.5,y,z+0.5
  return true
end
furnaceBlock,furnaceReachable="furnace",true
furnaceCase=function(x,z)
  me.x,me.y,me.z=x,71,z
  furnaceEvents={}
  local found,reason=ensureFurnace(nil)
  return table.concat(furnaceEvents,",").."|"..tostring(found~=nil).."|"..tostring(reason)
end
""")
check("furnaceCase(13.5,16.5)", "approach,inspect|true|nil")
check("furnaceCase(19.5,-10.5)", "inspect|true|nil")
discard evalLua("Probe", "furnaceBlock='air'")
check("furnaceCase(13.5,16.5)", "approach,inspect|false|remembered furnace is missing or unavailable")
discard evalLua("Probe", "furnaceReachable=false")
check("furnaceCase(13.5,16.5)", "approach,far inspect|false|cannot reach the remembered furnace")
policy.shutdown()
