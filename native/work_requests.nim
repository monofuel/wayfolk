## Metadata shared by accepted work and its persisted outcome.

import
  std/options,
  jsony,
  wire_fields

type
  SourceContinuation = object
    key, messageKey, text, question: Option[string]
    messageKeys: Option[seq[string]]

  RequestSource* = object
    key, messageKey, text*: Option[string]
    at*: Option[int64]
    continues: Option[SourceContinuation]

  SavedWorkRequest* = object of RootObj
    id, delivered, count, completionOrder*: Option[int]
    blockedAt, retryAt, retryClockTick, finishedAt*: Option[int64]
    retryClock*: Option[float64]
    kind, actor, recipient, sender, status, phase, error, notice, parkedFrom*: Option[string]
    source*: Option[RequestSource]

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
