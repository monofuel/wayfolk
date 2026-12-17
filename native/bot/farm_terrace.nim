## Reach and cut the single raised soil block selected by the farm survey.
import
  std/options,
  ./[nav, types]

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
