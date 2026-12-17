## Check the observed bed, including existing crops and the central irrigation tile.
import
  std/[strformat, strutils, tables],
  ./types

proc isFarmCropBlock*(name: string): bool =
  ## Recognize the four plants accepted by the farm tool.
  name in ["wheat", "carrots", "potatoes", "beetroots"]

proc farmReviewQuery*(task: BotTask): BotQueryReq =
  ## Include support below the bed and planted cells above the soil.
  let c = task.roadCenter
  BotQueryReq(kind:"region",payload: &"{c.x-4},{c.y-2},{c.z-4},{c.x+4},{c.y},{c.z+4}")

proc reviewFarm*(task: var BotTask, kind, reply: string) =
  ## Placement totals cannot detect trampled soil, missing water or a split level.
  task.finished = true
  task.ok = false
  task.message = "Farm inspection unavailable."
  if kind != "region" or reply.len == 0 or reply.startsWith("error:"): return
  let c = task.roadCenter
  var blocks: Table[BlockPos,string]
  try:
    for entry in reply.split(';'):
      let f = entry.split(',')
      if f.len != 4: return
      let p: BlockPos = (parseInt(f[0]),parseInt(f[1]),parseInt(f[2]))
      if p in blocks or abs(p.x-c.x)>4 or abs(p.z-c.z)>4 or p.y notin c.y-2..c.y: return
      blocks[p] = f[3]
  except ValueError: return
  var planted = 0
  var first = ""
  for x in c.x-4..c.x+4:
    for z in c.z-4..c.z+4:
      let
        below = blocks.getOrDefault((x,c.y-2,z))
        soil = blocks.getOrDefault((x,c.y-1,z))
        crop = blocks.getOrDefault((x,c.y,z))
      if below in ["","air","water","lava","torch","wall_torch"] or below.endsWith("_sign"):
        task.message = &"Unsupported farm bed at {x},{c.y-1},{z}."
        return
      if x == c.x and z == c.z:
        if soil != "water":
          task.message = &"Missing irrigation at {x},{c.y-1},{z}."
          return
      elif soil == "farmland" and isFarmCropBlock(crop): inc planted
      elif first.len == 0: first = &"{x},{c.y-1},{z}"
  if planted != 80:
    task.message = &"Farm incomplete. {planted}/80 planted on grade. Check {first}."
    return
  task.ok = true
  task.message = &"Verified 9x9 farm at ({c.x}, {c.y}, {c.z}) with 80 planted tiles and center water."
