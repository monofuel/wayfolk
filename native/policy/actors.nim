## Actor state shared by the engine tick and its Lua action callbacks.

import
  std/[hashes, json, tables],
  ../[bridge, chattools, lua53, modelwire, policy_state],
  exact_transfer_reply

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
    exactQuery*: int
    exactAnsweredAt*: uint64
    exactReply*: ExactTransferReply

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
