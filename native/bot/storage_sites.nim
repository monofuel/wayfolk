## Keep expansion separate from travel, growing space and unknown inventories.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

type
  Terrain = Table[BlockPos, string]

const
  Support = ["stone", "cobblestone", "stone_bricks", "bricks", "smooth_stone",
    "polished_andesite", "polished_diorite", "polished_granite", "deepslate_tiles"]
  Cardinal = [(1,0),(-1,0),(0,1),(0,-1)]

proc classifyItemCategory*(item: string): string =
  ## Map one Minecraft item ID to its base storage chest category label.
  var clean = item.strip().toLowerAscii()
  clean.removePrefix("minecraft:")
  if clean in ["iron_door", "iron_trapdoor"]: return "Ore & Stone"
  if clean.endsWith("_slab") or clean.endsWith("_stairs"):
    for wood in ["oak","spruce","birch","dark_oak","jungle","acacia","mangrove","cherry",
        "bamboo","bamboo_mosaic","warped","crimson"]:
      if clean.startsWith(wood & "_"): return "Wood"
    return "Ore & Stone"
  if clean.endsWith("_log") or clean.endsWith("_planks") or clean.endsWith("_sapling") or
      clean.endsWith("_fence") or clean.endsWith("_trapdoor") or
      clean.endsWith("_fence_gate") or clean.endsWith("_door") or clean.endsWith("_sign") or
      clean in ["stick", "chest", "crafting_table", "barrel", "bamboo", "ladder"]:
    "Wood"
  elif clean in ["cobblestone", "stone", "stone_bricks", "deepslate", "cobbled_deepslate", "coal", "charcoal",
      "raw_iron", "iron_ingot", "iron_nugget", "raw_copper", "copper_ingot", "raw_gold", "gold_ingot",
      "gold_nugget", "diamond", "emerald", "lapis_lazuli", "redstone", "obsidian", "flint",
      "copper_block", "iron_block", "gold_block", "diamond_block", "emerald_block", "coal_block",
      "redstone_block", "lapis_block", "raw_copper_block", "raw_iron_block", "raw_gold_block",
      "furnace", "rail", "powered_rail", "redstone_torch", "chain",
      "dirt", "coarse_dirt", "gravel", "sand", "red_sand", "clay_ball", "andesite", "diorite",
      "granite", "tuff", "calcite", "smooth_basalt", "amethyst_block", "netherrack", "quartz", "amethyst_shard", "glowstone_dust"]:
    "Ore & Stone"
  elif clean in ["wheat", "wheat_seeds", "carrot", "potato", "beetroot", "beetroot_seeds",
      "sugar_cane", "bread", "beef", "cooked_beef", "mutton", "cooked_mutton", "porkchop",
      "cooked_porkchop", "chicken", "cooked_chicken", "cod", "cooked_cod", "salmon",
      "cooked_salmon", "cooked_rabbit", "baked_potato", "dried_kelp", "brown_mushroom", "red_mushroom", "tropical_fish", "pufferfish", "apple", "melon_slice", "pumpkin",
      "egg", "leather", "feather", "bone", "bone_meal", "paper", "rotten_flesh", "hay_block",
      "moss_block", "moss_carpet", "azalea", "big_dripleaf", "lily_pad", "vine"] or
      clean.endsWith("_wool"):
    "Food & Crops"
  elif clean.endsWith("_pickaxe") or clean.endsWith("_axe") or clean.endsWith("_shovel") or
      clean.endsWith("_sword") or clean.endsWith("_hoe") or clean.endsWith("_helmet") or
      clean.endsWith("_chestplate") or clean.endsWith("_leggings") or clean.endsWith("_boots") or
      clean in ["torch", "bucket", "water_bucket", "lava_bucket", "flint_and_steel", "shears",
      "fishing_rod", "shield", "bow", "arrow", "lead", "saddle", "name_tag", "compass",
      "clock", "book", "enchanted_book", "ender_pearl", "blaze_rod", "string"]:
    "Tools & Gear"
  else:
    "Misc"

proc storageMatch*(label, item: string): int =
  ## Prefer a dedicated row to combined stock. Zero means never deposit there.
  let
    name = label.toLowerAscii
    category = classifyItemCategory(item).toLowerAscii
  if category == "ore & stone":
    let mineral = item in ["coal","charcoal","diamond","emerald","lapis_lazuli","redstone",
      "amethyst_shard","amethyst_block","quartz","iron_nugget","gold_nugget",
      "copper_block","iron_block","gold_block","diamond_block","emerald_block","coal_block",
      "redstone_block","lapis_block","iron_door","iron_trapdoor"] or
      item.startsWith("raw_") or item.endsWith("_ingot") or item.endsWith("_ore")
    if mineral and name == "ores & metals": return 2
    if not mineral and name in ["stone & building","stone & soil"]: return 2
  if name == category or (category == "food & crops" and name == "food & seeds") or
      (category == "tools & gear" and name == "tools"): return 1

