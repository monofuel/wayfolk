## Exercise the survival task state machines with a full carried inventory.
import
  std/[json, options, strutils, tables],
  bot/[builder, boating, crafting, creative_signs, mine_cargo, mine_routes, nav, supply_stash, types]

const
  Storage = """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"labels":["Stone & Soil"]},
    {"x":0,"y":64,"z":0,"labels":[]},{"x":2,"y":64,"z":0,"labels":["Misc","Private"]}]}"""
  Room = """{"ok":true,"block":"chest","containerSlots":27,"items":[]}"""

proc fullPack(first, second: string): ActorView =
  ## Leave one bankable stack alongside protected ingredients and equipment.
  result = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true, nonOverworld: true)
  for slot in 0..<36:
    let item = case slot
      of 0: first
      of 1: second
      of 2: "torch"
      of 3: "iron_pickaxe"
      of 4: "iron_chestplate"
      of 5: "redstone_torch"
      of 6: "diorite"
      else: "bread"
    let count = if slot in 0..1: 12 elif slot == 6: 16 else: 1
    result.inventory.add InvItem(item: item, slot: slot, count: count)

proc tick(task: var BotTask, view: ActorView, input: var ActorInput): Option[BotQueryReq] =
  ## Run the task's usual step with only the recipes used by this fixture.
  input = ActorInput()
  let ids = {"stone_bricks": 12'i32}.toTable()
  if task.kind == tkCraft: task.stepCrafting(view, input, result, ids)
  else: task.stepBuild(view, input, result, ids)

proc answer(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Deliver the mocked host's observation or survival action receipt.
  if task.kind == tkCraft: task.handleCraftReply(view, kind, reply)
  else: task.handleBuildReply(view, kind, reply)

proc bankSurplus(task: var BotTask, view: var ActorView, input: var ActorInput) =
  ## Confirm the storage search, independent approach and deposit receipt.
  doAssert task.tick(view, input).isNone and not input.craft
  doAssert task.tick(view, input).get().kind == "chestDestinations"
  task.answer(view, "chestDestinations", Storage)
  let inspect = task.tick(view, input).get()
  doAssert inspect.kind == "inspect" and parseJson(inspect.payload) == %*{"x": 1, "y": 64, "z": 0}
  task.answer(view, "inspect", Room)
  doAssert task.tick(view, input).isNone
  let deposit = task.tick(view, input).get()
  doAssert deposit.kind == "interact"
  let payload = parseJson(deposit.payload)
  doAssert payload == %*{"action": "transfer", "direction": "deposit", "x": 1, "y": 64, "z": 0,
    "item": "minecraft:diorite", "count": 16, "fromSlot": 6, "requirePlain": true}
  view.inventory.delete(6)
  task.answer(view, "interact", """{"ok":true,"moved":16}""")

proc placeAndReview(task: var BotTask, view: ActorView, input: var ActorInput, item: string) =
  ## Verify the real construction state machine emits placement and completes its readback.
  let built = "0,64,2," & item
  let ground = "0,63,2,stone"
  doAssert task.tick(view, input).get().kind == "region"
  task.answer(view, "region", ground)
  doAssert task.buildPhase == bsPlaceWalk, task.message
  doAssert task.tick(view, input).isNone
  let placement = task.tick(view, input).get()
  doAssert placement.kind == "interact" and parseJson(placement.payload){"item"}.getStr() == item
  task.answer(view, "interact", $(%*{"ok": true, "block": item}))
  doAssert task.tick(view, input).isNone
  for tile in task.buildTiles:
    doAssert task.tick(view, input).get().kind == "region"
    let reply = if tile == (0, 64, 0): built
                elif tile == (0, 48, 0): ground else: ""
    task.answer(view, "region", reply)
  doAssert task.buildPhase == bsExitBuilding or task.finished, task.message
  if not task.finished:
    let nav = task.nav
    var endView = view
    endView.x = nav.targetX
    endView.y = nav.targetY
    endView.z = nav.targetZ
    discard task.tick(endView, input)
  doAssert task.finished and task.ok and task.placedCount == 1, task.message

block fullPackBuildWithdrawsAndCompletes:
  var view = fullPack("stone", "oak_planks")
  var input: ActorInput
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:quarry_waymarker", buildAdditive: true,
    origin: (0, 64, 2), deadlineTick: 1000, buildPhase: bsWithdraw,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[BlueprintCell(item: "cobblestone")]),
    withdrawQueue: @[((0, 64, 1), "cobblestone", 1)])
  # Stone is plain surplus for this job, so carry a reserved foundation stack in its slot instead.
  view.inventory[0].item = "dirt"
  task.bankSurplus(view, input)
  doAssert task.tick(view, input).isNone and task.buildPhase == bsWithdraw
  let withdrawal = task.tick(view, input).get()
  doAssert withdrawal.kind == "interact" and parseJson(withdrawal.payload){"direction"}.getStr() == "withdraw"
  view.inventory.add InvItem(item: "cobblestone", slot: 6, count: 1)
  task.answer(view, "interact", """{"ok":true,"moved":1}""")
  task.placeAndReview(view, input, "cobblestone")

