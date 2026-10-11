import genny, bridge
from folks import nil
from brain import nil
from decide import nil
from policy import nil

type
  Reply* = ref object
    speaker*: string
    text*: string
    isError*: bool

  WayfolkError = object of ValueError

var lastError: ref WayfolkError

template guard(body: untyped) =
  try:
    body
  except CatchableError as e:
    raise newException(WayfolkError, e.msg)

proc checkError(): bool =
  lastError != nil

proc takeError(): string =
  result = lastError.msg
  lastError = nil

proc helloWorld(): string =
  "Hello world from Nim!"

proc start(luaDir: string) {.raises: [WayfolkError].} =
  guard:
    folks.start()
    decide.start()
    policy.start(luaDir)

proc shutdown() {.raises: [WayfolkError].} =
  guard:
    policy.shutdown()
    decide.shutdown()
    folks.shutdown()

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
  MaxFolks
  MaxPlayers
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
  FolkGrid
  FolkSlotSize
  PlayerEntityId
  PlayerPosX
  PlayerPosY
  PlayerPosZ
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
  ActionSlotSize
  ActionBufferSize

exportRefObject Reply:
  fields:
    speaker
    text
    isError

exportProcs:
  checkError
  takeError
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
  pendingReplies
  takeReply

writeFiles("build/genny", "Wayfolk")

include ../build/genny/internal