proc outputChest*(rows: seq[ChestInfo], item: string, view: ActorView): Option[BlockPos] =
  ## Rank only confirmed rows, never an unrelated category or ambiguous sign.
  var best = Inf
  for c in rows:
    if c.labels.len != 1: continue
    let
      p = c.pos
      d = hypot(hypot(view.x-p.x.float-0.5,view.z-p.z.float-0.5),view.y-p.y.float)
      rank = storageMatch(c.labels[0],item)
      cost = d - 65 * rank.float
    if d <= 64 and rank > 0 and cost < best:
      best = cost
      result = some(p)

proc cropLabel*(labels: seq[string]): bool =
  ## Identify an unambiguous ordinary crop shelf by its observed sign.
  labels.len == 1 and labels[0].toLowerAscii in ["food & crops", "food & seeds"]

proc readStorageStock*(task: var BotTask, view: ActorView, reply: string) =
  ## Keep the host's ordinary stock counts for nearby physical chest halves.
  task.chests.setLen(0)
  let doc = try: parseJson(reply) except JsonParsingError: return
  let rows = doc{"chests"}
  if not doc{"ok"}.getBool or rows.isNil or rows.kind != JArray: return
  for row in rows:
    if row{"x"}.isNil or row{"y"}.isNil or row{"z"}.isNil: continue
    let p: BlockPos = (row{"x"}.getInt, row{"y"}.getInt, row{"z"}.getInt)
    if dist2(view.x, view.z, p.x.float + 0.5, p.z.float + 0.5) > 32: continue
    var chest = ChestInfo(pos: p)
    let items = row{"items"}
    if not items.isNil and items.kind == JObject:
      for item, count in items: chest.items[item] = count.getInt
    task.chests.add chest
  task.chests.sort(proc(a, b: ChestInfo): int =
    cmp(dist2(view.x, view.z, a.pos.x.float + 0.5, a.pos.z.float + 0.5),
        dist2(view.x, view.z, b.pos.x.float + 0.5, b.pos.z.float + 0.5)))

proc mergeStorage*(task: var BotTask, view: ActorView, reply: string, cropsOnly = false): bool =
  ## Join physical inventories to sign observations and queue each for verification.
  try:
    let doc = parseJson(reply)
    if not doc{"ok"}.getBool or doc{"chests"}.isNil or doc["chests"].kind != JArray: return false
    var seen: Table[BlockPos,int]
    for i,c in task.chests: seen[c.pos] = i
    for c in doc["chests"]:
      for key in ["x","y","z"]:
        if c{key}.isNil or c[key].kind != JInt: return false
      let p: BlockPos = (c["x"].getInt,c["y"].getInt,c["z"].getInt)
      if hypot(view.x-p.x.float-0.5,view.z-p.z.float-0.5) > 32: continue
      if not seen.hasKey(p):
        seen[p] = task.chests.len
        task.chests.add ChestInfo(pos: p)
      let i = seen[p]
      if c{"labels"}.isNil or c["labels"].kind != JArray: return false
      for label in c["labels"]: task.chests[i].labels.add label.getStr
    if cropsOnly:
      var marked: seq[BlockPos]
      for c in task.chests:
        if c.labels.cropLabel and abs(c.pos.y.float-view.y) <= 12: marked.add c.pos
      for i in countdown(task.chests.high, 0):
        let p = task.chests[i].pos
        var potentialHalf = p in marked
        for neighbor in marked:
          if p.y == neighbor.y and abs(p.x-neighbor.x)+abs(p.z-neighbor.z) == 1:
            potentialHalf = true
            break
        if not potentialHalf: task.chests.delete(i)
    task.candidates.setLen(0)
    task.candidateIdx = 0
    for c in task.chests: task.candidates.add c.pos
    result = true
  except JsonParsingError:
    return false

proc connectedHalf(doc: JsonNode, p: BlockPos): Option[BlockPos] =
  ## Accept only the physical partner reported by Minecraft.
  let other = doc{"chestPeer"}
  if other.isNil: return
  for key in ["x","y","z"]:
    if other{key}.isNil or other[key].kind != JInt: return
  let peer: BlockPos = (other{"x"}.getInt,other{"y"}.getInt,other{"z"}.getInt)
  if peer.y != p.y or abs(p.x-peer.x)+abs(p.z-peer.z) != 1: return
  some(peer)

