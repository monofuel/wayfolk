## Layout of the buffers Java and Nim share every tick. Little-endian, fixed
## slots. These constants are exported to Java, so this file is the only
## place the layout is defined.

const
  MaxFolks* = 16
  MaxPlayers* = 16

  GridWidth* = 9   ## x, centered on the folk
  GridHeight* = 5  ## y, from two below the feet to two above
  GridDepth* = 9   ## z, centered on the folk

  HeaderTick* = 0          ## int64, server tick count
  HeaderFolkCount* = 8     ## int32
  HeaderPlayerCount* = 12  ## int32
  HeaderSize* = 16

  FolkEntityId* = 0          ## int32
  FolkPosX* = 8              ## float64, feet
  FolkPosY* = 16
  FolkPosZ* = 24
  FolkVelX* = 32             ## float32
  FolkVelY* = 36
  FolkVelZ* = 40
  FolkYaw* = 44              ## float32, degrees
  FolkPitch* = 48
  FolkOnGround* = 52         ## uint8
  FolkHorizontalCollision* = 53
  FolkHealth* = 56           ## float32
  FolkGrid* = 60             ## int32 block state ids (0 = any air), index x + z*W + y*W*D
  FolkSlotSize* = FolkGrid + GridWidth * GridHeight * GridDepth * 4

  PlayerEntityId* = 0  ## int32
  PlayerPosX* = 8      ## float64, feet
  PlayerPosY* = 16
  PlayerPosZ* = 24
  PlayerSlotSize* = 32

  FolksOffset* = HeaderSize
  PlayersOffset* = FolksOffset + MaxFolks * FolkSlotSize
  WorldBufferSize* = PlayersOffset + MaxPlayers * PlayerSlotSize

  ActionForward* = 0  ## float32, -1..1
  ActionStrafe* = 4   ## float32, -1..1
  ActionYaw* = 8      ## float32, degrees
  ActionPitch* = 12   ## float32, degrees
  ActionJump* = 16    ## uint8
  ActionSprint* = 17  ## uint8
  ActionSneak* = 18   ## uint8
  ActionSlotSize* = 24
  ActionBufferSize* = MaxFolks * ActionSlotSize

static:
  doAssert FolkSlotSize mod 8 == 0
  doAssert PlayersOffset mod 8 == 0

type
  Buffer* = ptr UncheckedArray[byte]

proc read*[T](buf: Buffer, offset: int): T {.inline.} =
  copyMem(result.addr, buf[offset].addr, sizeof(T))

proc write*[T](buf: Buffer, offset: int, value: T) {.inline.} =
  var v = value
  copyMem(buf[offset].addr, v.addr, sizeof(T))

proc folkSlot*(i: int): int {.inline.} =
  FolksOffset + i * FolkSlotSize

proc playerSlot*(i: int): int {.inline.} =
  PlayersOffset + i * PlayerSlotSize

proc actionSlot*(i: int): int {.inline.} =
  i * ActionSlotSize
