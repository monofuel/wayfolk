## Reach and cut the single raised soil block selected by the farm survey.
import
  std/[options, strformat, strutils, tables],
  ./[farm_bounds, nav, types]

proc findCarriedHoe*(view: ActorView): int =
  ## Return inventory slot of the best carried hoe, or -1.
  for hoe in ["netherite_hoe", "diamond_hoe", "iron_hoe", "stone_hoe", "golden_hoe", "wooden_hoe"]:
    let s = view.findSlot(hoe)
    if s >= 0: return s
  -1

proc occupiedCrop*(view: ActorView, p: BlockPos): bool =
  ## Leave an active player's planting or footing alone.
  for player in view.players:
    if abs(player.x-p.x.float64-0.5) < 1.4 and abs(player.z-p.z.float64-0.5) < 1.4 and
        abs(player.y-p.y.float64-1) < 2.1: return true

proc isGroundDirt*(name: string): bool =
  ## Return true when a block can be tilled into farmland or flattened into dirt_path.
  name in ["grass_block", "dirt", "coarse_dirt", "rooted_dirt", "podzol", "mycelium"]

proc findCarriedShovel*(view: ActorView): int =
  ## Return inventory slot of the best carried shovel, or -1.
  for sh in ["netherite_shovel", "diamond_shovel", "iron_shovel", "stone_shovel", "golden_shovel", "wooden_shovel"]:
    let s = view.findSlot(sh)
    if s >= 0: return s
  -1

proc aligned*(view: ActorView, input: ActorInput, pos: BlockPos): bool =
  ## The ray belongs to the previous actor tick. Never swing through a turn.
  view.hasLook and view.look == pos and abs(input.pitch-view.pitch) < 0.1 and
    abs(input.yaw-view.yaw) < 0.1

proc shaveTerrace*(task: var BotTask, view: ActorView, input: var ActorInput): bool =
  ## Approach an occluded mound without jumping or cutting intervening wheat.
  let
    p = task.targetPos
    x = p.x.float64 + 0.5
    z = p.z.float64 + 0.5
    shovel = view.findCarriedShovel()
    terrace = task.farmBed.isSome and task.farmWaterPlaced and view.lookBlock == "farmland"
  inc task.chopTicks
  if task.chopTicks > 48: return false
  if shovel >= 9:
    input.swapFrom = shovel.int8
    input.swapTo = 0'i8
    input.selectSlot = 0'i8
    return true
  if shovel >= 0 and view.selectedSlot != shovel:
    input.selectSlot = shovel.int8
  let height = if view.y < p.y.float64 + 0.5: 0.65 else: 0.92
  aimAt(view, x, p.y.float64 + height, z, input)
  input.mine = view.aligned(input, p) and (isGroundDirt(view.lookBlock) or terrace)
  if input.mine:
    task.mineAttempted = true
  elif task.mineAttempted:
    task.roadPhase = rdInspectCol
  elif task.farmBed.isSome and task.chopTicks >= 4 and view.onGround and
      not view.blocked and not view.inWater and view.isForwardDirSafe(input.yaw) and
      dist2(view.x, view.z, x, z) > 1.25 and (not view.hasLook or view.look != p):
    input.forward = 0.7'f32
  true

proc raisedWheat*(task: BotTask, view: ActorView): bool =
  ## Only consider a harvested wheat cell above an irrigated, marked bed.
  if task.farmBed.isNone or task.farmCropPos.isNone or task.targetItem != "wheat" or
      view.findCarriedHoe() < 0 or view.countCarried("wheat_seeds") < 1: return false
  let
    c = task.farmBed.get()
    p = task.farmCropPos.get()
  c.inPlot(p) and p.y == c.y+1 and (p.x != c.x or p.z != c.z) and
    task.farmSurveyBlocks.getOrDefault((c.x,c.y-1,c.z)) == "water" and
    task.farmSurveyBlocks.getOrDefault(p) == "wheat" and
    not view.occupiedCrop((p.x,c.y,p.z))

proc terraceQuery*(task: BotTask): BotQueryReq =
  ## Refresh the entire marked rim, irrigation and soil after collecting drops.
  let c = task.farmBed.get()
  # Planting support can depend on the floor and lighting of a passage under the bed.
  BotQueryReq(kind: "region", payload: &"{c.x-5},{c.y-4},{c.z-5},{c.x+5},{c.y+1},{c.z+5}")

proc checkTerrace*(task: var BotTask, view: ActorView, reply: string) =
  ## Require unchanged soil and a clear harvest cell before cutting or tilling.
  let
    c = task.farmBed.get()
    p = task.farmCropPos.get()
    soil: BlockPos = (p.x,c.y,p.z)
    cut = task.farmPhase == fmCheckLevel
  task.farmPhase = fmReplant
  var blocks: Table[BlockPos,string]
  try:
    for entry in reply.split(';'):
      let f = entry.split(',')
      if f.len != 4: return
      let pos: BlockPos = (parseInt(f[0]),parseInt(f[1]),parseInt(f[2]))
      if pos in blocks: return
      blocks[pos] = f[3]
  except ValueError: return
  if not task.raisedWheat(view) or blocks.markedPlot(c) != task.farmBed or
      blocks.getOrDefault((c.x,c.y-1,c.z)) != "water" or
      blocks.getOrDefault(p) notin ["","air"] or not blocks.farmSupport(soil) or
      blocks.getOrDefault((p.x,c.y-2,p.z)) == "water" or
      blocks.getOrDefault((p.x,c.y-1,p.z)) notin ["dirt","grass_block"]: return
  let surface = blocks.getOrDefault(soil)
  if cut:
    if surface in ["","air"]:
      task.farmCropPos = some(soil)
      task.farmPhase = fmTillLevel
  elif surface == "farmland":
    task.targetPos = soil
    task.mineAttempted = false
    task.chopTicks = 0
    task.roadPhase = rdShaveDirt
    task.farmWaterPlaced = true
    task.farmPhase = fmLowerLevel