proc inheritPeerLabel*(task: var BotTask, reply: string): bool =
  ## Only Minecraft's actual connected half can supply a missing label.
  try:
    let doc = parseJson(reply)
    let
      p = task.candidates[task.candidateIdx]
      slots = doc{"containerSlots"}.getInt
      items = doc{"items"}
    if not doc{"ok"}.getBool: return false
    if slots notin [27,54] or items.isNil or items.kind != JArray or doc{"block"}.getStr != "chest":
      task.skippedTrees.add p
      return true
    for item in items:
      if item{"custom"}.getBool:
        task.skippedTrees.add p
        return true
    for c in task.chests.mitems:
      if c.pos != p: continue
      c.slots = slots
      c.occupied = items.len
      for stack in items:
        let
          item = stack{"item"}.getStr
          room = stack{"maxCount"}.getInt - stack{"count"}.getInt
        if room > 0: c.space[item] = c.space.getOrDefault(item) + room
      break
    if slots == 27:
      for c in task.chests.mitems:
        if c.pos == p and c.items.len == 0 and items.len != 0:
          if c.labels.len == 1:
            # A verified shared label and exact single-chest inspection can
            # supply stock omitted by the broad ingredients snapshot.
            for stack in items:
              let item = stack{"item"}.getStr
              let count = stack{"count"}.getInt
              if item != "" and count > 0:
                c.items[item] = c.items.getOrDefault(item) + count
          else:
            task.skippedTrees.add p
      return true
    let other = connectedHalf(doc,p)
    if other.isNone: return false
    let peer = other.get
    for c in task.chests:
      if c.pos != peer: continue
      for i in 0..<task.chests.len:
        if task.chests[i].pos != p: continue
        task.chests[i].peer = some(peer)
        if items.len > 0 and task.chests[i].items.len == 0 and c.items.len == 0:
          task.skippedTrees.add p
        for label in c.labels:
          if label notin task.chests[i].labels: task.chests[i].labels.add label
        return true
    task.skippedTrees.add p
    return true
  except JsonParsingError:
    return false

proc joinPairs*(task: var BotTask) =
  ## Plan transfers once per connected inventory, only if both halves were observed.
  var joined: seq[ChestInfo]
  for c in task.chests:
    if c.pos in task.skippedTrees: continue
    if c.peer.isNone:
      joined.add c
      continue
    let other = c.peer.get
    if other in task.skippedTrees or other < c.pos: continue
    for half in task.chests:
      if half.pos != other or half.peer != some(c.pos): continue
      if c.labels != half.labels or c.occupied != half.occupied: break
      var pair = c
      for item,n in half.items: pair.items[item] = pair.items.getOrDefault(item) + n
      joined.add pair
      break
  task.chests = joined

proc transferSpace*(chest: ChestInfo, item: string): int =
  ## Use actual empty slots and partial stacks. Carry only one stack per trip.
  if chest.slots == 0 or chest.occupied < chest.slots: return 64
  min(64,chest.space.getOrDefault(item))

proc recordDeposit*(chest: var ChestInfo, item: string, moved: int) =
  ## Reserve the newly occupied slot before planning another transfer.
  let partial = chest.space.getOrDefault(item)
  if moved > partial: inc chest.occupied
  chest.space[item] = max(0,partial-moved)
  chest.items[item] = chest.items.getOrDefault(item) + moved

proc verifiedCropShelves*(rows: seq[ChestInfo], view: ActorView): seq[ChestInfo] =
  ## Retain capacity-checked crop chests within one settlement trip, including separate decks.
  for c in rows:
    if c.labels.cropLabel and c.slots in [27, 54] and abs(view.y-c.pos.y.float) <= 12 and
        dist2(view.x, view.z, c.pos.x.float+0.5, c.pos.z.float+0.5) <= 32:
      result.add c

proc storageScan*(p: BlockPos): BotQueryReq =
  ## Include lower beds, the path buffer and the backing of each candidate.
  let box = &"{p.x-7},{p.y-4},{p.z-7},{p.x+7},{p.y+6},{p.z+7}"
  BotQueryReq(kind: "region", payload: box)

proc structural(name: string): bool =
  ## Count only full constructed blocks for a room shell.
  name in Support or name.endsWith("_planks") or name.endsWith("_log") or
    name.endsWith("_bricks") or name == "glass"

proc sharedRows*(task: var BotTask, reply: string): bool =
  ## Keep only marked chests opening onto the same covered aisle as the Dropoff.
  ## A nearby building, an unmarked box or a chest across a wall is independent.
  let inbox = task.targetPos
  var
    blocks: Terrain
    aisle = @[inbox]
    rows: Table[BlockPos,BlockPos]
    door = false
    index = 0
  try:
    for entry in reply.split(';'):
      let parts = entry.split(',')
      if parts.len != 4: return false
      blocks[(parseInt(parts[0]),parseInt(parts[1]),parseInt(parts[2]))] = parts[3]
  except ValueError:
    return false
  if blocks.getOrDefault(inbox) != "chest": return false
  while index < aisle.len:
    let a = aisle[index]
    inc index
    for (dx,dz) in Cardinal:
      let
        p: BlockPos = (a.x+dx,a.y,a.z+dz)
        low = blocks.getOrDefault(p)
        high = blocks.getOrDefault((p.x,p.y+1,p.z))
      if low == "chest":
        if a != inbox and high == "" and p notin rows: rows[p] = a
        continue
      if low.endsWith("_door") and high == low:
        if a != inbox: door = true
        continue
      if p in aisle or high != "": continue
      if low notin ["","torch","wall_torch","snow"] and not low.endsWith("_sign"): continue
      if blocks.getOrDefault((p.x,p.y-1,p.z)) == "": return false
      if not (structural(blocks.getOrDefault((p.x,p.y+3,p.z))) or
          structural(blocks.getOrDefault((p.x,p.y+4,p.z)))): return false
      aisle.add p
  if not door or inbox notin rows: return false
  for i in countdown(task.chests.high,0):
    let c = task.chests[i]
    if c.labels.len != 1 or c.pos notin rows: task.chests.delete(i)
    else: task.chests[i].aisle = some(rows[c.pos])
  task.chests.len >= 2