block fullPackRemodelCraftsFittingAndCompletes:
  var view = fullPack("oak_planks", "stick")
  var input: ActorInput
  var task = BotTask(kind: tkBuild, buildingKind: "remodel", woodPrefix: "oak", restoring: true,
    origin: (0, 64, 2), deadlineTick: 1000, buildPhase: bsCraftMissing,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[BlueprintCell(item: "oak_fence")]),
    craftQueue: @[("oak_fence", 1)], tablePos: some((0, 64, 1)))
  task.bankSurplus(view, input)
  doAssert task.buildPhase == bsWalkTable and task.tablePos == some((0, 64, 1))
  view.x = 9.5
  discard task.tick(view, input)
  doAssert task.buildPhase == bsWalkTable and not input.craft
  view.x = 0.5
  doAssert task.tick(view, input).isNone and task.buildPhase == bsCraftMissing
  let fitting = task.tick(view, input).get()
  doAssert fitting.kind == "craft" and parseJson(fitting.payload){"output"}.getStr() == "minecraft:oak_fence"
  view.inventory[0].count -= 4
  view.inventory[1].count -= 2
  view.inventory.add InvItem(item: "oak_fence", slot: 6, count: 3)
  task.answer(view, "craft", """{"ok":true,"item":"minecraft:oak_fence","crafted":3}""")
  doAssert task.tick(view, input).isNone and task.buildPhase == bsSurveySite
  task.placeAndReview(view, input, "oak_fence")

block fullPackCraftKeepsIngredientsAndCompletes:
  var view = fullPack("stone", "oak_planks")
  var input: ActorInput
  var task = BotTask(kind: tkCraft, targetItem: "stone_bricks", woodPrefix: "oak", targetCount: 4,
    deadlineTick: 1000, craftPhase: cfCraft, craftQueue: @[("stone_bricks", 1)], tablePos: some((0, 64, 1)))
  task.bankSurplus(view, input)
  doAssert view.countCarried("stone") == 12
  doAssert task.tick(view, input).isNone and input.craft and input.craftItem == 12
  view.inventory[0].count -= 4
  view.inventory.add InvItem(item: "stone_bricks", slot: 6, count: 4)
  doAssert task.tick(view, input).isNone and task.finished and task.ok

block fullChestStopsWithoutTouchingOtherStorage:
  var view = fullPack("stone", "oak_planks")
  var input: ActorInput
  var task = BotTask(kind: tkCraft, targetItem: "stone_bricks", woodPrefix: "oak", targetCount: 4,
    deadlineTick: 1000, craftPhase: cfCraft, craftQueue: @[("stone_bricks", 1)], tablePos: some((0, 64, 1)))
  discard task.tick(view, input)
  doAssert task.tick(view, input).get().kind == "chestDestinations"
  task.answer(view, "chestDestinations", Storage)
  doAssert parseJson(task.tick(view, input).get().payload) == %*{"x": 1, "y": 64, "z": 0}
  var filled = newJArray()
  for slot in 0..<27: filled.add %*{"item": "gravel", "count": 64, "maxCount": 64}
  task.answer(view, "inspect", $(%*{"ok": true, "block": "chest", "containerSlots": 27, "items": filled}))
  doAssert task.finished and not task.ok and "labeled storage" in task.message
  doAssert view.inventory.len == 36

