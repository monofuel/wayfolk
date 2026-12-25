## Read and render aligned stacked Y-level ASCII block cubes (#136).
## Supports both center+radius and inclusive bounds, reusing cached local perception
## when possible and bounded loaded-chunk region queries for wider/offset views.

import
  std/[options, strformat, strutils, tables],
  ../bot/[build_plots, types]

type
  BlockMapArguments* = object
    x*, y*, z*, radius*, vertical*: Option[int]
    x1*, y1*, z1*, x2*, y2*, z2*: Option[int]

  BlockMapBounds* = object
    xMin*, xMax*, yMin*, yMax*, zMin*, zMax*: int

  BlockMapPlot* = object
    origin*: BlockPos
    side*, layers*: int

  BlockMap* = object
    ok*: bool
    bot*: BlockPos
    observed_at_tick*: int64
    map*: string
    walk_targets*: seq[BlockPos]
    clear_plots*: seq[BlockMapPlot]

const
  BlockMapTool* = "inspect_block_map"
  MapRadius* = 4
  MapVertical* = 2
  MaxMapRadius* = 7
  MaxMapVertical* = 5
  MaxCubeSpanX* = 15
  MaxCubeSpanZ* = 15
  MaxCubeSpanY* = 11
  MaxCubeVolume* = 1600
  MaxPerceptionHoriz* = 24
  MaxPerceptionVert* = 16
  BlockMapGuide* = "Start with {\"radius\":5,\"vertical\":3}: an 11×7×11 survey centered on your current feet. Omit x/y/z to center on yourself. Within the 1,600-cell limit, use radius 7 with vertical up to 3, or radius 5 with vertical up to 5. Absolute coordinates retain their signs. For inclusive bounds use all six endpoints and count each axis as max-min+1. Every cell must be within 24 blocks on X/Z and 16 on Y of your current feet. Clear plots give an origin [x,y,z], square side, and number of clear layers above solid ground. Survey in a separate call before choosing a build."
  Symbols = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

proc renameHook*(args: var BlockMapArguments, key: var string) =
  ## Reject unknown fields instead of silently ignoring malformed requests.
  if key notin ["x", "y", "z", "radius", "vertical", "x1", "y1", "z1", "x2", "y2", "z2"]:
    raise newException(ValueError, "unsupported block map argument: " & key)

