## Recover the existing planting boundary from the same rim the builder lights.
import
  std/[json, options, strformat, strutils, tables],
  ./[nav, types]

const FarmRim* = [(-5,-5), (0,-5), (5,-5), (5,0), (5,5), (0,5), (-5,5), (-5,0)]
proc cropBacklog*(view: ActorView): bool =
  ## Two carried stacks of seed and enough food for another work shift.
  view.countCarried("wheat_seeds") >= 128 and
    (view.countCarried("bread") >= 16 or view.countCarried("wheat") >= 16)


proc inPlot*(center, p: BlockPos): bool =
  ## Include both levels of a bed awaiting leveling, excluding stacked rooms.
  abs(center.x-p.x) <= 4 and abs(center.z-p.z) <= 4 and abs(center.y-p.y) <= 1

proc markedPlot*(blocks: Table[BlockPos,string], near: BlockPos): Option[BlockPos] =
  ## A partially lit rectangle alone is insufficient. Require real tilled soil.
  ## Prefer a torch-rimmed bed (>= 6 rim torches + >= 12 farmland), falling back to a clearly
  ## irrigated base farm bed (center water + >= 20 farmland) while ignoring small player gardens.
  var best = 0
  for dx in -2..2:
    for dz in -2..2:
      let x = near.x+dx
      let z = near.z+dz
      var lights = 0
      for (rx,rz) in FarmRim:
        for y in near.y-2..near.y+2:
          if blocks.getOrDefault((x+rx,y,z+rz)) == "torch":
            inc lights
            break
      if lights < 6: continue
      for y in near.y-2..near.y+2:
        var soil = 0
        for i in x-4..x+4:
          for j in z-4..z+4:
            if blocks.getOrDefault((i,y-1,j)) == "farmland": inc soil
        if soil >= 12 and soil > best:
          result = some((x,y,z))
          best = soil
  if result.isSome: return
  for dx in -2..2:
    for dz in -2..2:
      let x = near.x+dx
      let z = near.z+dz
      for y in near.y-2..near.y+2:
        if blocks.getOrDefault((x,y-1,z)) != "water": continue
        var soil = 0
        for i in x-4..x+4:
          for j in z-4..z+4:
            if blocks.getOrDefault((i,y-1,j)) == "farmland": inc soil
        if soil >= 20 and soil > best:
          result = some((x,y,z))
          best = soil

proc bedPage*(task: var BotTask, reply: string): bool {.discardable.} =
  ## Discovery rotates after sixteen results. Stop on wrap or a bounded scan.
  let page = parseJson(reply)
  if page{"rows"} == nil or page{"rows"}.kind != JArray: raise newException(ValueError, "missing soil")
  var wrapped = false
  for row in page["rows"]:
    let p: BlockPos = (row["x"].getInt(),row["y"].getInt()+1,row["z"].getInt())
    if p in task.candidates:
      wrapped = true
      break
    task.candidates.add p
  if not wrapped and task.candidates.len in 1..127 and page{"truncated"}.getBool() and page["rows"].len > 0:
    return
  var best = 11
  for p in task.candidates:
    var count = 0
    for other in task.candidates:
      if p.inPlot(other): inc count
    if count > best:
      task.roadCenter = p
      best = count
  task.candidates.setLen(0)
  result = best < 12 and not page{"truncated"}.getBool() and page{"complete"}.getBool()
  task.farmPhase = if best >= 12: fmRim else: fmScan

proc bedQuery*(task: BotTask): BotQueryReq =
  ## Only query the neighborhood of the densest planted area.
  if task.farmPhase == fmRim:
    let c = task.roadCenter
    return BotQueryReq(kind:"region",payload: &"{c.x-7},{c.y-4},{c.z-7},{c.x+7},{c.y+2},{c.z+7}")
  result = BotQueryReq(kind:"findBlocks",payload:"farmland",radius:32)
  if task.candidates.len > 0:
    let p = task.candidates[^1]
    result.payload = $(%*{"pattern":"farmland","after": &"{p.x},{p.y-1},{p.z}"})

