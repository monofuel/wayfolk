import
  genny,
  ./service

type WayfolkMcpError = object of ValueError

var lastError {.threadvar.}: ref WayfolkMcpError

template guard(body: untyped) =
  try: body
  except Exception as e: raise newException(WayfolkMcpError, e.msg)

proc checkError(): bool = lastError != nil
proc takeError(): string =
  result = lastError.msg
  lastError = nil

proc start(path: string, port: int) {.raises: [WayfolkMcpError].} =
  guard: startService(path, port)
proc stop() {.raises: [WayfolkMcpError].} =
  guard: stopService()
proc status(text: string) {.raises: [WayfolkMcpError].} =
  guard: updateCache(text)
proc publish(text: string) {.raises: [WayfolkMcpError].} =
  guard: publishEvent(text)
proc take(): string {.raises: [WayfolkMcpError].} =
  guard: result = takeRequest()
proc answer(id, text: string) {.raises: [WayfolkMcpError].} =
  guard: answerRequest(id, text)
proc event(id: int): string {.raises: [WayfolkMcpError].} =
  guard: result = eventById(id)

proc work(): string {.raises: [WayfolkMcpError].} =
  guard: result = workRecord()

exportProcs:
  checkError
  takeError
  start
  stop
  status
  publish
  take
  answer
  event
  work

writeFiles("build/genny-mcp", "WayfolkMcp")
include "../../build/genny-mcp/internal.nim"
