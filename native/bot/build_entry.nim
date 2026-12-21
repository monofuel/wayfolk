## Provision a supported entrance without spending the structural bill.

import
  std/tables,
  ./types

proc landingMaterial*(task: BotTask, view: ActorView, required: OrderedTable[string, int],
    count: int): string =
  ## Prefer usable carried or stocked filler; a plank reserve can use the existing wood-gathering plan.
  let planks = task.woodPrefix & "_planks"
  for item in ["cobblestone", planks, "dirt"]:
    var available = view.countCarried(item) - required.getOrDefault(item)
    if available >= count: return item
    for chest in task.chests:
      if chest.pos notin task.buildFailedSources:
        available += chest.items.getOrDefault(item)
    if available >= count: return item
  planks
