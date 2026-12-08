local at={x=7,y=64,z=-9}
local retained={cell=at,prior={oak_planks=3},bench={item='crafting_table'}}
local staged={cell=at,pending={before=1}}
local placed={cell=at,position=at}

assert(nativePrepareRequestTable('craft',nil,false,false)=='tryObservedTable')
assert(nativePrepareRequestTable('mine_ore',nil,true,false)=='tryObservedTable')
assert(nativePrepareRequestTable('mine_ore',nil,true,false,true)=='requestTableReady')
assert(nativePrepareRequestTable('mine_ore',nil,true,false,false)=='requestTableUnavailable')
assert(nativePrepareRequestTable('craft',nil,true,false,false)=='prepareFieldTable')
assert(nativePrepareRequestTable('mine_ore',nil,true,true,false)=='prepareFieldTable')
assert(nativePrepareRequestTable('craft',retained,false,false)=='prepareFieldTable')
assert(nativePrepareRequestTable('craft',staged,true,false)=='prepareFieldTable')
assert(nativePrepareRequestTable('craft',placed,false,false)=='prepareFieldTable')
assert(nativePrepareRequestTable('craft',placed,true,false)=='retainedTableUnreachable')
assert(nativePrepareRequestTable('mine_ore',placed,true,false)=='requestTableUnavailable')
assert(nativePrepareRequestTable('mine_ore',placed,true,true)=='retainedTableUnreachable')

assert(nativeRequestTableRecoveryStep(nil,0)=='refreshTableSupplies')
assert(nativeRequestTableRecoveryStep(placed,0)=='refreshTableSupplies')
assert(nativeRequestTableRecoveryStep(nil,1)=='approachPreparedTable')
assert(nativeRequestTableRecoveryStep(placed,1)=='approachPreparedTable')
assert(nativeRequestTableRecoveryStep(retained,1)=='refreshTableSupplies')
assert(nativeRequestTableRecoveryStep(staged,1)=='refreshTableSupplies')
assert(nativeRequestTableRecoveryStep(staged,2)=='fieldTableStillPending')
assert(nativeRequestTableRecoveryStep(placed,2)=='approachPreparedTable')
assert(not nativeResumeRequestTable(nil,true) and not nativeResumeRequestTable(retained,true))
assert(not nativeResumeRequestTable(staged,false) and nativeResumeRequestTable(staged,true))
assert(retained.cell==at and retained.prior.oak_planks==3 and retained.bench.item=='crafting_table')
assert(staged.pending.before==1 and placed.position==at)
return 'passed'
