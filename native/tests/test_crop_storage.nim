## Exercise the ordinary farm and upkeep paths with split storage and a harvested backlog.

import
  std/[json, options, strutils, tables],
  bot/[crop_storage, farming, storage_sites, types, upkeep, upkeep_plan]

const
  Primary: BlockPos = (-17, 67, -346)
  Deck: BlockPos = (-39, 64, -332)
  Stock = """{"ok":true,"chests":[{"x":-17,"y":67,"z":-346,"items":{"wheat_seeds":1728}}]}"""
  Labels = """{"ok":true,"chests":[{"x":-17,"y":67,"z":-346,"labels":["Food & Crops"]},
    {"x":-39,"y":64,"z":-332,"labels":["Food & Crops"]}]}"""
  Empty = """{"ok":true,"block":"chest","containerSlots":27,"items":[]}"""

proc fullReply(): string =
  ## Return a capacity-checked, fully occupied primary chest.
  var slots = newJArray()
  for slot in 0..<27:
    slots.add %*{"slot": slot, "item": "wheat_seeds", "count": 64, "maxCount": 64}
  $(%*{"ok": true, "block": "chest", "containerSlots": 27, "items": slots})

proc removeCarried(view: var ActorView, item: string, count: int) =
  ## Apply a host transfer or recipe to the fixture's physical inventory stacks.
  var remaining = count
  for s in view.inventory.mitems:
    if s.item != item: continue
    let moved = min(s.count, remaining)
    s.count -= moved
    remaining -= moved
    if remaining == 0: break
  doAssert remaining == 0
  for i in countdown(view.inventory.high, 0):
    if view.inventory[i].count == 0: view.inventory.delete(i)

proc backlog(): ActorView =
  ## Reproduce the 35 occupied slots and harvested totals measured on Softmax.
  result = ActorView(name: "CropTest", x: -18.5, y: 67, z: -346.5, tick: 100, onGround: true)
  for slot in 0..<35:
    let item = if slot < 18: "wheat_seeds" elif slot < 25: "wheat" elif slot == 25: "bread"
               else: "diamond_pickaxe"
    let count = if slot < 25: 64 elif slot == 25: 8 else: 1
    result.inventory.add InvItem(slot: slot, item: item, count: count)

block farmBanksAtSecondaryAndHonorsPartialReceipts:
  var
    view = backlog()
    task: BotTask
    input: ActorInput
    query: Option[BotQueryReq]
  task.startFarming(view, bed = some((-25, 67, -347)))
  doAssert task.farmPhase == fmFindChestOut
  for (kind, reply) in [("craftIngredients", Stock), ("chestDestinations", Labels),
                       ("inspect", fullReply()), ("inspect", Empty)]:
    query.reset()
    task.stepFarming(view, input, query)
    doAssert query.get().kind == kind
    if kind == "inspect": doAssert parseJson(query.get().payload).hasKey("x")
    task.handleFarmReply(view, kind, reply)
  task.stepFarming(view, input, query)
  doAssert task.targetChest == some(Deck) and task.targetItem == "wheat_seeds"
  view.x = Deck.x.float + 1.5
  view.y = Deck.y.float
  view.z = Deck.z.float + 0.5
  task.stepFarming(view, input, query)
  task.stepFarming(view, input, query)
  doAssert parseJson(query.get().payload)["count"].getInt == 64
  view.removeCarried("wheat_seeds", 13)
  task.handleFarmReply(view, "interact", """{"ok":true,"moved":13}""")
  doAssert task.farmPhase == fmPlanDeposit and task.farmStoredCrops == 13
  task.stepFarming(view, input, query)
  doAssert task.targetChest == some(Deck) and task.cropShelves[1].space["wheat_seeds"] == 51