proc surveyRoom(b: Terrain, p: BlockPos, dx,dz: int, shell: bool, storage: seq[ChestInfo]): bool =
  ## Walk from the opening side to a door after treating the new chest as solid.
  ## Reject open faces, a missing ceiling, unlit rooms and blind corners.
  let start: BlockPos = (p.x-dx,p.y,p.z-dz)
  var
    queue = @[start]
    index = 0
    door = false
    lit = false
    known = storage.len == 0
  while index < queue.len:
    let a = queue[index]
    inc index
    template tile(rx,ry,rz: int): string =
      b.getOrDefault((a.x+rx,a.y+ry,a.z+rz))
    if not structural(tile(0,-1,0)): return false
    var roof = false
    for h in 2..6:
      if structural(tile(0,h,0)):
        roof = true
        break
      if tile(0,h,0) in ["torch","wall_torch","lantern","glowstone"]: lit = true
    if not roof: return false
    for (ox,oz) in Cardinal:
      let
        n: BlockPos = (a.x+ox,a.y,a.z+oz)
        low = tile(ox,0,oz)
        high = tile(ox,1,oz)
      if n in queue: continue
      if low == "chest" and high == "":
        for c in storage:
          if c.pos == n or c.peer == some(n): known = true
      if low.endsWith("_door") and high == low:
        if structural(tile(ox,-1,oz)) and tile(2*ox,0,2*oz) == "" and
            tile(2*ox,1,2*oz) == "" and tile(2*ox,-1,2*oz) != "": door = true
        continue
      if structural(low) and (structural(high) or high.endsWith("_fence") or high.endsWith("_pane")): continue
      if not shell and (n == p or (low notin ["","torch","wall_torch"] and not low.endsWith("_wall_sign")) or
          high notin ["","torch","wall_torch"]): continue
      if low in ["torch","wall_torch","lantern"] or high in ["torch","wall_torch","lantern"]: lit = true
      queue.add n
  door and (lit or not shell) and known

proc bayFacing(b: Terrain, p: BlockPos, storage: seq[ChestInfo] = @[]): string =
  ## Require a supported wall bay with an open aisle. Never take a plot gap.
  template at(dx,dy,dz: int): string =
    b.getOrDefault((p.x+dx,p.y+dy,p.z+dz))
  let floor = at(0,-1,0)
  if floor notin Support and not floor.endsWith("_planks"): return ""
  if at(0,0,0) != "" or at(0,1,0) != "": return ""
  var lowerPaths: seq[(int,int)]
  for dx in -4..4:
    for dz in -4..4:
      for dy in -4..3:
        let name = at(dx,dy,dz)
        if name in ["wheat","carrots","potatoes","beetroots","farmland","water",
            "sugar_cane","pumpkin_stem","melon_stem","nether_portal","ladder"]: return ""
        if max(abs(dx),abs(dz)) <= 2:
          if name.endsWith("_door") or name.endsWith("_stairs") or name.endsWith("_slab") or
              name.endsWith("rail") or name == "obsidian": return ""
          if name == "dirt_path":
            if dy >= -1 or storage.len == 0: return ""
            lowerPaths.add (dx,dz)
  for (dx,dz) in Cardinal:
    if at(dx,0,dz) in ["trapped_chest","barrel"]: return ""
    if at(dx,0,dz) != "chest": continue
    # An observed double cannot merge again. Never touch lone or unknown boxes.
    let neighbor: BlockPos = (p.x+dx,p.y,p.z+dz)
    var paired = false
    for c in storage:
      if c.slots == 54 and c.peer.isSome and neighbor in [c.pos,c.peer.get] and
          b.getOrDefault(c.pos) == "chest" and b.getOrDefault(c.peer.get) == "chest":
        paired = true
    if not paired: return ""
  for (dx,dz) in Cardinal:
    let wall = at(dx,0,dz)
    if not (wall == "cobblestone" or wall.endsWith("_planks") or wall.endsWith("_bricks") or wall.endsWith("_log")): continue
    if at(dx,1,dz) != wall: continue
    # A lower street beyond the backing wall cannot intersect the indoor aisle.
    var outside = true
    for (x,z) in lowerPaths:
      if x*dx + z*dz != 2 or not structural(at(x-dx,0,z-dz)) or
          not structural(at(x-dx,-1,z-dz)): outside = false
    if not outside: continue
    if at(-2*dx,0,-2*dz) != "" or at(-2*dx,1,-2*dz) != "" or
        not structural(at(-2*dx,-1,-2*dz)): continue
    if at(-dx,0,-dz) == "" and at(-dx,1,-dz) == "" and at(-dx,-1,-dz) == floor:
      if b.surveyRoom(p,dx,dz,true,storage) and b.surveyRoom(p,dx,dz,false,storage):
        return (if dx == 1: "west" elif dx == -1: "east" elif dz == 1: "north" else: "south")

