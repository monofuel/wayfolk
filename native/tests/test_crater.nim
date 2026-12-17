## Chest replacement must not make the hole under the new chest disappear from the repair plan.

import
  std/[options, strformat, strutils],
  bot/[crater, types]

var blocks: seq[string]
for x in -4..4:
  for z in -4..4:
    blocks.add &"{x},62,{z},stone"
    if (x, z) notin [(0,0), (1,0), (-1,0)]:
      blocks.add &"{x},63,{z},dirt"
blocks.add "0,64,0,chest"
blocks.add "1,64,0,crafting_table"
blocks.add "-1,64,0,chest"
var task = BotTask(salvageCenter: some((0,64,0)), salvageSurfaceY: 64,
  targetChest: some((0,64,0)), tablePos: some((1,64,0)))
task.planCrater(ActorView(), blocks.join(";"))
doAssert task.salvageCraterCells.len == 0
task.salvagePlacedChest = true
task.salvagePlacedTable = true
task.planCrater(ActorView(), blocks.join(";"))
doAssert (0,63,0) in task.salvageCraterCells
doAssert (1,63,0) in task.salvageCraterCells
doAssert (-1,63,0) notin task.salvageCraterCells

task.planCrater(ActorView(), blocks.join(";") & ";2,64,2,oak_door")
doAssert task.salvageCraterCells.len == 0

block smallBreach:
  var
    site: seq[string]
    repair = BotTask(salvageCenter: some((0,64,0)), salvageSurfaceY: 64)
  for x in -4..4:
    for z in -4..4:
      site.add &"{x},62,{z},stone"
      if (x,z) notin [(0,0),(0,1)]:
        site.add &"{x},63,{z},dirt"
  for z in -2..2:
    site.add &"-2,67,{z},oak_planks"
    if z notin 0..1:
      site.add &"-1,64,{z},oak_planks"
      site.add &"-1,65,{z},oak_planks"
  repair.planCrater(ActorView(), site.join(";"))
  doAssert repair.salvageCraterCells.len == 2 # Full-height passage stays open.
  site.add "-1,65,0,oak_planks"
  site.add "-1,65,1,oak_planks"
  repair.planCrater(ActorView(), site.join(";"))
  doAssert (-1,64,0) in repair.salvageCraterCells
  doAssert (-1,64,1) in repair.salvageCraterCells
  site.add "0,67,0,oak_planks"
  repair.planCrater(ActorView(), site.join(";"))
  doAssert (-1,64,0) notin repair.salvageCraterCells
