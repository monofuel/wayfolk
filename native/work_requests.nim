## Metadata shared by accepted work and its persisted outcome.

import
  std/options,
  jsony,
  wire_fields

type
  RequestCoordinate* = distinct float64
  SavedWallClock* = distinct float64

  RequestTarget* = object
    x*, y*, z*: RequestCoordinate

  RequestLook = object
    x, y, z: Option[int]
    `block`, storageId: Option[string]

  RequestObservation* = object
    x, y, z: Option[RequestCoordinate]
    at: Option[int64]
    id: Option[int]
    name: Option[string]
    look: Option[RequestLook]

  SourceContinuation* = object
    key, messageKey, text, question: Option[string]
    messageKeys: Option[seq[string]]

  RequestSource* = object
    key, messageKey, text*, recoveredFrom: Option[string]
    at*: Option[int64]
    continues: Option[SourceContinuation]
    observed: Option[RequestObservation]

  SavedWorkRequest* = object of RootObj
    id, delivered, count, completionOrder, failures*: Option[int]
    blockedAt, retryAt, retryClockTick, finishedAt*: Option[int64]
    retryClock*: Option[SavedWallClock]
    kind, actor, recipient, sender, status, phase, error, notice, parkedFrom*: Option[string]
    message*: Option[string]
    source*: Option[RequestSource]

  AcceptedWorkIdentity* = object
    id*: int
    status*, sender*: string
    actor*, recipient*: Option[string]
    delivered*: Option[int]
    source*: Option[RequestSource]

proc acceptedWorkIdentity*(sequence: int; fallback: string; sender, actor, recipient, text: Option[string];
    initializesDelivery: bool): AcceptedWorkIdentity =
  ## Bind an admitted action to its original player independently of the actor adapter.
  result = AcceptedWorkIdentity(id: sequence + 1, status: "queued",
    sender: sender.get(fallback), actor: actor, recipient: recipient)
  if initializesDelivery: result.delivered = some(0)
  if text.isSome: result.source = some(RequestSource(text: text))

proc savedDecimal(value: float64): string =
  ## Preserve integral JSON values and retain fractions where saved.
  if abs(value) < 1e15 and float64(int64(value)) == value: $int64(value)
  else: toJson(value)

proc `$`*(coordinate: RequestCoordinate): string =
  ## Display integral coordinates without rounding fractional positions.
  savedDecimal(float64(coordinate))

proc dumpHook*(wire: var string, coordinate: RequestCoordinate) =
  ## Match the Lua memory format for integral coordinates and retain fractions.
  wire.add $coordinate

proc dumpHook*(wire: var string, clock: SavedWallClock) =
  ## Keep the original wall-clock instant in the Lua memory format.
  wire.add savedDecimal(float64(clock))

proc dumpHook*(wire: var string, target: RequestLook) =
  ## Keep the identifiable block that was actually captured with the request.
  wire.dumpPresent(target)

proc dumpHook*(wire: var string, observation: RequestObservation) =
  ## Keep the speaker's observation at the time of the request.
  wire.dumpPresent(observation)

proc dumpHook*(wire: var string, context: SourceContinuation) =
  ## Preserve optional clarification fields in a resumed request.
  wire.dumpPresent(context)

proc dumpHook*(wire: var string, source: RequestSource) =
  ## Keep the original request and the optional clarification it continued.
  wire.dumpPresent(source)

proc writeSavedRequest*(wire: var string, request: auto, explicitNullRecipient: bool) =
  ## Preserve an explicitly null public recipient in older saved requests.
  if explicitNullRecipient: wire.dumpPresent(request, ["recipient"])
  else: wire.dumpPresent(request)
