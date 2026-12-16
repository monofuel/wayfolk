## Survival post-death equipment recovery (#26) and creeper-explosion chest/crater salvage in Nim.
## - Death recovery reads `Survival.inspect().lastDeath`, respects `keepInventory`, detects hostiles
##   camping the dropped items, lures/kites campers clear (especially creepers or when unarmed) before
##   looping back with A* `stepNav` to snatch & re-equip gear, and preserves `lastDeath` until safe.
## - Explosion salvage sweeps spilled items before 5-minute despawn, stashes them in a surviving chest
##   or crafts & places a replacement chest from salvaged/carried wood, and fills the blast crater floor.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  DeathWeapons = [
    "netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe", "trident"
  ]
  CraterFillers = [
    "dirt", "coarse_dirt", "cobblestone", "cobbled_deepslate", "stone", "deepslate",
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks",
    "acacia_planks", "dark_oak_planks", "mangrove_planks", "cherry_planks"
  ]
  WallFillers = [
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks", "acacia_planks",
    "dark_oak_planks", "mangrove_planks", "cherry_planks", "cobblestone", "stone_bricks",
    "cobbled_deepslate", "stone", "dirt", "coarse_dirt"
  ]
  SalvagePlaceOffsets = [
    (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1),
    (1, 0, 1), (-1, 0, 1), (1, 0, -1), (-1, 0, -1),
    (2, 0, 0), (-2, 0, 0), (0, 0, 2), (0, 0, -2),
    (1, 1, 0), (-1, 1, 0), (0, 1, 1), (0, 1, -1),
    (1, -1, 0), (-1, -1, 0), (0, -1, 1), (0, -1, -1)
  ]

proc totalCarriedItems(view: ActorView): int =
  ## Sum total item count across all inventory slots.
  for entry in view.inventory:
    result += entry.count

proc findCarriedWeaponSlot(view: ActorView): int =
  ## Return inventory slot of the best carried melee weapon, or -1 if unarmed.
  for w in DeathWeapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc hasCarriedArmor(view: ActorView): bool =
  ## Return true when carrying any unequipped armor piece in main inventory.
  for entry in view.inventory:
    if entry.item.endsWith("_helmet") or entry.item.endsWith("_chestplate") or
       entry.item.endsWith("_leggings") or entry.item.endsWith("_boots"):
      return true
  false

proc findCarriedCraterFiller(view: ActorView): string =
  ## Pick the best carried block to patch a blast crater floor.
  for item in CraterFillers:
    if view.countCarried(item) > 0:
      return item
  ""

proc findCarriedWallFiller(view: ActorView): string =
  ## Prefer planks/cobblestone over dirt when patching a blown-out exterior wall breach.
  for item in WallFillers:
    if view.countCarried(item) > 0:
      return item
  findCarriedCraterFiller(view)

proc isWallStructureBlock(b: string): bool =
  ## True for solid building wall/roof blocks (excluding doors, chests, torches, and terrain dirt).
  if b == "" or b.endsWith("_door") or b in ["air", "cave_air", "void_air", "grass_block", "dirt",
      "coarse_dirt", "chest", "trapped_chest", "barrel", "crafting_table", "furnace", "torch", "wall_torch"]:
    return false
  b.endsWith("_planks") or b.endsWith("_log") or b.endsWith("_wood") or b.endsWith("_fence") or
    b.endsWith("_bricks") or b.endsWith("_terracotta") or b.endsWith("_concrete") or
    b in ["cobblestone", "mossy_cobblestone", "cobbled_deepslate", "stone", "bricks",
          "sandstone", "deepslate", "glass", "glass_pane", "andesite", "diorite", "granite"]

proc isCraterReplaceable(b: string): bool =
  b in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "snow"]

