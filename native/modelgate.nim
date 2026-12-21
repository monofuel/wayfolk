import
  std/[locks, os, strutils]

type
  ModelGate* = object
    lock*: Lock
    paused*, active*, stopping*, interrupted*: bool
    generation*: int
    ready*, failed*: bool
    failure: array[512, char]

proc initialize*(gate: var ModelGate) =
  ## Create the worker lock and start its reload generation numbering.
  initLock(gate.lock)
  gate.generation = 1

proc pause*(gate: var ModelGate) =
  ## Stop admitting model requests and ask any active stream to yield.
  withLock gate.lock:
    gate.paused = true

proc resume*(gate: var ModelGate) =
  ## Allow model work to resume after checkpoint adoption.
  withLock gate.lock:
    gate.paused = false

proc quiet*(gate: var ModelGate): bool =
  ## Check that admissions are paused and no request is still active.
  withLock gate.lock:
    result = gate.paused and not gate.active

proc stop*(gate: var ModelGate) =
  ## Signal shutdown even when the worker is still inside a model request.
  withLock gate.lock:
    gate.stopping = true

proc interruptRequested*(gate: var ModelGate): bool =
  ## Let the worker observe a lifecycle interruption from its transport callback.
  withLock gate.lock:
    result = gate.paused or gate.stopping or gate.interrupted

proc interruptActive*(gate: var ModelGate) =
  ## Remember a priority interruption even if the new turn finishes before the next poll.
  withLock gate.lock:
    if gate.active: gate.interrupted = true

proc reset*(gate: var ModelGate) =
  ## Clear the previous worker lifecycle and failure markers after disposal.
  withLock gate.lock:
    gate.paused = false
    gate.active = false
    gate.stopping = false
    gate.interrupted = false
    gate.ready = false
    gate.failed = false
    gate.failure = default(array[512, char])

proc markFailed*(gate: var ModelGate, message: string) =
  ## Publish a bounded startup or runtime failure while holding the worker lock.
  withLock gate.lock:
    gate.failed = true
    let length = min(message.len, gate.failure.len - 1)
    for i in 0 ..< length: gate.failure[i] = message[i]
    gate.failure[length] = '\0'

proc failureMessage*(gate: var ModelGate): string =
  ## Copy the worker's recorded failure for the host or return empty when healthy.
  withLock gate.lock:
    if gate.failed:
      for ch in gate.failure:
        if ch == '\0': break
        result.add ch
      if result.len == 0: result = "model worker failed"

proc ready*(gate: var ModelGate): bool =
  ## Report worker initialization only while no failure is recorded.
  withLock gate.lock:
    result = gate.ready and not gate.failed

proc requestTimeout*(defaultSeconds=30): int =
  ## Read the configured timeout for callers that still negotiate bounded requests.
  let value = getEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", $defaultSeconds)
  result = parseInt(value)
  if result notin 1 .. 300:
    raise newException(ValueError, "WAYFOLK_LLM_TIMEOUT_SECONDS must be between 1 and 300")