block verifiedDropoffStockPrecedesSeedDeposit:
  const
    Dropoff: BlockPos = (-12,71,3)
    Misc: BlockPos = (-4,71,4)
  let view = ActorView(x: 2.5, y: 70.5, z: 7.8, onGround: true,
    inventory: @[InvItem(item: "wheat_seeds", count: 23)])
  var task: BotTask
  task.startBaseUpkeep(view)
  let labels = """{"ok":true,"chests":[{"x":-12,"y":71,"z":3,"labels":["Dropoff"]},
    {"x":-4,"y":71,"z":4,"labels":["Misc"]},{"x":2,"y":71,"z":6,"labels":["Food & Crops"]}]}"""
  let snow = """{"ok":true,"block":"chest","containerSlots":27,"items":[
    {"item":"snowball","count":16,"maxCount":16},{"item":"snowball","count":16,"maxCount":16},
    {"item":"snowball","count":16,"maxCount":16},{"item":"snowball","count":14,"maxCount":16}]}"""
  for (kind, reply) in [("craftIngredients", """{"ok":true,"chests":[]}"""),
      ("chestDestinations", labels), ("inspect", snow), ("inspect", Empty), ("inspect", Empty),
      ("region", "error: room unavailable")]:
    task.handleUpkeepReply(view, kind, reply)
  task.planUpkeepStep(view)
  doAssert task.upkeepPhase == ukWalkDropoff and task.targetChest == some(Dropoff)
  doAssert task.upkeepSortDest == some(Misc) and task.upkeepSortCount == 62

block upkeepBakesAndClearsCarriedBacklog:
  var
    view = backlog()
    task: BotTask
    input: ActorInput
    query: Option[BotQueryReq]
    crafted = 0
    stored: Table[string, int]
  let ids = initTable[string, int32]()
  task.startBaseUpkeep(view)
  let markedRoom = parseJson(Labels)
  markedRoom["chests"].add %*{"x": -16, "y": 67, "z": -346, "labels": ["Dropoff"]}
  for (kind, reply) in [("craftIngredients", Stock), ("chestDestinations", $markedRoom),
                       ("inspect", fullReply()), ("inspect", Empty), ("inspect", Empty)]:
    task.handleUpkeepReply(view, kind, reply)
  doAssert task.upkeepPhase == ukStorageRoom and task.cropShelves.len == 2
  # A primary room survey can exclude the deck without erasing its crop capacity.
  task.handleUpkeepReply(view, "region", "error: room unavailable")
  doAssert task.upkeepPhase == ukRefreshStock and task.upkeepBayChecked
  doAssert task.chests.len > 0, "unique labelled Dropoff and storage survive the rejected room scan"
  var tablePos = Deck
  inc tablePos.x
  for _ in 0..<320:
    if task.finished: break
    inc view.tick
    case task.upkeepPhase
    of ukWalkSortChest:
      doAssert task.upkeepSortDest == some(Deck)
      view.x = Deck.x.float + 1.5
      view.y = Deck.y.float
      view.z = Deck.z.float + 0.5
    of ukWalkTable:
      view.x = tablePos.x.float + 0.5
      view.y = tablePos.y.float
      view.z = tablePos.z.float + 0.5
    else: discard
    query.reset()
    task.stepUpkeep(view, input, query, ids)
    if query.isNone: continue
    let request = query.get()
    case request.kind
    of "findBlocks":
      task.handleUpkeepReply(view, request.kind, $(%*{"rows": [
        {"x": tablePos.x, "y": tablePos.y, "z": tablePos.z}]}))
    of "craft":
      doAssert parseJson(request.payload) == %*{"recipe": "minecraft:bread",
        "output": "minecraft:bread", "use": {"minecraft:wheat": 3}}
      view.removeCarried("wheat", 3)
      var added = false
      for s in view.inventory.mitems:
        if s.item == "bread" and s.count < 64:
          inc s.count
          added = true
          break
      if not added: view.inventory.add InvItem(slot: 0, item: "bread", count: 1)
      inc crafted
      task.handleUpkeepReply(view, request.kind, """{"ok":true,"item":"minecraft:bread","crafted":1}""")
    of "interact":
      let transfer = parseJson(request.payload)
      doAssert transfer["direction"].getStr == "deposit" and transfer["x"].getInt == Deck.x
      let item = transfer["item"].getStr.split(':')[1]
      let count = transfer["count"].getInt
      view.removeCarried(item, count)
      stored[item] = stored.getOrDefault(item) + count
      task.handleUpkeepReply(view, request.kind, $(%*{"ok": true, "moved": count}))
    else:
      doAssert false, request.kind
  doAssert task.finished and task.ok
  doAssert crafted == 64 and stored["bread"] == crafted, $crafted & " crafted and " & $stored
  doAssert stored["wheat_seeds"] == 1136 and stored["wheat"] == 448 - 3*crafted - CropWheatReserve
  doAssert view.countCarried("bread") == 8 and view.countCarried("wheat_seeds") == CropSeedReserve
  doAssert view.countCarried("wheat") == CropWheatReserve and view.inventory.len == 12

