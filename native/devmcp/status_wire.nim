## Developer status and durable work records shared with the game host.

import
  std/options,
  jsony,
  ../wire_fields

type
  WorkRecord* = object
    owner*, state*, worldId*: string
    generation*: int
    expires*: int64
    issue*, evidence*: Option[string]
    cursor*, eventId*: Option[int64]
    verified*: Option[bool]

  WorkStatus* = object
    record*: Option[WorkRecord]

  WorkAccepted* = object
    ok*: bool
    progress*: WorkRecord

  ActorStatus = object
    name: string
    identity: Option[string]
    id: int
    x, y, z, health: float64

  ReloadStatus* = object
    requestId, phase, kind, buildId, luaBuildId, reason, watcherError: string
    queuedRequestId: Option[string]
    generation, nativeGeneration, luaGeneration: int
    elapsedMs: int64

  RuntimeStatus* = object
    tick*, statusAgeMs*, sampledAt*: Option[int64]
    folks*, players*: Option[seq[ActorStatus]]
    bridge*, worldId*: Option[string]
    nativeReload*, worldAvailable*, devPaused*: Option[bool]
    generation*, nativeGeneration*: Option[int]
    reload*: Option[ReloadStatus]
    listener_error*, journal_error*: Option[string]
    cursor*, cacheAgeMs*: Option[int64]
    pending*: Option[int]
    progress*: Option[WorkStatus]

  EmptyWorkRecord = object

proc dumpHook*(wire: var string, progress: WorkStatus) =
  ## Keep the empty work object exposed before the first claim.
  if progress.record.isSome: wire.dumpHook(progress.record.get())
  else: wire.dumpHook(EmptyWorkRecord())

proc dumpHook*(wire: var string, actor: ActorStatus) =
  ## Only simulated players have a Wayfolk identity.
  wire.dumpPresent(actor)

proc dumpHook*(wire: var string, status: RuntimeStatus) =
  ## Preserve the partial snapshot while the game is starting or closed.
  wire.dumpPresent(status)

proc readWorkStatus*(wire: string): WorkStatus =
  ## Restore the current work lease and consumer cursor from a saved record.
  let record = fromJson(wire, WorkRecord)
  if record != WorkRecord():
    result.record = some(record)
