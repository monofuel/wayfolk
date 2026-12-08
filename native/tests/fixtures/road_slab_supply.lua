local supply={item='oak_slab',held=2,reserved=7}
local road={id='home-storage',destination='storage',target={x=11,y=64,z=9},block='oak_slab',
  route='retained route',shoulder='retained shoulder',retained='old tiles',offset={x=0,z=1},
  steps={['11,64,8']=true,['12,64,8']=true},slabSupply=supply}

local unknown=nativePrepareRoadSlabSupply(road,supply,8,nil,'withdrawal still pending')
assert(unknown.problem=='withdrawal still pending' and not unknown.work)
local loaded=nativePrepareRoadSlabSupply(road,supply,8,0)
assert(not loaded.problem and not loaded.work)
local handoff=nativeRoadSlabHandoff(loaded,road,10,7,true)
assert(not handoff.problem and not handoff.craft)
assert(nativeRoadSlabHandoff(loaded,road,8,7,true).problem)

local plan=nativePrepareRoadSlabSupply(road,supply,8,4,'one loaded chest is out of reach')
assert(not plan.problem and plan.work.count==4 and plan.work.item=='oak_slab')
local recipe={item='oak_slab',ingredient='oak_planks',count=4,units=3,plan={remainder='actual recipe'}}
local timber=nativeRoadSlabTimberStep(plan.work,recipe)
assert(timber.units==3 and timber.timber.ingredient=='oak_log' and timber.timber.logField=='slabLogs')
assert(recipe.plan.remainder=='actual recipe' and recipe.count==4)
recipe.ingredient='spruce_planks'
assert(nativeRoadSlabTimberStep(plan.work,recipe).problem)
assert(nativeRoadSlabTimberStep(plan.work,nil,'recipe unavailable').problem=='recipe unavailable')

handoff=nativeRoadSlabHandoff(plan,road,6,7,true)
assert(handoff.craft and not handoff.problem)
handoff=nativeRoadSlabHandoff(plan,road,10,6,true)
assert(not handoff.craft and not handoff.problem)
assert(nativeRoadSlabHandoff(plan,road,7,7,true).problem)
assert(nativeRoadSlabHandoff(plan,road,6,7,false).problem)
assert(not nativeRoadSlabHandoff(plan,road,10,7,false).problem)
assert(nativeRoadSlabHandoff(plan,road,nil,7,false).problem)
assert(nativeRoadSlabHandoff(plan,road,10,8,false).problem)
assert(nativeRoadSlabHandoff(plan,road,10,nil,false).problem)
assert(nativeRoadSlabHandoff(plan,nil,10,7,false).problem)

road.slabSupply={item='oak_slab',held=1,reserved=7}
assert(nativeRoadSlabHandoff(plan,road,10,7,false).problem)
road.slabSupply=supply
road.steps={['12,64,8']=true,['11,64,8']=true}
assert(not nativeRoadSlabHandoff(plan,road,10,7,false).problem)
road.steps['11,64,8']=nil
assert(nativeRoadSlabHandoff(plan,road,10,7,false).problem)
road.steps['11,64,8']=true
road.target.x=12
assert(nativeRoadSlabHandoff(plan,road,10,7,false).problem)
return 'passed'
