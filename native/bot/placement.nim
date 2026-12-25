## Approach a single survival placement using real eye reach.
import
  std/[json, math, options, strformat, strutils],
  ./[nav, slab_join, types]

proc isProtectedPlacementTarget*(blockName: string): bool =
  ## Refuse free-form placement over player storage, signage, beds, portals, or crafting blocks.
  let name = blockName.strip().toLowerAscii()
  if name.len == 0: return false
  if name in ["chest", "trapped_chest", "ender_chest", "barrel", "shulker_box",
      "nether_portal", "end_portal", "end_portal_frame", "obsidian",
      "crafting_table", "furnace", "blast_furnace", "smoker", "enchanting_table",
      "anvil", "chipped_anvil", "damaged_anvil", "smithing_table", "stonecutter",
      "grindstone", "loom", "cartography_table", "brewing_stand", "beacon",
      "lectern", "jukebox", "bell", "spawner", "respawn_anchor"]:
    return true
  name.endsWith("_shulker_box") or name.endsWith("_sign") or
    name.endsWith("_hanging_sign") or name.endsWith("_bed")

proc isProtectedBreakTarget*(blockName: string): bool =
  ## Refuse free-form LLM breaking of storage, signage, beds, portals, workstations,
  ## doors, lighting, crops, perimeter walls, built structures, or unbreakable blocks.
  let name = blockName.strip().toLowerAscii()
  if name.len == 0: return false
  if isProtectedPlacementTarget(name): return true
  if name in ["air", "cave_air", "void_air", "water", "lava",
      "bedrock", "barrier", "command_block", "chain_command_block", "repeating_command_block", "structure_block",
      "torch", "wall_torch", "soul_torch", "soul_wall_torch", "redstone_torch", "redstone_wall_torch",
      "lantern", "soul_lantern", "campfire", "soul_campfire", "glowstone", "sea_lantern",
      "ladder", "bookshelf", "farmland", "wheat", "carrots", "potatoes", "beetroots",
      "glass", "glass_pane", "tinted_glass", "iron_bars", "chain",
      "stone_bricks", "mossy_stone_bricks", "cracked_stone_bricks", "chiseled_stone_bricks",
      "deepslate_bricks", "deepslate_tiles", "bricks", "mud_bricks", "nether_bricks",
      "copper_block", "cut_copper", "exposed_copper", "weathered_copper", "oxidized_copper",
      "flower_pot", "painting", "item_frame", "glow_item_frame", "rail", "powered_rail",
      "detector_rail", "activator_rail"]:
    return true
  for suffix in ["_door", "_trapdoor", "_fence_gate", "_fence", "_wall",
      "_stairs", "_slab", "_planks", "_bricks", "_copper", "_banner", "_carpet",
      "_stained_glass", "_stained_glass_pane"]:
    if name.endsWith(suffix): return true
  false

proc isHazardousUseItem*(item: string): bool =
  ## Strictly refuse fire, lava, explosive, liquid-flooding, or teleport items in free-form LLM use_held.
  var clean = item.strip().toLowerAscii()
  if clean.startsWith("minecraft:"): clean = clean[10..^1]
  clean in ["flint_and_steel", "lava_bucket", "fire_charge", "tnt", "tnt_minecart",
    "end_crystal", "respawn_anchor", "water_bucket", "powder_snow_bucket",
    "pufferfish_bucket", "splash_potion", "lingering_potion", "ender_pearl", "chorus_fruit"]

proc isSafeInteractBlock*(blockName: string): bool =
  ## Non-destructive world blocks suitable for bare-hand right-click interaction.
  var clean = blockName.strip().toLowerAscii()
  if clean.startsWith("minecraft:"): clean = clean[10..^1]
  if clean in ["lever", "bell", "note_block", "campfire", "soul_campfire",
      "jukebox", "composter", "lectern", "cauldron"]:
    return true
  clean.endsWith("_button") or clean.endsWith("_door") or
    clean.endsWith("_fence_gate") or clean.endsWith("_trapdoor")

proc gateFacing(p: BlockPos, reply: string): string =
  ## Same-height flanks determine the fence line independently of approach yaw.
  if reply.startsWith("error:"): return ""
  var east, west, north, south: bool
  for row in reply.split(';'):
    let fields = row.split(',')
    if fields.len != 4: continue
    let name = fields[3]
    if not (name.endsWith("_fence") or name.endsWith("_fence_gate") or isBuildingBlock(name)): continue
    let x = parseInt(fields[0]) - p.x
    let z = parseInt(fields[2]) - p.z
    if z == 0:
      if x == -1: west = true
      if x == 1: east = true
    if x == 0:
      if z == -1: north = true
      if z == 1: south = true
  if east and west and not (north and south): return "north"
  if north and south and not (east and west): return "west"
  ""

proc handlePlacementReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if task.joinSlab and kind == "inspect":
    task.acceptSlab(view, reply)
  elif kind == "region" and task.targetItem.endsWith("_fence_gate"):
    task.placementSurveyed = true
    task.placementFacing = try: gateFacing(task.targetPos, reply) except ValueError: ""
  elif kind == "path":
    applyPathReply(task.nav, reply, view.tick)
  elif kind == "interact":
    let doc = try: parseJson(reply) except CatchableError: newJObject()
    task.ok = doc{"ok"}.getBool()
    task.finished = true
    if task.ok:
      task.message = "Placed " & task.targetItem &
        &" at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z}."
    else:
      let err = doc{"error"}.getStr()
      if err.len > 0:
        task.message = &"Could not place {task.targetItem} at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z}: {err}."
      else:
        task.message = "Could not place " & task.targetItem &
          &" at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z}."

