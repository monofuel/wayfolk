## Retain the original accepted work when its executor stops unexpectedly.

import
  std/options,
  ../[craft_outcomes, crafting_skills]

type
  RequestOutputLabel* = object
    item*: string
    count*: int

  RequestDescription* = object
    kind*, item*, place*: string
    trip*: bool
    outputs*: Option[seq[RequestOutputLabel]]

  RequestFailure* = object
    status*, error*, notice*: string
    failures*: int
    blockedAt*, retryAt*: int64

const
  InitialFailureRetry = 1200
  MaxFailureRetry = 6000

proc requestLabel*(work: RequestDescription): string =
  ## Name the original accepted result, including its requested output quantities.
  if work.outputs.isSome:
    var labels: seq[string]
    for output in work.outputs.get():
      labels.add quantityLabel(output.item, output.count)
    return joinedItems(labels)
  case work.kind
  of "road": "the connecting road"
  of "house_building": "the requested house and its road"
  of "storage_building": "the requested storage building and its road"
  of "farm_building": "the requested farm and its road"
  of "smelt_iron": "the requested iron"
  of "iron_pickaxe": "the requested iron pickaxe"
  of "torches": "the requested torches"
  of "name": "the requested name change"
  of "survival": "equipping armor and preparing a weapon and food"
  of "portal":
    if work.trip: "visiting the Nether and returning"
    else: "building and lighting the requested Nether portal"
  of "wood": "gathering wood and replanting trees"
  of "pasture": "building and stocking the cow, sheep and chicken pasture"
  of "structure": "building the requested geometric structure"
  of "mine_ore": "mining " & itemLabel(work.item) & " at " & work.place
  else: "the requested work"

proc requestFailure*(status: string, prior: int, recovering: bool, now: int64,
    retryDeadline, transferRetry: Option[float64], work: RequestDescription): Option[RequestFailure] =
  ## Recovery can fail before a due blocked request returns to working.
  let attemptedRetry = status == "blocked" and retryDeadline.isSome and retryDeadline.get() <= now.float64
  if not recovering and not attemptedRetry and status notin ["working", "queued"]: return
  let
    failures = prior + 1
    retryAt = if transferRetry.get(now.float64) > now.float64: now
      else: now + min(MaxFailureRetry, InitialFailureRetry shl min(3, max(0, prior))).int64
    nextStatus = if recovering: "parked" else: "blocked"
    notice = if recovering: "The food return stopped unexpectedly; the loan remains reserved."
      else: "I couldn't continue " & work.requestLabel() &
        ", so I've paused it with its progress kept and will try again shortly."
  some(RequestFailure(status: nextStatus, error: "the work stopped unexpectedly", notice: notice,
    failures: failures, blockedAt: now, retryAt: retryAt))
