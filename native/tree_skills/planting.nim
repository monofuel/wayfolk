## Choose observed sapling sites and schedule recorded replanting.

import
  std/[algorithm, options, sets, strutils, tables],
  ../[terrain_skills, tree_skills]

type
  PlantingDebt* = object
    state*, species*: string
    retryAt*: Option[int64]
    reason*: Option[string]

  PlantingWork* = object
    due*: seq[int]
    waiting*: int
    reason*: Option[string]
    saplings*: OrderedTable[string, int]

  PlantingHistoryRow* = object
    stump*: TreeCell
    replacement*: Option[TreeCell]
    state*: string
    currentPass*: bool
    felled*: Option[float]

  PlantingHistoryEdit* = object
    keep*: seq[int]
    felled*: Option[float]
    accepted*: bool

  PlantingAttempt* = enum
    plantingUnavailable, plantingUnfunded, plantingReady

  PlantingSupply* = object
    missing*, keepStored*: int

  PlantingStock* = object
    item*: string
    wanted*, priority*: int

  HorizontalCell* = tuple[x, z: int]

  SaplingSite* = object
    x*, z*: int

  FelledStump* = object
    site*: SaplingSite
    felled*: float

  SaplingDrop* = object
    item*: string
    position*: Feet

const
  InitialRetry = 1200'i64
  MaxRetry = 24_000'i64
  BuiltSuffixes = ["_planks", "_door", "_stairs", "_slab", "_wall", "_sign", "_bed", "_wood", "_carpet"]
  BuiltParts = ["_fence", "glass", "bricks", "torch", "lantern", "chest", "barrel", "crafting_table",
    "furnace", "ladder", "trapdoor", "wool", "concrete", "cobblestone", "polished_", "smooth_", "banner",
    "rail", "campfire", "anvil", "bookshelf", "hay_block"]

proc saplingItem*(item: string): bool =
  ## Mangrove propagules have the same planting role as ordinary saplings.
  item.endsWith("_sapling") or item == "mangrove_propagule"

proc saplingFor*(species: string): string =
  ## Match the original species when replanting.
  if species == "mangrove": "mangrove_propagule" else: species & "_sapling"

proc plantingNeed*(species: string, columns: int): int =
  ## Dark oak regrows from all four roots. Other crowns use one stump.
  if species == "dark_oak": columns else: 1

proc replantRoots*(species: string, roots: openArray[TreeCell]): seq[TreeCell] =
  ## Replant every dark-oak root and the first observed root for other trees.
  let count = min(roots.len, plantingNeed(species, roots.len))
  for index in 0..<count: result.add roots[index]

proc samePassGrowth*(records: openArray[PlantingHistoryRow], root: TreeCell): bool =
  ## Protect a new tree from felling in the pass that planted or moved its sapling.
  for row in records:
    if not row.currentPass: continue
    if row.state == "planted" and row.stump == root: return true
    if row.state == "replaced" and row.replacement.get(row.stump) == root: return true

proc unsettledPlantingState*(retryable: bool): string =
  ## Keep recoverable replanting owed and an occupied or invalid site blocked.
  if retryable: "owed" else: "blocked"

proc rootSoil*(name: string): bool =
  ## The existing forest skill recognizes these natural root soils.
  name in ["grass_block", "dirt", "podzol", "coarse_dirt", "rooted_dirt", "mycelium", "mud", "moss_block"]

proc saplingDistance(site: SaplingSite, actor: Feet): float =
  let (dx, dz) = (site.x.float + 0.5 - actor.x, site.z.float + 0.5 - actor.z)
  dx * dx + dz * dz

proc recentSaplingSites*(stumps: openArray[FelledStump], actor: Feet, tick, recentTicks: float): seq[SaplingSite] =
  ## Choose the closest distinct areas with newly felled trees for the current local pickup pass.
  for stump in stumps:
    if stump.felled > tick or tick - stump.felled > recentTicks or stump.site.saplingDistance(actor) > 32 * 32:
      continue
    var near = false
    for site in result:
      if abs(site.x - stump.site.x) <= 6 and abs(site.z - stump.site.z) <= 6:
        near = true
        break
    if not near: result.add stump.site
  result.sort(proc(a, b: SaplingSite): int = cmp(a.saplingDistance(actor), b.saplingDistance(actor)))
  result.setLen(min(3, result.len))

proc saplingDropNear*(site: SaplingSite, drops: openArray[SaplingDrop]): Option[Feet] =
  ## Walk only toward an actually observed planting item near this stump.
  var closest = 64.0
  for drop in drops:
    let distance = site.saplingDistance(drop.position)
    if drop.item.saplingItem and distance <= closest:
      closest = distance
      result = some(drop.position)

proc approachSaplingSite*(site: SaplingSite, actor: Feet, waiting, dropObserved: bool): bool =
  let distance = site.saplingDistance(actor)
  distance > 16 and (waiting or distance > 144 or dropObserved)

proc saplingsShort*(owed, wanted, carried: Table[string, int]): bool =
  for item, count in owed:
    if carried.getOrDefault(item) < count: return true
  for item, count in wanted:
    if carried.getOrDefault(item) < count: return true

proc constructedNearTree*(name: string): bool =
  ## Treat adjacent construction and stripped logs as evidence against natural felling.
  if name == "moss_carpet": return false
  if name.startsWith("stripped_"): return true
  for suffix in BuiltSuffixes:
    if name.endsWith(suffix): return true
  for part in BuiltParts:
    if part in name: return true

