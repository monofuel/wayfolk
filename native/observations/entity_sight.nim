## Present ordinary current sightings in terms a player can use in conversation.

import
  std/[options, tables],
  ../wire_fields,
  queries

type
  Sighting* = object
    kind*: string
    distance*: Option[float64]

  SightAnswer* = object
    ok*, complete*, looked_farther*: bool
    nearby, farther: Option[OrderedTable[string, int]]
    error: Option[string]

proc sightAnswer*(observed: openArray[Sighting], complete, farther: bool): SightAnswer =
  ## Retain the observed species and counts without reciting the adapter's measurements.
  result = SightAnswer(ok: true, complete: complete, looked_farther: farther,
    nearby: some(initOrderedTable[string, int]()))
  if farther: result.farther = some(initOrderedTable[string, int]())
  for sighting in observed:
    if sighting.kind == "" or sighting.distance.isNone:
      result.complete = false
    elif sighting.distance.get() <= NearbyEntityRadius.float:
      result.nearby.get().mgetOrPut(sighting.kind, 0).inc()
    elif result.farther.isSome:
      result.farther.get().mgetOrPut(sighting.kind, 0).inc()
    else:
      result.complete = false

proc unavailableSight*(detail: string): SightAnswer =
  ## Do not turn a failed read into an empty view.
  SightAnswer(error: some(detail))

proc dumpHook*(wire: var string, answer: SightAnswer) =
  ## Omit farther counts when only the immediate surroundings were checked.
  wire.dumpPresent(answer)
