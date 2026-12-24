## Basic bot task starters and shared skill re-exports for the unified task runner.

import
  std/[options, strformat, strutils],
  ./[blueprints, boating, builder, combat, crafting, creative, death_recovery, enchanting, endgame, farming, fishing, forestry, job_store, livestock, mining, nav, nether, party, roads, safety, sleep, smelting, trading, types, underground_escape, upkeep]

export types, blueprints, job_store, startCollectFurnace, startEnchanting, startFarming,
  startMiningResource, startBuildNear, startRemodelBuilding, startDemolish, startVisitNether, startLivestockCare,
  startBuildRoad, startVillageRoad, startTidyBase, startBuildFarm, startBaseUpkeep, startTrading,
  startFishing, startSailBoat, startCombat, startDeathRecovery, startSalvageDrops, startSleep, startNetherScout,
  startBarterPiglins, startHuntMobs, startOpenEndPortal, startUpgradeNetherite, startParty,
  startExtinguish, startLightBase, startEscapePit, startUndergroundEscape, startPlaceSign, startLayRails, startDwarvenHall,
  triangulateRays

proc clearTask*(task: var BotTask) =
  ## Reset the actor's active task to idle.
  task = BotTask(kind: tkNone, status: "idle")

proc startGoto*(task: var BotTask, view: ActorView, x, y, z: float64, radius = 1.5, recipient = "") =
  ## Walk to a world coordinate within radius (pass y <= -900 for overland surface XZ hikes).
  let dist = dist2(view.x, view.z, x, z)
  let budget = max(1200'i64, int64(dist * 18.0))
  task = BotTask(
    kind: tkGoto,
    status: &"walking to {x.int}, {y.int}, {z.int}",
    startedTick: view.tick,
    deadlineTick: view.tick + budget,
    nav: initNav(x, y, z, radius),
    goalX: x, goalY: y, goalZ: z, goalRadius: radius,
    replyRecipient: recipient
  )
  if view.onGround and not view.inWater:
    if y <= -900:
      task.nav.guardDrops = true
    elif y >= view.y - 3.0:
      task.nav.minimumRouteY = some(min(y, view.y) - 4.0)

proc startFollow*(task: var BotTask, view: ActorView, playerName: string, recipient = "") =
  ## Continuously follow the named player until stopped.
  task = BotTask(
    kind: tkFollow,
    status: &"following {playerName}",
    startedTick: view.tick,
    deadlineTick: int64.high,
    targetPlayer: playerName,
    replyRecipient: recipient
  )

proc startMineBlock*(task: var BotTask, view: ActorView, pos: BlockPos, recipient = "",
    protectStructures = false) =
  ## Walk to and break a specific block.
  task = BotTask(
    kind: tkMine,
    status: &"mining block at {pos.x}, {pos.y}, {pos.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 600,
    targetPos: pos,
    mineProtectedOnly: protectStructures,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 3.2),
    replyRecipient: recipient
  )

proc startPlaceBlock*(task: var BotTask, view: ActorView, pos: BlockPos, item: string, recipient = "") =
  ## Walk near and place a carried block at pos.
  task = BotTask(
    kind: tkPlace,
    status: &"placing {item} at {pos.x}, {pos.y}, {pos.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 400,
    targetPos: pos,
    targetItem: item,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 3.2),
    replyRecipient: recipient
  )

proc startUseHeld*(task: var BotTask, view: ActorView, pos: BlockPos, item: string, recipient = "") =
  ## Walk within reach, aim at a target block, and trigger Survival.useHeld (or vanilla right-click for flint_and_steel).
  task = BotTask(
    kind: tkUseHeld,
    status: &"using {item} at {pos.x}, {pos.y}, {pos.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 600,
    targetPos: pos,
    targetItem: item,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 3.2),
    replyRecipient: recipient
  )

