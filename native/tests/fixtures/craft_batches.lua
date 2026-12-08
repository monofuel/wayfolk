local inputs={iron_ingot=4,stick=2}
local run=nativeStartCraftBatches({ordinary=2},2,inputs)
assert(run.ordinary and run.confirmationTicks==0)
assert(run.allowance~=inputs and run.allowance.iron_ingot==4 and run.remaining==2)
assert(nativeCraftBatchPhase(run,nil)=='craftOutputUnavailable')
assert(nativeCraftBatchPhase(run,0)=='craftBatchReady')
assert(nativeCraftBatchPhase(run,2)=='craftTargetReached')

local before={iron_ingot={ordinary=5,retained=1,carried=7},stick={ordinary=2,retained=0,carried=2}}
local after={iron_ingot=5,stick=3}
assert(not nativeCraftOutputIncreased(0,nil) and not nativeCraftOutputIncreased(0,0))
assert(not nativeSettleCraftBatch(run,0,nil,before,after))
assert(not nativeSettleCraftBatch(run,0,0,before,after))
assert(run.remaining==2 and run.allowance.iron_ingot==4)
assert(nativeCraftOutputIncreased(0,1))
assert(nativeSettleCraftBatch(run,0,1,before,after))
assert(run.remaining==1 and run.allowance.iron_ingot==2 and run.allowance.stick==2)
assert(inputs.iron_ingot==4)
assert(nativeSettleCraftBatch(run,1,2,before,{iron_ingot=3,stick=1}))
assert(run.remaining==0 and run.allowance.iron_ingot==0 and run.allowance.stick==1)
assert(nativeCraftBatchPhase(run,2)=='craftTargetReached')
assert(nativeCraftBatchPhase(run,1)=='craftBatchesExhausted')
assert(nativeCraftBatchPhase(run,nil)=='craftBatchesExhausted')
assert(not nativeSettleCraftBatch(run,1,2,before,after))
assert(run.allowance.stick==1)

local total=nativeStartCraftBatches(6,1,inputs)
assert(not total.ordinary and total.confirmationTicks==10)
assert(nativeCraftBatchPhase(total,5)=='craftBatchReady')
assert(nativeCraftBatchPhase(total,6)=='craftTargetReached')
assert(not nativeSettleCraftBatch(total,6,7,before,after))
assert(total.remaining==1 and total.allowance.iron_ingot==4)
assert(nativeSettleCraftBatch(total,5,6,before,after))
assert(total.remaining==0 and nativeCraftBatchPhase(total,6)=='craftTargetReached')

return 'passed'
