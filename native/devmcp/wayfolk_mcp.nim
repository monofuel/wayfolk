import
  genny,
  ./service

type WayfolkMcpError = object of ValueError

var lastError {.threadvar.}: ref WayfolkMcpError

template guard(body: untyped) =
  try: body
  except Exception as e: raise newException(WayfolkMcpError, e.msg)

proc checkError(): bool =
  ## Check whether the previous JNI operation failed.
  lastError != nil

proc takeError(): string =
  ## Return and clear the pending JNI error.
  result = lastError.msg
  lastError = nil

proc start(path: string, port: int) {.raises: [WayfolkMcpError].} =
  ## Start the loopback listener with its existing journal.
  guard: startService(path, port)

proc stop() {.raises: [WayfolkMcpError].} =
  ## Stop the listener and finish pending journal writes.
  guard: stopService()

proc status(text: string) {.raises: [WayfolkMcpError].} =
  ## Publish the game thread's latest status snapshot.
  guard: updateCache(text)

proc publish(text: string) {.raises: [WayfolkMcpError].} =
  ## Queue a game event for the journal.
  guard: publishEvent(text)

proc take(): string {.raises: [WayfolkMcpError].} =
  ## Take the next request intended for the game thread.
  guard: result = takeRequest()

proc answer(id, text: string) {.raises: [WayfolkMcpError].} =
  ## Match a game reply to the waiting MCP request.
  guard: answerRequest(id, text)

proc event(id: int): string {.raises: [WayfolkMcpError].} =
  ## Read one retained event by journal ID.
  guard: result = eventById(id)

proc work(): string {.raises: [WayfolkMcpError].} =
  ## Read the active development work record.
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