proc stepBlockApproach*(task: var BotTask, view: ActorView, reach: float64,
    input: var ActorInput, outQuery: var Option[BotQueryReq]): bool =
  ## Walk within eye reach and stop when the route fails or stops getting closer.
  const ApproachNoProgressTicks = 100
  let
    p = task.targetPos
    x = p.x.float64 + 0.5
    z = p.z.float64 + 0.5
    dy = view.y + EyeHeight - (p.y.float64 + 0.5)
  if dist3(view.x, view.y + EyeHeight, view.z, x, p.y.float64 + 0.5, z) <= reach:
    return true

  # Horizontal motion alone can keep a walker alive while it circles a ledge.
  let radius = sqrt(max(0.0, reach*reach-dy*dy))
  task.nav.radius = min(task.nav.radius, max(1.05, radius-0.15))
  task.nav.guardDrops = true
  if not task.nav.failed and dist2(view.x, view.z, x, z) > 1.05 and
      not stepNav(view, task.nav, input, outQuery) and
      not task.nav.failed and task.nav.noProgressTicks < ApproachNoProgressTicks:
    return false

  task.finished = true
  task.ok = false
  task.message = &"Cannot reach {p} from here. Move closer by a safe route or choose a reachable block."
  if task.nav.failReason != "": task.message.add " " & task.nav.failReason

proc isNonCollidingPlaceItem(item: string): bool =
  ## True for passable decorations that never trap the builder inside the target block.
  item in ["torch", "wall_torch", "soul_torch", "redstone_torch", "lever",
      "rail", "powered_rail", "detector_rail", "activator_rail", "ladder",
      "vine", "string", "tripwire_hook", "snow", "poppy", "dandelion",
      "allium", "cornflower", "oxeye_daisy", "lily_of_the_valley",
      "blue_orchid", "azure_bluet"] or
    item.endsWith("_carpet") or item.endsWith("_button") or
    item.endsWith("_pressure_plate") or item.endsWith("_sapling") or
    item.endsWith("_sign") or item.endsWith("_banner") or item.endsWith("_tulip")

proc stepPlacement*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## A horizontal navigation arrival on a ledge is not arm's reach.
  let p = task.targetPos
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = &"Placement timed out at {p}."
    return
  if task.waitingQueryId != 0: return
  if view.headInWater: input.jump = true
  if not task.stepBlockApproach(view,4.3,input,outQuery): return
  let
    x = p.x.float64 + 0.5
    y = p.y.float64 + 0.5
    z = p.z.float64 + 0.5
  if not task.joinSlab and not isNonCollidingPlaceItem(task.targetItem) and
      abs(view.x - x) < 0.85 and abs(view.z - z) < 0.85 and
      view.y < p.y.float64 + 1.0 and view.y + 1.8 > p.y.float64:
    if task.placeRetries < 25:
      inc task.placeRetries
      var ax = view.x - x
      var az = view.z - z
      if abs(ax) + abs(az) < 0.05 or task.placeRetries > 6 or not isSafeStepDirection(view, ax, az):
        let dirs = [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)]
        let rot = task.placeRetries div 6
        var picked = false
        for i in 0 ..< 4:
          let (dx, dz) = dirs[(rot + i) mod 4]
          if isSafeStepDirection(view, dx, dz):
            ax = dx
            az = dz
            picked = true
            break
        if not picked:
          for i in 0 ..< 4:
            let (dx, dz) = dirs[(rot + i) mod 4]
            if not isCliffDirection(view, dx, dz):
              ax = dx
              az = dz
              picked = true
              break
        if not picked:
          task.finished = true
          task.ok = false
          task.message = &"Cannot place {task.targetItem} at {p.x}, {p.y}, {p.z}: standing inside the target block; step aside first."
          return
      input.yaw = radToDeg(arctan2(-ax, az)).float32
      input.pitch = 0.0'f32
      input.forward = 0.8'f32
      input.sprint = false
      return
    task.finished = true
    task.ok = false
    task.message = &"Cannot place {task.targetItem} at {p.x}, {p.y}, {p.z}: standing inside the target block; step aside first."
    return
  if task.joinSlab:
    task.stepJoin(view,input,outQuery)
    return
  if view.hasLook and view.look == p and isProtectedPlacementTarget(view.lookBlock):
    task.finished = true
    task.ok = false
    task.message = &"Refused to replace protected block {view.lookBlock} at {p.x}, {p.y}, {p.z}."
    return
  if task.targetItem.endsWith("_fence_gate") and not task.placementSurveyed:
    let box = &"{p.x-1},{p.y},{p.z-1},{p.x+1},{p.y},{p.z+1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box))
    return
  aimAt(view,x,y,z,input)
  var req = %*{"action":"placeBlock","x":p.x,"y":p.y,"z":p.z,"item":task.targetItem}
  if task.placementFacing != "":
    req["facing"] = %task.placementFacing
  elif task.targetItem.endsWith("_door") or task.targetItem.endsWith("_fence_gate") or task.targetItem == "chest":
    # Chest latches face the builder. Doors face away. Don't use last tick's yaw.
    let
      toward = if task.targetItem == "chest": -1.0 else: 1.0
      dx = (x-view.x)*toward
      dz = (z-view.z)*toward
      facing = if abs(dx) > abs(dz):
          (if dx > 0: "east" else: "west")
        else: (if dz > 0: "south" else: "north")
    req["facing"] = %facing
  outQuery = some(BotQueryReq(kind:"interact",payload: $req))
