## JSON action dispatcher and task restart persistence/resumption for the unified task runner.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[build_checks, builder, runner_core]

proc dispatchActionJson*(task: var BotTask, view: ActorView, rawJson: string, recipient = ""): tuple[ok: bool, message: string] =
  ## Start any unified Nim bot action from a JSON command (shared by Remote HTTP, LLM tools, and Lua).
  try:
    let doc = parseJson(rawJson)
    let action = doc{"action"}.getStr().strip().toLowerAscii()
    case action
    of "stop", "stay", "cancel":
      clearTask(task)
      return (true, "Stopped.")
    of "goto", "goto_pos", "walk":
      let x = doc{"x"}.getFloat(view.x)
      let y = doc{"y"}.getFloat(view.y)
      let z = doc{"z"}.getFloat(view.z)
      let r = doc{"radius"}.getFloat(1.5)
      startGoto(task, view, x, y, z, r, recipient)
      return (true, task.status)
    of "come":
      let who = doc{"player"}.getStr(doc{"name"}.getStr())
      for p in view.players:
        if who == "" or p.name.cmpIgnoreCase(who) == 0:
          startGoto(task, view, p.x, p.y, p.z, 2.0, recipient)
          return (true, &"Heading over to {p.name}.")
      return (false, "I can't see you nearby.")
    of "follow":
      let who = doc{"player"}.getStr(doc{"name"}.getStr())
      if who == "": return (false, "Specify which player to follow.")
      startFollow(task, view, who, recipient)
      return (true, &"Following {who}.")
    of "harvest_trees", "gather_wood", "chop_trees":
      let count = doc{"count"}.getInt(8)
      let species = doc{"species"}.getStr()
      let chest = doc{"chest"}.getStr(doc{"destination"}.getStr())
      startHarvest(task, view, count, species, chest, recipient)
      return (true, &"On it — harvesting {task.logsWanted} logs.")
    of "build", "build_building", "build_house", "build_crafting", "build_storage":
      var kind = doc{"building"}.getStr(doc{"kind"}.getStr(action))
      if action == "build_house": kind = "house"
      elif action == "build_crafting": kind = "crafting_building"
      elif action == "build_storage": kind = "storage_building"
      let ox = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let oy = if doc.hasKey("y"): some(doc["y"].getInt()) else: none(int)
      let oz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      let anchor = doc{"anchor_player"}.getStr(doc{"player"}.getStr())
      startBuilding(task, view, kind, ox, oy, oz, recipient, anchorPlayer = anchor)
      return (true, &"Starting a {task.buildingKind}.")
    of "build_near":
      let kind = doc{"building"}.getStr(doc{"kind"}.getStr("house"))
      startBuildNear(task, view, kind, doc{"x"}.getInt(floor(view.x).int),
        doc{"y"}.getInt(floor(view.y).int), doc{"z"}.getInt(floor(view.z).int), recipient)
      return (true, &"Heading to build {task.buildingKind}.")
    of "build_ascii":
      let name = doc{"name"}.getStr("custom_ascii")
      var palette = initTable[char, string]()
      if doc{"palette"} != nil and doc["palette"].kind == JObject:
        for k, v in doc["palette"].pairs:
          if k.len == 1 and v.kind == JString:
            palette[k[0]] = v.getStr()
      var layers: seq[string]
      if doc{"layers"} != nil and doc["layers"].kind == JArray:
        for layer in doc["layers"]:
          if layer.kind == JString: layers.add layer.getStr()
      let parsed = parseAsciiBlueprint(name, palette, layers)
      if not parsed.ok:
        return (false, "Invalid ASCII blueprint: " & parsed.err)
      let ox = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let oy = if doc.hasKey("y"): some(doc["y"].getInt()) else: none(int)
      let oz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      let anchor = doc{"anchor_player"}.getStr(doc{"player"}.getStr())
      startBuilding(task, view, parsed.bp.name, ox, oy, oz, recipient, some(parsed.bp), anchor)
      return (true, &"Starting custom build {parsed.bp.name} ({parsed.bp.cells.len} blocks).")
    of "place_sign", "place_plaque":
      let pos: BlockPos = (doc{"x"}.getInt(floor(view.x).int),
        doc{"y"}.getInt(floor(view.y).int), doc{"z"}.getInt(floor(view.z).int))
      var lines: array[4, string]
      if doc{"lines"} != nil and doc["lines"].kind == JArray:
        for i in 0 ..< min(4, doc["lines"].len):
          lines[i] = doc["lines"][i].getStr()
      else:
        lines[0] = doc{"line1"}.getStr(doc{"text"}.getStr())
        lines[1] = doc{"line2"}.getStr()
        lines[2] = doc{"line3"}.getStr()
        lines[3] = doc{"line4"}.getStr()
      startPlaceSign(task, view, pos, lines, recipient)
      return (true, task.status)
    of "lay_rails", "build_rails", "minecart_track":
      let x1 = doc{"x1"}.getInt(floor(view.x).int)
      let y1 = doc{"y1"}.getInt(floor(view.y).int)
      let z1 = doc{"z1"}.getInt(floor(view.z).int)
      let x2 = doc{"x2"}.getInt(doc{"x"}.getInt(x1 + 12))
      let y2 = doc{"y2"}.getInt(doc{"y"}.getInt(y1))
      let z2 = doc{"z2"}.getInt(doc{"z"}.getInt(z1))
      startLayRails(task, view, x1, y1, z1, x2, y2, z2, recipient)
      return (true, task.status)
    of "dwarven_hall", "build_dwarven_hall":
      let length = doc{"length"}.getInt(doc{"count"}.getInt(12))
      let dir = doc{"dir"}.getStr(doc{"direction"}.getStr("east"))
      let sp = if doc.hasKey("x") and doc.hasKey("y") and doc.hasKey("z"):
        some((doc["x"].getInt(), doc["y"].getInt(), doc["z"].getInt()))
      else:
        none(BlockPos)
      startDwarvenHall(task, view, length, sp, dir, recipient)
      return (true, task.status)
    of "demolish":
      let lo: BlockPos = (doc{"x1"}.getInt(), doc{"y1"}.getInt(), doc{"z1"}.getInt())
      let hi: BlockPos = (doc{"x2"}.getInt(), doc{"y2"}.getInt(), doc{"z2"}.getInt())
      startDemolish(task, view, lo, hi, recipient)
      return (true, task.status)
    of "craft", "craft_item":
      let item = doc{"item"}.getStr()
      let count = doc{"count"}.getInt(1)
      let deliver = doc{"deliver_to"}.getStr(doc{"player"}.getStr())
      if item == "": return (false, "Specify an item to craft.")
      startCraft(task, view, item, count, deliver, recipient)
      return (true, &"Crafting {count} {item}.")
    of "smelt", "smelt_item":
      let item = doc{"item"}.getStr("charcoal")
      let count = doc{"count"}.getInt(8)
      startSmelt(task, view, item, count, recipient)
      return (true, &"Smelting {count} {item}.")
    of "mine_resource", "gather_stone", "mine_ore":
      let resource = doc{"item"}.getStr(doc{"resource"}.getStr("cobblestone"))
      let count = doc{"count"}.getInt(16)
      startMiningResource(task, view, resource, count, recipient)
      return (true, &"Mining {count} {resource}.")
    of "tend_crops", "farm", "harvest_crops":
      startFarming(task, view, recipient)
      return (true, "Checking nearby crops.")
    of "enchant_gear", "enchant":
      let target = doc{"item"}.getStr(doc{"target"}.getStr("gear"))
      let deliver = doc{"deliver_to"}.getStr(doc{"player"}.getStr())
      startEnchanting(task, view, target, deliver, recipient)
      return (true, &"Preparing enchanted {target}.")
    of "light_portal", "ignite_portal":
      let pos: BlockPos =
        if doc.hasKey("x") and doc.hasKey("y") and doc.hasKey("z"):
          (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
        else:
          (0, -999, 0)
      startLightPortal(task, view, pos, recipient)
      return (true, "Locating the Nether portal frame to ignite it.")
    of "visit_nether", "nether_trip":
      startVisitNether(task, view, recipient)
      return (true, "Heading through the Nether portal and back.")
    of "breed_animals", "tend_livestock", "care_animals":
      startLivestockCare(task, view, doc{"species"}.getStr(doc{"name"}.getStr()), none(BlockPos), recipient)
      return (true, "Checking and caring for nearby livestock.")
    of "herd_animals":
      let target = if doc.hasKey("x") and doc.hasKey("z"):
        some((doc{"x"}.getInt(), doc{"y"}.getInt(floor(view.y).int), doc{"z"}.getInt()))
      else:
        some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
      startLivestockCare(task, view, doc{"species"}.getStr(doc{"name"}.getStr()), target, recipient)
      return (true, "Heading out to guide animals into the pasture.")
    of "build_road", "road":
      let x1 = doc{"x1"}.getInt(floor(view.x).int)
      let z1 = doc{"z1"}.getInt(floor(view.z).int)
      let x2 = doc{"x2"}.getInt(doc{"x"}.getInt(x1 + 10))
      let z2 = doc{"z2"}.getInt(doc{"z"}.getInt(z1))
      startBuildRoad(task, view, x1, z1, x2, z2, recipient)
      return (true, &"Building a connecting road to ({x2}, {z2}).")
    of "build_farm", "farm_plot":
      let cx = doc{"x"}.getInt(floor(view.x).int)
      let cy = doc{"y"}.getInt(floor(view.y).int)
      let cz = doc{"z"}.getInt(floor(view.z).int)
      startBuildFarm(task, view, cx, cy, cz, recipient)
      return (true, &"Building a 5x5 farm plot at ({cx}, {cy}, {cz}).")
    of "base_upkeep", "upkeep":
      startBaseUpkeep(task, view, recipient)
      return (true, "Checking base chests, labels, and tools.")
    of "trade_villager", "trade":
      let item = doc{"item"}.getStr(doc{"name"}.getStr())
      let count = doc{"count"}.getInt(1)
      startTrading(task, view, item, count, recipient)
      return (true, "Heading over to trade with a villager.")
    of "go_fishing", "fish":
      let count = doc{"count"}.getInt(3)
      startFishing(task, view, count, recipient)
      return (true, &"Heading to the water to catch {count} fish.")
    of "sail_boat", "boat":
      let dx = doc{"x"}.getFloat(view.x + 12.0)
      let dz = doc{"z"}.getFloat(view.z)
      startSailBoat(task, view, dx, dz, recipient)
      return (true, &"Taking a boat across the water toward ({dx.int}, {dz.int}).")
    of "defend", "fight_hostiles", "combat":
      startCombat(task, view, recipient)
      return (true, "Handling nearby hostile mobs.")
    of "recover_death", "recover_gear":
      startDeathRecovery(task, view, recipient)
      return (true, "Checking recent death location to recover dropped gear.")
    of "salvage_drops", "pickup_drops", "rescue_loot":
      startSalvageDrops(task, view, recipient)
      return (true, "Sweeping up spilled items before they despawn.")
    of "sleep_bed", "sleep":
      startSleep(task, view, recipient)
      return (true, "Heading to a nearby bed to rest.")
    of "scout_nether", "bridge_nether", "find_fortress":
      let dx = doc{"dx"}.getInt(doc{"x"}.getInt(1))
      let dz = doc{"dz"}.getInt(doc{"z"}.getInt(0))
      let steps = doc{"count"}.getInt(doc{"steps"}.getInt(8))
      startNetherScout(task, view, dx, dz, steps, recipient)
      return (true, "Scouting the Nether for fortress bricks and bridging safely.")
    of "barter_piglins", "barter":
      let count = doc{"count"}.getInt(4)
      startBarterPiglins(task, view, count, recipient)
      return (true, "Equipping gold armor and heading to barter with Piglins.")
    of "hunt_blazes", "farm_blazes":
      let count = doc{"count"}.getInt(6)
      startHuntMobs(task, view, "blaze", count, recipient)
      return (true, &"Preparing to hunt Blazes for {count} blaze rods.")
    of "hunt_endermen", "farm_endermen":
      let count = doc{"count"}.getInt(12)
      startHuntMobs(task, view, "enderman", count, recipient)
      return (true, &"Preparing to hunt Endermen for {count} ender pearls.")
    of "open_end_portal", "find_stronghold", "end_portal":
      startOpenEndPortal(task, view, recipient)
      return (true, "Checking for End Portal frames or triangulating the Stronghold.")
    of "eat_food", "eat":
      let pref = doc{"prefer"}.getStr(doc{"item"}.getStr(doc{"name"}.getStr()))
      startEatFood(task, view, pref, recipient)
      return (true, task.status)
    of "tidy_base", "fill_holes":
      let r = doc{"radius"}.getInt(doc{"count"}.getInt(12))
      startTidyBase(task, view, r, recipient)
      return (true, task.status)
    of "remodel_building", "remodel_house", "mob_proof_house":
      let ox = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let oy = if doc.hasKey("y"): some(doc["y"].getInt()) else: none(int)
      let oz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      let anchor = doc{"anchor_player"}.getStr()
      let feature = doc{"feature"}.getStr(doc{"name"}.getStr())
      startRemodelBuilding(task, view, ox, oy, oz, recipient, anchorPlayer = anchor, feature = feature)
      return (true, task.status)
    of "place_block":
      let px = doc{"x"}.getInt()
      let py = doc{"y"}.getInt()
      let pz = doc{"z"}.getInt()
      let item = doc{"item"}.getStr(doc{"name"}.getStr("cobblestone"))
      startPlaceBlock(task, view, (px, py, pz), item, recipient)
      return (true, task.status)
    of "break_block", "mine_block":
      let px = doc{"x"}.getInt()
      let py = doc{"y"}.getInt()
      let pz = doc{"z"}.getInt()
      startMineBlock(task, view, (px, py, pz), recipient, protectStructures = (action == "break_block"))
      return (true, task.status)
    of "drop_item":
      var item = doc{"item"}.getStr(doc{"name"}.getStr()).strip().toLowerAscii()
      if item.startsWith("minecraft:"): item = item[10..^1]
      if item.len == 0: return (false, "drop_item requires an item name.")
      let count = max(1, doc{"count"}.getInt(1))
      startDropItem(task, view, item, count, recipient)
      return (true, task.status)
    of "use_held", "interact_block":
      var item = doc{"item"}.getStr(doc{"name"}.getStr("hand")).strip().toLowerAscii()
      if item.startsWith("minecraft:"): item = item[10..^1]
      if item.len == 0: item = "hand"
      if item in ["flint_and_steel", "lava_bucket", "fire_charge", "tnt", "tnt_minecart",
          "end_crystal", "respawn_anchor", "water_bucket", "powder_snow_bucket",
          "pufferfish_bucket", "splash_potion", "lingering_potion", "ender_pearl", "chorus_fruit"]:
        return (false, "Refused hazardous item " & item & " for use_held.")
      let px = doc{"x"}.getInt()
      let py = doc{"y"}.getInt()
      let pz = doc{"z"}.getInt()
      startUseHeld(task, view, (px, py, pz), item, recipient)
      return (true, task.status)
    of "escape_underground":
      startUndergroundEscape(task, view, recipient)
      return (true, task.status)
    of "village_road", "connect_village":
      let vx = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let vz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      startVillageRoad(task, view, vx, vz, recipient)
      return (true, task.status)
    of "upgrade_netherite", "smith_netherite":
      let item = doc{"item"}.getStr(doc{"name"}.getStr())
      startUpgradeNetherite(task, view, item, recipient)
      return (true, task.status)
    of "join_party", "party":
      let leader = doc{"leader"}.getStr(doc{"player"}.getStr(doc{"name"}.getStr()))
      let role = doc{"role"}.getStr("buddy")
      let goal = doc{"goal"}.getStr(doc{"destination"}.getStr("escort"))
      let ore = doc{"ore"}.getStr(doc{"item"}.getStr())
      startParty(task, view, leader, role, goal, ore, recipient)
      return (true, task.status)
    of "leave_party", "disband_party":
      clearTask(task)
      return (true, "Left the party.")
    of "extinguish", "put_out_fire":
      startExtinguish(task, view, recipient)
      return (true, task.status)
    of "light_base", "torch_base", "audit_base_lighting":
      let r = doc{"radius"}.getInt(doc{"count"}.getInt(12))
      startLightBase(task, view, r, recipient)
      return (true, task.status)
    of "escape_pit":
      startEscapePit(task, view, recipient)
      return (true, task.status)
    of "crouch", "sneak":
      let secs = doc{"count"}.getInt(5)
      let ticks = if secs <= 0: 0 else: secs * 20
      startCrouch(task, view, ticks, recipient)
      return (true, if task.finished: task.message else: task.status)
    of "party_point":
      let leader = doc{"leader"}.getStr(doc{"player"}.getStr())
      let verb = doc{"verb"}.getStr(doc{"name"}.getStr("dig")).strip().toLowerAscii()
      let item = doc{"item"}.getStr("cobblestone")
      for p in view.players:
        if leader == "" or p.name.cmpIgnoreCase(leader) == 0:
          if not p.hasLook:
            return (false, "I can't see what block you're pointing at.")
          if verb in ["torch", "light"]:
            startPlaceBlock(task, view, (p.look.x, p.look.y + 1, p.look.z), "torch", recipient)
            return (true, task.status)
          elif verb in ["place", "fill", "put"]:
            startPlaceBlock(task, view, (p.look.x, p.look.y + 1, p.look.z), item, recipient)
            return (true, task.status)
          else:
            startMineBlock(task, view, p.look, recipient)
            return (true, task.status)
      return (false, "I can't see you nearby right now.")
    of "mine":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      startMineBlock(task, view, pos, recipient)
      return (true, task.status)
    of "place":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      let item = doc{"item"}.getStr()
      startPlaceBlock(task, view, pos, item, recipient)
      return (true, task.status)
    of "chest_put", "deposit":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      startChestTransfer(task, view, pos, doc{"item"}.getStr(), doc{"count"}.getInt(64), true, recipient)
      return (true, task.status)
    of "chest_take", "withdraw":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      startChestTransfer(task, view, pos, doc{"item"}.getStr(), doc{"count"}.getInt(64), false, recipient)
      return (true, task.status)
    else:
      return (false, "unknown action: " & action)
  except CatchableError as e:
    return (false, e.msg)

proc serializeTask*(task: BotTask): JsonNode =
  ## Serialize an active, resumable Nim task into compact JSON for restart persistence.
  if task.kind == tkNone or task.finished:
    return nil
  case task.kind
  of tkHarvestTrees:
    let remaining = max(1, task.logsWanted - task.logsGained)
    %*{"kind": "harvest_trees", "count": remaining, "species": task.species,
       "chestHint": task.chestHint, "recipient": task.replyRecipient}
  of tkBuild:
    task.buildSnapshot()
  of tkCraft:
    %*{"kind": "craft", "item": task.targetItem, "count": task.targetCount,
       "deliverPlayer": task.deliverPlayer, "recipient": task.replyRecipient}
  of tkSmelt:
    let remaining = max(1, task.targetCount - task.smeltCollected)
    %*{"kind": "smelt", "item": task.targetItem, "count": remaining,
       "recipient": task.replyRecipient}
  of tkMineResource:
    let remaining = max(1, task.targetCount - task.mineGained)
    %*{"kind": "mine_resource", "item": task.mineDropItem, "count": remaining,
       "recipient": task.replyRecipient}
  of tkTendCrops:
    %*{"kind": "tend_crops", "recipient": task.replyRecipient}
  of tkEnchantGear:
    %*{"kind": "enchant_gear", "item": task.targetItem, "deliverPlayer": task.deliverPlayer,
       "recipient": task.replyRecipient}
  of tkVisitNether:
    %*{"kind": "visit_nether", "departX": task.netherDepartPos.x, "departY": task.netherDepartPos.y,
       "departZ": task.netherDepartPos.z, "visited": task.netherVisited, "recipient": task.replyRecipient}
  of tkTendLivestock:
    %*{"kind": "tend_livestock", "species": task.livestockSpecies, "herd": task.livestockHerd,
       "x": task.livestockPasturePos.x, "y": task.livestockPasturePos.y, "z": task.livestockPasturePos.z,
       "recipient": task.replyRecipient}
  of tkFollow:
    %*{"kind": "follow", "player": task.targetPlayer, "recipient": task.replyRecipient}
  of tkParty:
    %*{"kind": "party", "leader": task.partyLeader, "role": task.partyRole,
       "goal": task.partyGoal, "ore": task.partyOreTarget, "recipient": task.replyRecipient}
  of tkGoto:
    %*{"kind": "goto", "x": task.nav.targetX, "y": task.nav.targetY, "z": task.nav.targetZ,
       "radius": task.nav.radius, "recipient": task.replyRecipient}
  else:
    nil

proc resumeTask*(task: var BotTask, view: ActorView, saved: JsonNode): bool =
  ## Restart a persisted Nim task cleanly on the first live tick after a server restart.
  if saved == nil or saved.kind != JObject: return false
  let kind = saved{"kind"}.getStr()
  let recip = saved{"recipient"}.getStr()
  case kind
  of "harvest_trees":
    startHarvest(task, view, saved{"count"}.getInt(8), saved{"species"}.getStr(),
      saved{"chestHint"}.getStr(), recip)
    true
  of "build":
    resumeBuild(task, view, saved, recip)
  of "craft":
    let item = saved{"item"}.getStr()
    if item == "": return false
    startCraft(task, view, item, saved{"count"}.getInt(1), saved{"deliverPlayer"}.getStr(), recip)
    true
  of "smelt":
    let item = saved{"item"}.getStr("charcoal")
    startSmelt(task, view, item, saved{"count"}.getInt(8), recip)
    true
  of "mine_resource":
    startMiningResource(task, view, saved{"item"}.getStr("cobblestone"), saved{"count"}.getInt(16), recip)
    true
  of "tend_crops":
    startFarming(task, view, recip)
    true
  of "enchant_gear":
    startEnchanting(task, view, saved{"item"}.getStr("gear"), saved{"deliverPlayer"}.getStr(), recip)
    true
  of "visit_nether":
    let dep = some((saved{"departX"}.getInt(floor(view.x).int),
      saved{"departY"}.getInt(floor(view.y).int), saved{"departZ"}.getInt(floor(view.z).int)))
    startVisitNether(task, view, recip, dep, saved{"visited"}.getBool())
    true
  of "tend_livestock":
    let herdOpt = if saved{"herd"}.getBool():
      some((saved{"x"}.getInt(floor(view.x).int), saved{"y"}.getInt(floor(view.y).int), saved{"z"}.getInt(floor(view.z).int)))
    else: none(BlockPos)
    startLivestockCare(task, view, saved{"species"}.getStr(), herdOpt, recip)
    true
  of "follow":
    let player = saved{"player"}.getStr()
    if player == "": return false
    startFollow(task, view, player, recip)
    true
  of "party":
    let leader = saved{"leader"}.getStr()
    if leader == "": return false
    startParty(task, view, leader, saved{"role"}.getStr("buddy"),
      saved{"goal"}.getStr("escort"), saved{"ore"}.getStr(), recip)
    true
  of "goto":
    startGoto(task, view, saved{"x"}.getFloat(view.x), saved{"y"}.getFloat(view.y),
      saved{"z"}.getFloat(view.z), saved{"radius"}.getFloat(1.5), recip)
    true
  else:
    false