proc chooseSafeLureYaw(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick a walkable lure/kite heading using `safeDirMask` so we never sprint into lava or cliffs.
  var dx = wantX
  var dz = wantZ
  if view.nearLava:
    dx += view.lavaRepelX * 2.5
    dz += view.lavaRepelZ * 2.5
  if abs(dx) + abs(dz) < 0.05:
    dx = 1.0
    dz = 0.0
  let norm = hypot(dx, dz)
  dx /= norm
  dz /= norm

  const compassDirs = [
    (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
    (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
  ]
  if view.safeDirMask != 0'u8:
    var bestDot = 0.1
    var bestX = dx
    var bestZ = dz
    for i, d in compassDirs:
      if (view.safeDirMask and (1'u8 shl i)) == 0'u8: continue
      let score = d[0] * dx + d[1] * dz
      if score > bestDot:
        bestDot = score
        bestX = d[0]
        bestZ = d[1]
    if bestDot > 0.1:
      return radToDeg(arctan2(-bestX, bestZ)).float32
  radToDeg(arctan2(-dx, dz)).float32

proc startDeathRecovery*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start checking for a recent death and recovering dropped equipment safely.
  task = BotTask(
    kind: tkDeathRecovery,
    status: "checking recent death record",
    startedTick: view.tick,
    deadlineTick: view.tick + 2200,
    deathPhase: drInspect,
    deathStartInvCount: totalCarriedItems(view),
    deathDroppedCount: 0,
    deathRetries: 0,
    deathLureTicks: 0,
    deathLureAttempts: 0,
    deathSnatchGrace: 0,
    deathLureSide: 1,
    replyRecipient: recipient
  )

proc finishDeathRecovery(task: var BotTask, ok: bool, msg: string) =
  ## Complete death recovery with an honest outcome.
  task.finished = true
  task.ok = ok
  task.message = msg

proc hasRemainingDeathDrops(task: BotTask, view: ActorView): bool =
  ## True when any unskipped dropped item remains near `deathPos`.
  let p = task.deathPos
  for d in view.drops:
    if abs(d.y - view.y) > 7.5: continue
    if dist2(d.x, d.z, p.x.float64 + 0.5, p.z.float64 + 0.5) > 9.5: continue
    let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
    if dp notin task.clearCells:
      return true
  false

proc beginCamperLure(task: var BotTask, view: ActorView, reason: string) =
  ## Switch into tactical lure-away mode to pull a camping hostile clear of `deathPos`.
  inc task.deathLureAttempts
  task.deathLureTicks = 0
  task.deathLureSide = if (task.deathLureAttempts mod 2) == 1: 1 else: -1
  task.nav.radius = 0
  task.status = reason
  task.deathPhase = drLureCamper

proc handleDeathReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for post-death equipment recovery.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.deathPhase
  of drInspect:
    try:
      let doc = parseJson(reply)
      let curDim = doc{"dimension"}.getStr("minecraft:overworld")
      let ld = doc{"lastDeath"}
      if ld == nil or ld.kind != JObject:
        finishDeathRecovery(task, true, "No recent death record to recover from.")
        return
      let keepInv = ld{"keepInventory"}.getBool(false)
      let dropped = ld{"droppedCount"}.getInt(0)
      let deathDim = ld{"dimension"}.getStr(curDim)
      let dx = ld{"x"}.getFloat(view.x)
      let dy = ld{"y"}.getFloat(view.y)
      let dz = ld{"z"}.getFloat(view.z)
      task.deathPos = (floor(dx).int, floor(dy).int, floor(dz).int)
      task.deathDroppedCount = dropped
      task.deathStartInvCount = totalCarriedItems(view)
      if keepInv or dropped <= 0:
        task.deathSummary = "Respawned with inventory intact."
        task.deathPhase = drClear
        return
      if deathDim != curDim:
        task.deathSummary = &"Dropped {dropped} item(s) in {deathDim} at ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}); can't reach that dimension automatically."
        task.deathPhase = drClear
        return
      task.nav = initNav(dx, dy, dz, 1.8)
      task.status = &"returning to death site ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}) to recover {dropped} item(s)"
      task.deathPhase = drWalk
    except CatchableError:
      finishDeathRecovery(task, false, "Could not inspect death recovery state.")

  of drEquipArmor:
    var equippedNow = 0
    try:
      equippedNow = parseJson(reply){"equipped"}.getInt(0)
    except CatchableError:
      discard
    task.deathArmorEquipped += equippedNow
    task.deathLastArmorTick = view.tick
    if hasRemainingDeathDrops(task, view) and task.pickupTicks < 220 and view.tick < task.deadlineTick:
      task.status = "sweeping remaining dropped equipment"
      task.deathPhase = drSweep
      return
    let gained = max(0, totalCarriedItems(view) + task.deathArmorEquipped - task.deathStartInvCount)
    if gained > 0:
      task.deathSummary = &"Returned to ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}) and recovered {gained} dropped item(s)."
    else:
      task.deathSummary = &"Checked the death site at ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}), but no dropped items remained to pick up."
    task.deathPhase = drClear

  of drClear:
    let msg = if task.deathSummary != "": task.deathSummary else: "Finished post-death recovery."
    finishDeathRecovery(task, true, msg)

  else:
    discard

proc stepDeathRecovery*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step post-death equipment recovery by one game tick, handling corpse-camping hostiles safely.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    let gained = max(0, totalCarriedItems(view) - task.deathStartInvCount)
    if gained > 0:
      task.deathPhase = drEquipArmor
    else:
      task.deathSummary = &"Timed out recovering dropped gear from ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z})."
      task.deathPhase = drClear
    return

  # Select any recovered weapon as soon as we pick it up!
  let wepSlot = findCarriedWeaponSlot(view)
  if wepSlot >= 0 and wepSlot < 9 and view.selectedSlot != wepSlot:
    input.selectSlot = wepSlot.int8

  # Emergency 20 Hz creeper protection: never let a swelling creeper detonate on top of our dropped gear!
  if view.threatCreeperSwelling and task.deathPhase in [drWalk, drSweep]:
    beginCamperLure(task, view, "luring swelling creeper away from dropped gear")
    return

  case task.deathPhase
  of drInspect:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of drWalk:
    let p = task.deathPos
    let dToDeath = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)

    # Check if a live hostile is camping the death spot before we walk unarmed into its melee reach!
    if view.threatPresent and task.deathLureAttempts < 3 and task.deathSnatchGrace <= 0:
      let tx = view.x + view.threatDx.float64
      let tz = view.z + view.threatDz.float64
      let threatFromDeath = dist2(tx, tz, p.x.float64 + 0.5, p.z.float64 + 0.5)
      let unarmed = findCarriedWeaponSlot(view) < 0
      let camperClose =
        (view.threatCreeper and threatFromDeath <= 8.5 and view.threatDist <= 10.0'f32) or
        (unarmed and threatFromDeath <= 6.5 and view.threatDist <= 6.5'f32)
      if camperClose:
        beginCamperLure(task, view,
          if view.threatCreeper: "luring camping creeper away from dropped gear"
          else: "luring corpse-camping hostile away from dropped gear")
        return

    if task.deathSnatchGrace > 0:
      dec task.deathSnatchGrace

    if dToDeath <= 2.2 or stepNav(view, task.nav, input, outQuery):
      task.pickupTicks = 0
      task.chopTicks = 0
      task.clearCells.setLen(0)
      task.nav.radius = 0
      task.status = "sweeping dropped equipment"
      task.deathPhase = drSweep
    elif task.nav.failed:
      if task.deathRetries == 0:
        # Retry targeting the surface / water surface above `(p.x, p.z)` (items dropped underwater float up!).
        inc task.deathRetries
        task.nav = initNav(p.x.float64 + 0.5, -999.0, p.z.float64 + 0.5, 3.0)
      elif task.deathRetries == 1:
        inc task.deathRetries
        task.nav = initNav(p.x.float64 + 0.5, -999.0, p.z.float64 + 0.5, 5.0)
      else:
        task.deathSummary = &"Could not reach the death site at ({p.x}, {p.y}, {p.z}) to recover dropped gear."
        task.deathPhase = drClear

  of drLureCamper:
    inc task.deathLureTicks
    let p = task.deathPos
    let deathCx = p.x.float64 + 0.5
    let deathCz = p.z.float64 + 0.5
    let tx = if view.threatPresent: view.x + view.threatDx.float64 else: deathCx
    let tz = if view.threatPresent: view.z + view.threatDz.float64 else: deathCz
    let threatFromDeath = dist2(tx, tz, deathCx, deathCz)
    let threatDist = if view.threatPresent: view.threatDist.float64 else: 16.0

    # Phase 1: draw the camper diagonally away from both itself and the loot pile so it chases us clear of deathPos.
    let drawnClear =
      (not view.threatCreeperSwelling) and
      ((not view.threatPresent and task.deathLureTicks >= 14) or
       (threatFromDeath >= 4.5 and threatDist >= 3.0 and task.deathLureTicks >= 18) or
       (task.deathLureTicks >= 40 and threatDist >= 2.8))

    if drawnClear:
      # Arc around the opposite flank back to deathPos and sprint-snatch the dropped gear!
      let vx = deathCx - tx
      let vz = deathCz - tz
      let vn = max(0.05, hypot(vx, vz))
      let side = float64(-task.deathLureSide)
      let flankX = deathCx + (-vz / vn) * 2.2 * side
      let flankZ = deathCz + (vx / vn) * 2.2 * side
      task.deathSnatchGrace = 75
      task.pickupTicks = 0
      task.chopTicks = 0
      task.clearCells.setLen(0)
      task.nav = initNav(
        if dist2(view.x, view.z, deathCx, deathCz) > 4.5: flankX else: deathCx,
        p.y.float64,
        if dist2(view.x, view.z, deathCx, deathCz) > 4.5: flankZ else: deathCz,
        1.5
      )
      task.status = "looping back around camper to snatch dropped gear"
      task.deathPhase = drSweep
      return

    var awayX = view.x - tx
    var awayZ = view.z - tz
    let n = hypot(awayX, awayZ)
    if n > 0.05:
      awayX /= n
      awayZ /= n
    else:
      awayX = 1.0
      awayZ = 0.0
    # Blend a lateral component so we peel off the line to deathPos and stay inside finite arenas/paths.
    if view.blocked and (task.deathLureTicks mod 6 == 0):
      task.deathLureSide = -task.deathLureSide
    let side = float64(task.deathLureSide)
    let wantX = awayX * 0.78 + (-awayZ * side) * 0.62
    let wantZ = awayZ * 0.78 + (awayX * side) * 0.62
    input.yaw = chooseSafeLureYaw(view, wantX, wantZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true

  of drSweep:
    inc task.pickupTicks
    if task.deathSnatchGrace > 0:
      dec task.deathSnatchGrace

    # Equip any recovered armor immediately during the sweep so corpse-campers hit armored defense!
    if hasCarriedArmor(view) and (view.tick - task.deathLastArmorTick >= 15):
      task.deathLastArmorTick = view.tick
      task.status = "equipping recovered armor"
      task.deathPhase = drEquipArmor
      return

    # If critically low HP and still unarmed with a hostile in melee reach, pull away instead of dying in a loop!
    let unarmed = findCarriedWeaponSlot(view) < 0
    if unarmed and view.health <= 8.0'f32 and view.threatPresent and view.threatDist <= 3.5'f32 and
        task.deathLureAttempts < 3:
      beginCamperLure(task, view, "backing off from camper before finishing gear pickup")
      return

    var bestDrop: Option[DropInfo]
    var bestScore = 15.0
    let p = task.deathPos
    for d in view.drops:
      if abs(d.y - view.y) > 7.5: continue
      if dist2(d.x, d.z, p.x.float64 + 0.5, p.z.float64 + 0.5) > 9.5: continue
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      if dp in task.clearCells: continue
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      let bias =
        if unarmed and (d.item.endsWith("_sword") or d.item.endsWith("_axe") or d.item == "trident"): -3.5
        elif isSalvageValuable(d.item): 0.0
        else: 2.5
      if dist + bias < bestScore:
        bestScore = dist + bias
        bestDrop = some(d)

    if bestDrop.isSome and task.pickupTicks < 220:
      let d = bestDrop.get()
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      if dp != task.targetPos:
        task.targetPos = dp
        task.chopTicks = 0
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      if dist <= 2.4 and abs(d.y - view.y) <= 1.2:
        aimAt(view, d.x, d.y, d.z, input)
        input.forward = 1.0'f32
        input.sprint = true
        if (view.blocked or d.y > view.y + 0.4) and view.onGround:
          input.jump = true
        inc task.chopTicks
        if task.chopTicks > 95:
          task.clearCells.add dp
          task.chopTicks = 0
          task.nav.radius = 0
        return
      if dist2(task.nav.targetX, task.nav.targetZ, d.x, d.z) > 1.2 or task.nav.radius == 0:
        task.nav = initNav(d.x, d.y, d.z, 1.0)
        task.chopTicks = 0
      inc task.chopTicks
      if stepNav(view, task.nav, input, outQuery):
        task.nav.radius = 0
      elif task.nav.failed:
        task.nav.radius = 0
        if task.chopTicks > 105:
          task.clearCells.add dp
          task.chopTicks = 0
      elif task.chopTicks > 105:
        task.clearCells.add dp
        task.chopTicks = 0
        task.nav.radius = 0
      return

    # If we arrived after a flank lure and haven't actually reached deathPos yet, walk directly onto deathPos first!
    let dToDeath = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if dToDeath > 2.5 and task.pickupTicks < 180:
      if dist2(task.nav.targetX, task.nav.targetZ, p.x.float64 + 0.5, p.z.float64 + 0.5) > 1.5 or task.nav.radius == 0:
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 1.5)
      discard stepNav(view, task.nav, input, outQuery)
      return
    if dToDeath > 4.0 and totalCarriedItems(view) <= task.deathStartInvCount:
      finishDeathRecovery(task, false, "Could not reach death site yet; keeping death marker to retry.")
      return

    if task.pickupTicks < 10:
      return
    task.deathPhase = drEquipArmor

  of drEquipArmor:
    let req = %*{"action": "equipArmor", "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of drClear:
    outQuery = some(BotQueryReq(kind: "clearLastDeath", payload: "", radius: 0))

proc startSalvageDrops*(task: var BotTask, view: ActorView, recipient = "", repairCrater = true) =
  ## Sweep loose spilled items (e.g. from a creeper-destroyed chest) before 5-minute despawn,
  ## store them in a surviving or newly crafted chest, and optionally patch the blast crater floor.
  var startInv = initTable[string, int]()
  for e in view.inventory:
    startInv[e.item] = startInv.getOrDefault(e.item) + e.count
  task = BotTask(
    kind: tkSalvageDrops,
    status: "sweeping up spilled items before they despawn",
    startedTick: view.tick,
    deadlineTick: view.tick + 1800,
    salvagePhase: svSweep,
    deathStartInvCount: totalCarriedItems(view),
    barterStartItems: startInv,
    salvageSurfaceY: floor(view.y).int,
    salvageCollected: 0,
    salvageFilled: 0,
    salvageCraftedChest: false,
    salvageRepairCrater: repairCrater,
    salvageCenter: none(BlockPos),
    salvageCraterIdx: 0,
    pickupTicks: 0,
    placeRetries: 0,
    replyRecipient: recipient
  )

proc isSalvageStashTreasure(item: string): bool =
  ## Raw gems, ingots, and ore treasure that should always be safely stashed into a chest during
  ## post-explosion salvage even if the bot accidentally walked over them while fighting a surviving mob.
  item in [
    "diamond", "iron_ingot", "gold_ingot", "emerald", "netherite_ingot", "netherite_scrap",
    "raw_iron", "raw_gold", "lapis_lazuli", "redstone", "ancient_debris"
  ]

proc buildSalvageDepositList(task: var BotTask, view: ActorView) =
  ## Identify every item stack gained during salvage (valuable loot first, keeping a small crater-filler reserve),
  ## plus any loose raw treasure/ingots/gems auto-picked up while fighting beside an exploded chest.
  task.salvageItems.setLen(0)
  var valuables: seq[string]
  var others: seq[string]
  var treasureTotal = 0
  for e in view.inventory:
    let baseKeep = if isSalvageStashTreasure(e.item): 0 else: task.barterStartItems.getOrDefault(e.item)
    let gained = view.countCarried(e.item) - baseKeep
    if gained <= 0: continue
    if e.item in valuables or e.item in others: continue
    if isSalvageStashTreasure(e.item):
      treasureTotal += gained
    if isSalvageValuable(e.item):
      valuables.add e.item
    else:
      others.add e.item
  task.salvageItems = valuables & others
  task.salvageCollected = max(task.salvageCollected, max(treasureTotal, max(0, totalCarriedItems(view) - task.deathStartInvCount)))

proc finishSalvageSummary(task: var BotTask, msgOverride = "") =
  ## Complete spilled-loot salvage with an honest summary of rescued items, chest storage, and crater repairs.
  task.finished = true
  task.ok = task.salvageCollected > 0 or task.salvageFilled > 0 or msgOverride == ""
  if msgOverride != "":
    task.message = msgOverride
    return
  if task.targetChest.isSome:
    let cp = task.targetChest.get()
    let chestWord = if task.salvageCraftedChest: "a newly crafted replacement chest" else: "the chest"
    if task.salvageFilled > 0:
      task.message = &"Rescued {task.salvageCollected} spilled item(s), stored them safely in {chestWord} at ({cp.x}, {cp.y}, {cp.z}), and patched {task.salvageFilled} blast crater/wall block(s)!"
    else:
      task.message = &"Rescued {task.salvageCollected} spilled item(s) and stored them safely in {chestWord} at ({cp.x}, {cp.y}, {cp.z})!"
  elif task.salvageCollected > 0:
    task.message = &"Rescued {task.salvageCollected} spilled item(s) before they could despawn—holding them safely in inventory."
  else:
    task.message = ""

proc canCraftReplacementChest(view: ActorView): bool =
  ## True when we hold enough planks or logs to craft a replacement chest (8 planks, or 12 if also making a table).
  view.countCarried("*_planks") + view.countCarried("*_log") * 4 >= 8

proc findCarriedLogPlankPair(view: ActorView): tuple[logItem, plankItem: string] =
  ## Return (logName, plankName) for any carried log stack.
  for e in view.inventory:
    if e.item.endsWith("_log") and e.count > 0:
      let prefix = e.item[0 ..< e.item.len - "_log".len]
      return (e.item, prefix & "_planks")
  ("", "")

proc finishOrEquipSalvage(task: var BotTask, view: ActorView, msgOverride = "") =
  ## Equip salvaged armor before finishing when items are kept in inventory (e.g. rescued from a gear-stealing mob).
  if msgOverride == "" and task.targetChest.isNone and hasCarriedArmor(view) and task.salvagePhase != svEquipArmor:
    task.salvagePhase = svEquipArmor
    task.status = "equipping rescued armor"
    return
  finishSalvageSummary(task, msgOverride)

proc maybeBeginCraterRepair(task: var BotTask, view: ActorView) =
  ## Transition into crater repair if enabled and we have a recorded blast center and carried filler blocks.
  if task.salvageRepairCrater and task.salvageCenter.isSome and findCarriedCraterFiller(view) != "":
    task.salvageCraterCells.setLen(0)
    task.salvageCraterIdx = 0
    task.placeRetries = 0
    task.status = "scanning blast crater to repair floor"
    task.salvagePhase = svScanCrater
  else:
    finishOrEquipSalvage(task, view)

proc handleSalvageReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process async query replies for spilled-loot salvage, replacement chest crafting, and crater repair.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.salvagePhase
  of svFindChest:
    var best: Option[BlockPos]
    var bestScore = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if abs(p.y.float64 - view.y) > 8.0: continue
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5)
          if d > 28.0: continue
          var bonus = 0.0
          if c{"labels"} != nil and c["labels"].kind == JArray:
            for l in c["labels"]:
              let low = l.getStr().toLowerAscii()
              if "vault" in low or "valuab" in low or "salvage" in low:
                bonus = min(bonus, -40.0)
          if d + bonus < bestScore:
            bestScore = d + bonus
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      let cp = best.get()
      task.targetChest = best
      task.nav = initNav(cp.x.float64 + 0.5, cp.y.float64, cp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkChest
      task.status = &"storing {task.salvageCollected} rescued item(s) in chest"
    elif view.countCarried("chest") > 0:
      task.placeRetries = 0
      task.salvagePhase = svPlaceChest
      task.status = "placing a replacement chest for rescued items"
    elif canCraftReplacementChest(view):
      task.tablePos = none(BlockPos)
      task.placeRetries = 0
      task.chopTicks = 0
      task.salvagePhase = svFindTable
      task.status = "finding a crafting table to craft a replacement chest"
    else:
      maybeBeginCraterRepair(task, view)

  of svFindTable:
    var best: Option[BlockPos]
    var bestD = 1e9
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for b in doc["rows"]:
          let p: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
          let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
          if d < bestD:
            bestD = d
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      let tp = best.get()
      task.tablePos = best
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkTable
    else:
      task.tablePos = none(BlockPos)
      task.placeRetries = 0
      task.chopTicks = 0
      task.salvagePhase = svCraftChest
      task.status = "crafting a replacement chest from salvaged wood"

  of svCraftChest:
    # Handle reply from placing a temporary crafting table when none existed nearby.
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      task.tablePos = some(task.targetPos)
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= SalvagePlaceOffsets.len:
        maybeBeginCraterRepair(task, view)

  of svPlaceChest:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      task.targetChest = some(task.targetPos)
      task.placeRetries = 0
      buildSalvageDepositList(task, view)
      task.salvagePhase = svDeposit
      task.status = &"storing {task.salvageCollected} rescued item(s) in replacement chest"
    else:
      inc task.placeRetries
      if task.placeRetries >= SalvagePlaceOffsets.len:
        maybeBeginCraterRepair(task, view)

  of svDeposit:
    if task.salvageItems.len > 0:
      let curItem = task.salvageItems[0]
      let reserve =
        if not task.salvageRepairCrater or task.salvageCenter.isNone: 0
        elif curItem in ["dirt", "cobblestone"]: 40
        elif curItem.endsWith("_planks"): 24
        else: 0
      let rem = view.countCarried(curItem) - max(reserve, task.barterStartItems.getOrDefault(curItem))
      var moved = 0
      try:
        moved = parseJson(reply){"moved"}.getInt(0)
      except CatchableError:
        discard
      if rem <= 0 or moved <= 0:
        task.salvageItems.delete(0)
    if task.salvageItems.len == 0:
      maybeBeginCraterRepair(task, view)

  of svScanCrater:
    var existing: Table[BlockPos, string]
    var doorPositions: seq[BlockPos]
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4:
          try:
            let bp: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
            existing[bp] = parts[3]
            if "_door" in parts[3]:
              doorPositions.add bp
          except ValueError:
            discard
    task.salvageCraterCells.setLen(0)
    task.salvageCraterIdx = 0
    if task.salvageCenter.isSome:
      let c = task.salvageCenter.get()
      let surfY = task.salvageSurfaceY
      # Pass 1: Fill missing blast floor blocks bottom-up (surfY-2 then surfY-1), strictly above solid support
      # so we never bridge outward over a cliff or floating platform void edge.
      var queued: Table[BlockPos, bool]
      var craterSumX = 0
      var craterSumZ = 0
      var craterCount = 0
      for y in (surfY - 2) .. (surfY - 1):
        for dx in -5 .. 5:
          for dz in -5 .. 5:
            if dx * dx + dz * dz > 26: continue
            let p: BlockPos = (c.x + dx, y, c.z + dz)
            if task.targetChest.isSome and task.targetChest.get() == p: continue
            let cur = existing.getOrDefault(p)
            if not isCraterReplaceable(cur): continue
            # Never fill under-floor crawlspaces, cellars, or building foundations where surface floor is solid.
            let surfAt = existing.getOrDefault((p.x, surfY, p.z))
            if surfAt != "" and not isCraterReplaceable(surfAt): continue
            # Never pack blocks into staircases, doorways, ladders, or signed entries.
            var nearArch = false
            for (adx, adz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
              let ab = existing.getOrDefault((p.x + adx, p.y, p.z + adz))
              if ab.endsWith("_stairs") or ab.endsWith("_door") or ab.endsWith("_sign") or
                  ab.endsWith("_fence_gate") or ab == "ladder":
                nearArch = true
                break
            if nearArch: continue
            let below: BlockPos = (p.x, p.y - 1, p.z)
            let belowB = existing.getOrDefault(below)
            if belowB.endsWith("_slab") or belowB.endsWith("_stairs") or belowB.endsWith("_fence") or
                belowB.endsWith("_fence_gate") or belowB in ["dirt_path", "farmland", "rail", "powered_rail"]:
              continue
            let hasSupport = (belowB != "" and not isCraterReplaceable(belowB)) or queued.getOrDefault(below)
            if not hasSupport: continue
            # Require an actual enclosed concave crater: solid floor rim at (surfY-1) in at least 3 of 4
            # cardinal directions within 1..4 blocks, with at least 2 exposed floor rims (never mistake an
            # elevated porch, stairwell, or walled interior crawlspace for a blast crater!).
            var rimSides = 0
            var openFloorRims = 0
            for (rdx, rdz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
              for step in 1 .. 4:
                let rx = p.x + rdx * step
                let rz = p.z + rdz * step
                let nb = existing.getOrDefault((rx, surfY - 1, rz))
                if nb != "" and not isCraterReplaceable(nb) and nb notin ["water", "flowing_water"]:
                  inc rimSides
                  let aboveRim = existing.getOrDefault((rx, surfY, rz))
                  if aboveRim == "" or isCraterReplaceable(aboveRim):
                    inc openFloorRims
                  break
            if rimSides < 3 or openFloorRims < 2: continue
            queued[p] = true
            task.salvageCraterCells.add p
            craterSumX += p.x
            craterSumZ += p.z
            inc craterCount

      # Anchor wall-breach scan on the actual blast crater centroid when available (drops can bounce off-center).
      let wallCenterX = if craterCount > 0: craterSumX div craterCount else: c.x
      let wallCenterZ = if craterCount > 0: craterSumZ div craterCount else: c.z

      # Pass 2: ONLY detect and patch blown-out exterior wall breaches when a genuine blast crater
      # was observed (`craterCount >= 3`)—never brick up open alleys, yards, or slab roads between buildings
      # during routine item pickups! Strictly preserve doorways, slabs, paths, fences, and gates.
      if craterCount >= 3:
        for y in surfY .. (surfY + 1):
          for dx in -5 .. 5:
            for dz in -5 .. 5:
              if dx * dx + dz * dz > 32: continue
              let p: BlockPos = (wallCenterX + dx, y, wallCenterZ + dz)
              if task.targetChest.isSome and task.targetChest.get() == p: continue
              if task.tablePos.isSome and task.tablePos.get() == p: continue
              let cur = existing.getOrDefault(p)
              if not isCraterReplaceable(cur): continue
              var nearDoor = false
              for dp in doorPositions:
                if abs(dp.x - p.x) <= 2 and abs(dp.z - p.z) <= 2 and abs(dp.y - p.y) <= 2:
                  nearDoor = true
                  break
              if nearDoor: continue
              let below: BlockPos = (p.x, p.y - 1, p.z)
              let belowB = existing.getOrDefault(below)
              if belowB.endsWith("_slab") or belowB.endsWith("_stairs") or belowB.endsWith("_fence") or
                  belowB.endsWith("_fence_gate") or belowB in ["dirt_path", "farmland", "rail", "powered_rail"]:
                continue
              let hasSupport = (belowB != "" and not isCraterReplaceable(belowB)) or queued.getOrDefault(below)
              if not hasSupport: continue

              proc hasWallCol(wx, wz: int): bool =
                isWallStructureBlock(existing.getOrDefault((wx, surfY, wz))) or
                  isWallStructureBlock(existing.getOrDefault((wx, surfY + 1, wz)))

              proc hasRoofAbove(wx, wz: int): bool =
                isWallStructureBlock(existing.getOrDefault((wx, surfY + 2, wz))) or
                  isWallStructureBlock(existing.getOrDefault((wx, surfY + 3, wz))) or
                  isWallStructureBlock(existing.getOrDefault((wx, surfY + 4, wz)))

              let adjLeftX = hasWallCol(p.x - 1, p.z) or queued.getOrDefault((p.x - 1, surfY, p.z))
              let adjRightX = hasWallCol(p.x + 1, p.z) or queued.getOrDefault((p.x + 1, surfY, p.z))
              let farLeftX = hasWallCol(p.x - 1, p.z) or hasWallCol(p.x - 2, p.z) or hasWallCol(p.x - 3, p.z)
              let farRightX = hasWallCol(p.x + 1, p.z) or hasWallCol(p.x + 2, p.z) or hasWallCol(p.x + 3, p.z)
              let notInteriorX = not (hasRoofAbove(p.x, p.z - 1) and hasRoofAbove(p.x, p.z + 1))
              let xSpan = ((adjLeftX and farRightX) or (farLeftX and adjRightX)) and notInteriorX and
                not (hasWallCol(p.x, p.z - 1) and hasWallCol(p.x, p.z + 1))

              let adjLeftZ = hasWallCol(p.x, p.z - 1) or queued.getOrDefault((p.x, surfY, p.z - 1))
              let adjRightZ = hasWallCol(p.x, p.z + 1) or queued.getOrDefault((p.x, surfY, p.z + 1))
              let farLeftZ = hasWallCol(p.x, p.z - 1) or hasWallCol(p.x, p.z - 2) or hasWallCol(p.x, p.z - 3)
              let farRightZ = hasWallCol(p.x, p.z + 1) or hasWallCol(p.x, p.z + 2) or hasWallCol(p.x, p.z + 3)
              let notInteriorZ = not (hasRoofAbove(p.x - 1, p.z) and hasRoofAbove(p.x + 1, p.z))
              let zSpan = ((adjLeftZ and farRightZ) or (farLeftZ and adjRightZ)) and notInteriorZ and
                not (hasWallCol(p.x - 1, p.z) and hasWallCol(p.x + 1, p.z))
              if not (xSpan or zSpan): continue
              queued[p] = true
              task.salvageCraterCells.add p

      task.salvageCraterCells.sort(proc(a, b: BlockPos): int =
        result = cmp(a.y, b.y)
        if result != 0: return
        let da = dist2(view.x, view.z, a.x.float64 + 0.5, a.z.float64 + 0.5)
        let db = dist2(view.x, view.z, b.x.float64 + 0.5, b.z.float64 + 0.5)
        result = cmp(da, db)
      )
      if task.salvageCraterCells.len > 56:
        task.salvageCraterCells.setLen(56)
    if task.salvageCraterCells.len > 0:
      let first = task.salvageCraterCells[0]
      let navY = if first.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: first.y.float64 + 1.0
      task.nav = initNav(first.x.float64 + 0.5, navY, first.z.float64 + 0.5, 3.0)
      task.placeRetries = 0
      task.status = &"patching blast crater/wall ({task.salvageCraterCells.len} block(s))"
      task.salvagePhase = svWalkCrater
    else:
      finishOrEquipSalvage(task, view)

  of svFillCrater:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      inc task.salvageFilled
      inc task.salvageCraterIdx
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= 3:
        inc task.salvageCraterIdx
        task.placeRetries = 0
    if task.salvageCraterIdx >= task.salvageCraterCells.len or findCarriedCraterFiller(view) == "":
      finishOrEquipSalvage(task, view)
    else:
      let nxt = task.salvageCraterCells[task.salvageCraterIdx]
      let navY = if nxt.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: nxt.y.float64 + 1.0
      task.nav = initNav(nxt.x.float64 + 0.5, navY, nxt.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkCrater

  of svEquipArmor:
    finishSalvageSummary(task)

  else:
    discard

proc stepSalvageDrops*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step spilled-item salvage, replacement chest crafting, and crater floor repair by one game tick.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    buildSalvageDepositList(task, view)
    finishSalvageSummary(task)
    return

  case task.salvagePhase
  of svSweep:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestD = 18.0
    var hasValuableLeft = false
    for d in view.drops:
      if abs(d.y - view.y) > 3.5: continue
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      if dp in task.clearCells: continue
      let valuable = isSalvageValuable(d.item)
      if valuable:
        hasValuableLeft = true
        if task.salvageCenter.isNone:
          task.salvageCenter = some(dp)
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      let bias =
        if valuable: 0.0
        elif d.item.endsWith("_planks") or d.item.endsWith("_log"): 0.5
        else: 2.0
      if dist + bias < bestD:
        bestD = dist + bias
        bestDrop = some(d)
    # Once all valuable drops are rescued, don't spend 200 ticks chasing stray dirt/cobble drops before depositing!
    let keepSweeping = bestDrop.isSome and task.pickupTicks < 240 and
      (hasValuableLeft or task.pickupTicks < 55)
    if keepSweeping:
      let d = bestDrop.get()
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      let maxDropTicks = if isSalvageValuable(d.item): 95 else: 25
      if dp != task.targetPos:
        task.targetPos = dp
        task.chopTicks = 0
      if task.salvageCenter.isNone:
        task.salvageCenter = some(dp)
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      if dist <= 2.4 and abs(d.y - view.y) <= 1.2:
        aimAt(view, d.x, d.y, d.z, input)
        input.forward = 1.0'f32
        if (view.blocked or d.y > view.y + 0.4) and view.onGround:
          input.jump = true
        inc task.chopTicks
        if task.chopTicks > maxDropTicks:
          task.clearCells.add dp
          task.chopTicks = 0
          task.nav.radius = 0
        return
      if dist2(task.nav.targetX, task.nav.targetZ, d.x, d.z) > 1.2 or task.nav.radius == 0:
        task.nav = initNav(d.x, d.y, d.z, 1.0)
        task.chopTicks = 0
      inc task.chopTicks
      if stepNav(view, task.nav, input, outQuery):
        task.nav.radius = 0
      elif task.nav.failed:
        # Don't abandon valuable crater drops on a single A* failure—step directly into the crater toward the drop!
        if dist <= 7.0 and abs(d.y - view.y) <= 3.5 and task.chopTicks <= maxDropTicks:
          aimAt(view, d.x, d.y, d.z, input)
          input.forward = 1.0'f32
          if (view.blocked or d.y > view.y + 0.4) and view.onGround:
            input.jump = true
        else:
          task.clearCells.add dp
          task.chopTicks = 0
          task.nav.radius = 0
      elif task.chopTicks > maxDropTicks:
        task.clearCells.add dp
        task.chopTicks = 0
        task.nav.radius = 0
      return
    # If combat kiting pulled us away from the blast site, walk back to salvageCenter to catch remaining drops.
    if task.salvageCenter.isSome and task.pickupTicks < 200:
      let sc = task.salvageCenter.get()
      let dCenter = dist2(view.x, view.z, sc.x.float64 + 0.5, sc.z.float64 + 0.5)
      if dCenter > 5.0:
        if dist2(task.nav.targetX, task.nav.targetZ, sc.x.float64 + 0.5, sc.z.float64 + 0.5) > 2.0 or task.nav.radius == 0:
          task.nav = initNav(sc.x.float64 + 0.5, sc.y.float64, sc.z.float64 + 0.5, 3.0)
        if not stepNav(view, task.nav, input, outQuery) and not task.nav.failed:
          return
    if task.pickupTicks < 8:
      return
    buildSalvageDepositList(task, view)
    if task.salvageCollected <= 0:
      finishSalvageSummary(task, "")
      return
    task.salvagePhase = svFindChest
    task.status = &"finding a safe chest for {task.salvageCollected} rescued item(s)"

  of svFindChest:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of svWalkChest:
    if task.targetChest.isNone:
      task.salvagePhase = svFindChest
      return
    let cp = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      buildSalvageDepositList(task, view)
      task.salvagePhase = svDeposit
    elif task.nav.failed:
      if view.countCarried("chest") > 0:
        task.placeRetries = 0
        task.salvagePhase = svPlaceChest
      elif canCraftReplacementChest(view):
        task.tablePos = none(BlockPos)
        task.placeRetries = 0
        task.chopTicks = 0
        task.salvagePhase = svFindTable
      else:
        maybeBeginCraterRepair(task, view)

  of svFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 14))

  of svWalkTable:
    if task.tablePos.isNone:
      task.salvagePhase = svCraftChest
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.salvagePhase = svCraftChest
    elif task.nav.failed:
      task.tablePos = none(BlockPos)
      task.placeRetries = 0
      task.chopTicks = 0
      task.salvagePhase = svCraftChest

  of svCraftChest:
    inc task.chopTicks
    if view.countCarried("chest") > 0:
      task.salvageCraftedChest = true
      task.placeRetries = 0
      task.salvagePhase = svPlaceChest
      task.status = "placing newly crafted replacement chest"
      return
    if task.chopTicks > 45:
      maybeBeginCraterRepair(task, view)
      return

    let haveTable = task.tablePos.isSome or view.countCarried("crafting_table") > 0
    let needPlanks = if haveTable: 8 else: 12
    if view.countCarried("*_planks") < needPlanks:
      let (_, plankItem) = findCarriedLogPlankPair(view)
      if plankItem != "":
        let pid = itemIds.getOrDefault(plankItem, 0)
        if pid > 0:
          input.craft = true
          input.craftItem = pid
          return
      if view.countCarried("*_planks") < 8 or (not haveTable and view.countCarried("*_planks") < 12):
        maybeBeginCraterRepair(task, view)
        return

    if task.tablePos.isNone:
      if view.countCarried("crafting_table") <= 0:
        let tid = itemIds.getOrDefault("crafting_table", 0)
        if tid > 0 and view.countCarried("*_planks") >= 12:
          input.craft = true
          input.craftItem = tid
          return
        maybeBeginCraterRepair(task, view)
        return
      if task.placeRetries >= SalvagePlaceOffsets.len:
        maybeBeginCraterRepair(task, view)
        return
      let off = SalvagePlaceOffsets[task.placeRetries]
      let px = floor(view.x).int + off[0]
      let py = task.salvageSurfaceY + off[1]
      let pz = floor(view.z).int + off[2]
      task.targetPos = (px, py, pz)
      aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
      let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "crafting_table"}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      return

    # Table is placed and within reach; craft the replacement chest!
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d > 4.0:
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkTable
      return
    let cid = itemIds.getOrDefault("chest", 0)
    if cid > 0 and view.countCarried("*_planks") >= 8:
      input.craft = true
      input.craftItem = cid
      return
    maybeBeginCraterRepair(task, view)

  of svPlaceChest:
    if task.placeRetries >= SalvagePlaceOffsets.len:
      maybeBeginCraterRepair(task, view)
      return
    let off = SalvagePlaceOffsets[task.placeRetries]
    let px = floor(view.x).int + off[0]
    let py = task.salvageSurfaceY + off[1]
    let pz = floor(view.z).int + off[2]
    task.targetPos = (px, py, pz)
    aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "chest"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of svDeposit:
    while task.salvageItems.len > 0:
      let item = task.salvageItems[0]
      let reserve =
        if not task.salvageRepairCrater or task.salvageCenter.isNone: 0
        elif item in ["dirt", "cobblestone"]: 40
        elif item.endsWith("_planks"): 24
        else: 0
      let baseKeep = if isSalvageStashTreasure(item): 0 else: task.barterStartItems.getOrDefault(item)
      let toDrop = view.countCarried(item) - max(reserve, baseKeep)
      if toDrop <= 0:
        task.salvageItems.delete(0)
        continue
      let cp = task.targetChest.get()
      aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
      let req = %*{
        "action": "transfer", "direction": "deposit",
        "x": cp.x, "y": cp.y, "z": cp.z,
        "item": "minecraft:" & item, "count": min(64, toDrop)
      }
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      return
    maybeBeginCraterRepair(task, view)

  of svScanCrater:
    if task.salvageCenter.isNone:
      finishOrEquipSalvage(task, view)
      return
    let c = task.salvageCenter.get()
    let sy = task.salvageSurfaceY
    let box = &"{c.x - 7},{sy - 3},{c.z - 7},{c.x + 7},{sy + 3},{c.z + 7}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of svWalkCrater:
    if task.salvageCraterIdx >= task.salvageCraterCells.len or findCarriedCraterFiller(view) == "":
      finishOrEquipSalvage(task, view)
      return
    let cell = task.salvageCraterCells[task.salvageCraterIdx]
    let wx = cell.x.float64 + 0.5
    let wy = cell.y.float64 + 0.5
    let wz = cell.z.float64 + 0.5
    let d = dist3(view.x, view.y + EyeHeight, view.z, wx, wy, wz)
    let feetInside = abs(view.x - wx) < 0.72 and abs(view.z - wz) < 0.72 and
      view.y <= wy + 0.5 and view.y + 1.8 >= wy - 0.5
    if d <= 4.1 and not feetInside:
      task.salvagePhase = svFillCrater
      return
    if feetInside:
      # Step out of the crater/wall tile onto an adjacent tile before placing into it.
      let sx = if view.x >= wx: wx + 1.4 else: wx - 1.4
      let sz = if view.z >= wz: wz + 1.4 else: wz - 1.4
      aimAt(view, sx, view.y + EyeHeight, sz, input)
      input.forward = 1.0'f32
      if view.onGround: input.jump = true
      return
    if stepNav(view, task.nav, input, outQuery):
      if d <= 4.35:
        task.salvagePhase = svFillCrater
      else:
        let navY = if cell.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: cell.y.float64 + 1.0
        task.nav = initNav(wx, navY, wz, 2.0)
    elif task.nav.failed:
      if d <= 4.45:
        task.salvagePhase = svFillCrater
      else:
        inc task.salvageCraterIdx
        if task.salvageCraterIdx >= task.salvageCraterCells.len:
          finishOrEquipSalvage(task, view)
        else:
          let nxt = task.salvageCraterCells[task.salvageCraterIdx]
          let navY = if nxt.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: nxt.y.float64 + 1.0
          task.nav = initNav(nxt.x.float64 + 0.5, navY, nxt.z.float64 + 0.5, 3.0)

  of svFillCrater:
    if task.salvageCraterIdx >= task.salvageCraterCells.len:
      finishOrEquipSalvage(task, view)
      return
    let cell = task.salvageCraterCells[task.salvageCraterIdx]
    let filler = if cell.y >= task.salvageSurfaceY: findCarriedWallFiller(view) else: findCarriedCraterFiller(view)
    if filler == "":
      finishOrEquipSalvage(task, view)
      return
    aimAt(view, cell.x.float64 + 0.5, cell.y.float64 + 0.5, cell.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": cell.x, "y": cell.y, "z": cell.z, "item": filler}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of svEquipArmor:
    let req = %*{"action": "equipArmor", "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
