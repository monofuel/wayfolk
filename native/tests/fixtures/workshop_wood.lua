do
  assert(nativeWorkshopShortfall(8,nil)==nil and nativeWorkshopShortfall(8,3)==5)
  assert(nativeWorkshopShortfall(8,8)==0 and nativeWorkshopShortfall(8,12)==0)
  local plan={
    {item='oak_planks',batches=2,output_count=4,use={oak_log=2}},
    {item='stick',batches=1,output_count=4,use={oak_planks=2}},
    {item='oak_fence',batches=1,output_count=3,use={oak_planks=4,stick=2}},
  }
  local planks=nativeWorkshopWoodStep(plan,1,'oak_fence',5)
  assert(planks.target==13 and planks.existingOnly)
  assert(planks.future.oak_planks==6 and planks.future.stick==0 and planks.future.oak_log==nil)
  local sticks=nativeWorkshopWoodStep(plan,2,'oak_fence',2)
  assert(sticks.target==6 and sticks.existingOnly and sticks.future.stick==2)
  assert(not nativeWorkshopWoodStep(plan,2,'stick',2).existingOnly)
  assert(nativeWorkshopWoodFloor('oak_planks',2,'oak_log',3,planks.future)==8)
  assert(nativeWorkshopWoodFloor('oak_log',2,'oak_log',3,planks.future)==5)
  assert(nativeWorkshopWoodFloor('oak_log',3,nil,nil,nil)==3)
  assert(nativeWorkshopWoodStep({{item='cobblestone',gather=2}},1,'oak_fence',0)==nil)
  assert(nativeWorkshopFenceItem('oak_fence') and nativeWorkshopFenceItem('dark_oak_fence'))
  assert(not nativeWorkshopFenceItem('_fence') and not nativeWorkshopFenceItem('oak_fence_gate'))
  assert(not nativeWorkshopFenceItem('minecraft:oak_fence') and not nativeWorkshopFenceItem(nil))
end