proc unpaid(state: string): bool = state in ["owed", "blocked"]

proc recordLocked(row: PlantingHistoryRow): bool = row.currentPass or row.state.unpaid

proc plantingHistoryRoom*(records: openArray[PlantingHistoryRow], roots: openArray[TreeCell],
    capacity: int): bool =
  ## Preserve unpaid debt and the current pass while allowing an existing stump to update.
  var seen: HashSet[TreeCell]
  var locked = 0
  for row in records:
    seen.incl row.stump
    if row.recordLocked: inc locked
  for root in roots:
    if root notin seen: inc locked
  locked <= capacity

proc editPlantingHistory*(records: openArray[PlantingHistoryRow], stump: TreeCell,
    capacity: int): PlantingHistoryEdit =
  ## Replace the exact stump and trim only older settled history, preserving row contents at the adapter.
  var other = 0
  for row in records:
    if row.stump == stump:
      if row.felled.isSome: result.felled = row.felled
    else:
      inc other
  var excess = max(0, other + 1 - capacity)
  for index, row in records:
    if row.stump == stump: continue
    if excess > 0 and not row.recordLocked: dec excess
    else: result.keep.add index + 1
  result.accepted = excess == 0

proc plantingAttempt*(ordinaryAvailable: Option[int]): PlantingAttempt =
  ## A stump without an ordinary available sapling must not consume another stump's attempt.
  if ordinaryAvailable.isNone: plantingUnavailable
  elif ordinaryAvailable.get() <= 0: plantingUnfunded
  else: plantingReady

proc replantingWork*(records: openArray[PlantingDebt], tick: int64): PlantingWork =
  ## Keep original record order and recognize retry times saved under an older tick base.
  for index, record in records:
    if not record.state.unpaid: continue
    let retry = record.retryAt.get(tick)
    if retry <= tick or retry - tick > MaxRetry:
      result.due.add index + 1
      result.saplings.mgetOrPut(record.species.saplingFor, 0).inc
    else:
      inc result.waiting
      if result.reason.isNone: result.reason = record.reason

proc plantingRetry*(tick: int64, attempts: int): int64 =
  ## Retain the limit and cadence of the current scheduled replant retry.
  tick + min(MaxRetry, InitialRetry shl clamp(attempts, 0, 5))

proc plantingSupply*(ordinaryCarried, wanted, reserve: int): PlantingSupply =
  ## Leave another job's ordinary stock where it is and acquire usable extras.
  if wanted <= 0: return
  result.missing = max(0, wanted + reserve - ordinaryCarried)
  result.keepStored = max(0, reserve - ordinaryCarried)

proc plantingStock*(stock, owed: Table[string, int], base: string, recent: HashSet[string]): seq[PlantingStock] =
  ## Replant outstanding stumps first, then bring supplies for the base's usual trees.
  for item, count in stock:
    if count <= 0 or not item.saplingItem: continue
    let debt = owed.getOrDefault(item)
    result.add PlantingStock(item: item, wanted: max(4, debt),
      priority: 4 * debt + (if item == base: 2 else: 0) + (if item in recent: 1 else: 0))
  result.sort(proc(a,b: PlantingStock): int =
    result = cmp(b.priority, a.priority)
    if result == 0: result = cmp(a.item, b.item))

proc plantable(survey: ObservedBox, site: TerrainCell): bool =
  ## Evaluate the observed ground, crown space and nearby structures before returning a candidate.
  let (x, y, z) = site
  let blocks = survey.blocks
  if not blocks.getOrDefault((x, y - 1, z)).rootSoil or
      blocks.getOrDefault(site) notin ["", "air", "grass", "fern"]:
    return false
  for dy in 1..4:
    if blocks.getOrDefault((x, y + dy, z)) notin
        ["", "air", "snow", "grass", "tall_grass", "fern", "large_fern", "dead_bush"]:
      return false
  for dx in -1..1:
    for dz in -1..1:
      for dy in 0..1:
        let name = blocks.getOrDefault((x + dx, y + dy, z + dz))
        if name.endsWith("_log") or name.saplingItem or name.constructedNearTree or
            name in ["water", "lava", "farmland", "sugar_cane"]:
          return false
  true

proc replacementSites*(survey: ObservedBox, stump: TreeCell, radius: int,
    occupied: HashSet[HorizontalCell]): seq[TreeCell] =
  ## Rank observed replacement terrain, excluding the current feet and recorded stumps.
  var candidates: seq[(int, int, int)]
  for x in stump.x - radius..stump.x + radius:
    for z in stump.z - radius..stump.z + radius:
      let distance = (x - stump.x) * (x - stump.x) + (z - stump.z) * (z - stump.z)
      if distance > 0 and distance <= radius * radius and (x, z) notin occupied:
        candidates.add (distance, x, z)
  candidates.sort()
  for (_, x, z) in candidates:
    if x - 1 < survey.low.x or x + 1 > survey.high.x or z - 1 < survey.low.z or z + 1 > survey.high.z: continue
    for y in countdown(stump.y + 1, stump.y - 1):
      if y - 1 >= survey.low.y and y + 4 <= survey.high.y and survey.plantable((x, y, z)):
        result.add TreeCell(x: x, y: y, z: z)