proc safeSite*(b: Terrain, p: BlockPos, storage: seq[ChestInfo] = @[]): bool =
  ## The aisle must fit both a label and its reader.
  b.bayFacing(p, storage).len > 0

proc labelStand*(p: BlockPos, facing: string): BlockPos =
  ## Stand two blocks in front of the chest, clear of its sign.
  result = p
  case facing
  of "north": dec result.z, 2
  of "south": inc result.z, 2
  of "east": inc result.x, 2
  of "west": dec result.x, 2
  else: discard

proc roomCenter*(task: BotTask, fallback: BlockPos): BlockPos =
  ## Center the bounded bay survey on the verified rows, including opposite walls.
  var lo = fallback
  var hi = fallback
  for c in task.chests:
    for p in [c.pos,c.peer.get(c.pos)]:
      lo.x = min(lo.x,p.x)
      hi.x = max(hi.x,p.x)
      lo.z = min(lo.z,p.z)
      hi.z = max(hi.z,p.z)
  (lo.x+(hi.x-lo.x) div 2,fallback.y,lo.z+(hi.z-lo.z) div 2)

proc storageSite*(task: BotTask, fp: BlockPos, reply: string): Option[tuple[pos: BlockPos, facing: string]] =
  ## Reject incomplete replies and check the same safety envelope on arrival.
  var
    blocks: Terrain
    best = high(int)
  try:
    for entry in reply.split(';'):
      let parts = entry.split(',')
      if parts.len != 4: return
      blocks[(parseInt(parts[0]),parseInt(parts[1]),parseInt(parts[2]))] = parts[3]
  except ValueError:
    return
  if task.chests.len == 0: return
  let center = task.roomCenter(fp)
  for dx in -3..3:
    for dz in -3..3:
      let
        p: BlockPos = (center.x+dx,fp.y,center.z+dz)
        score = abs(p.x-fp.x)+abs(p.z-fp.z)
      if score >= best or p in task.skippedTrees: continue
      let facing = blocks.bayFacing(p,task.chests)
      if facing.len == 0: continue
      best = score
      result = some((pos:p, facing:facing))

proc stepToChest*(task: var BotTask, p: BlockPos, view: ActorView,
    input: var ActorInput, query: var Option[BotQueryReq]): bool =
  ## A chest within reach through a wall still requires walking into its aisle.
  for c in task.chests:
    if c.pos != p or c.aisle.isNone: continue
    let a = c.aisle.get
    if task.nav.targetX != a.x.float+0.5 or task.nav.targetY != a.y.float or
        task.nav.targetZ != a.z.float+0.5 or not task.nav.routeToFloor:
      task.nav = initNav(a.x.float+0.5,a.y.float,a.z.float+0.5,0.30)
      task.nav.arrivalY = 0.20
      task.nav.routeToFloor = true
    if not view.stepNav(task.nav,input,query): return false
    # Crossing the lid can put the center inside the aisle before the feet land.
    if view.onGround and abs(view.y - a.y.float) <= task.nav.arrivalY:
      return true
    # Standing off-ground at the aisle (slab/chest edge) must not livelock forever.
    inc task.nav.stuckTicks
    if task.nav.stuckTicks >= 60:
      task.nav.failed = true
    return false
  # Preserve standalone supply runs without a storage hall.
  view.stepNav(task.nav,input,query)

proc inferChestCategory*(items: Table[string, int]): string =
  ## Classify an unlabeled chest's dominant contents into a concise sign label, or "" if empty.
  var wood, ore, food, tools, misc = 0
  for item, cnt in items:
    if cnt <= 0: continue
    case classifyItemCategory(item)
    of "Wood": wood += cnt
    of "Ore & Stone": ore += cnt
    of "Food & Crops": food += cnt
    of "Tools & Gear": tools += cnt
    else: misc += cnt
  let best = max(max(wood, ore), max(food, tools))
  if best > 0:
    if best == wood: "Wood"
    elif best == ore: "Ore & Stone"
    elif best == food: "Food & Crops"
    else: "Tools & Gear"
  elif misc > 0:
    "Misc"
  else:
    ""

