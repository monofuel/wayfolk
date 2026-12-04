## Queue native policy diagnostics for the existing host logger.

import ./actors

var
  logs: Channel[string]
  logsOpen: bool

proc openLogs*() =
  ## Initialize the diagnostic channel before policy callbacks can publish.
  if not logsOpen:
    logs.open()
    logsOpen = true

proc closeLogs*() =
  ## Dispose only the current policy logger after its last writes.
  if logsOpen:
    while logs.tryRecv().dataAvailable: discard
    logs.close()
    logs = default(Channel[string])
    logsOpen = false

proc log*(line: string) =
  ## Queue a message for the host to drain.
  openLogs()
  logs.send(line)

proc pendingLogs*(): int =
  ## Count unconsumed policy messages waiting for the host.
  if logsOpen: logs.peek() else: 0

proc takeLog*(): string =
  ## Return the next queued policy message, or an empty string.
  if not logsOpen: return ""
  let (ok, line) = logs.tryRecv()
  if ok: line else: ""

proc fail*(folk: Folk, msg: string) =
  ## Logs a policy error once until it changes.
  if msg != folk.lastError:
    folk.lastError = msg
    log(folk.name & ": " & msg)
