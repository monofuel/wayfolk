## Check matching and saved order at the actual Lua label boundary.

import
  lua53,
  storage_skills/lua_labels

proc main() =
  ## Retain a newer label even when an earlier in-flight attempt returns.
  let vm = newstate()
  defer: vm.close()
  vm.openSandbox()
  vm.registerChestLabels()
  let result = vm.eval("""
  local first={x=1,y=64,z=3,category='food',storageId='original'}
  local other={x=2,y=64,z=3,category='wood',storageId='other'}
  local replacement={x=1,y=64,z=3,category='food',storageId='replacement'}
  local queue={}
  assert(nativeQueueChestLabel(queue,first,'food','blocked',40))
  assert(nativeQueueChestLabel(queue,other,'wood','blocked',40))
  local key=nativeChestLabelKey(first)
  local earlier=queue[key]
  assert(earlier.tick==40 and earlier.storageId=='original')
  assert(nativeChestLabelTargetState(first,{block='chest',storageId='replacement'})=='labelTargetReplaced')
  assert(nativeChestLabelTargetState(first,{block='air'})=='labelTargetMissing')
  assert(not nativeFinishChestLabel(queue,replacement,earlier))
  assert(nativeQueueChestLabel(queue,first,'food','still blocked',41,earlier,true))
  assert(not nativeQueueChestLabel(queue,first,'food','stale failure',42,earlier,true))
  assert(not nativeFinishChestLabel(queue,first,earlier) and queue[key].tick==41)
  assert(nativeFinishChestLabel(queue,first,queue[key]) and queue[key]==nil)
  assert(queue[nativeChestLabelKey(other)].storageId=='other')
  local legacy={x=1,y=64,z=3,category='food',reason='blocked'}
  queue[key]=legacy
  assert(nativeFinishChestLabel(queue,first,legacy) and queue[key]==nil)
  assert(nativeStorageLabelsDue(queue,true,'wall'))
  assert(not nativeStorageLabelsDue({},true,'wall') and nativeStorageLabelsDue({},true,'floor'))

  first.item='chest'
  other.item='chest'
  local buildings={home={furniture={first,other,{x=5,y=64,z=5,item='furnace',category='food'}}}}
  assert(nativeQueueChestLabel(queue,replacement,'food','new work',50))
  local targets=nativeStorageLabelTargets(buildings,queue,nil,{'wood','food'})
  assert(#targets==2 and targets[1].storageId=='other' and targets[2].storageId=='replacement')
  local exact=nativeStorageLabelTargets(buildings,queue,first,{'wood','food'})
  assert(#exact==1 and exact[1].storageId=='original')
  return 'passed'
  """)
  doAssert result == "passed", result

main()