proc isDropoffChest*(c: ChestInfo): bool =
  ## Return true when a chest has a sign label marking it as the player dropoff inbox.
  for l in c.labels:
    let low = l.toLowerAscii()
    if "dropoff" in low or "drop off" in low or "drop-off" in low:
      return true
  false

proc matchRank*(c: ChestInfo, item: string): int =
  ## Rank the actual stack against this physical inventory's category.
  for label in c.labels: result = max(result, storageMatch(label,item))

proc isValuableItem*(item: string): bool =
  ## Return true when an item belongs in the enclosed Stone Vault rather than outdoor chests.
  var clean = item.strip().toLowerAscii()
  clean.removePrefix("minecraft:")
  clean in ["diamond", "diamond_block", "emerald", "emerald_block", "raw_iron", "iron_ingot", "iron_block",
    "raw_gold", "gold_ingot", "gold_block", "lapis_lazuli", "redstone", "obsidian", "ancient_debris",
    "netherite_scrap", "netherite_ingot"] or clean.startsWith("diamond_") or clean.startsWith("netherite_")

proc isVaultChest*(c: ChestInfo): bool =
  ## Return true when a chest has a sign label marking it as the secure valuables vault.
  for l in c.labels:
    let low = l.toLowerAscii()
    if "vault" in low or "valuab" in low or "diamond" in low:
      return true
  false

const YardReserve* = 16

proc storageClutter*(item: string): bool =
  ## Return common surplus materials, excluding the carried repair kit.
  const clutterAll = [
    "calcite", "amethyst_block", "amethyst_shard", "smooth_basalt", "tuff", "diorite", "granite", "andesite",
    "clay_ball", "gravel", "sand", "red_sand", "coarse_dirt", "cobbled_deepslate", "deepslate",
    "netherrack", "rotten_flesh", "bone", "spider_eye", "gunpowder", "rail", "powered_rail", "redstone_torch",
    "raw_iron_block", "raw_copper", "copper_ingot", "lapis_lazuli", "redstone", "sugar_cane",
    "wheat", "flint", "feather", "leather", "egg", "ink_sac", "glow_ink_sac", "kelp",
    "paper", "brown_mushroom", "red_mushroom",
    "moss_block", "moss_carpet", "azalea", "big_dripleaf", "lily_pad", "vine", "clay", "snowball", "stone", "ladder",
    "charcoal", "furnace", "chain", "chest",
    "cod", "salmon", "tropical_fish", "pufferfish"
  ]
  item in clutterAll or item.endsWith("_sapling") or item.endsWith("_fence") or
    item.endsWith("_slab") or item.endsWith("_stairs") or item.endsWith("_door") or
    item.endsWith("_trapdoor") or item.endsWith("_sign")

proc needsExpansion*(rows: seq[ChestInfo], source: ChestInfo): bool =
  ## A matching reserve still counts after its first deposit.
  if source.slots == 0 or source.slots-source.occupied > 5 or
      source.isDropoffChest or source.isVaultChest: return false
  for c in rows:
    if c.slots-c.occupied <= 5 or c.isDropoffChest or c.isVaultChest: continue
    if c.labels.len == 0 and c.occupied == 0: return false
    for item in source.items.keys:
      if c.matchRank(item) > 0: return false
  true

proc expansionSource*(task: BotTask): Option[BlockPos] =
  ## All rows share the same indoor survey. A rejected bay does not make
  ## a nearly full chest unusable for sorting or filling partial stacks.
  if task.upkeepBayChecked or task.upkeepLabel.len > 0 or task.chests.len == 0 or
      task.chests[0].labels == @["Supplies"]: return
  for c in task.chests:
    if c.pos notin task.skippedTrees and task.chests.needsExpansion(c):
      return some(c.pos)

proc findSortDestination*(chests: seq[ChestInfo], srcPos: BlockPos, item: string,
    skipped: seq[BlockPos] = @[]): Option[BlockPos] =
  ## Find the best non-Dropoff destination chest for sorting `item` out of a Dropoff chest.
  let valuable = isValuableItem(item)
  var bestScore = -1
  for c in chests:
    if c.pos == srcPos or isDropoffChest(c) or c.pos in skipped: continue
    if c.transferSpace(item) <= 0: continue
    var sc = 1
    if valuable and isVaultChest(c): sc = 160
    elif c.matchRank(item) > 0: sc = 90 + 10*c.matchRank(item)
    elif c.labels.len == 0 and c.items.getOrDefault(item) > 0: sc = 70
    elif "Misc" in c.labels: sc = 40
    elif c.labels.len == 0: sc = 25
    elif c.labels.len > 0: sc = -10  # Never dump items into a chest explicitly labeled for another category!
    if sc > bestScore:
      bestScore = sc
      result = some(c.pos)

proc deliveryQuery*(task: BotTask): BotQueryReq =
  ## Check the room around the single inbox before choosing an output row.
  if task.deliveryPending: storageScan(task.targetPos)
  else: BotQueryReq(kind:"chestDestinations",payload:"{}")

