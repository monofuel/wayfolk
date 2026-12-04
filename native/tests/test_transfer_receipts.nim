import
  std/[json, os, strutils],
  bridge, policy

const Policy = staticRead("../lua/policy.lua")

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)

let
  root=getTempDir()/("wayfolk-transfer-receipts-" & $getCurrentProcessId())
  luaDir=root/"lua"
  memoryDir=root/"memory"
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

createDir(luaDir); createDir(memoryDir)
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
for operation in ["load","fuel","collect","store","request_delivery","confirmed_collect","confirmed_store","not_applied","ambiguous",
    "charcoal_load","charcoal_fuel","charcoal_collect","confirmed_charcoal_collect","failed_confirmation"]:
  let
    charcoal="charcoal" in operation
    normalized=operation.replace("charcoal_","")
    collect=normalized in ["collect","confirmed_collect","ambiguous","failed_confirmation"]
    store=operation in ["store","confirmed_store"]
    handler=if charcoal:"charcoal" elif operation=="request_delivery":"request_delivery" else:"metal"
    op=if collect:"collect" elif store:"store" elif operation=="not_applied":"load" else:normalized
    item=if op=="load":(if charcoal:"oak_log" else:"raw_iron")
      elif op=="fuel":(if charcoal:"stick" else:"coal")
      elif handler=="request_delivery":"torch" else:(if charcoal:"charcoal" else:"iron_ingot")
    count=if handler=="request_delivery":8 elif store:2 elif op=="fuel":1 else:3
    beforeHave=if handler=="request_delivery":12 elif op=="fuel":1 elif op=="load":3 else:2
    currentHave=if operation=="ambiguous":10 elif operation=="not_applied":beforeHave
      elif collect:beforeHave+count else:beforeHave-count
    direction=if collect:"withdraw" else:"deposit"
    itemId=if item=="raw_iron":1 elif item=="coal":2 elif item=="iron_ingot":3 elif item=="torch":4
      elif item=="oak_log":5 elif item=="charcoal":6 else:7
    batchKey=if charcoal:"charcoal_batch" else:"metal_batch"
  let batch= %*{"input":if charcoal:"oak_log" else:"raw_iron","output":"iron_ingot","remaining":4,"collected":2,"inputRemaining":3,"fuelRemaining":1,"requestId":7,
    "fuel":if charcoal:"stick" else:"coal"}
  let receipt= %*{"schema":1,"handler":handler,"target":{"x":6,"y":71,"z":4},"item":item,
    "direction":direction,"count":count,"beforeHave":beforeHave,
    "payload":{"operation":op,"remaining":4,"collected":2,"inputRemaining":3,"fuelRemaining":1,"delivered":4,"id":7}}
  if normalized=="confirmed_collect":
    receipt["confirmed"]= %3
    batch["remaining"]= %1
    if not charcoal: batch["collected"]= %5
  elif operation=="confirmed_store":
    receipt["confirmed"]= %2
    batch["collected"]= %0
  let document= %*{"mode":"idle","job":"homestead","__transfer":receipt,
    "requests":[{"id":7,"kind":if handler=="request_delivery":"torches" else:"smelt_iron","sender":"monofuel","status":"working","count":16,
      "delivered":if operation=="confirmed_store":6 else:4}],
    "__job":{"schema":1,"kind":"request","payload":{"id":7},"plan":{},"progress":{},"temporary":{},"excavations":{},"pending":{"kind":"container transfer"}}}
  document[batchKey]=batch
  writeFile(memoryDir/"Probe.json",$document)
  for slot in 0..<InventorySize:
    world.write(folkSlot(0)+FolkInventory+slot*8,0'i32)
    world.write(folkSlot(0)+FolkInventory+slot*8+4,0'i32)
  world.write(folkSlot(0)+FolkInventory,itemId.int32)
  world.write(folkSlot(0)+FolkInventory+4,currentHave.int32)
  policy.start(luaDir)
  policy.setNames(1,"minecraft:air\nminecraft:raw_iron\nminecraft:coal\nminecraft:iron_ingot\nminecraft:torch\nminecraft:oak_log\nminecraft:charcoal\nminecraft:stick")
  policy.addFolk("Probe",7)
  let fixture=Policy & "\n" & """
inspectBlock=function() return {ok=true,block='furnace',containerSlots=3,items={}} end
local resolve=jobs.resolveTransfer
jobs.resolveTransfer=function()
  memory.set('recovery_checks',(memory.get('recovery_checks') or 0)+1)
  return resolve()
end
local function fixtureResume()
  memory.set('resumed',true)
  while true do jobs.checkpoint({phase='resumed'}); waitTicks(20) end
end
smeltSuppliedMetals=fixtureResume
makeTorches=fixtureResume
finishCharcoal=fixtureResume
""" & (if operation=="failed_confirmation":"""
savedConfirm=jobs.transfers.metal
jobs.transfers.metal=function(receipt,moved)
  savedConfirm(receipt,moved)
  error('fixture confirmation failure')
end
""" else:"")
  doAssert policy.setPolicy("Probe",fixture)==""
  for tick in 1'i64..(if operation in ["ambiguous","failed_confirmation"]:500 else:3):
    world.write(HeaderTick,tick); policy.tick(world,actions)
  if operation=="ambiguous":
    doAssert evalLua("Probe","memory.get('resumed')")=="nil"
    doAssert evalLua("Probe","memory.get('__transfer')~=nil")=="true"
    doAssert evalLua("Probe","memory.get('metal_batch').remaining")=="4"
    doAssert evalLua("Probe","memory.get('recovery_checks')")=="1"
    var candidate=newJObject()
    for file in ["lib.lua","skills.lua","build.lua","policy.lua"]:
      candidate[file]= %readFile(luaDir/file)
    candidate["build.lua"]= %(readFile(luaDir/"build.lua") & "\njobs.transfers.metal=nil\n")
    var rejected=false
    try:
      policy.prepareLua($candidate)
      while not policy.stageLua(): discard
    except ValueError: rejected=true
    doAssert rejected,"reload discarded a pending transfer handler"
    policy.cancelLua()
    doAssert evalLua("Probe","memory.get('__transfer')~=nil")=="true"
  else:
    if operation=="failed_confirmation":
      doAssert evalLua("Probe","memory.get('resumed')")=="nil"
      doAssert evalLua("Probe","memory.get('__transfer').confirmed")=="3"
      doAssert evalLua("Probe","memory.get('recovery_checks')")=="1"
      discard evalLua("Probe","jobs.transfers.metal=savedConfirm; local r=memory.get('__transfer'); r.retryAt=nil; memory.set('__transfer',r)")
      world.write(HeaderTick,501'i64); policy.tick(world,actions)
      doAssert evalLua("Probe","memory.get('recovery_checks')")=="2"
    doAssert evalLua("Probe","memory.get('resumed')")=="true",operation
    doAssert evalLua("Probe","memory.get('__transfer')==nil and memory.get('__job').pending==nil")=="true",operation
    let remaining=if collect:1 elif normalized=="load":7 else:4
    let collected=if collect and not charcoal:5 elif store:0 else:2
    let delivered=if store:6 elif handler=="request_delivery":12 else:4
    doAssert evalLua("Probe","memory.get('" & batchKey & "').remaining") == $remaining,operation
    doAssert evalLua("Probe","memory.get('" & batchKey & "').collected") == $collected,operation
    doAssert evalLua("Probe","memory.get('requests')[1].delivered") == $delivered,operation
    doAssert evalLua("Probe","memory.get('" & batchKey & "').fuelRemaining") == (if normalized=="fuel":"0" else:"1"),operation
    doAssert evalLua("Probe","memory.get('" & batchKey & "').inputRemaining") == (if normalized=="load":"0" else:"3"),operation
  policy.shutdown()
  while policy.pendingWrites()>0: discard policy.takeWrite()
removeDir(root)
