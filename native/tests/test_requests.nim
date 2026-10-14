import
  std/json,
  bridge, policy, decide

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
discard evalLua("Probe", "say=function() reported=(reported or 0)+1 end")
deliverDecision(decide.Decision(folk: "Probe", key: key, error: "fixture model failure"))
step()
deliverDecision(decide.Decision(folk: "Probe", key: key, error: "fixture duplicate failure"))
step()
check("#memory.get('pending_chats')", "1")
check("reported", "1")
discard evalLua("Probe", "update=function() end")
discard evalLua("Probe", "memory.set('road_surface_plan',{key='road_surface:1',id='fixture',options={boardwalk='wood',dirt_path='soil'}})")
deliverDecision(decide.Decision(folk: "Probe", key: "road_surface:stale", choice: "boardwalk"))
step()
check("memory.get('road_surface_plan').choice", "nil")
deliverDecision(decide.Decision(folk: "Probe", key: "road_surface:1", choice: "dirt_path"))
step()
check("memory.get('road_surface_plan').choice", "dirt_path")
discard evalLua("Probe", "memory.set('road_surface_plan',{key='road_surface:2',id='fixture',options={boardwalk='wood'}})")
deliverDecision(decide.Decision(folk: "Probe", key: "road_surface:2", choice: "dirt_path"))
step()
check("memory.get('road_surface_plan').error", "road surface model request failed")
deliverDecision(decide.Decision(folk: "Probe", key: key, choice: "craft_torches"))
step()
check("#memory.get('requests')", "1")
check("memory.get('requests')[1].count", "16")
check("memory.get('requests')[1].status", "queued")

requestCheckpoint()
step()
let snapshot = policy.exportState()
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
deliverDecision(decide.Decision(folk: "Probe", key: second, choice: "craft_torches"))
step()
check("#memory.get('requests')", "2")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
check("local previous=storage.chests; storage.chests=function() error('unnecessary storage visit') end; local ok=storage.fetch('wood','_planks$',0) and storage.put('wood','_planks$',0) and storage.transfer({},'spruce_log','withdraw',0)==0; storage.chests=previous; return ok", "true")
discard evalLua("Probe", """
memory.set("job", "homestead")
memory.set("house", {wood="spruce"})
setupStorage=function() return true end
storage.stock=function(category, pattern)
  if pattern == "_log$" then return 64 end
  if pattern == "_planks$" or pattern == "^torch$" then return 32 end
  return 0
end
bestTool=function() return {} end
settlement.get=function() return {buildings={workshop={state="complete"},storage_shed={state="complete"}}} end
memory.set("drop_off", {state="complete"})
settlement.summary=function() return "completed fixture buildings" end
decide=function(key, instructions, options, state)
  offeredWait=options.wait ~= nil
  offeredLabels=options.labels ~= nil
  on_decision(key, options.labels and "labels" or "wait")
  return true
end
labelStorage=function()
  memory.set("storage_labeled", true)
  labelsCompleted=(labelsCompleted or 0)+1
  return true
end
""")
step()
check("offeredWait", "false")
check("offeredLabels", "true")
check("labelsCompleted", "1")
for _ in 0 .. 650: step()
check("offeredWait", "true")
check("offeredLabels", "false")
check("labelsCompleted", "1")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
discard evalLua("Probe", """
memory.set("job", "homestead")
setupStorage=function() return true end
storage.stock=function(category,pattern)
  if pattern=="_log$" then return 64 end
  if pattern=="_planks$" or pattern=="^torch$" then return 32 end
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
check("offeredWait", "true")
check("planningCalls", "3")
policy.shutdown()

policy.start("")
addFolk("Probe", 7)
step()
discard evalLua("Probe", """
memory.set("job","homestead")
memory.set("house",{wood="spruce"})
memory.set("storage_labeled",true)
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