proc locateInbox*(task: var BotTask, reply: string): bool =
  ## Require exactly one marked inbox before surveying the surrounding storage room.
  task.chests.setLen(0)
  var inbox: Option[BlockPos]
  try:
    let doc = parseJson(reply)
    if not doc{"ok"}.getBool or doc{"chests"}.isNil or doc["chests"].kind != JArray: return false
    for c in doc["chests"]:
      for key in ["x","y","z"]:
        if c{key}.isNil or c[key].kind != JInt: return false
      if c{"labels"}.isNil or c["labels"].kind != JArray: return false
      if c["labels"].len != 1: continue
      let
        p: BlockPos = (c["x"].getInt,c["y"].getInt,c["z"].getInt)
        label = c["labels"][0].getStr
      if label == "Dropoff":
        if inbox.isSome: return false
        inbox = some(p)
      task.chests.add ChestInfo(pos:p,labels: @[label])
  except JsonParsingError:
    return false
  if inbox.isNone: return false
  task.targetPos = inbox.get
  true

proc supplyRows*(labels, region: string, view: ActorView): seq[ChestInfo] =
  ## Inspect only marked supply rows opening onto the verified shared aisle.
  var room: BotTask
  if not room.locateInbox(labels) or
      hypot(view.x-room.targetPos.x.float-0.5,view.z-room.targetPos.z.float-0.5) > 32 or
      not room.sharedRows(region): return
  for row in room.chests:
    if not row.isDropoffChest and not row.isVaultChest: result.add row

proc supplyPeer*(row: var ChestInfo, reply: string): bool =
  ## A sign on one half covers only the actual connected inventory.
  try:
    let doc = parseJson(reply)
    if not doc{"ok"}.getBool or doc{"block"}.getStr != "chest" or
        doc{"items"}.isNil or doc["items"].kind != JArray: return false
    for item in doc["items"]:
      if item{"custom"}.getBool(true): return false
    if doc{"containerSlots"}.getInt == 27: return true
    if doc{"containerSlots"}.getInt != 54: return false
    row.peer = connectedHalf(doc,row.pos)
    return row.peer.isSome
  except JsonParsingError: return false

proc ingredientsFor*(stock: string, rows: seq[ChestInfo]): string =
  ## Preserve per-half counts and all bridge exclusions. Never infer stock from inspection.
  result = """{"ok":true,"chests":[]}"""
  try:
    let doc = parseJson(stock)
    if not doc{"ok"}.getBool or doc{"chests"}.isNil or doc["chests"].kind != JArray: return
    let allowed = newJArray()
    for c in doc["chests"]:
      for key in ["x","y","z"]:
        if c{key}.isNil or c[key].kind != JInt: return
      let p: BlockPos = (c["x"].getInt,c["y"].getInt,c["z"].getInt)
      for row in rows:
        if row.pos == p or row.peer == some(p):
          allowed.add c
          break
    doc["chests"] = allowed
    result = $doc
  except JsonParsingError: discard

proc sharedIngredients*(stock, labels, region: string, view: ActorView,
                        supplyAt = none(BlockPos)): string =
  ## Explicit single-site supplies stay scoped to that exact coordinate.
  if supplyAt.isSome: ingredientsFor(stock, @[ChestInfo(pos: supplyAt.get)])
  else: ingredientsFor(stock, supplyRows(labels,region,view))

proc deliveryReady*(task: var BotTask, view: ActorView, kind, reply, item: string): bool =
  ## Return false only while waiting for the follow-up room survey.
  task.targetChest = none(BlockPos)
  if task.deliveryPending:
    task.deliveryPending = false
    if kind == "region" and task.sharedRows(reply):
      task.targetChest = outputChest(task.chests,item,view)
    return true
  if kind != "chestDestinations" or item == "" or not task.locateInbox(reply): return true
  task.deliveryPending = true

