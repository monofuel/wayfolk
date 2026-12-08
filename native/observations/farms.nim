## Crop observations based on actual block states from the Minecraft world.

import
  std/[options, tables],
  jsony,
  ../wire_fields,
  ./[host_version, lua_lists, queries]

type
  FarmPlot = object
    x0, x1, z0, z1, floorY: Option[int]

  CaneRoot = object
    x, y, z: Option[int]

  CanePatch* = object
    water: Option[CaneRoot]
    cells: Option[LuaList[CaneRoot]]
    state: Option[string]
    observed: Option[bool]

  FarmMemory* = object
    farm: Option[FarmPlot]
    farm_plots: LuaList[FarmPlot]
    sugar_cane_patch: Option[CanePatch]

  CropBlock* = object
    ok: bool
    `block`: string
    age, maxAge: Option[int]

  FarmRead* = object
    wheatPlots, wheatCells: int
    positions*: seq[BlockPosition]
    answers*: seq[CropBlock]

  CaneStock = object
    complete: bool
    unknown_stalks, known_planted_roots, known_upper_blocks: int
    planted_roots, upper_blocks, harvestable_stalks: Option[int]

  FarmStock = object
    ok, complete, wheat_remembered, cane_remembered: bool
    observed_at_tick: int64
    minecraft_version: string
    wheat_plots, known_planted_wheat, known_mature_wheat, unknown_cells: int
    planted_wheat, mature_wheat: Option[int]
    age_histogram: Table[string, int]
    sugar_cane: CaneStock

  MissingFarm = object
    ok, complete: bool
    observed_at_tick: int64
    error: string

  FarmAnswer* = object
    case usable*: bool
    of true: stock: FarmStock
    of false: missing: MissingFarm

proc dumpHook*(wire: var string, root: CaneRoot) =
  ## Preserve the coordinates actually recorded for the cane or its water.
  wire.dumpPresent(root)

proc dumpHook*(wire: var string, patch: CanePatch) =
  ## Include the recorded water, planting cells and state when present.
  wire.dumpPresent(patch)

proc farmRead*(memory: FarmMemory): FarmRead =
  ## Request the wheat footprint and three blocks per recorded cane stalk.
  var plots = seq[FarmPlot](memory.farm_plots)
  if plots.len > 2: raise newException(ValueError, "too many remembered farm plots")
  if memory.farm.isSome: plots.insert(memory.farm.get())
  result.wheatPlots = plots.len
  for farm in plots:
    if farm.x0.isNone or farm.x1.isNone or farm.z0.isNone or farm.z1.isNone or farm.floorY.isNone:
      raise newException(ValueError, "remembered farm is missing its coordinates")
    let (x0, x1, z0, z1, level) = (farm.x0.get(), farm.x1.get(), farm.z0.get(), farm.z1.get(), farm.floorY.get())
    if x0 notin -30_000_000..30_000_000 or x1 notin -30_000_000..30_000_000 or
        z0 notin -30_000_000..30_000_000 or z1 notin -30_000_000..30_000_000 or level notin -65..318:
      raise newException(ValueError, "remembered farm is outside the Minecraft world")
    if x1 < x0 or z1 < z0 or x1 - x0 >= 8 or z1 - z0 >= 8:
      raise newException(ValueError, "farm exceeds the bounded observation area")
    for x in x0..x1:
      for z in z0..z1:
        result.positions.add BlockPosition(x: x, y: level + 1, z: z)
  result.wheatCells = result.positions.len
  let cells = seq[CaneRoot](memory.sugar_cane_patch.get(CanePatch()).cells.get(default(LuaList[CaneRoot])))
  if cells.len > 16: raise newException(ValueError, "cane patch exceeds the bounded observation area")
  for root in cells:
    if root.x.isNone or root.y.isNone or root.z.isNone:
      raise newException(ValueError, "remembered cane root is missing its coordinates")
    let (x, y, z) = (root.x.get(), root.y.get(), root.z.get())
    if x notin -30_000_000..30_000_000 or z notin -30_000_000..30_000_000 or y notin -64..317:
      raise newException(ValueError, "remembered cane root is outside the Minecraft world")
    for height in 0..2:
      result.positions.add BlockPosition(x: x, y: y + height, z: z)
  result.answers.setLen(result.positions.len)

proc readCane(read: FarmRead): CaneStock =
  ## Count only complete three-block observations for individual stalks.
  let firstCane = read.wheatCells
  result.complete = firstCane < read.answers.len
  var harvestable = 0
  for index in countup(firstCane, read.answers.high, 3):
    let base = read.answers[index]
    let middle = read.answers[index + 1]
    let top = read.answers[index + 2]
    if not (base.ok and middle.ok and top.ok):
      result.complete = false
      inc result.unknown_stalks
      continue
    if base.block != "sugar_cane": continue
    inc result.known_planted_roots
    if middle.block == "sugar_cane":
      inc harvestable
      inc result.known_upper_blocks
      if top.block == "sugar_cane": inc result.known_upper_blocks
  if result.complete:
    result.planted_roots = some(result.known_planted_roots)
    result.upper_blocks = some(result.known_upper_blocks)
    result.harvestable_stalks = some(harvestable)

proc farmAnswer*(read: FarmRead, tick: int64): FarmAnswer =
  ## Distinguish known crop counts from incomplete observations.
  if read.answers.len == 0:
    return FarmAnswer(usable: false,
      missing: MissingFarm(observed_at_tick: tick, error: "no farm or cane patch is remembered"))
  var stock = FarmStock(ok: true, complete: true, observed_at_tick: tick, minecraft_version: minecraftVersion(),
    wheat_remembered: read.wheatPlots > 0, wheat_plots: read.wheatPlots,
    cane_remembered: read.wheatCells < read.answers.len, sugar_cane: read.readCane())
  for index in 0..<read.wheatCells:
    let cell = read.answers[index]
    if not cell.ok:
      inc stock.unknown_cells
    elif cell.block == "wheat":
      inc stock.known_planted_wheat
      if cell.age.isNone or cell.maxAge.isNone:
        inc stock.unknown_cells
      else:
        let age = cell.age.get()
        if age == cell.maxAge.get(): inc stock.known_mature_wheat
        inc stock.age_histogram.mgetOrPut($age, 0)
  stock.complete = stock.unknown_cells == 0
  if stock.complete and stock.wheat_remembered:
    stock.planted_wheat = some(stock.known_planted_wheat)
    stock.mature_wheat = some(stock.known_mature_wheat)
  FarmAnswer(usable: true, stock: stock)

proc dumpHook*(wire: var string, answer: FarmAnswer) =
  ## Publish the farm at the time of the read without adding unavailable counts.
  if answer.usable: wire.dumpHook(answer.stock)
  else: wire.dumpHook(answer.missing)