block expansionNeedsFullVerifiedShelvesAndIndoorAnchor:
  let view = backlog()
  let c = ChestInfo(pos: Primary, slots: 27, occupied: 27,
    labels: @["Food & Crops"], aisle: some((-18, 67, -346)))
  var task: BotTask
  task.startBaseUpkeep(view)
  task.cropShelves = @[c, ChestInfo(pos: Deck, slots:54, occupied:22, labels: @["Food & Crops"])]
  task.chests = @[c]
  doAssert task.upkeepBayChecked and not task.expandCropShelves(view)
  task.cropShelves[1].occupied = 54
  task.planUpkeepStep(view)
  doAssert task.upkeepPhase == ukScanExpand and task.targetChest == some(Primary)
  task.handleUpkeepReply(view, "region", "error: no supported bay")
  doAssert task.upkeepBayChecked and not task.expandCropShelves(view)

block verifiedExpansionBanksCropsInTheSamePass:
  let
    view = backlog()
    bay: BlockPos = (-16, 67, -346)
    full = ChestInfo(pos: Primary, slots: 27, occupied: 27, labels: @["Food & Crops"])
  var task = BotTask(kind: tkBaseUpkeep, upkeepCropExpansion: true,
    upkeepPhase: ukReadBack, targetChest: some(bay), targetItem: "oak_sign",
    labelFacing: "north", upkeepLabel: "Food & Crops", skippedTrees: @[bay],
    cropShelves: @[full], chests: @[full, ChestInfo(pos: bay, slots: 27)])
  task.handleUpkeepReply(view, "inspect", """{"ok":true,"block":"oak_wall_sign","facing":"north",
    "front":["Food & Crops","","",""]}""")
  doAssert task.upkeepPhase == ukWalkSortChest and task.upkeepSortDest == some(bay)
  doAssert task.upkeepSortItem == "wheat_seeds"

block expansionMaterialsUseVerifiedCrafting:
  let view = backlog()
  var
    task = BotTask(kind: tkBaseUpkeep, upkeepCropExpansion: true, upkeepPhase: ukCraftSign,
      upkeepCraftPurpose: "storage sign", woodPrefix: "oak", deadlineTick: 400,
      craftQueue: @[("oak_sign", 1)])
    input: ActorInput
    query: Option[BotQueryReq]
  task.stepUpkeep(view, input, query, initTable[string, int32]())
  doAssert query.get().kind == "craft" and not input.craft
  doAssert parseJson(query.get().payload) == %*{"recipe": "minecraft:oak_sign",
    "output": "minecraft:oak_sign", "use": {"minecraft:oak_planks": 6, "minecraft:stick": 1}}
  task.handleUpkeepReply(view, "craft", """{"ok":false,"error":"no inventory space"}""")
  doAssert task.upkeepBayChecked and task.craftQueue.len == 0 and task.upkeepPhase == ukRefreshStock

block upkeepKitKeepsWaterBucketCarried:
  # #145: the base upkeep kit must keep one water_bucket on hand for P0 fire/lava/fall
  # saves, pulling one from a base chest when the bot carries none.
  let gearChest = ChestInfo(pos: (2, 70, 6), slots: 27, occupied: 2,
    labels: @["Tools & Gear"], items: {"water_bucket": 1, "cooked_beef": 8}.toTable)
  let view = ActorView(x: 2.5, y: 70.5, z: 7.8, onGround: true, tick: 100,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1)])
  var task: BotTask
  task.startBaseUpkeep(view)
  task.chests = @[gearChest]
  task.upkeepExpandChecked = true
  task.planUpkeepStep(view)
  var hasBucket = false
  for w in task.withdrawQueue:
    if w.item == "water_bucket": hasBucket = true
  doAssert hasBucket, "upkeep kit should pull a water_bucket from the base chest"