proc resolveBlockMapBounds*(args: BlockMapArguments, bot: BlockPos): BlockMapBounds =
  ## Resolve center+radius or inclusive bounds strictly without silent cropping (#136).
  template reject(problem: string) =
    raise newException(ValueError, problem &
      &". Bot=({bot.x},{bot.y},{bot.z}); allowed X={bot.x-MaxPerceptionHoriz}..{bot.x+MaxPerceptionHoriz}, " &
      &"Y={max(-64,bot.y-MaxPerceptionVert)}..{min(319,bot.y+MaxPerceptionVert)}, Z={bot.z-MaxPerceptionHoriz}..{bot.z+MaxPerceptionHoriz}. " &
      "Retry with {\"radius\":5,\"vertical\":3} centered on your feet. Limits: 15×11×15 per axis and 1,600 cells total.")
  let
    hasBounds = args.x1.isSome or args.y1.isSome or args.z1.isSome or
      args.x2.isSome or args.y2.isSome or args.z2.isSome
    hasCenter = args.x.isSome or args.y.isSome or args.z.isSome or
      args.radius.isSome or args.vertical.isSome
  if hasBounds and hasCenter:
    reject("Choose center+radius (x,y,z,radius,vertical) or inclusive bounds (x1,y1,z1,x2,y2,z2)")
  if hasBounds:
    if args.x1.isNone or args.y1.isNone or args.z1.isNone or
        args.x2.isNone or args.y2.isNone or args.z2.isNone:
      reject("Inclusive bounds need all six integers x1, y1, z1, x2, y2, z2")
    let
      aX = args.x1.get()
      bX = args.x2.get()
      aY = args.y1.get()
      bY = args.y2.get()
      aZ = args.z1.get()
      bZ = args.z2.get()
    result = BlockMapBounds(
      xMin: min(aX, bX), xMax: max(aX, bX),
      yMin: min(aY, bY), yMax: max(aY, bY),
      zMin: min(aZ, bZ), zMax: max(aZ, bZ)
    )
  else:
    let
      center: BlockPos = (args.x.get(bot.x), args.y.get(bot.y), args.z.get(bot.z))
      radius = args.radius.get(MapRadius)
      vertical = args.vertical.get(MapVertical)
    if radius notin 0..MaxMapRadius or vertical notin 0..MaxMapVertical:
      reject(&"Horizontal radius must be 0–{MaxMapRadius} and vertical radius 0–{MaxMapVertical}")
    if center.x notin -30_000_000..30_000_000 or center.z notin -30_000_000..30_000_000 or
        center.y notin -64..319:
      reject("The center is outside Minecraft world limits")
    result = BlockMapBounds(
      xMin: center.x - radius, xMax: center.x + radius,
      yMin: center.y - vertical, yMax: center.y + vertical,
      zMin: center.z - radius, zMax: center.z + radius
    )

  if result.xMin < -30_000_000 or result.xMax > 30_000_000 or
      result.zMin < -30_000_000 or result.zMax > 30_000_000 or
      result.yMin < -64 or result.yMax > 319:
    reject("The requested bounds are outside Minecraft world limits (Y -64..319)")

  let
    xSpan = result.xMax - result.xMin + 1
    ySpan = result.yMax - result.yMin + 1
    zSpan = result.zMax - result.zMin + 1
  if xSpan > MaxCubeSpanX or zSpan > MaxCubeSpanZ or ySpan > MaxCubeSpanY:
    var clampHint = ""
    if xSpan <= 28 and ySpan <= 20 and zSpan <= 28:
      let cx2 = min(result.xMax, result.xMin + MaxCubeSpanX - 1)
      let cy2 = min(result.yMax, result.yMin + MaxCubeSpanY - 1)
      let cz2 = min(result.zMax, result.zMin + MaxCubeSpanZ - 1)
      if (cx2 - result.xMin + 1) * (cy2 - result.yMin + 1) * (cz2 - result.zMin + 1) <= MaxCubeVolume:
        clampHint = &"; try clamped box X={result.xMin}..{cx2}, Y={result.yMin}..{cy2}, Z={result.zMin}..{cz2}"
    reject(&"Requested {xSpan}x{ySpan}x{zSpan} block cube is too wide; check endpoint signs and inclusive spans{clampHint}")
  let volume = xSpan * ySpan * zSpan
  if volume > MaxCubeVolume:
    reject(&"Requested {xSpan}x{ySpan}x{zSpan} ({volume} cells) exceeds the {MaxCubeVolume}-cell limit")

  if result.xMin < bot.x - MaxPerceptionHoriz or result.xMax > bot.x + MaxPerceptionHoriz or
      result.zMin < bot.z - MaxPerceptionHoriz or result.zMax > bot.z + MaxPerceptionHoriz or
      result.yMin < bot.y - MaxPerceptionVert or result.yMax > bot.y + MaxPerceptionVert:
    let
      midX = (result.xMin + result.xMax) div 2
      midY = (result.yMin + result.yMax) div 2
      midZ = (result.zMin + result.zMax) div 2
      flipX = abs(bot.x) >= 24 and bot.x * midX < 0
      flipZ = abs(bot.z) >= 24 and bot.z * midZ < 0
    # #288: when the requested center is already inside perception range, clamp the
    # overhanging edges to the nearest in-range box and return it cleanly instead of
    # rejecting; only sign-flipped or center-outside boxes still raise.
    if not (flipX or flipZ) and
        midX in (bot.x - MaxPerceptionHoriz)..(bot.x + MaxPerceptionHoriz) and
        midZ in (bot.z - MaxPerceptionHoriz)..(bot.z + MaxPerceptionHoriz) and
        midY in (bot.y - MaxPerceptionVert)..(bot.y + MaxPerceptionVert):
      result.xMin = max(result.xMin, bot.x - MaxPerceptionHoriz)
      result.xMax = min(result.xMax, bot.x + MaxPerceptionHoriz)
      result.yMin = max(result.yMin, bot.y - MaxPerceptionVert)
      result.yMax = min(result.yMax, bot.y + MaxPerceptionVert)
      result.zMin = max(result.zMin, bot.z - MaxPerceptionHoriz)
      result.zMax = min(result.zMax, bot.z + MaxPerceptionHoriz)
      return
    var signHint = ""
    if flipX or flipZ:
      signHint = "; check +/- sign on X/Z"
      let
        sx1 = if flipX: -result.xMax else: result.xMin
        sx2 = if flipX: -result.xMin else: result.xMax
        sz1 = if flipZ: -result.zMax else: result.zMin
        sz2 = if flipZ: -result.zMin else: result.zMax
      if sx1 >= bot.x - MaxPerceptionHoriz and sx2 <= bot.x + MaxPerceptionHoriz and
          sz1 >= bot.z - MaxPerceptionHoriz and sz2 <= bot.z + MaxPerceptionHoriz:
        signHint.add &" (try X={sx1}..{sx2}, Z={sz1}..{sz2})"
    else:
      # #213: no sign flip — suggest the nearest in-range box by clamping to perception range.
      let
        cx1 = max(result.xMin, bot.x - MaxPerceptionHoriz)
        cx2 = min(result.xMax, bot.x + MaxPerceptionHoriz)
        cy1 = max(result.yMin, bot.y - MaxPerceptionVert)
        cy2 = min(result.yMax, bot.y + MaxPerceptionVert)
        cz1 = max(result.zMin, bot.z - MaxPerceptionHoriz)
        cz2 = min(result.zMax, bot.z + MaxPerceptionHoriz)
      if cx1 <= cx2 and cy1 <= cy2 and cz1 <= cz2:
        signHint = &"; nearest in-range box: X={cx1}..{cx2}, Y={cy1}..{cy2}, Z={cz1}..{cz2}"
      else:
        # #227: completely disjoint box — point the bot toward the target center.
        signHint = &"; target box is completely outside perception range — walk_to closer toward ({midX},{midY},{midZ}) first"
    reject(&"Requested X={result.xMin}..{result.xMax}, Y={result.yMin}..{result.yMax}, Z={result.zMin}..{result.zMax} extends past perception range{signHint}")

