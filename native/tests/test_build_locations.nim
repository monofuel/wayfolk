import
  std/[strutils],
  bridge, policy, fixture_action

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Deliver one normal world/event tick without executing physical fixture work.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)

proc lua(code:string):string =
  ## Fail on fixture errors rather than treating missing state as acceptance.
  result=policy.evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result

proc request(text,choice:string,moveAfterCapture=false, arguments = """{"name":"","items":[]}""") =
  ## Exercise ordinary chat, routing and the production request dispatcher.
  policy.heard(42,"monofuel",text,"42608fe9-04b1-4a05-a918-dcf0f792ae1a")
  step()
  let key=lua("memory.get('pending_chats')[1].key")
  discard lua("capturedTarget=memory.get('pending_chats')[1].target")
  if moveAfterCapture:
    world.write(playerSlot(0)+PlayerLookX,15'i32)
    world.write(playerSlot(0)+PlayerLookStorageHi,0x123456789abc4000'u64)
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
  step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:choice,payload:fixtureArguments(arguments)))
  step()

proc main() =
  ## Verify explicit offline coordinates, captured HERE and invalid-target safety.
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkPosY,71.0)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  setNames(1,"minecraft:air\nminecraft:chest")
  setNames(0,"minecraft:air\nminecraft:chest")
  policy.start("")
  policy.addFolk("Probe",7)
  step()
  discard lua("update=function() end; say=function(message) if message~='' then said=message end end")
  request("[Mayor delegated test] Build a house at -12.5, 71, -8.5","build_house")
  doAssert lua("local r=memory.get('requests')[1]; return r.status=='queued' and r.target.x==-12.5 and r.target.y==71 and r.target.z==-8.5 and r.locationSource=='explicit coordinates'")=="true"
  requestCheckpoint()
  step()
  let snapshot=policy.exportState()
  policy.shutdown()
  policy.importState(snapshot)
  while not policy.restoreStep(): discard
  doAssert lua("local r=memory.get('requests')[1]; return r.target.x==-12.5 and r.source.text:find('Mayor delegated test',1,true)~=nil")=="true"
  discard lua("update=function() end; say=function(message) if message~='' then said=message end end")
  request("Build a storage building here","build_storage")
  doAssert lua("#memory.get('requests')")=="1","offline HERE invented a speaker position"
  doAssert "location" in lua("said")
  world.write(HeaderPlayerCount,1'i32)
  world.write(playerSlot(0)+PlayerEntityId,42'i32)
  world.write(playerSlot(0)+PlayerPosX,5.5)
  world.write(playerSlot(0)+PlayerPosY,71.0)
  world.write(playerSlot(0)+PlayerPosZ,5.5)
  request("Build a farm at 1 9999 2","build_farm")
  doAssert lua("#memory.get('requests')")=="1","invalid coordinates fell back to the speaker position"
  doAssert "bounds" in lua("said")
  request("Build a farm here","build_farm")
  doAssert lua("local r=memory.get('requests')[2]; return r.target.x==5.5 and r.target.z==5.5 and r.locationSource=='captured speaker position'")=="true"
  for i,form in ["at coordinates -32 72 10","at x=-42 y=72 z=10","near -52, 72, 10","on -62 72 10"]:
    request("Build a house " & form,"build_house")
    doAssert lua("local r=memory.get('requests')[" & $(i+3) & "]; return r.target.x==" & $(-32-i*10) & " and r.target.y==72 and r.locationSource=='explicit coordinates'")=="true",form
  request("Build a house near -70 72","build_house")
  doAssert lua("#memory.get('requests')")=="6","partial explicit coordinates fell back to the live speaker"
  request("Please craft two chests for the farm and put them in shared storage", "craft_items",
    arguments = """{"items":[{"item":"chest","count":2}]}""")
  doAssert lua("local r=memory.get('requests')[7];return r.kind=='craft' and r.outputs[1].item=='chest' and r.outputs[1].count==2") ==
    "true", "the selected craft action did not keep the two-chest delivery"
  discard lua("local r=memory.get('requests'); table.remove(r); memory.set('requests',r)")
  request("Please make a cozy house here","build_house")
  doAssert lua("#memory.get('requests')")=="7","an ordinary construction paraphrase was rejected"
  doAssert lua("storage.categoryFromText('catalogue')==nil and storage.categoryFromText('for the farm')==nil and storage.categoryFromText('wood chest')=='wood'")=="true"
  world.write(playerSlot(0)+PlayerLookHit,1'u8)
  world.write(playerSlot(0)+PlayerLookBlock,1'i32)
  world.write(playerSlot(0)+PlayerLookX,8'i32)
  world.write(playerSlot(0)+PlayerLookY,71'i32)
  world.write(playerSlot(0)+PlayerLookZ,8'i32)
  world.write(playerSlot(0)+PlayerLookStorageHi,0x1122334455664788'u64)
  world.write(playerSlot(0)+PlayerLookStorageLo,0x8899aabbccddeeff'u64)
  discard lua("memory.set('__job',{kind='request',payload={id=1}})")
  request("Use this chest for wood","use_chest",true)
  doAssert lua("#((memory.get('storage') or {}).wood or {})")=="0","a retired action registered a chest"
  doAssert lua("memory.get('__job').payload.id")=="1","a retired action replaced the active building job"
  request("Is this food chest full?","designate_storage")
  doAssert lua("#((memory.get('storage') or {}).food or {})")=="0","a stock question silently authorized a chest"
  for text in ["Build me a house here","Build us a farm here","Make me a cozy cabin here"]:
    request(text,if "farm" in text:"build_farm" else:"build_house")
    doAssert lua("#(memory.get('pending_chats') or {})")=="0",text & " lost its ordinary build action"
  for form in ["at x: -32, y: 72, z: 10","at X -32 Y 72 Z 10","at Z=10 X=-32 Y=72"]:
    request("Build a house " & form,"build_house")
    doAssert lua("capturedTarget.x==-32 and capturedTarget.y==72 and capturedTarget.z==10")=="true",form
  policy.shutdown()

when isMainModule: main()
