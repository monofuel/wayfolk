## Exercise the shared tree and recipe decisions through the Lua bridge.

import
  game_skills_lua, lua53

const Scenario = """
local roots, why = nativeTreeRoots(9, 64, 9, 'spruce_log', {
  'spruce_log', 'spruce_log', 'air', 'spruce_log', 'air', 'air', 'air', 'air'
})
assert(roots and #roots == 4, why)
assert(roots[1].x == 8 and roots[1].z == 8 and roots[4].x == 9 and roots[4].z == 9)
local tree = {x=9,y=64,z=9,top=70,cells=roots}
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=67,z=9,block='spruce_log'}) == 1)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=67,z=10,block='spruce_log'}) == 0)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=67,z=10,block='spruce_leaves'}) == 2)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=64,z=10,block='spruce_leaves'}) == 0)
local _, missing = nativeTreeRoots(9,64,9,'spruce_log',{'air',false})
assert(missing == 'The neighbouring trunk cells could not be observed.')
assert(nativeTreeLift(tree, {x=9.5,y=64,z=10.5}, 70, 4, 1.62, 4.3) == 1)
assert(nativePassableBody('snow') and nativePassableBody('grass'))
assert(not nativePassableBody('grass_block') and not nativePassableBody('spruce_leaves'))
assert(not nativeClearSupport('chest') and not nativeClearSupport('farmland') and nativeClearSupport('dirt'))
local stands = nativeTreeStands(tree, {x=9.5,y=64,z=11.5}, {6,59,6,12,69,12}, {
  ['9,63,11']='dirt', ['9,64,11']='snow', ['8,64,11']='grass_block', ['8,65,11']='fern',
  ['8,64,8']='dirt', ['11,63,11']='dirt', ['11,64,10']='lava'
})
assert(#stands == 2 and stands[1].x == 9.5 and stands[1].y == 64 and stands[1].score == 0)
assert(stands[2].x == 8.5 and stands[2].y == 65 and stands[2].score == 2)
assert(math.type(stands[1].y) == 'integer')

assert(chooseHomesteadChore({wood=true, finish_charcoal=true, wait=true}) == 'finish_charcoal')
assert(chooseHomesteadChore({wood=true, smelt_metals=false, wait=true}) == 'wood')
assert(chooseHomesteadChore({roads=true, wait=true}) == 'roads')
assert(chooseHomesteadChore({wait=true}) == 'wait')
assert(nativeRequiredFuel(3, 200, 300) == 2)
assert(nativeRequiredFuel(3, 201, 300) == 3)
assert(nativeRequiredFuel(3, 200, 0) == nil)
assert(nativeRemainingHeat(3, 200, 37, 11, 300) == 252)
assert(nativeRemainingHeat(3, 200, 37, 800, 0) == 0)

local gold = {constraint={item='minecraft:gold_ingot'}, candidates={'minecraft:gold_ingot'}}
local dust = {constraint={item='minecraft:redstone'}, candidates={'minecraft:redstone'}}
local recipe = {id='minecraft:clock',type='minecraft:crafting',ingredients_complete=true,
  output_count=1,requires_crafting_table=true,slots={[2]=gold,[4]=gold,[5]=dust,[6]=gold,[8]=gold}}
local plan = nativeCraftPlan(recipe, 2, {gold_ingot=8,redstone=1}, true, 'clock')
assert(plan.table and plan.batches == 2 and plan.recipe == 'minecraft:clock')
assert(plan.use.gold_ingot == 8 and plan.use.redstone == 1 and not plan.incomplete)
assert(#plan.missing == 1 and plan.missing[1].accepted.redstone and plan.missing[1].count == 1)
local tag = {constraint={tag='minecraft:planks'}}
recipe.slots = {tag}
assert(nativeCraftPlan(recipe, 1, {oak_planks=4}, true, 'crafting_table').incomplete)
tag.candidates = {'minecraft:spruce_planks','minecraft:oak_planks'}
local supplied = nativeCraftPlan(recipe, 3, {spruce_planks=1,oak_planks=2}, true, 'crafting_table')
assert(supplied.use.oak_planks == 2 and supplied.use.spruce_planks == 1 and #supplied.missing == 0)
local other = {id='minecraft:alt',type='minecraft:crafting',ingredients_complete=true,
  output_count=1,slots={tag}}
local observed = {complete=true,recipes={recipe,other}}
local selected = nativeChooseRecipe(observed, 3, {spruce_planks=1,oak_planks=2}, 'crafting_table', true, other.id)
assert(selected.source == other and selected.use.oak_planks == 2)
local noRecipe, reason, permanent = nativeChooseRecipe({complete=false,recipes={recipe}}, 4, {}, 'crafting_table', true)
assert(not noRecipe and reason == 'has more recipe data than I could read' and not permanent)
local probes = nativeRecipeCandidates({stripped_spruce_log=3, oak_planks=1}, true)
assert(table.concat(probes, ' ') == 'stripped_spruce_log oak_planks cobblestone spruce_planks stick')
return 'passed'
"""

proc main() =
  ## Verify exact recipe consumption, missing metadata and observed tree target selection.
  let vm = newstate()
  defer: vm.close()
  vm.openSandbox()
  vm.registerGameSkills()
  let result = vm.eval(Scenario)
  doAssert result == "passed", result

when isMainModule:
  main()
