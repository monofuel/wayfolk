## Shared surface, inventory, chest, and block-lookup helpers for survival creative skills.

import
  std/[algorithm, json, options, strutils, tables],
  ./types

proc isReplaceableSurface*(b: string): bool =
  b in ["", "air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern", "large_fern",
    "dandelion", "poppy", "dead_bush", "torch", "wall_torch", "rail", "powered_rail"]

proc sanitizeSignLine*(s: string): string =
  ## Keep sign text within safe vanilla display bounds and strip control characters.
  for ch in s.strip():
    if ord(ch) >= 32 and ord(ch) < 127:
      result.add ch
    if result.len >= 28:
      break

proc findAnyCarriedSign*(view: ActorView): string =
  ## Return the item ID of any carried wooden sign, or empty if none.
  for e in view.inventory:
    if e.item.endsWith("_sign") and not e.item.endsWith("_hanging_sign") and e.count > 0:
      return e.item
  ""

proc parseChestsReply*(reply: string, view: ActorView, maxDist = 48.0): seq[ChestInfo] =
  try:
    let doc = parseJson(reply)
    if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
      for c in doc["chests"]:
        let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
        if dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5) > maxDist: continue
        var ci = ChestInfo(pos: cp)
        if c{"items"} != nil and c["items"].kind == JObject:
          for k, v in c["items"]: ci.items[k] = v.getInt()
        result.add ci
  except CatchableError:
    discard

proc findSortedBlockPositions*(reply: string, view: ActorView): seq[BlockPos] =
  ## All block positions from a findBlocks reply, sorted nearest-first by horizontal distance.
  try:
    let doc = parseJson(reply)
    if doc{"rows"} != nil and doc["rows"].kind == JArray:
      var items: seq[(float64, BlockPos)]
      for b in doc["rows"]:
        let p: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
        let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
        items.add (d, p)
      items.sort(proc(a, b: (float64, BlockPos)): int =
        if a[0] < b[0]: -1 elif a[0] > b[0]: 1 else: 0)
      for it in items:
        result.add it[1]
  except CatchableError:
    discard

proc findNearestBlockPos*(reply: string, view: ActorView): Option[BlockPos] =
  let sorted = findSortedBlockPositions(reply, view)
  if sorted.len > 0:
    result = some(sorted[0])
