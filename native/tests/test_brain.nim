import std/math, bridge, brain

var
  worldBuf = newSeq[byte](WorldBufferSize)
  actionBuf = newSeq[byte](ActionBufferSize)
let
  world = cast[Buffer](worldBuf[0].addr)
  actions = cast[Buffer](actionBuf[0].addr)

bindBuffers(world, WorldBufferSize, actions, ActionBufferSize)

proc setup(tick: int64, speakerX, speakerZ: float64, blocked = false) =
  world.write(HeaderTick, tick)
  world.write(HeaderFolkCount, 1'i32)
  world.write(HeaderPlayerCount, 1'i32)
  let f = folkSlot(0)
  world.write(f + FolkEntityId, 7'i32)
  world.write(f + FolkPosX, 0.0)
  world.write(f + FolkPosY, 64.0)
  world.write(f + FolkPosZ, 0.0)
  world.write(f + FolkYaw, 12'f32)
  world.write(f + FolkOnGround, 1'u8)
  world.write(f + FolkHorizontalCollision, uint8(blocked))
  let p = playerSlot(0)
  world.write(p + PlayerEntityId, 42'i32)
  world.write(p + PlayerPosX, speakerX)
  world.write(p + PlayerPosY, 64.0)
  world.write(p + PlayerPosZ, speakerZ)

proc action[T](offset: int): T =
  actions.read[:T](actionSlot(0) + offset)

# Nobody has spoken: stand still, keep the current facing.
setup(100, 10, 0)
tick()
doAssert action[float32](ActionForward) == 0
doAssert action[float32](ActionYaw) == 12

# The player at +x speaks: face east (-90) and sprint over.
heard(42)
setup(101, 10, 0)
tick()
doAssert abs(action[float32](ActionYaw) - -90) < 0.01
doAssert action[float32](ActionForward) == 1
doAssert action[uint8](ActionSprint) == 1
doAssert action[uint8](ActionJump) == 0

# Close enough: stop but keep facing them (+z is yaw 0).
setup(102, 0, 2)
tick()
doAssert action[float32](ActionForward) == 0
doAssert abs(action[float32](ActionYaw)) < 0.01

# Blocked while walking on the ground: jump; under sprint distance: walk.
setup(103, 0, 5, blocked = true)
tick()
doAssert action[uint8](ActionJump) == 1
doAssert action[uint8](ActionSprint) == 0

# A minute later the speaker is forgotten.
setup(101 + SpeakerMemoryTicks + 1, 10, 0)
tick()
doAssert action[float32](ActionForward) == 0

echo "ok"
