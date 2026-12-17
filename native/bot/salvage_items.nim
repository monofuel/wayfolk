## Distinguish ordinary pickups from post-combat blast recovery.
import
  std/tables,
  ./types

proc isSalvageStashTreasure(item: string): bool =
  ## Raw gems, ingots, and ore treasure that should always be safely stashed into a chest during
  ## post-explosion salvage even if the bot accidentally walked over them while fighting a surviving mob.
  item in [
    "diamond", "iron_ingot", "gold_ingot", "emerald", "netherite_ingot", "netherite_scrap",
    "raw_iron", "raw_gold", "lapis_lazuli", "redstone", "ancient_debris"
  ]

proc salvageReserve*(task: BotTask, item: string): int =
  ## A non-Peaceful world alone does not turn trade change into combat loot.
  if task.salvageRepairCrater and task.salvagePostCombat and isSalvageStashTreasure(item): return 0
  task.barterStartItems.getOrDefault(item)

proc buildSalvageDepositList*(task: var BotTask, view: ActorView) =
  ## Identify every item stack gained during salvage (valuable loot first, keeping a small crater-filler reserve),
  ## plus any loose raw treasure/ingots/gems auto-picked up while fighting beside an exploded chest.
  task.salvageItems.setLen(0)
  var valuables: seq[string]
  var others: seq[string]
  var gainedTotal = 0
  for e in view.inventory:
    let baseKeep = task.salvageReserve(e.item)
    let gained = view.countCarried(e.item) - baseKeep
    if gained <= 0: continue
    if e.item in valuables or e.item in others: continue
    gainedTotal += gained
    if isSalvageValuable(e.item):
      valuables.add e.item
    else:
      others.add e.item
  task.salvageItems = valuables & others
  task.salvageCollected = max(task.salvageCollected, gainedTotal)