proc startLightPortal*(task: var BotTask, view: ActorView, pos: BlockPos = (0, -999, 0), recipient = "") =
  ## Locate the nearest obsidian Nether portal frame (or use explicit coordinates) and ignite it with flint_and_steel.
  task = BotTask(
    kind: tkUseHeld,
    status: "finding the Nether portal to light",
    startedTick: view.tick,
    deadlineTick: view.tick + 800,
    targetPos: pos,
    targetItem: "flint_and_steel",
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 0.8),
    replyRecipient: recipient
  )

proc startDropItem*(task: var BotTask, view: ActorView, item: string, count = 64, recipient = "") =
  ## Toss carried junk items away cleanly to free inventory space.
  task = BotTask(
    kind: tkDropItem,
    status: &"dropping {count} {item}",
    startedTick: view.tick,
    deadlineTick: view.tick + 120,
    targetItem: item,
    targetCount: clamp(count, 1, 64),
    replyRecipient: recipient
  )

proc startEatFood*(task: var BotTask, view: ActorView, prefer = "", recipient = "") =
  ## Eat the best carried safe food item (or optional preferred item such as golden_apple).
  task = BotTask(
    kind: tkEatFood,
    status: if prefer != "": &"eating {prefer}" else: "eating carried food",
    startedTick: view.tick,
    deadlineTick: view.tick + 120,
    eatPrefer: prefer.strip().toLowerAscii(),
    replyRecipient: recipient
  )

proc startCraft*(task: var BotTask, view: ActorView, item: string, count = 1,
    deliverPlayer = "", recipient = "") =
  ## Craft an item (pulling missing ingredients from ordinary chests and delivering if requested).
  startCrafting(task, view, item, count, deliverPlayer, recipient)

proc startSmelt*(task: var BotTask, view: ActorView, item: string, count = 8, recipient = "") =
  ## Smelt an item in a nearby furnace (harvesting trees automatically for charcoal if needed).
  startSmelting(task, view, item, count, recipient)

proc startChestTransfer*(task: var BotTask, view: ActorView, pos: BlockPos,
    item: string, count: int, deposit: bool, recipient = "") =
  ## Walk to an ordinary chest and deposit or withdraw items.
  var clean = item.strip().toLowerAscii()
  clean.removePrefix("minecraft:")
  let verb = if deposit: "depositing" else: "withdrawing"
  task = BotTask(
    kind: tkChestTransfer,
    status: &"{verb} {count} {clean}",
    startedTick: view.tick,
    deadlineTick: view.tick + 600,
    targetPos: pos,
    targetItem: clean,
    targetCount: clamp(count, 1, 64),
    transferDeposit: deposit,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 2.0),
    replyRecipient: recipient
  )

proc startCrouch*(task: var BotTask, view: ActorView, ticks = 100, recipient = "") =
  ## Actually hold sneak/crouch in-game for `ticks` ticks (0 stands up immediately) (#62).
  if ticks <= 0:
    task = BotTask(
      kind: tkNone,
      status: "idle",
      startedTick: view.tick,
      finished: true,
      ok: true,
      message: "Stood up.",
      replyRecipient: recipient
    )
    return
  let dur = clamp(ticks, 20, 600)
  task = BotTask(
    kind: tkCrouch,
    status: "crouching",
    startedTick: view.tick,
    deadlineTick: view.tick + dur.int64,
    replyRecipient: recipient
  )

proc startHarvest*(task: var BotTask, view: ActorView, count = 8, species = "", chestHint = "", recipient = "") =
  ## Start the survival tree-harvesting skill.
  startForestry(task, view, count, species, chestHint, recipient)

proc startBuilding*(task: var BotTask, view: ActorView, kind: string,
    x = none(int), y = none(int), z = none(int), recipient = "",
    custom = none(Blueprint), anchorPlayer = "") =
  ## Start the survival blueprint builder skill.
  startBuild(task, view, kind, x, y, z, recipient, custom, anchorPlayer)