proc fitsLocalSnapshot*(bounds: BlockMapBounds, bot: BlockPos): bool =
  ## True when every cell in `bounds` lies inside the already-cached 9x5x9 local grid.
  bounds.xMin >= bot.x - MapRadius and bounds.xMax <= bot.x + MapRadius and
  bounds.zMin >= bot.z - MapRadius and bounds.zMax <= bot.z + MapRadius and
  bounds.yMin >= bot.y - MapVertical and bounds.yMax <= bot.y + MapVertical

proc parseRegionBlocks*(encoded: string): tuple[ok: bool, error: string, blocks: Table[BlockPos, string]] =
  ## Decode Java's compact `Queries.region` wire format ("x,y,z,name;...").
  ## Omitted cells inside a successful region reply are air; unloaded chunks return "error: ...".
  let trimmed = encoded.strip()
  if trimmed.startsWith("error:"):
    return (false, trimmed, initTable[BlockPos, string]())
  var table = initTable[BlockPos, string]()
  if trimmed.len > 0:
    for rawEntry in trimmed.split(';'):
      let entry = rawEntry.strip()
      if entry.len == 0:
        continue
      let parts = entry.split(',')
      if parts.len != 4 or parts[3].strip().len == 0:
        return (false, "error: malformed region block entry: " & entry, initTable[BlockPos, string]())
      try:
        let pos: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
        table[pos] = parts[3].strip()
      except ValueError:
        return (false, "error: malformed region block coordinates: " & entry, initTable[BlockPos, string]())
  (true, "", table)

proc clearPlots(bounds: BlockMapBounds, bot: BlockPos,
    blockAt: proc(pos: BlockPos): string, buildings: openArray[BaseHull]): seq[BlockMapPlot] =
  ## Find examples of flat, dry, observed land with a full clear building volume.
  let (width, depth, height) = (bounds.xMax - bounds.xMin + 1, bounds.zMax - bounds.zMin + 1,
    bounds.yMax - bounds.yMin + 1)
  var headroom: array[MaxCubeSpanY, array[MaxCubeSpanX, array[MaxCubeSpanZ, int]]]
  for x in 0..<width:
    for z in 0..<depth:
      var above = 0
      for y in countdown(height - 1, 0):
        case blockAt((bounds.xMin + x, bounds.yMin + y, bounds.zMin + z))
        of "air", "cave_air", "grass", "short_grass", "tall_grass", "snow", "snow_layer",
            "fern", "large_fern", "dandelion", "poppy", "azure_bluet", "oxeye_daisy",
            "cornflower", "lily_of_the_valley", "pink_petals":
          inc above
        of "grass_block", "dirt", "coarse_dirt", "podzol", "stone", "snow_block",
            "sand", "red_sand", "gravel", "moss_block":
          if y + 1 < height: headroom[y + 1][x][z] = min(above, 8)
          above = 0
        else:
          above = 0
  for side in [11, 7, 5, 3]:
    var best: BlockMapPlot
    var bestDistance = high(int)
    for y in 1..height - 4:
      for x in 0..width - side:
        for z in 0..depth - side:
          let mid = side div 2
          let p: BlockPos = (bounds.xMin + x, bounds.yMin + y, bounds.zMin + z)
          if overlapsBuilding(p, side, side, buildings): continue
          # At least one edge has a supported approach in the observed cube.
          if not ((x > 0 and headroom[y][x - 1][z + mid] >= 2) or
              (x + side < width and headroom[y][x + side][z + mid] >= 2) or
              (z > 0 and headroom[y][x + mid][z - 1] >= 2) or
              (z + side < depth and headroom[y][x + mid][z + side] >= 2)): continue
          var layers = 8
          block volume:
            for u in x..<x + side:
              for v in z..<z + side:
                layers = min(layers, headroom[y][u][v])
                if layers < 4: break volume
          if layers < 4: continue
          let distance = abs(p.x + mid - bot.x) + abs(p.z + mid - bot.z) + 3 * abs(p.y - bot.y)
          if distance < bestDistance or (distance == bestDistance and layers > best.layers):
            best = BlockMapPlot(origin: p, side: side, layers: layers)
            bestDistance = distance
    if best.layers > 0: result.add best

