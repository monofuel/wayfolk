import
  std/json,
  genny, bridge, boundedjson
from folks import nil
from brain import nil
from decide import nil
from policy import nil

type
  Reply* = ref object
    speaker*: string
    text*: string
    isError*: bool

  Query* = ref object
    id*: int
    folk*, kind*, name*: string
    radius*: int

  WayfolkError = object of ValueError

var lastError: ref WayfolkError

const SnapshotSchema = 2

template guard(body: untyped) =
  try:
    body
  except Exception as e:
    raise newException(WayfolkError, e.msg)

proc checkError(): bool =
  lastError != nil

proc takeError(): string =
  result = lastError.msg
  lastError = nil

proc layoutHash(): int =
  LayoutHash

proc helloWorld(): string =
  "Hello world from Nim!"

proc start(luaDir: string) {.raises: [WayfolkError].} =
  guard:
    folks.start()
    decide.start()
    policy.start(luaDir)

proc shutdown() {.raises: [WayfolkError].} =
  guard:
    if not folks.stopped() or not decide.stopped():
      raise newException(ValueError, "native disposal is still pending")
    decide.shutdown()
    folks.shutdown()
    policy.shutdown()
    brain.reset()

proc requestQuiescence() {.raises: [WayfolkError].} =
  guard:
    folks.requestQuiescence()
    decide.requestQuiescence()

proc quiescent(): bool = folks.quiescent() and decide.quiescent()

proc workersReady(): bool {.raises: [WayfolkError].} =
  guard:
    let fault = folks.workerFault() & decide.workerFault()
    if fault != "": raise newException(ValueError, fault)
    result = folks.workerReady() and decide.workerReady()

proc requestDispose() {.raises: [WayfolkError].} =
  guard:
    if not quiescent():
      raise newException(ValueError, "native workers are busy")
    folks.requestStop()
    decide.requestStop()

proc disposed(): bool = folks.stopped() and decide.stopped()

proc resumeReload() {.raises: [WayfolkError].} =
  guard:
    policy.resumeReload()
    folks.resume()
    decide.resume()

proc requestCheckpoint() {.raises: [WayfolkError].} =
  guard: policy.requestCheckpoint()

proc checkpointsReady(): bool {.raises: [WayfolkError].} =
  guard: result = policy.checkpointsReady()

proc exportState(): string {.raises: [WayfolkError].} =
  guard:
    result = $(%*{"schema": SnapshotSchema, "layout": LayoutHash,
      "policy": policy.exportState(), "chat": folks.exportState(), "decide": decide.exportState()})

proc restoreState(snapshot: string, generation: int) {.raises: [WayfolkError].} =
  guard:
    let node = parseBoundedJson(snapshot, 16_777_216, 32, 131_072)
    if node["schema"].getInt() != SnapshotSchema or node["layout"].getInt() != LayoutHash:
      raise newException(ValueError, "incompatible runtime snapshot")
    policy.generation = generation
    folks.setGeneration(generation)
    decide.setGeneration(generation)
    folks.start()
    decide.start()
    requestQuiescence()
    policy.importState(node["policy"])
    folks.importState(node["chat"])
    decide.importState(node["decide"])

proc restoreStep(): bool {.raises: [WayfolkError].} =
  guard: result = policy.restoreStep()

proc prepareLua(bundle: string) {.raises: [WayfolkError].} =
  guard: policy.prepareLua(bundle)
proc stageLua(): bool {.raises: [WayfolkError].} =
  guard: result = policy.stageLua()
proc commitLua() {.raises: [WayfolkError].} =
  guard: policy.commitLua()
proc cancelLua() = policy.cancelLua()
proc pendingWrites(): int = policy.pendingWrites()
proc takeWrite(): string = policy.takeWrite()

proc addFolk(name: string, entityId: int32) {.raises: [WayfolkError].} =
  guard:
    folks.addFolk(name)
    policy.addFolk(name, entityId)

proc removeFolk(name: string) {.raises: [WayfolkError].} =
  guard:
    folks.removeFolk(name)
    policy.removeFolk(name)

proc playerJoined(entityId: int32, name: string) {.raises: [WayfolkError].} =
  guard policy.playerJoined(entityId, name)

proc onChat(senderId: int32, sender, text: string) {.raises: [WayfolkError].} =
  guard:
    policy.heard(senderId, sender, text)
    folks.onChat(sender, text)

