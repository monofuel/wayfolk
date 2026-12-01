import
  std/[json, os],
  bridge, policy

const Policy = staticRead("../lua/policy.lua")

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)

let
  root=getTempDir()/("wayfolk-restart-request-" & $getCurrentProcessId())
  luaDir=root/"lua"
  memoryDir=root/"memory"
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

createDir(luaDir)
createDir(memoryDir)
writeFile(memoryDir/"Probe.json", $(%*{
  "mode":"idle","job":"homestead",
  "requests":[{"id":7,"kind":"smelt_iron","sender":"monofuel","status":"working","count":16,"delivered":4}],
  "metal_batch":{"input":"raw_iron","output":"iron_ingot","remaining":4,"collected":2,"fuelRemaining":1,"requestId":7},
  "__job":{"schema":1,"kind":"request","payload":{"id":7},"plan":{"id":7},"progress":{"phase":"smelting"},"temporary":{},"excavations":{}},
  "background_job":{"schema":1,"kind":"homestead","plan":{},"progress":{"phase":"planning"},"temporary":{},"excavations":{}}
}))
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
for restart in 1..3:
  policy.start(luaDir)
  policy.addFolk("Probe",7)
  doAssert policy.setPolicy("Probe",Policy & "\n" & """
smeltSuppliedMetals=function(output,requestId)
  assert(output=='iron_ingot' and requestId==7)
  local r=memory.get('requests')[1]
  local batch=memory.get('metal_batch')
  assert(r.delivered==4 and batch.remaining==4 and batch.collected==2 and batch.fuelRemaining==1)
  memory.set('resumed',(memory.get('resumed') or 0)+1)
  while true do jobs.checkpoint({phase='resumed iron request'}); waitTicks(20) end
end
""")==""
  for tick in 1'i64..10:
    world.write(HeaderTick,tick)
    policy.tick(world,actions)
  var logs=""
  while policy.pendingLogs()>0: logs.add policy.takeLog() & "\n"
  doAssert evalLua("Probe","memory.get('resumed')") == $restart,
    "restart " & $restart & ": " & evalLua("Probe","memory.get('resumed')") & "\n" & logs
  doAssert evalLua("Probe","memory.get('__job').kind")=="request"
  doAssert evalLua("Probe","memory.get('requests')[1].count")=="nil"
  doAssert evalLua("Probe","memory.get('background_job').kind")=="homestead"
  policy.shutdown()
  while policy.pendingWrites()>0:
    let write=parseJson(policy.takeWrite())
    writeFile(write["path"].getStr,write["contents"].getStr)
removeDir(root)
