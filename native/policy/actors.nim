## Actor state shared by the engine tick, Nim bot tasks, and Lua policy callbacks.

import
  std/[hashes, json, tables],
  ../[bridge, chattools, lua53, modelwire, policy_state],
  ../bot/[threat_watch, types]

type
  Action* = object
    forward*, strafe*, yaw*, pitch*: float32
    jump*, sprint*, sneak*, mine*, use*, deposit*, withdraw*, craft*: bool
    selectSlot*, swapFrom*, swapTo*: int8
    depositItem*, withdrawItem*, craftItem*: int32

  Folk* = ref object
    name*: string
    entityId*: int32
    L*: PState
    events*: seq[Event]
    pending*: seq[string]
    lastError*: string
    action*: Action
    slot*: int
    policyOverride*: string
    memory*: JsonNode
    memoryDirty*: bool
    hullQuery*, hullPage*: int
    nextHullScan*: int64
    watchedWheat*: seq[BlockPos]
    watchedCenter*: BlockPos
    hasWatchedCenter*: bool
    staging*: bool
    activeChat*: Event
    inChat*: bool
    agentEvidence*: ToolExchangeMessages
    agentQueuedAt*: int64
    actionCalls*: seq[ToolRequest]
    actionMessages*: seq[string]
    handlingAction*: bool
    agentChats*: Table[string, Event]
    remoteLease*: string
    invHash*, dropsHash*, playersHash*: Hash
    snapshotAt*: uint64
    task*: BotTask
    suspendedTask*: BotTask
    hasSuspendedTask*: bool
    suspendedAtTick*: int64
    lastCombatEndTick*: int64
    nextRecoveryMealTick*: int64
    survivalFood*: int
    survivalFoodUntil*: int64
    threats*: ThreatWatch
    sleepRetryAt*: int64
    sleepBlockedCount*: int
    sleepClearPending*, sleepClearing*: bool
    lastView*: ActorView
    lastHealth*: float32
    pendingResume*: bool
    lastSavedTask*: string

var
  cur*: Folk
  folkByName*: OrderedTable[string, Folk]
  tickNow*: int64
  generation* = 1
  world*: Buffer
  itemIds*: Table[string, int32]

proc folkF64*(offset: int): float64 =
  ## Read one numeric field from the current actor snapshot.
  world.read[:float64](cur.slot + offset)