proc bindBuffers(world: pointer, worldLen: int, actions: pointer, actionsLen: int) {.raises: [WayfolkError].} =
  guard brain.bindBuffers(world, worldLen, actions, actionsLen)

proc tick() {.raises: [WayfolkError].} =
  guard brain.tick()

proc evalLua(folk, code: string): string {.raises: [WayfolkError].} =
  guard:
    result = policy.evalLua(folk, code)

proc reloadLua(): string {.raises: [WayfolkError].} =
  guard:
    result = policy.reloadLua()

proc setNames(kind: int, names: string) {.raises: [WayfolkError].} =
  guard policy.setNames(kind, names)

proc setPolicy(folk, code: string): string {.raises: [WayfolkError].} =
  guard:
    result = policy.setPolicy(folk, code)

proc pendingQueries(): int {.raises: [WayfolkError].} =
  guard:
    result = policy.pendingQueries()

proc takeQuery(): Query {.raises: [WayfolkError].} =
  guard:
    let q = policy.takeQuery()
    result = Query(id: q.id, folk: q.folk, kind: q.kind, name: q.name, radius: q.radius)

proc queryResult(id: int, folk, results: string) {.raises: [WayfolkError].} =
  guard policy.queryResult(id, folk, results)

proc pendingLogs(): int {.raises: [WayfolkError].} =
  guard:
    result = policy.pendingLogs()

proc takeLog(): string {.raises: [WayfolkError].} =
  guard:
    result = policy.takeLog()

proc pendingReplies(): int =
  folks.pendingReplies()

proc takeReply(): Reply {.raises: [WayfolkError].} =
  guard:
    let r = folks.takeReply()
    result = Reply(speaker: r.folk, text: r.text, isError: r.isError)

exportConsts:
  SnapshotSchema
  LayoutHash
  MaxFolks
  MaxPlayers
  InventorySize
  MaxDrops
  MaxContainerSlots
  DropPosX
  DropPosY
  DropPosZ
  DropItem
  DropCount
  DropSize
  GridWidth
  GridHeight
  GridDepth
  HeaderTick
  HeaderFolkCount
  HeaderPlayerCount
  FolkEntityId
  FolkPosX
  FolkPosY
  FolkPosZ
  FolkVelX
  FolkVelY
  FolkVelZ
  FolkYaw
  FolkPitch
  FolkOnGround
  FolkHorizontalCollision
  FolkHealth
  FolkLookHit
  FolkLookFace
  FolkLookX
  FolkLookY
  FolkLookZ
  FolkLookBlock
  FolkSelectedSlot
  FolkMining
  FolkDropCount
  FolkInventory
  FolkDrops
  FolkContainerCount
  FolkContainer
  FolkGrid
  FolkSlotSize
  PlayerEntityId
  PlayerLookHit
  PlayerPosX
  PlayerPosY
  PlayerPosZ
  PlayerLookX
  PlayerLookY
  PlayerLookZ
  PlayerLookBlock
  PlayerSlotSize
  FolksOffset
  PlayersOffset
  WorldBufferSize
  ActionForward
  ActionStrafe
  ActionYaw
  ActionPitch
  ActionJump
  ActionSprint
  ActionSneak
  ActionMine
  ActionUse
  ActionDeposit
  ActionSelectSlot
  ActionDepositItem
  ActionWithdraw
  ActionWithdrawItem
  ActionCraft
  ActionCraftItem
  ActionSwapFrom
  ActionSwapTo
  ActionSlotSize
  ActionBufferSize

exportRefObject Query:
  fields:
    id
    folk
    kind
    name
    radius

exportRefObject Reply:
  fields:
    speaker
    text
    isError

exportProcs:
  checkError
  takeError
  layoutHash
  helloWorld
  start
  shutdown
  addFolk
  removeFolk
  playerJoined
  onChat
  bindBuffers
  tick
  pendingLogs
  takeLog
  evalLua
  reloadLua
  setNames
  setPolicy
  pendingQueries
  takeQuery
  queryResult
  pendingReplies
  takeReply
  requestCheckpoint
  checkpointsReady
  requestQuiescence
  quiescent
  workersReady
  requestDispose
  disposed
  resumeReload
  exportState
  restoreState
  restoreStep
  prepareLua
  stageLua
  commitLua
  cancelLua
  pendingWrites
  takeWrite

writeFiles("build/genny", "Wayfolk")

include ../build/genny/internal
