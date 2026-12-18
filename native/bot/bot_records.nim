## Plain actor observation records and bounded visual-audit volume types.

import
  std/tables,
  ./mine_types

type
  InvItem* = object
    slot*: int
    item*: string
    id*: int32
    count*: int

  DropInfo* = object
    x*, y*, z*: float64
    item*: string
    count*: int

  PlayerInfo* = object
    id*: int32
    name*: string
    x*, y*, z*: float64
    hasLook*: bool
    look*: BlockPos
    lookBlock*: string
    inSameParty*: bool

  RedstoneTrigger* = object
    pos*: BlockPos
    isLever*: bool

  OpenedDoor* = object
    pos*: BlockPos
    startX*, startZ*: float64
    openedTick*: int64
    woodenDoor*, isTrapdoor*: bool
    gateBlock*: string
    isCeiling*: bool
    closing*: bool
    aimIdx*: int
    closingTicks*: int

  VisualVolume* = object
    valid*: bool
    tick*: int64
    x1*, y1*, z1*, x2*, y2*, z2*: int
    blocks*: Table[BlockPos, string]
    light*: Table[BlockPos, int]