proc isWalkPassable*(name: string): bool =
  ## True for blocks a bot can stand inside without being obstructed.
  case name
  of "air", "cave_air", "snow", "snow_layer", "grass", "short_grass", "tall_grass",
      "fern", "large_fern", "dead_bush", "torch", "wall_torch", "soul_torch",
      "soul_wall_torch", "redstone_torch", "redstone_wall_torch", "rail",
      "powered_rail", "detector_rail", "activator_rail", "dandelion", "poppy",
      "blue_orchid", "allium", "azure_bluet", "oxeye_daisy", "cornflower",
      "lily_of_the_valley", "pink_petals", "wheat", "carrots", "potatoes",
      "beetroots", "moss_carpet":
    return true
  else:
    for suffix in ["_carpet", "_pressure_plate", "_button", "_sign", "_wall_sign", "_sapling"]:
      if name.endsWith(suffix): return true
    return false

proc isWalkableFloor*(name: string): bool =
  ## True when a block can support a bot's feet without harm or obstruction.
  if name == "" or name == "void_air" or isWalkPassable(name): return false
  case name
  of "water", "flowing_water", "lava", "flowing_lava", "fire", "soul_fire",
      "cactus", "magma_block", "sweet_berry_bush", "cobweb", "powder_snow",
      "vine", "ladder", "scaffolding":
    return false
  else:
    for suffix in ["_fence", "_wall", "_fence_gate"]:
      if name.endsWith(suffix): return false
    return true

proc renderBlockMap*(args: BlockMapArguments, bot: BlockPos, tick: int64,
    blockAt: proc(pos: BlockPos): string, buildings: openArray[BaseHull] = []): BlockMap =
  ## Render aligned X/Z grids per Y level (top-down).
  ## Uses ? for unknown/unobserved cells, . for air, @ for bot in air, and preserves non-air blocks at bot's cell.
  let bounds = resolveBlockMapBounds(args, bot)
  let
    xMin = bounds.xMin
    xMax = bounds.xMax
    yMin = bounds.yMin
    yMax = bounds.yMax
    zMin = bounds.zMin
    zMax = bounds.zMax
    botRaw = blockAt(bot)
    botDesc = if botRaw in ["", "void_air"]: "unknown" else: botRaw
  result = BlockMap(ok: true, bot: bot, observed_at_tick: tick,
    map: &"X={xMin}..{xMax} right (+east), Z={zMin}..{zMax} down (+south), Y={yMin}..{yMax}\n" &
      &"Bot=({bot.x},{bot.y},{bot.z}) in {botDesc}\n")
  result.clear_plots = clearPlots(bounds, bot, blockAt, buildings)
  var
    legend: OrderedTable[string, char]
    markedBotInAir = false
  for y in countdown(yMax, yMin):
    result.map.add &"Y={y}\n"
    for z in zMin..zMax:
      for x in xMin..xMax:
        let pos: BlockPos = (x, y, z)
        let name = blockAt(pos)
        case name
        of "", "void_air": result.map.add '?'
        of "air", "cave_air":
          if pos == bot:
            result.map.add '@'
            markedBotInAir = true
          else:
            result.map.add '.'
        else:
          if name notin legend and legend.len < Symbols.len:
            legend[name] = Symbols[legend.len]
          result.map.add legend.getOrDefault(name, '+')
      result.map.add '\n'
  result.map.add "Legend: . air, ? unknown"
  if markedBotInAir:
    result.map.add ", @ bot in air"
  result.map.add ", + other observed block"
  for name, symbol in legend:
    result.map.add &", {symbol} {name}"
  # Exact supported foot coordinates for moving the survey in any open direction inside the cube.
  let maxWalkDist = min(MaxMapRadius, max(xMax - xMin, zMax - zMin))
  for (dx, dz) in [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)]:
    block direction:
      for distance in countdown(maxWalkDist, 1):
        let x = bot.x + distance * dx
        let z = bot.z + distance * dz
        if x notin xMin..xMax or z notin zMin..zMax: continue
        for y in [bot.y, bot.y + 1, bot.y - 1]:
          if y - 1 < yMin or y + 1 > yMax: continue
          let floor = blockAt((x, y - 1, z))
          if isWalkableFloor(floor) and isWalkPassable(blockAt((x, y, z))) and
              isWalkPassable(blockAt((x, y + 1, z))):
            result.walk_targets.add (x, y, z)
            break direction
