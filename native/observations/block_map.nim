## Read and render aligned Y slices of the bot's local block snapshot.

import
  std/[options, strformat, tables],
  ../bot/types

type
  BlockMapArguments* = object
    x*, y*, z*, radius*, vertical*: Option[int]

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
  Symbols = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

proc renderBlockMap*(args: BlockMapArguments, bot: BlockPos, tick: int64,
    blockAt: proc(pos: BlockPos): string): BlockMap =
  ## Use ? for cells outside perception and . for observed air. The bot's cell stays intact.
  let
    center: BlockPos = (args.x.get(bot.x), args.y.get(bot.y), args.z.get(bot.z))
    radius = args.radius.get(MapRadius)
    vertical = args.vertical.get(MapVertical)
  if radius notin 0..MapRadius or vertical notin 0..MapVertical:
    raise newException(ValueError, "block map allows horizontal radius 0–4 and vertical radius 0–2")
  if center.x notin -30_000_000..30_000_000 or center.z notin -30_000_000..30_000_000 or
      center.y notin -64..320:
    raise newException(ValueError, "block map center is outside world bounds")
  let
    xMin = center.x - radius
    xMax = center.x + radius
    zMin = center.z - radius
    zMax = center.z + radius
    yMin = center.y - vertical
    yMax = center.y + vertical
  result = BlockMap(ok: true, bot: bot, observed_at_tick: tick,
    map: &"X={xMin}..{xMax} right (+east), Z={zMin}..{zMax} down (+south), Y={yMin}..{yMax}\n")
  var legend: OrderedTable[string, char]
  for y in countdown(yMax, yMin):
    result.map.add &"Y={y}\n"
    for z in zMin..zMax:
      for x in xMin..xMax:
        let name = blockAt((x, y, z))
        case name
        of "", "void_air": result.map.add '?'
        of "air", "cave_air": result.map.add '.'
        else:
          if name notin legend and legend.len < Symbols.len:
            legend[name] = Symbols[legend.len]
          result.map.add legend.getOrDefault(name, '+')
      result.map.add '\n'
  result.map.add "Legend: . air, ? unknown, + other observed block"
  for name, symbol in legend:
    result.map.add &", {symbol} {name}"
  # Exact coordinates for moving the local survey in any open direction.
  for (dx, dz) in [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)]:
    block direction:
      for distance in countdown(MapRadius, 1):
        let x = bot.x + distance * dx
        let z = bot.z + distance * dz
        if x notin xMin..xMax or z notin zMin..zMax: continue
        for y in [bot.y, bot.y + 1, bot.y - 1]:
          if y - 1 < yMin or y + 1 > yMax: continue
          let floor = blockAt((x, y - 1, z))
          if floor notin ["", "air", "cave_air", "void_air", "water", "lava"] and
              blockAt((x, y, z)) == "air" and blockAt((x, y + 1, z)) == "air":
            result.walk_targets.add (x, y, z)
            break direction