block upkeepPullsSparePickaxeWhenCarriedOneIsWorn:
  # #149: an inventoryGear audit marking the carried pickaxe <25% durability
  # must pull a spare pickaxe from base chests during kit prep.
  let gearChest = ChestInfo(pos: (2, 70, 6), slots: 27, occupied: 1,
    labels: @["Tools & Gear"], items: {"iron_pickaxe": 1}.toTable)
  let view = ActorView(x: 2.5, y: 70.5, z: 7.8, onGround: true, tick: 100,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1)])
  var task: BotTask
  task.startBaseUpkeep(view)
  task.chests = @[gearChest]
  task.upkeepExpandChecked = true
  task.upkeepPhase = ukCheckGear
  task.handleUpkeepReply(view, "gearAudit", """{"ok":true,"inventoryGear":[
    {"item":"iron_pickaxe","slot":0,"enchanted":false,"damage":200,"maxDamage":253}]}""")
  var sparePulled = false
  for w in task.withdrawQueue:
    if w.item in ["diamond_pickaxe", "iron_pickaxe", "stone_pickaxe"]: sparePulled = true
  doAssert sparePulled, "worn (<25%) carried pickaxe should trigger a spare pickaxe pull"

block upkeepKeepsHealthyPickaxeWithoutSpare:
  # #149: a carried pickaxe with >=25% remaining durability needs no extra spare.
  let gearChest = ChestInfo(pos: (2, 70, 6), slots: 27, occupied: 1,
    labels: @["Tools & Gear"], items: {"iron_pickaxe": 1}.toTable)
  let view = ActorView(x: 2.5, y: 70.5, z: 7.8, onGround: true, tick: 100,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1)])
  var task: BotTask
  task.startBaseUpkeep(view)
  task.chests = @[gearChest]
  task.upkeepExpandChecked = true
  task.upkeepPhase = ukCheckGear
  task.handleUpkeepReply(view, "gearAudit", """{"ok":true,"inventoryGear":[
    {"item":"iron_pickaxe","slot":0,"enchanted":false,"damage":100,"maxDamage":253}]}""")
  doAssert task.upkeepHasHealthyPick, "100/253 damage leaves >=25% durability"
  for w in task.withdrawQueue:
    doAssert not w.item.endsWith("_pickaxe"), "healthy pickaxe should not pull a spare: " & w.item
  for c in task.craftQueue:
    doAssert not c.item.endsWith("_pickaxe"), "healthy pickaxe should not craft a spare: " & c.item

block upkeepStowNeverDumpsWaterBucket:
  # #145: inventory stow must never stash a carried water_bucket (P0 saves need it).
  let gearChest = ChestInfo(pos: (2, 70, 6), slots: 27, occupied: 1,
    labels: @["Tools & Gear"], items: {"stone": 40}.toTable)
  let view = ActorView(x: 2.5, y: 70.5, z: 7.8, onGround: true, tick: 100,
    inventory: @[InvItem(item: "water_bucket", count: 1), InvItem(item: "cobblestone", count: 64)])
  var task: BotTask
  task.startBaseUpkeep(view)
  task.chests = @[gearChest]
  task.upkeepExpandChecked = true
  task.upkeepKitChecked = true
  task.planUpkeepStep(view)
  for w in task.withdrawQueue:
    doAssert w.item != "water_bucket", "stow must never dump a carried water_bucket"

block hayBlockClassifiedAsFoodAndCrops:
  doAssert classifyItemCategory("hay_block") == "Food & Crops"
  doAssert ChestInfo(labels: @["Food & Crops"]).matchRank("hay_block") > 0

