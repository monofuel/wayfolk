## Layout of the buffers Java and Nim share every tick. Little-endian, fixed
## slots. These constants are exported to Java, so this file is the only
## place the layout is defined.

func layoutFingerprint(source: string): int =
  ## Fingerprint this definition so Java and Nim reject mismatched buffer layouts.
  var value = 14695981039346656037'u64
  for ch in source:
    value = (value xor ch.uint64) * 1099511628211'u64
  (value and 0x7fffffffffffffff'u64).int

const
  MaxFolks* = 16
  MaxPlayers* = 16
  InventorySize* = 36
  MaxDrops* = 16
  MaxContainerSlots* = 54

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
  FolkLookHit* = 54          ## uint8, 1 when looking at a block within reach
  FolkLookFace* = 55         ## uint8, face hit: 0 down, 1 up, 2 north, 3 south, 4 west, 5 east
  FolkHealth* = 56           ## float32
  FolkLookX* = 60            ## int32 block position
  FolkLookY* = 64
  FolkLookZ* = 68
  FolkLookBlock* = 72        ## int32 block registry id
  FolkSelectedSlot* = 76     ## int32 hotbar slot 0..8
  FolkMining* = 80           ## float32 break progress 0..1
  FolkDropCount* = 84        ## int32
  FolkInventory* = 88        ## InventorySize x (item id int32, count int32)
  FolkDrops* = FolkInventory + InventorySize * 8  ## MaxDrops x DropSize
  FolkContainerCount* = FolkDrops + MaxDrops * 32  ## int32, slots of the looked-at container, -1 = none
  FolkContainer* = FolkContainerCount + 8  ## MaxContainerSlots x (item id int32, count int32)
  FolkGrid* = FolkContainer + MaxContainerSlots * 8  ## int32 block ids (0 = any air), index x + z*W + y*W*D
  FolkThreatDist* = FolkGrid + GridWidth * GridHeight * GridDepth * 4  ## float32, nearest attackable hostile dist (999 = none)
  FolkThreatDx* = FolkThreatDist + 4     ## float32, nearest hostile dx
  FolkThreatDz* = FolkThreatDx + 4       ## float32, nearest hostile dz
  FolkHostileId* = FolkThreatDz + 4      ## int32, nearest hostile entity id (0 = none)
  FolkThreatFlags* = FolkHostileId + 4   ## uint8 bitmask: 1=present 2=creeper 4=swelling 8=ranged 16=canSleep 32=shieldOffhand 64=blocking 128=nonOverworld
  FolkThreatCount* = FolkThreatFlags + 1 ## uint8, attackable hostiles within 10 blocks
  FolkSlotSize* = (FolkThreatCount + 1 + 7) div 8 * 8

  DropPosX* = 0    ## float64, nearby dropped item
  DropPosY* = 8
  DropPosZ* = 16
  DropItem* = 24   ## int32 item registry id
  DropCount* = 28  ## int32
  DropSize* = 32

  PlayerEntityId* = 0  ## int32
  PlayerLookHit* = 4   ## uint8
  PlayerPosX* = 8      ## float64, feet
  PlayerPosY* = 16
  PlayerPosZ* = 24
  PlayerLookX* = 32    ## int32 block position
  PlayerLookY* = 36
  PlayerLookZ* = 40
  PlayerLookBlock* = 44  ## int32 block registry id
  PlayerSlotSize* = 48

  FolksOffset* = HeaderSize
  PlayersOffset* = FolksOffset + MaxFolks * FolkSlotSize
  WorldBufferSize* = PlayersOffset + MaxPlayers * PlayerSlotSize

  ActionForward* = 0      ## float32, -1..1
  ActionStrafe* = 4       ## float32, -1..1
  ActionYaw* = 8          ## float32, degrees
  ActionPitch* = 12       ## float32, degrees
  ActionJump* = 16        ## uint8
  ActionSprint* = 17      ## uint8
  ActionSneak* = 18       ## uint8
  ActionMine* = 19        ## uint8, held: keep breaking the looked-at block
  ActionUse* = 20         ## uint8, one-shot right click on the looked-at block
  ActionDeposit* = 21     ## uint8, one-shot: move items into the looked-at container
  ActionSelectSlot* = 22  ## int8, hotbar slot to select, -1 keeps the current one
  ActionWithdraw* = 23    ## uint8, one-shot: take items from the looked-at container
  ActionDepositItem* = 24 ## int32 item id to deposit, 0 = everything
  ActionWithdrawItem* = 28  ## int32 item id to take, 0 = everything
  ActionCraft* = 32       ## uint8, one-shot: craft one batch of ActionCraftItem
  ActionCraftItem* = 36   ## int32 item id to craft
  ActionSwapFrom* = 40    ## int8 inventory slot (0..35) to swap into ActionSwapTo, -1 = none
  ActionSwapTo* = 41      ## int8 hotbar slot (0..8)
  ActionSlotSize* = 48
  ActionBufferSize* = MaxFolks * ActionSlotSize

  ## Changes whenever the layout does; dev hot reload refuses a library whose
  ## layout differs from the running Java code.
  LayoutHash* = layoutFingerprint(staticRead("bridge.nim"))

static:
  doAssert FolkSlotSize mod 8 == 0
  doAssert PlayersOffset mod 8 == 0
  doAssert FolkGrid mod 4 == 0

type
  Buffer* = ptr UncheckedArray[byte]

proc read*[T](buf: Buffer, offset: int): T {.inline.} =
  ## Read a fixed-size value from the caller's validated shared buffer.
  copyMem(result.addr, buf[offset].addr, sizeof(T))

proc write*[T](buf: Buffer, offset: int, value: T) {.inline.} =
  ## Copy a fixed-size value into the validated shared buffer.
  var v = value
  copyMem(buf[offset].addr, v.addr, sizeof(T))

proc folkSlot*(i: int): int {.inline.} =
  ## Locate a fake player's world snapshot at its assigned row.
  FolksOffset + i * FolkSlotSize

proc playerSlot*(i: int): int {.inline.} =
  ## Locate a human player's world snapshot at its assigned row.
  PlayersOffset + i * PlayerSlotSize

proc actionSlot*(i: int): int {.inline.} =
  ## Locate a fake player's writable actions in its own buffer.
  i * ActionSlotSize