proc surveyRim*(task: var BotTask, reply: string) =
  ## Never infer an empty plot from a failed region query.
  var blocks: Table[BlockPos,string]
  for entry in reply.split(';'):
    let f = entry.split(',')
    if f.len != 4: raise newException(ValueError,"missing rim")
    blocks[(parseInt(f[0]),parseInt(f[1]),parseInt(f[2]))] = f[3]
  task.farmBed = blocks.markedPlot(task.roadCenter)
  if task.farmBed.isSome:
    task.farmSurveyBlocks = blocks
  task.farmPhase = fmScan

proc findSharedBed*(task: var BotTask, kind, reply: string) =
  ## Use tending's rotating survey before an unattended build. Never move a
  ## partial bed to a new site simply because the actor walked away.
  try:
    if task.farmPhase == fmBed and kind == "findBlocks":
      let empty = task.bedPage(reply)
      if task.farmPhase != fmScan: return
      if empty:
        task.roadPhase = rdFarmSurvey
        return
    elif task.farmPhase == fmRim and kind == "region":
      task.surveyRim(reply)
      if task.farmBed.isSome:
        task.farmSurveyBlocks.clear()
        task.roadCenter = task.farmBed.get()
        task.roadPhase = rdFarmSurvey
        return
  except CatchableError: discard
  task.finished = true
  task.message = "Could not confirm a shared farm. Left existing planting alone."

proc farmSupport*(blocks: Table[BlockPos,string], crop: BlockPos): bool =
  ## A one-deep pond with a solid bottom can support an irrigated bed.
  let p: BlockPos = (crop.x,crop.y-2,crop.z)
  let below = blocks.getOrDefault(p)
  const solid = ["grass_block","dirt","stone","cobblestone","deepslate","coarse_dirt",
    "sand","gravel","clay","sandstone","bedrock","cobbled_deepslate","andesite","granite","diorite"]
  if below in solid or below.endsWith("_planks"): return true
  below == "water" and blocks.getOrDefault((p.x,p.y-1,p.z)) in solid

proc plantingSupport*(blocks: Table[BlockPos,string], crop: BlockPos): bool =
  ## Till an existing roof across a one-wide lit passage without filling it.
  ## Excavating an irrigation basin still requires direct support.
  if blocks.farmSupport(crop): return true
  let (x,y,z) = crop
  if blocks.getOrDefault((x,y-1,z)) notin ["farmland","dirt","grass_block"] or
      blocks.getOrDefault((x,y-2,z)) notin ["","air","vine"]: return false
  for (dx,dz) in [(1,0),(0,1)]:
    if blocks.getOrDefault((x-dz,y-2,z-dx)) notin ["dirt","stone","cobblestone"] or
        blocks.getOrDefault((x+dz,y-2,z+dx)) notin ["dirt","stone","cobblestone"]: continue
    for sign in [-1,0,1]:
      let (a,b) = (x+dx*sign,z+dz*sign)
      if (blocks.getOrDefault((a,y-1,b)) == "farmland" or
          (sign == 0 and blocks.getOrDefault((a,y-1,b)) in ["dirt","grass_block"])) and
          blocks.getOrDefault((a,y-2,b)) in ["","air","vine"] and
          blocks.getOrDefault((a,y-3,b)) in ["","air","vine"] and
          blocks.getOrDefault((a,y-4,b)) in ["torch","wall_torch"]: return true

proc farmNav*(p: BlockPos, radius: float64): NavState =
  ## Follow dry, complete pathfinder routes through the lower lane to a verified bed.
  result = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, radius)
  result.allowSurveyedDrop = true

proc canReachPlantingCell*(view: ActorView, p: BlockPos): bool =
  ## Stay on the bed's level and within working distance of the planting face.
  abs(view.y - p.y.float64) <= 1.25 and
    dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5,
      p.y.float64 + 0.2, p.z.float64 + 0.5) <= 3.8

proc plantingNav*(p: BlockPos, markedBed: bool): NavState =
  ## Navigate to reachable footing beside one crop cell.
  result = farmNav(p, 1.7)
  result.allowSurveyedDrop = markedBed
  result.arrivalY = 1.25