block compressesFullShelfWheatToHay:
  var view = ActorView(x: -18.5, y: 67, z: -346.5, tick: 100, onGround: true)
  view.inventory.add InvItem(slot: 0, item: "wheat", count: 14)
  for i in 0..<6:
    view.inventory.add InvItem(slot: i + 1, item: "bread", count: if i < 5: 64 else: 61)
  for i in 0..<28:
    let item = if i mod 3 == 0: "wheat_seeds" elif i mod 3 == 1: "paper" else: "sugar_cane"
    view.inventory.add InvItem(slot: i + 7, item: item, count: 64)
  doAssert view.inventory.len == 35
  let shelf = ChestInfo(pos: Primary, slots: 27, occupied: 27,
    labels: @["Food & Crops"], items: {"wheat": 448, "wheat_seeds": 1280}.toTable)
  var task: BotTask
  task.startBaseUpkeep(view)
  task.cropShelves = @[shelf]
  task.chests = @[shelf]
  task.upkeepBayChecked = true
  task.upkeepCropExpansion = true
  task.planUpkeepStep(view)
  doAssert task.upkeepPhase == ukFindTable
  doAssert task.craftQueue == @[("hay_block", 1)]
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.upkeepPhase = ukCraftSign
  task.craftQueue = @[("hay_block", 1)]
  task.stepUpkeep(view, input, query, initTable[string, int32]())
  doAssert query.get().kind == "craft"
  doAssert parseJson(query.get().payload) == %*{"recipe": "minecraft:hay_block",
    "output": "minecraft:hay_block", "use": {"minecraft:wheat": 9}}
  task.upkeepPhase = ukWithdrawSign
  task.withdrawQueue = @[(Primary, "wheat", 64)]
  task.handleUpkeepReply(view, "interact", """{"ok":true,"moved":64}""")
  doAssert task.cropShelves[0].occupied == 26
  doAssert task.cropShelves[0].items["wheat"] == 384
  view.inventory[0].count = 1
  view.inventory.add InvItem(slot: 35, item: "hay_block", count: 8)
  task.upkeepHayBatches = 1
  doAssert task.compressWheatToHay(view)
  doAssert task.upkeepPhase == ukWalkSortChest
  doAssert task.upkeepSortItem == "hay_block"

block fullPackNoChangesReportsFullStorageFailure:
  var view = ActorView(x: -18.5, y: 67, z: -346.5, tick: 100, onGround: true)
  for i in 0..<35:
    view.inventory.add InvItem(slot: i, item: "wheat_seeds", count: 64)
  let shelf = ChestInfo(pos: Primary, slots: 27, occupied: 27,
    labels: @["Food & Crops"], items: {"wheat_seeds": 1728}.toTable)
  var task: BotTask
  task.startBaseUpkeep(view)
  task.cropShelves = @[shelf]
  task.chests = @[shelf]
  task.upkeepBayChecked = true
  task.upkeepCropExpansion = true
  task.upkeepKitChecked = true
  task.upkeepExpandChecked = true
  task.planUpkeepStep(view)
  doAssert task.finished and not task.ok
  doAssert "Shared storage is full" in task.message

block partialStashStillReportsFullStorage:
  # #196: a partial stash (1-2 items) must still surface the shared-storage-full suffix
  # so #195's backoff + LLM hint trigger even when upkeep squeezes items into a full pack.
  var view = ActorView(x: -18.5, y: 67, z: -346.5, tick: 100, onGround: true)
  for i in 0..<35:
    view.inventory.add InvItem(slot: i, item: "wheat_seeds", count: 64)
  let shelf = ChestInfo(pos: Primary, slots: 27, occupied: 27,
    labels: @["Food & Crops"], items: {"wheat_seeds": 1728}.toTable)
  var task: BotTask
  task.startBaseUpkeep(view)
  task.cropShelves = @[shelf]
  task.chests = @[shelf]
  task.upkeepBayChecked = true
  task.upkeepCropExpansion = true
  task.upkeepKitChecked = true
  task.upkeepExpandChecked = true
  task.upkeepStashedItems = 2
  task.planUpkeepStep(view)
  doAssert task.finished and task.ok
  doAssert "Shared storage is full" in task.message, task.message