block harvestedSeedsCanMakeRoomForCrafting:
  var view = fullPack("stone", "oak_planks")
  view.inventory[6] = InvItem(slot: 6, item: "wheat", count: 64)
  view.inventory[7] = InvItem(slot: 7, item: "wheat_seeds", count: 16)
  view.inventory[8] = InvItem(slot: 8, item: "wheat_seeds", count: 64)
  var input: ActorInput
  var task = BotTask(kind: tkCraft, targetItem: "stone_bricks", woodPrefix: "oak", targetCount: 4,
    deadlineTick: 1000, craftPhase: cfCraft, craftQueue: @[("stone_bricks", 1)], tablePos: some((0, 64, 1)))
  discard task.tick(view, input)
  doAssert task.tick(view, input).get().kind == "chestDestinations"
  task.answer(view, "chestDestinations",
    """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"labels":["Food & Crops"]}]}""")
  let inspect = task.tick(view, input).get()
  doAssert inspect.kind == "inspect" and parseJson(inspect.payload) == %*{"x": 1, "y": 64, "z": 0}
  task.answer(view, "inspect", Room)
  discard task.tick(view, input)
  let item = parseJson(task.tick(view, input).get().payload)
  # The smaller seed stack is deposited first, with 64 seeds and the wheat reserve left carried.
  doAssert item{"item"}.getStr() == "minecraft:wheat_seeds" and item{"fromSlot"}.getInt() == 7
  view.inventory.delete(7)
  task.answer(view, "interact", """{"ok":true,"moved":16}""")
  doAssert view.countCarried("wheat_seeds") == 64 and view.countCarried("wheat") == 64
  doAssert task.tick(view, input).isNone and input.craft

block surplusPaperMakesRoomForCrafting:
  # #172: carried paper is surplus a craft may bank; it was blocked as Food & Crops before.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  view.inventory.add InvItem(item: "paper", slot: 0, count: 32)
  view.inventory.add InvItem(item: "iron_pickaxe", slot: 1, count: 1)
  var task = BotTask(kind: tkCraft, targetItem: "stone_bricks", deadlineTick: 1000)
  task.startSupplyStash("stone_bricks", @["iron_pickaxe"])
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.stepSupplyStash(view, input, query)
  doAssert query.get().kind == "chestDestinations"
  task.handleSupplyStashReply(view, "chestDestinations",
    """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"labels":["Misc"]}]}""")
  doAssert supplyStashActive(task)
  doAssert task.supplyStash.choices.len >= 1 and task.supplyStash.choices[0].stack.item == "paper"

block surplusBreadMakesRoomForCrafting:
  # #172: surplus bread above the 32-loaf reserve is stashable when shelves are full.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  view.inventory.add InvItem(item: "bread", slot: 0, count: 64)
  view.inventory.add InvItem(item: "bread", slot: 1, count: 36)
  var task = BotTask(kind: tkCraft, targetItem: "stone_bricks", deadlineTick: 1000)
  task.startSupplyStash("stone_bricks", @[])
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.stepSupplyStash(view, input, query)
  task.handleSupplyStashReply(view, "chestDestinations",
    """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"labels":["Misc"]}]}""")
  doAssert supplyStashActive(task)
  doAssert task.supplyStash.choices.len >= 1 and task.supplyStash.choices[0].stack.item == "bread"

block surplusSticksMakeRoomForCrafting:
  # #172: surplus sticks above the 16-stick reserve are stashable.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  view.inventory.add InvItem(item: "stick", slot: 0, count: 40)
  view.inventory.add InvItem(item: "stick", slot: 1, count: 20)
  var task = BotTask(kind: tkCraft, targetItem: "stone_bricks", deadlineTick: 1000)
  task.startSupplyStash("stone_bricks", @[])
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.stepSupplyStash(view, input, query)
  task.handleSupplyStashReply(view, "chestDestinations",
    """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"labels":["Misc"]}]}""")
  doAssert supplyStashActive(task)
  doAssert task.supplyStash.choices.len >= 1 and task.supplyStash.choices[0].stack.item == "stick"

block miningSurplusPaperMakesRoomForCobble:
  # #177: carried paper is stowable surplus for a mining load, not a blocked pack.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true, nonOverworld: true)
  for slot in 0..<36:
    view.inventory.add InvItem(item: "bread", slot: slot, count: 1)
  view.inventory[0] = InvItem(item: "paper", slot: 0, count: 32)
  var task = BotTask(kind: tkMineResource, mineDropItem: "cobblestone", targetCount: 32,
    mineUnderground: true, minePhase: mnCheckChests)
  doAssert task.prepareMineCargo(view) and task.minePhase == mnFindCargoRoom
  doAssert task.mineCargo.item == "paper" and task.mineCargo.slot == 0

