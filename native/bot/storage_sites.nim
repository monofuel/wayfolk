## Keep expansion separate from travel, growing space and unknown inventories.

import
  std/[json, math, options, strformat, strutils, tables],
  ./types

type
  Terrain = Table[BlockPos, string]

const
  Support = ["stone", "cobblestone", "stone_bricks", "bricks", "smooth_stone",
    "polished_andesite", "polished_diorite", "polished_granite", "deepslate_tiles"]
  Cardinal = [(1,0),(-1,0),(0,1),(0,-1)]

proc mergeStorage*(task: var BotTask, view: ActorView, reply: string): bool =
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
    for c in task.chests: task.candidates.add c.pos
    result = true
  except JsonParsingError:
    return false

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
    if slots == 27:
      for c in task.chests:
        if c.pos == p and c.items.len == 0 and items.len != 0:
          task.skippedTrees.add p
      return true
    let other = doc{"chestPeer"}
    if other.isNil: return false
    for key in ["x","y","z"]:
      if other{key}.isNil or other[key].kind != JInt: return false
    let peer: BlockPos = (other{"x"}.getInt,other{"y"}.getInt,other{"z"}.getInt)
    if peer.y != p.y or abs(p.x-peer.x)+abs(p.z-peer.z) != 1: return false
    for c in task.chests:
      if c.pos != peer: continue
      for i in 0..<task.chests.len:
        if task.chests[i].pos != p: continue
        if items.len > 0 and task.chests[i].items.len == 0 and c.items.len == 0:
          task.skippedTrees.add p
        for label in c.labels:
          if label notin task.chests[i].labels: task.chests[i].labels.add label
        return true
    task.skippedTrees.add p
    return true
  except JsonParsingError:
    return false

proc storageScan*(p: BlockPos): BotQueryReq =
  ## Include lower beds, the path buffer and the backing of each candidate.
  let box = &"{p.x-7},{p.y-4},{p.z-7},{p.x+7},{p.y+6},{p.z+7}"
  BotQueryReq(kind: "region", payload: box)

proc structural(name: string): bool =
  ## Count only full constructed blocks for a room shell.
  name in Support or name.endsWith("_planks") or name.endsWith("_log") or
    name.endsWith("_bricks") or name == "glass"

proc surveyRoom(b: Terrain, p: BlockPos, dx,dz: int, shell: bool): bool =
  ## Walk from the opening side to a door after treating the new chest as solid.
  ## Reject open faces, a missing ceiling, unlit rooms and blind corners.
  let start: BlockPos = (p.x-dx,p.y,p.z-dz)
  var
    queue = @[start]
    index = 0
    door = false
    lit = false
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
      if low.endsWith("_door") and high == low:
        if structural(tile(ox,-1,oz)) and tile(2*ox,0,2*oz) == "" and
            tile(2*ox,1,2*oz) == "" and tile(2*ox,-1,2*oz) != "": door = true
        continue
      if structural(low) and (structural(high) or high.endsWith("_fence") or high.endsWith("_pane")): continue
      if not shell and (n == p or low notin ["","torch","wall_torch"] or
          high notin ["","torch","wall_torch"]): continue
      if low in ["torch","wall_torch","lantern"] or high in ["torch","wall_torch","lantern"]: lit = true
      queue.add n
  door and (lit or not shell)

proc safeSite*(b: Terrain, p: BlockPos): bool =
  ## Require a supported wall bay with an open aisle. Never take a plot gap.
  template at(dx,dy,dz: int): string =
    b.getOrDefault((p.x+dx,p.y+dy,p.z+dz))
  let floor = at(0,-1,0)
  if floor notin Support and not floor.endsWith("_planks"): return false
  if at(0,0,0) != "" or at(0,1,0) != "": return false
  for dx in -4..4:
    for dz in -4..4:
      for dy in -4..3:
        let name = at(dx,dy,dz)
        if name in ["wheat","carrots","potatoes","beetroots","farmland","water",
            "sugar_cane","pumpkin_stem","melon_stem","nether_portal","ladder"]: return false
        if max(abs(dx),abs(dz)) <= 2 and (name.endsWith("_door") or
            name.endsWith("_stairs") or name.endsWith("_slab") or name.endsWith("rail") or
            name in ["dirt_path","obsidian"]): return false
  for (dx,dz) in Cardinal:
    if at(dx,0,dz) in ["chest","trapped_chest","barrel"]: return false
  for (dx,dz) in Cardinal:
    let wall = at(dx,0,dz)
    if not (wall.endsWith("_planks") or wall.endsWith("_bricks") or wall.endsWith("_log")): continue
    if at(dx,1,dz) != wall: continue
    if at(-dx,0,-dz) == "" and at(-dx,1,-dz) == "" and at(-dx,-1,-dz) == floor:
      if b.surveyRoom(p,dx,dz,true) and b.surveyRoom(p,dx,dz,false): return true

proc storageSite*(task: BotTask, fp: BlockPos, reply: string): Option[BlockPos] =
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
  for dx in -3..3:
    for dz in -3..3:
      let
        p: BlockPos = (fp.x+dx,fp.y,fp.z+dz)
        score = abs(dx)+abs(dz)
      if score >= best or p in task.skippedTrees or not blocks.safeSite(p): continue
      best = score
      result = some(p)
