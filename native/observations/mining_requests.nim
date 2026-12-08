## Saved mining goals, reached passages and confirmed physical receipts.

import
  std/[options, tables],
  ../[wire_fields, work_requests],
  ./[craft_requests, resource_progress]

type
  MineCut = object
    x, y, z: int
    `block`: string
    tool, phase: Option[string]
    broken: Option[bool]
    items: Option[SavedSequence[string]]
    expected, baseline, totalBaseline, gained: Option[Table[string, int]]

  MineFrontier = object
    x, y, z: int
    tries, leg: Option[int]

  MineBacktrack = object
    `from`, parent: int
    countWork: bool

  MinePassages = object
    center: Option[RequestTarget]
    visited, blocked: Option[SavedSequence[RequestTarget]]
    route: Option[SavedSequence[int]]
    pathSchema, approachNext, hops, workHops: Option[int]
    backtrack: Option[MineBacktrack]
    pending, approachBlocked: Option[MineFrontier]

  MineFace = object
    x, y, z: int
    `block`, key: string
    aimY, score: Option[RequestCoordinate]

  MineProspect = object
    attempted, opened: Option[SavedSequence[string]]
    work: Option[int]
    active: Option[MineFace]

  OreObservation* = object
    at*: Option[int64]
    clock*: Option[SavedWallClock]
    center*: Option[RequestTarget]
    all_ore*, all_exposed*, candidates*, attempted*, rechecks*: Option[int]
    matching_blocks_observed*, other_blocks_observed*, unavailable_reads*: Option[int]
    approach_reads_unavailable*, metadata_missing*, tool_unconfirmed*: Option[int]

  MiningRequest* = object of SavedWorkRequest
    item, family, unit, dimension, placeName, locationSource: Option[string]
    requestedDestination: Option[string]
    target: Option[RequestObservation]
    materialOrigin: Option[ReachedPoint]
    minedBlocks, noProgress: Option[int]
    autoDiscover, returnedFromMine: Option[bool]
    harvestTools: Option[SavedSequence[string]]
    cells: Option[SavedSequence[MineCut]]
    active: Option[MineCut]
    original, preexisting, stored, lost, `yield`: Option[Table[string, int]]
    destinations: Option[Table[string, DeliveryPoint]]
    explore: Option[MinePassages]
    prospect: Option[MineProspect]
    lastOreObservation: Option[OreObservation]
    discovery: Option[ResourceProgress]
    toolPreparation: Option[SavedToolPreparation]

proc dumpHook*(wire: var string, value: MineCut | MineFrontier | MinePassages | MineFace |
    MineProspect | OreObservation) =
  ## Keep reached route, distinct stock and observations in their original shape.
  wire.dumpPresent(value)
