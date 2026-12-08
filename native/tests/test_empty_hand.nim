## Check bag parking without moving protected stock or confusing a changed stack for success.

import
  std/options,
  tool_skills

let
  ordinary = Durability(custom: some(false), damage: some(0.0), maximum: some(0.0))
  personal = Durability(custom: some(true), damage: some(0.0), maximum: some(0.0))
  pick = Durability(custom: some(false), damage: some(2.0), maximum: some(59.0))

var hotbar: seq[ObservedTool]
for slot in 0..8:
  hotbar.add ObservedTool(item: "stick", slot: slot, durability: personal, count: some(1))
hotbar[1] = ObservedTool(item: "wooden_pickaxe", slot: 1, durability: pick, count: some(1))
hotbar[2] = ObservedTool(item: "oak_planks", slot: 2, durability: ordinary, count: some(8))
hotbar[3] = ObservedTool(item: "torch", slot: 3, durability: ordinary, count: some(4))

let movable: set[0..8] = {0, 1, 3, 4, 5, 6, 7, 8}
let plan = emptyHandPlan(hotbar, movable, false, true)
doAssert plan.slot == 3 and plan.bag == some(9)
doAssert emptyHandPlan(hotbar, movable, false, false).slot == 1
doAssert emptyHandPlan(hotbar, {0, 1}, false, true).slot == -1
doAssert emptyHandPlan(hotbar, movable, true, true).slot == -1
doAssert emptyHandPlan(hotbar & hotbar[3], movable, false, true).slot == -1
doAssert emptyHandPlan(hotbar[0..7], {}, true, true).slot == 8
var full = hotbar
for slot in 9..35:
  full.add ObservedTool(item: "flint", slot: slot, durability: ordinary, count: some(1))
doAssert emptyHandPlan(full, movable, false, true).slot == -1

var after = hotbar
after[3].slot = 9
doAssert handParkingConfirmed(hotbar, after, plan.slot, plan.bag.get())
doAssert not handParkingConfirmed(hotbar, after & hotbar[3], plan.slot, plan.bag.get())
after[3].count = some(3)
doAssert not handParkingConfirmed(hotbar, after, plan.slot, plan.bag.get())
after[3].count = some(4)
after[3].durability = personal
doAssert not handParkingConfirmed(hotbar, after, plan.slot, plan.bag.get())
