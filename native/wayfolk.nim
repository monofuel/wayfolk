import genny, bridge
from folks import nil
from brain import nil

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

proc start() {.raises: [WayfolkError].} =
  guard folks.start()

proc shutdown() {.raises: [WayfolkError].} =
  guard folks.shutdown()

proc addFolk(name: string) {.raises: [WayfolkError].} =
  guard folks.addFolk(name)

proc removeFolk(name: string) {.raises: [WayfolkError].} =
  guard folks.removeFolk(name)

proc onChat(senderId: int32, sender, text: string) {.raises: [WayfolkError].} =
  guard:
    brain.heard(senderId)
    folks.onChat(sender, text)

proc bindBuffers(world: pointer, worldLen: int, actions: pointer, actionsLen: int) {.raises: [WayfolkError].} =
  guard brain.bindBuffers(world, worldLen, actions, actionsLen)

proc tick() =
  brain.tick()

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
  onChat
  bindBuffers
  tick
  pendingReplies
  takeReply

writeFiles("build/genny", "Wayfolk")

include ../build/genny/internal