proc readRoomLabels*(task: var BotTask, view: ActorView, kind,reply: string) =
  ## Join physical pairs before identifying the single shared room.
  if kind == "inspect" and task.candidateIdx < task.candidates.len:
    if not task.inheritPeerLabel(reply):
      task.skippedTrees.add task.candidates[task.candidateIdx]
    inc task.candidateIdx
  elif kind != "chestDestinations" or not task.mergeStorage(view, reply):
    task.finished = true
    task.ok = false
    task.message = "Storage survey incomplete. I left the chests alone."
    return
  if task.candidateIdx >= task.candidates.len:
    # Never plan against an
    # inaccessible chest, unrolled loot, or unobserved contents.
    task.joinPairs()
    task.cropShelves = verifiedCropShelves(task.chests, view)
    if task.upkeepEmergencyFood:
      for i in countdown(task.chests.high, 0):
        let labels = task.chests[i].labels
        if labels.len != 1 or labels[0] notin ["Food & Crops", "Food & Seeds", "Supplies"]:
          task.chests.delete(i)
      task.upkeepPhase = ukRefreshStock
      return
    var found = false
    for c in task.chests:
      if not c.isDropoffChest: continue
      if found:
        if task.buildingKind != "craftedChest" and task.cropShelves.len > 0:
          task.chests.setLen(0)
          task.upkeepPhase = ukRefreshStock
          return
        task.finished = true
        task.message = "Multiple Dropoffs. I left storage alone."
        return
      task.targetPos = c.pos
      found = true
    if found:
      task.upkeepPhase = ukStorageRoom
    elif task.buildingKind == "craftedChest":
      task.finished = true
      task.message = "Kept the chests. No marked shared storage room found."
    else:
      # Without a hall, still close doors and use explicitly marked kit supplies.
      for i in countdown(task.chests.high,0):
        if task.chests[i].labels != @["Supplies"]: task.chests.delete(i)
      task.upkeepPhase = ukScanOpenDoors

proc carriedSign*(view: ActorView): string =
  for entry in view.inventory:
    if entry.count > 0 and entry.item.endsWith("_sign") and not entry.item.endsWith("_hanging_sign"):
      return entry.item

proc prepareExpansion*(task: var BotTask, view: ActorView, label = false): bool =
  ## Secure one chest or its sign only after confirming an indoor bay.
  task.upkeepCraftPurpose = if label: "storage sign" else: "storage chest"
  if label:
    if task.upkeepSignChecked: return false
    task.upkeepSignChecked = true
  else:
    task.upkeepExpandChecked = true
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)
  for c in task.chests:
    for item, cnt in c.items:
      let matches = if label: item.endsWith("_sign") and not item.endsWith("_hanging_sign") else: item == "chest"
      if cnt > 0 and matches:
        task.withdrawQueue.add (c.pos, item, 1)
        break
    if task.withdrawQueue.len > 0: break
  if task.withdrawQueue.len > 0:
    let w = task.withdrawQueue[0]
    task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
    task.status = &"fetching {w.item} for the storage bay"
    task.upkeepPhase = ukWalkWithdrawSign
    return true
  # Craft the missing part from carried or shared materials.
  const woodKinds = ["spruce", "oak", "birch", "dark_oak", "jungle", "acacia", "mangrove", "cherry"]
  for wood in woodKinds:
    let planks = wood & "_planks"
    let logs = wood & "_log"
    let output = if label: wood & "_sign" else: "chest"
    var havePlanks = view.countCarried(planks)
    var haveLogs = view.countCarried(logs)
    var haveSticks = view.countCarried("stick")
    var chestPlanks = 0
    var chestLogs = 0
    var chestSticks = 0
    for c in task.chests:
      chestPlanks += c.items.getOrDefault(planks)
      chestLogs += c.items.getOrDefault(logs)
      chestSticks += c.items.getOrDefault("stick")
    let needSticks = label and haveSticks + chestSticks < 1
    let needPlanksTotal = if label and not needSticks: 6 else: 8
    if havePlanks + chestPlanks + (haveLogs + chestLogs) * 4 < needPlanksTotal:
      continue
    task.woodPrefix = wood
    # Pull sticks if needed and in chests.
    if label and haveSticks < 1 and chestSticks >= 1:
      for c in task.chests:
        if c.items.getOrDefault("stick") > 0:
          task.withdrawQueue.add (c.pos, "stick", min(4, c.items.getOrDefault("stick")))
          haveSticks += min(4, c.items.getOrDefault("stick"))
          break
    # Pull planks from chests.
    var remPlanks = max(0, needPlanksTotal - havePlanks)
    if remPlanks > 0:
      for c in task.chests:
        if remPlanks <= 0: break
        let avail = c.items.getOrDefault(planks)
        if avail > 0:
          let take = min(remPlanks, avail)
          task.withdrawQueue.add (c.pos, planks, take)
          havePlanks += take
          remPlanks -= take
    # Pull logs if planks are still short.
    let logsNeeded = if remPlanks > 0: (remPlanks + 3) div 4 else: 0
    var remLogs = max(0, logsNeeded - haveLogs)
    if remLogs > 0:
      for c in task.chests:
        if remLogs <= 0: break
        let avail = c.items.getOrDefault(logs)
        if avail > 0:
          let take = min(remLogs, avail)
          task.withdrawQueue.add (c.pos, logs, take)
          remLogs -= take
    if logsNeeded > 0:
      task.craftQueue.add (planks, logsNeeded)
    if needSticks:
      task.craftQueue.add ("stick", 1)
    task.craftQueue.add (output, 1)
    task.tablePos = none(BlockPos)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.item} to craft {output}"
      task.upkeepPhase = ukWalkWithdrawSign
    else:
      task.status = &"finding crafting table to make {output}"
      task.upkeepPhase = ukFindTable
    return true
