import genny
from folks import nil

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

proc onChat(sender, text: string) {.raises: [WayfolkError].} =
  guard folks.onChat(sender, text)

proc pendingReplies(): int =
  folks.pendingReplies()

proc takeReply(): Reply {.raises: [WayfolkError].} =
  guard:
    let r = folks.takeReply()
    result = Reply(speaker: r.folk, text: r.text, isError: r.isError)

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
  pendingReplies
  takeReply

writeFiles("build/genny", "Wayfolk")

include ../build/genny/internal
