local function exact(item) return {constraint={item='minecraft:'..item},candidates={'minecraft:'..item},remainders={}} end
local iron,red,gold=exact('iron_ingot'),exact('redstone'),exact('gold_ingot')
local function observation(item,recipes) return {ok=true,complete=true,item='minecraft:'..item,registered_item=true,remainders_reported=true,recipes=recipes} end
compass=observation('compass',{{id='minecraft:compass',type='minecraft:crafting',output_count=1,requires_crafting_table=true,
  width=3,height=3,ingredients_complete=true,slots={[2]=iron,[4]=iron,[5]=red,[6]=iron,[8]=iron}}})
clock=observation('clock',{{id='minecraft:clock',type='minecraft:crafting',output_count=1,requires_crafting_table=true,
  width=3,height=3,ingredients_complete=true,slots={[2]=gold,[4]=gold,[5]=red,[6]=gold,[8]=gold}}})
local planks={constraint={tag='minecraft:planks'},example_items={'minecraft:oak_planks'},examples_truncated=true,
  candidates={'minecraft:spruce_planks'},remainders={}}
chest=observation('chest',{{id='minecraft:chest',type='minecraft:crafting',output_count=1,requires_crafting_table=true,
  width=3,height=3,ingredients_complete=true,slots={planks,planks,planks,planks,nil,planks,planks,planks,planks}}})
local fuel={constraint={{item='minecraft:coal'},{item='minecraft:charcoal'}},candidates={'minecraft:charcoal'},remainders={}}
torch=observation('torch',{{id='minecraft:torch',type='minecraft:crafting',output_count=4,requires_crafting_table=false,
  width=1,height=2,ingredients_complete=true,slots={fuel,exact('stick')}}})
local milk={constraint={item='minecraft:milk_bucket'},candidates={'minecraft:milk_bucket'},remainders={['minecraft:milk_bucket']='minecraft:bucket'}}
cake=observation('cake',{{id='minecraft:cake',type='minecraft:crafting',output_count=1,requires_crafting_table=true,
  width=3,height=3,ingredients_complete=true,slots={milk,milk,milk,exact('sugar'),exact('egg'),exact('sugar'),exact('wheat'),exact('wheat'),exact('wheat')}}})
glass=observation('glass',{{id='minecraft:glass',type='minecraft:smelting',output_count=1,cooking_ticks=200,
  ingredients_complete=true,slots={{constraint={tag='minecraft:smelts_to_glass'},candidates={'minecraft:sand'},remainders={}}}}})
legacyCompass=observation('compass',{{id='minecraft:compass',type='minecraft:crafting',output_count=1,requires_crafting_table=true,
  ingredients_complete=true,slots={[2]={constraint={item='minecraft:iron_ingot'}},[5]={constraint={item='minecraft:redstone'}}}}})
legacyCompass.remainders_reported=nil
twoRecipes=observation('clock',{{id='minecraft:clock_a',type='minecraft:crafting',output_count=1,ingredients_complete=true,slots={iron}},
  {id='minecraft:clock_b',type='minecraft:crafting',output_count=1,ingredients_complete=true,slots={gold}}})