proc enclosedWheatGap*(blocks: Table[BlockPos,string], p: BlockPos): bool =
  ## Four wheat plants around a tilled hole identify a missing plant on a marked bed.
  let (x,y,z) = p
  if blocks.getOrDefault(p) notin ["", "air"] or
      blocks.getOrDefault((x,y-1,z)) != "farmland": return false
  for (dx,dz) in [(1,0),(-1,0),(0,1),(0,-1)]:
    if blocks.getOrDefault((x+dx,y,z+dz)) != "wheat" or
        blocks.getOrDefault((x+dx,y-1,z+dz)) != "farmland": return false
  blocks.plantingSupport(p)

proc wornWheatSoil*(blocks: Table[BlockPos,string], center, p: BlockPos): bool =
  ## A flat, irrigated wheat bed can lose both the crop and its soil between passes.
  ## Require every in-bed neighbor to still be planted at this grade, including at the rim.
  let (x,y,z) = p
  if p == center or y != center.y or not center.inPlot(p) or
      blocks.getOrDefault(p) notin ["","air"] or
      blocks.getOrDefault((x,y-1,z)) notin ["dirt","grass_block"] or
      not blocks.plantingSupport(p): return false
  var neighbors = 0
  for (dx,dz) in [(1,0),(-1,0),(0,1),(0,-1)]:
    let q: BlockPos = (x+dx,y,z+dz)
    if q == center or not center.inPlot(q): continue
    if blocks.getOrDefault(q) != "wheat" or
        blocks.getOrDefault((q.x,y-1,q.z)) != "farmland": return false
    inc neighbors
  neighbors >= 2

proc basinPhase*(task: var BotTask, reply: string, hasDirt = false): RoadPhase =
  ## Cut just the center soil. A hole below or at either side would drain the bed.
  result = rdReviewFarm
  task.message = &"No complete irrigation survey at {task.roadCenter}."
  let c = task.roadCenter
  var blocks: Table[BlockPos,string]
  try:
    for entry in reply.split(';'):
      let f = entry.split(',')
      if f.len != 4: return
      blocks[(parseInt(f[0]),parseInt(f[1]),parseInt(f[2]))] = f[3]
  except ValueError: return
  let patch = blocks.getOrDefault((c.x,c.y-2,c.z)) in ["","air"] and
    blocks.getOrDefault((c.x,c.y-3,c.z)) in ["dirt","grass_block","stone","deepslate"]
  if patch and not hasDirt:
    task.message = &"Need dirt to support irrigation at {c}."
    return
  if not patch and not blocks.farmSupport(c):
    let below = blocks.getOrDefault((c.x,c.y-2,c.z),"air")
    let bottom = blocks.getOrDefault((c.x,c.y-3,c.z),"air")
    task.message = &"Irrigation at {c} needs solid support. Found {below} over {bottom}."
    return
  for (dx,dy,dz) in [(1,-1,0), (-1,-1,0), (0,-1,1), (0,-1,-1)]:
    if blocks.getOrDefault((c.x+dx,c.y+dy,c.z+dz)) notin
        ["grass_block","dirt","farmland","stone","cobblestone","deepslate","coarse_dirt"]:
      let edge: BlockPos = (c.x+dx,c.y+dy,c.z+dz)
      let material = blocks.getOrDefault(edge,"air")
      task.message = &"Irrigation needs a retaining edge at {edge}. Found {material}."
      return
  let p: BlockPos = (c.x,c.y-1,c.z)
  let base = blocks.getOrDefault(p)
  let top = blocks.getOrDefault(c)
  task.message = &"Irrigation blocked at {p} by {base} with {top} above."
  if base notin ["","air","dirt","grass_block"] or top notin ["","air","dirt","grass_block"]: return
  if top in ["dirt","grass_block"]:
    if base in ["","air"]: return
    task.targetPos = c
  elif base in ["","air"]:
    task.message = ""
    return if patch: rdBedSupport else: rdPourWater
  else: task.targetPos = p
  task.message = ""
  result = rdCutBasin
