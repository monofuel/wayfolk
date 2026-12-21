## Plain actor observation records and bounded visual-audit volume types.

import
  std/[options, tables],
  ./mine_types

type
  LandingColumn* = object
    tread*, support*: BlockPos
    threshold*: bool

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

  PathPoint* = object
    x*, y*, z*: float64
    water*: bool

  NavState* = object
    targetX*, targetY*, targetZ*, radius*, arrivalY*: float64
    routeToFloor*, guardDrops*: bool
    minimumRouteY*: Option[float64]
    waypoints*: seq[PathPoint]
    waypointIdx*: int
    repathAt*: int64
    stuckTicks*: int
    bestDist*: float64
    noProgressTicks*: int
    repathRetries*: int
    lastTargetX*, lastTargetZ*: float64
    lastX*, lastZ*: float64
    waitingPath*: bool
    completePath*, allowSurveyedDrop*: bool
    failed*: bool
    failReason*: string
    openedDoors*: seq[OpenedDoor]
    triggerTarget*: Option[RedstoneTrigger]
    triggerAimIdx*, triggerTicks*: int
    lastTriggerTick*: int64
    escapeGate*: Option[BlockPos]
    escapeGateBlock*: string
    gateScanTick*: int64

  SupplyStashPhase* = enum
    ssIdle, ssFindStorage, ssInspect, ssWalk, ssDeposit

  SupplyStashChoice* = object
    chest*: BlockPos
    stack*: InvItem
    rank*: int
    distance*: float64

  SupplyStash* = object
    phase*: SupplyStashPhase
    item*: string
    protected*: seq[string]
    choices*: seq[SupplyStashChoice]
    index*: int
    nav*: NavState

  VisualVolume* = object
    valid*: bool
    tick*: int64
    x1*, y1*, z1*, x2*, y2*, z2*: int
    blocks*: Table[BlockPos, string]
    light*: Table[BlockPos, int]