block miningSurplusBreadAboveReserveMakesRoom:
  # #177: bread above the 32-loaf reserve is stowable surplus for a mining load.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true, nonOverworld: true)
  for slot in 0..<36:
    view.inventory.add InvItem(item: "bread", slot: slot, count: 1)
  view.inventory[0] = InvItem(item: "bread", slot: 0, count: 64)
  var task = BotTask(kind: tkMineResource, mineDropItem: "cobblestone", targetCount: 32,
    mineUnderground: true, minePhase: mnCheckChests)
  doAssert task.prepareMineCargo(view) and task.minePhase == mnFindCargoRoom
  doAssert task.mineCargo.item == "bread" and task.mineCargo.slot == 0

block sailBoatWithoutAnyBoatHintsCrafting:
  # #177: zero boats carried/chested/waterborne must say how to get one, not the old placement message.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  var task = BotTask(kind: tkSailBoat, boatPhase: btFindBoat, goalX: 40, goalZ: 40,
    deadlineTick: 1000)
  task.handleBoatReply(view, "survival", """{"riding":false,"nearbyBoats":[]}""")
  doAssert task.finished and not task.ok
  doAssert "craft a wooden boat" in task.message

block sailBoatRetriesNextShoreCellAfterNavFailure:
  # #177: an unreachable steep bank advances to the next candidate water cell instead of aborting.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  var task = BotTask(kind: tkSailBoat, boatPhase: btWalkShore, goalX: 40, goalZ: 40,
    deadlineTick: 1000, candidates: @[(-3, 62, -16), (-5, 62, -14), (-7, 62, -12)],
    fishWaterPos: (-3, 62, -16))
  task.nav = initNav(-2.5, 63.0, -15.5, 1.3)
  task.nav.failed = true
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.stepBoat(view, input, query)
  doAssert task.candidateIdx == 1 and task.fishWaterPos == (-5, 62, -14)
  doAssert task.boatPhase == btWalkShore and not task.finished

block signedMineApproachHopsFollowSurfaceY:
  # #180: distant signed-mine hops and perimeter detours follow the surface, not view.y.
  var input: ActorInput
  var query: Option[BotQueryReq]
  var task = BotTask(kind: tkMineResource, minePhase: mnWalkShaft, mineSign: some((60, 64, 0)),
    mineHome: some((0, 64, 0)), nav: initNav(60.5, 64.0, 0.5, 2.5))
  task.walkToShaft(ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true), input, query)
  doAssert task.nav.targetY == -999.0, "intermediate hop must use surface-following Y"
  task.nav.failed = true
  task.walkToShaft(ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true), input, query)
  doAssert task.nav.targetY == -999.0, "perimeter detour must use surface-following Y"
  doAssert task.mineShaftRetries == 1, "detour should bump retry counter"

block signedMineReturnHopsFollowSurfaceY:
  # #180: surface-home-leg hops and detours follow the surface; final approach keeps exact h.y.
  var input: ActorInput
  var query: Option[BotQueryReq]
  var task = BotTask(kind: tkMineResource, minePhase: mnReturnSurface, mineSign: some((60, 64, 0)),
    mineHome: some((0, 64, 0)), mineWaypoints: @[(0, 64, 0)], nav: initNav(0.5, 64.0, 0.5, 2.5))
  task.walkBack(ActorView(x: 60.5, y: 64.0, z: 0.5, onGround: true), input, query)
  doAssert task.nav.targetY == -999.0, "return intermediate hop must use surface-following Y"
  task.nav.failed = true
  task.walkBack(ActorView(x: 60.5, y: 64.0, z: 0.5, onGround: true), input, query)
  doAssert task.nav.targetY == -999.0, "return perimeter detour must use surface-following Y"
  doAssert task.mineShaftRetries == 1, "return detour should bump retry counter"

