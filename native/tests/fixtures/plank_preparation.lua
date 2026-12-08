local plan={planks='crimson_planks',ingredient='crimson_stem',field='joinerySupply',logField='joineryLogSupply'}
local planks={item=plan.planks,held=3,reserved=5}
local stems={item=plan.ingredient,held=2,reserved=7}
assert(not nativeMaterialWithdrawal(stems,2,2,plan.planks))
local withdrawal=nativeMaterialWithdrawal(stems,2,2,plan.ingredient)
assert(withdrawal.remaining==2 and withdrawal.keepStored==5)
local ready=nativePlankContinuation(plan,planks,0)
assert(not ready.problem and not ready.recipe)
local unknown=nativePlankContinuation(plan,planks,nil,'withdrawal still pending')
assert(unknown.problem=='withdrawal still pending' and not unknown.recipe)
assert(nativePlankContinuation(plan,stems,0).problem)

local recipe=nativePlankContinuation(plan,planks,5).recipe
assert(recipe.item=='crimson_planks' and recipe.ingredient=='crimson_stem' and recipe.count==5)
local actual={id='minecraft:crimson_planks',type='minecraft:crafting',output_count=4,ingredients_complete=true,
  slots={{constraint={item='minecraft:crimson_stem'},candidates={'minecraft:crimson_stem'},remainders={}}}}
local work=nativeBuildingMaterialRecipe({complete=true,remainders_reported=true,recipes={actual}},
  recipe.item,recipe.ingredient,recipe.count)
assert(work.plan.source==actual and work.plan.batches==2 and work.plan.output_count==4)
local input=nativePlankInputNeed(recipe,work)
assert(input.units==2 and not input.problem and work.plan.use.crimson_stem==2)
assert(nativePlankInputNeed(recipe,nil,'recipe unavailable').problem=='recipe unavailable')
assert(nativePlankInputNeed(recipe,{item=recipe.item,ingredient='oak_log',count=5,units=2}).problem)
assert(nativePlankInputProblem(recipe.ingredient,stems,0)==nil)
assert(nativePlankInputProblem(recipe.ingredient,stems,1,'stock is now unreachable')=='stock is now unreachable')
assert(nativePlankInputProblem(recipe.ingredient,stems,nil,'receipt unresolved')=='receipt unresolved')
assert(nativePlankInputProblem(recipe.ingredient,planks,0))

local waiting=nativePlankHandoff(planks,8,6,5,5)
assert(waiting.craft and not waiting.problem)
assert(nativePlankHandoff(planks,8,6,5).problem)
assert(nativePlankHandoff(planks,8,7,5,5).problem)
assert(nativePlankHandoff(planks,8,11,6).problem)
assert(nativePlankHandoff(planks,8,nil,5).problem)
assert(nativePlankHandoff(planks,8,2,5).problem)
assert(nativePlankHandoff(planks,8,10,5).problem)
local supplied=nativePlankHandoff(planks,8,11,5,5)
assert(not supplied.craft and not supplied.problem)
assert(not nativePlankHandoff(planks,8,14,5).problem)
assert(planks.held==3 and planks.reserved==5 and stems.held==2 and stems.reserved==7)
return 'passed'
