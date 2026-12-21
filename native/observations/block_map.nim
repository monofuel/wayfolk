## Read and render aligned stacked Y-level ASCII block cubes (#136).
## Supports both center+radius and inclusive bounds, reusing cached local perception
## when possible and bounded loaded-chunk region queries for wider/offset views.

import
  std/[options, strformat, strutils, tables],
  ../bot/types

type
  BlockMapArguments* = object
    x*, y*, z*, radius*, vertical*: Option[int]
    x1*, y1*, z1*, x2*, y2*, z2*: Option[int]

  BlockMapBounds* = object
    xMin*, xMax*, yMin*, yMax*, zMin*, zMax*: int

  BlockMap* = object
    ok*: bool
    bot*: BlockPos
    observed_at_tick*: int64
    map*: string
    walk_targets*: seq[BlockPos]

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
  Symbols = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

proc renameHook*(args: var BlockMapArguments, key: var string) =
  ## Reject unknown fields instead of silently ignoring malformed requests.
  if key notin ["x", "y", "z", "radius", "vertical", "x1", "y1", "z1", "x2", "y2", "z2"]:
    raise newException(ValueError, "unsupported block map argument: " & key)

proc resolveBlockMapBounds*(args: BlockMapArguments, bot: BlockPos): BlockMapBounds =
  ## Resolve center+radius or inclusive bounds strictly without silent cropping (#136).
  let
    hasBounds = args.x1.isSome or args.y1.isSome or args.z1.isSome or
      args.x2.isSome or args.y2.isSome or args.z2.isSome
    hasCenter = args.x.isSome or args.y.isSome or args.z.isSome or
      args.radius.isSome or args.vertical.isSome
  if hasBounds and hasCenter:
    raise newException(ValueError,
      "specify either center+radius (x,y,z,radius,vertical) or inclusive bounds (x1,y1,z1,x2,y2,z2), not both")
  if hasBounds:
    if args.x1.isNone or args.y1.isNone or args.z1.isNone or
        args.x2.isNone or args.y2.isNone or args.z2.isNone:
      raise newException(ValueError,
        "inclusive bounds require all six integers: x1, y1, z1, x2, y2, z2")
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
      raise newException(ValueError,
        &"block map allows horizontal radius 0-{MaxMapRadius} and vertical radius 0-{MaxMapVertical}; request a narrower range")
    result = BlockMapBounds(
      xMin: center.x - radius, xMax: center.x + radius,
      yMin: center.y - vertical, yMax: center.y + vertical,
      zMin: center.z - radius, zMax: center.z + radius
    )

  if result.xMin < -30_000_000 or result.xMax > 30_000_000 or
      result.zMin < -30_000_000 or result.zMax > 30_000_000 or
      result.yMin < -64 or result.yMax > 319:
    raise newException(ValueError, "block map bounds are outside Minecraft world limits (Y -64..319)")

  let
    xSpan = result.xMax - result.xMin + 1
    ySpan = result.yMax - result.yMin + 1
    zSpan = result.zMax - result.zMin + 1
  if xSpan > MaxCubeSpanX or zSpan > MaxCubeSpanZ or ySpan > MaxCubeSpanY:
    raise newException(ValueError,
      &"requested {xSpan}x{ySpan}x{zSpan} block cube exceeds max {MaxCubeSpanX}x{MaxCubeSpanY}x{MaxCubeSpanZ}; request a narrower range")
  let volume = xSpan * ySpan * zSpan
  if volume > MaxCubeVolume:
    raise newException(ValueError,
      &"requested {xSpan}x{ySpan}x{zSpan} ({volume} cells) exceeds {MaxCubeVolume}-cell token limit; narrow horizontal or vertical bounds")

  if result.xMin < bot.x - MaxPerceptionHoriz or result.xMax > bot.x + MaxPerceptionHoriz or
      result.zMin < bot.z - MaxPerceptionHoriz or result.zMax > bot.z + MaxPerceptionHoriz or
      result.yMin < bot.y - MaxPerceptionVert or result.yMax > bot.y + MaxPerceptionVert:
    raise newException(ValueError,
      &"requested cube extends past perception range ({MaxPerceptionHoriz} horiz / {MaxPerceptionVert} vert from bot at {bot.x},{bot.y},{bot.z}); move closer or narrow bounds")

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
    for entry in trimmed.split(';'):
      let parts = entry.split(',')
      if parts.len != 4: continue
      try:
        let pos: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
        table[pos] = parts[3]
      except ValueError:
        continue
  (true, "", table)

proc renderBlockMap*(args: BlockMapArguments, bot: BlockPos, tick: int64,
    blockAt: proc(pos: BlockPos): string): BlockMap =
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
          if floor notin ["", "air", "cave_air", "void_air", "water", "flowing_water",
              "lava", "flowing_lava", "fire", "soul_fire", "cactus", "magma_block", "sweet_berry_bush"] and
              blockAt((x, y, z)) in ["air", "cave_air"] and
              blockAt((x, y + 1, z)) in ["air", "cave_air"]:
            result.walk_targets.add (x, y, z)
            break direction