block craftLanternAndStoneSlabPlanIntermediates:
  # #185: lantern plans expand iron_nugget/torch intermediates before the final craft.
  var actor = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var craft = BotTask()
  craft.startCrafting(actor, "lantern", 2)
  craft.handleCraftReply(actor, "craftIngredients",
    """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"items":{"iron_ingot":4,"coal":2,"oak_planks":4}}]}""")
  craft.handleCraftReply(actor, "findBlocks", """{"rows":[{"x":2,"y":64,"z":0}]}""")
  doAssert not craft.finished, craft.message
  doAssert craft.withdrawQueue == @[
    ((1, 64, 0), "iron_ingot", 2), ((1, 64, 0), "coal", 1), ((1, 64, 0), "oak_planks", 2)],
    $craft.withdrawQueue
  doAssert craft.craftQueue == @[("iron_nugget", 2), ("stick", 1), ("torch", 1), ("lantern", 2)],
    $craft.craftQueue

  # stone_brick_slab maps to the exact stone_bricks base block.
  var slab = BotTask()
  slab.startCrafting(actor, "stone_brick_slab", 6)
  slab.handleCraftReply(actor, "craftIngredients",
    """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"items":{"stone_bricks":8}}]}""")
  slab.handleCraftReply(actor, "findBlocks", """{"rows":[{"x":2,"y":64,"z":0}]}""")
  doAssert not slab.finished, slab.message
  doAssert slab.withdrawQueue == @[(((1, 64, 0), "stone_bricks", 3))], $slab.withdrawQueue
  doAssert slab.craftQueue == @[("stone_brick_slab", 1)], $slab.craftQueue

block placeSignHeadroomRejectionNamesCoordsAndBlocks:
  # #185: the headroom rejection names the target coordinates and observed blocks.
  var view = ActorView(x: -11.5, y: 72, z: 9.5, tick: 10, onGround: true)
  var task = BotTask(kind: tkPlaceSign, targetPos: (-12, 72, 9), signPhase: sgInspectSpot)
  task.handlePlaceSignReply(view, "region", "-12,71,9,chest")
  doAssert task.finished and not task.ok, task.message
  doAssert "(-12,72,9)" in task.message, task.message
  doAssert "below=chest" in task.message, task.message

block placeSignSpeciesSelectionAccountsForStickPlankCost:
  # #285: carrying 6 oak_planks and no sticks anywhere, a chest of 8 spruce_planks must be
  # chosen (needPlanks=8) instead of failing on the 6-plank oak shortfall.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  view.inventory.add InvItem(item: "oak_planks", slot: 0, count: 6)
  var task = BotTask(kind: tkPlaceSign, targetPos: (5, 64, 5), signPhase: sgCheckChests,
    deadlineTick: 100000)
  task.handlePlaceSignReply(view, "craftIngredients",
    """{"ok":true,"chests":[{"x":3,"y":64,"z":0,"items":{"spruce_planks":8}}]}""")
  doAssert not task.finished, task.message
  doAssert task.targetItem == "spruce_sign", task.targetItem
  doAssert task.craftQueue.len > 0 and task.craftQueue[^1].item == "spruce_sign", $task.craftQueue
  doAssert task.withdrawQueue.len > 0 and task.withdrawQueue[0].item == "spruce_planks",
    $task.withdrawQueue

block placeSignWalkChestResetsNavAfterUnreachableDrop:
  # #285: an unreachable first chest drops entry 0 and re-points nav at entry 1, so the
  # remaining withdrawal isn't dropped immediately on the next tick.
  var view = ActorView(x: 0.5, y: 64, z: 0.5, tick: 10, onGround: true)
  var task = BotTask(kind: tkPlaceSign, targetPos: (5, 64, 5), signPhase: sgWalkChest,
    deadlineTick: 100000,
    withdrawQueue: @[((20, 64, 0), "oak_planks", 4), ((30, 64, 0), "spruce_planks", 8)])
  task.nav = initNav(20.5, 64.0, 0.5, 3.0)
  task.nav.failed = true
  var input: ActorInput
  var q: Option[BotQueryReq]
  task.stepPlaceSign(view, input, q, initTable[string, int32]())
  doAssert task.withdrawQueue.len == 1, $task.withdrawQueue
  doAssert task.withdrawQueue[0].item == "spruce_planks", $task.withdrawQueue
  doAssert not task.nav.failed, "nav must be reset for the next chest"
  doAssert task.nav.targetX == 30.5 and task.nav.targetZ == 0.5,
    "nav must point at the second chest"
