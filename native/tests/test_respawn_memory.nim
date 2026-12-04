import
  std/[json, os],
  bridge, policy

proc main() =
  ## Retain a despawned bot while its durable writes are still in flight.
  let root=getTempDir()/("wayfolk-respawn-memory-" & $getCurrentProcessId())
  defer: removeDir(root)
  var
    worldBytes=newSeq[byte](WorldBufferSize)
    actionBytes=newSeq[byte](ActionBufferSize)
  let
    world=cast[Buffer](worldBytes[0].addr)
    actions=cast[Buffer](actionBytes[0].addr)
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkPosY,64.0)
  policy.start(root/"lua")
  addFolk("Probe",7,"Alder")
  policy.tick(world,actions)
  let result=evalLua("Probe","memory.set('marker','latest'); memory.set('requests',{{id=313,status='blocked',retryAt=999999,kind='craft'}}); return 'ok'")
  doAssert result=="ok",result
  removeFolk("Probe")
  doAssert pendingWrites()>0
  while pendingWrites()>0: discard takeWrite()
  addFolk("Probe",8,"Alder")
  world.write(folkSlot(0)+FolkEntityId,8'i32)
  policy.tick(world,actions)
  let restored=evalLua("Probe","memory.get('marker')")
  doAssert restored == "latest",restored
  doAssert evalLua("Probe","memory.get('requests')[1].id") == "313"
  removeFolk("Probe")
  requestCheckpoint()
  doAssert checkpointsReady()
  let snapshot=exportState()
  doAssert snapshot["writes"].len > 0 and snapshot["writes"][0].kind == JString
  let pending = parseJson(snapshot["writes"][0].getStr)
  policy.shutdown()
  policy.importState(snapshot)
  while not restoreStep(): discard
  doAssert parseJson(takeWrite()) == pending
  addFolk("Probe",9,"Alder")
  world.write(folkSlot(0)+FolkEntityId,9'i32)
  policy.tick(world,actions)
  doAssert evalLua("Probe","memory.get('marker')") == "latest"
  doAssert evalLua("Probe","memory.get('display_name')") == "Alder"
  policy.shutdown()

when isMainModule: main()
