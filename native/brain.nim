## The per-tick folk policy: approach whoever spoke last.

import
  std/[locks, math],
  bridge

const
  SpeakerMemoryTicks* = 60 * 20
  StopDistance* = 3.5
  SprintDistance* = 8.0

var
  world, actions: Buffer
  speakerLock: Lock
  lastSpeakerId = -1'i32
  lastSpeakTick = -1'i64
  lastTick = 0'i64

initLock(speakerLock)

proc bindBuffers*(worldBuf: pointer, worldBufLen: int, actionBuf: pointer, actionBufLen: int) =
  if worldBuf == nil or actionBuf == nil:
    raise newException(ValueError, "bindBuffers needs direct buffers")
  if worldBufLen < WorldBufferSize or actionBufLen < ActionBufferSize:
    raise newException(ValueError, "buffers smaller than the layout")
  world = cast[Buffer](worldBuf)
  actions = cast[Buffer](actionBuf)

proc heard*(senderId: int32) =
  ## A human with this entity id said something.
  withLock speakerLock:
    lastSpeakerId = senderId
    lastSpeakTick = lastTick

proc findPlayer(entityId: int32, playerCount: int): int =
  for i in 0 ..< playerCount:
    if world.read[:int32](playerSlot(i) + PlayerEntityId) == entityId:
      return i
  -1

proc tick*() =
  ## Reads the world buffer and writes one action slot per folk.
  if world == nil:
    return
  let
    now = world.read[:int64](HeaderTick)
    folkCount = min(world.read[:int32](HeaderFolkCount).int, MaxFolks)
    playerCount = min(world.read[:int32](HeaderPlayerCount).int, MaxPlayers)
  var speakerId, spokeAt: int64
  withLock speakerLock:
    lastTick = now
    speakerId = lastSpeakerId
    spokeAt = lastSpeakTick
  let
    recent = spokeAt >= 0 and now - spokeAt <= SpeakerMemoryTicks
    target = if recent: findPlayer(speakerId.int32, playerCount) else: -1

  for i in 0 ..< folkCount:
    let
      f = folkSlot(i)
      a = actionSlot(i)
      x = world.read[:float64](f + FolkPosX)
      y = world.read[:float64](f + FolkPosY)
      z = world.read[:float64](f + FolkPosZ)
    var
      yaw = world.read[:float32](f + FolkYaw)
      pitch = world.read[:float32](f + FolkPitch)
      forward, jump, sprint = 0'f32

    if target >= 0:
      let
        p = playerSlot(target)
        dx = world.read[:float64](p + PlayerPosX) - x
        dy = world.read[:float64](p + PlayerPosY) - y
        dz = world.read[:float64](p + PlayerPosZ) - z
        dist = sqrt(dx * dx + dz * dz)
      yaw = radToDeg(arctan2(-dx, dz)).float32
      pitch = (-radToDeg(arctan2(dy, dist))).float32
      if dist > StopDistance:
        forward = 1
        if dist > SprintDistance:
          sprint = 1
        if world.read[:uint8](f + FolkHorizontalCollision) != 0 and
            world.read[:uint8](f + FolkOnGround) != 0:
          jump = 1

    actions.write(a + ActionForward, forward)
    actions.write(a + ActionStrafe, 0'f32)
    actions.write(a + ActionYaw, yaw)
    actions.write(a + ActionPitch, pitch)
    actions.write(a + ActionJump, uint8(jump))
    actions.write(a + ActionSprint, uint8(sprint))
    actions.write(a + ActionSneak, 0'u8)
