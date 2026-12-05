## Durable acquisition observations shared by crafting, mining and construction.

import
  std/[options, tables],
  jsony,
  ../[wire_fields, work_requests]

type
  SavedSequence*[T] = object
    entries: seq[T]
    emptyObject: bool

  DeliveryPoint* = object
    x, y, z: Option[RequestCoordinate]
    storageId, label: Option[string]

  ReachedPoint* = object
    x, y, z: RequestCoordinate
    grounded: Option[bool]

  ReachedRoute* = object
    nodes: Option[Table[string, ReachedPoint]]
    edges: Option[Table[string, Table[string, bool]]]

  ObservedFace = object
    x, y, z: int
    `block`: string

  ApproachFace = object
    x, y, z: int
    `block`: string
    feet: ReachedPoint

  AccessCut = object
    x, y, z: int
    `block`, tool: string
    damage, toolSlot, maxDamage: Option[int]

  AccessProgress = object
    steps, index: Option[int]
    heading: Option[seq[int]]
    destination, stand: Option[ReachedPoint]
    cells: Option[SavedSequence[RequestTarget]]
    opened: Option[SavedSequence[ObservedFace]]
    attempted: Option[Table[string, bool]]
    pending: Option[AccessCut]

  SearchReturn = object
    index: int
    point: ReachedPoint

  RefusedFrontier = object
    x, y, z: RequestCoordinate
    grounded: Option[bool]
    key: Option[string]
    steps, lower: Option[int]
    score: Option[RequestCoordinate]

  SearchProgress = object
    visited: Option[SavedSequence[ReachedPoint]]
    blocked: Option[SavedSequence[RefusedFrontier]]
    workHops, flatHops: Option[int]
    followLevel: Option[bool]
    mineDomain: Option[ReachedPoint]
    backtracked: Option[Table[string, bool]]
    backtrack: Option[SearchReturn]
    dig: Option[AccessProgress]
    access: Option[SavedSequence[AccessProgress]]

  ExtractionCut = object
    x, y, z: int
    `block`, stage: string
    harvest: SavedSequence[string]
    aimY: Option[RequestCoordinate]
    stand: ReachedPoint
    before, toolSlot, damage, maxDamage: Option[int]
    tool: Option[string]

  ExtractionProgress = object
    item: string
    count: int
    breaks, harvested: Option[int]
    patterns: Option[SavedSequence[string]]
    mineOrigin: Option[ReachedPoint]
    sourceApproach: Option[ApproachFace]
    cut: Option[ExtractionCut]

  ResourceTrip = object
    point: ReachedPoint
    job: Option[string]
    returned, exhausted: Option[bool]

  ResourceProgress* = object
    origin, returnTo: ReachedPoint
    returned, returning: Option[bool]
    reservedBlocks: Option[Table[string, bool]]
    travel: Option[ReachedRoute]
    trip: Option[ResourceTrip]
    search: SearchProgress
    step: ExtractionProgress

proc parseHook*[T](input: string, offset: var int, value: var SavedSequence[T]) =
  ## Lua writes an empty sequence as an empty table; preserve that wire shape.
  input.eatSpace(offset)
  if offset < input.len and input[offset] == '{':
    var empty: Table[string, T]
    input.parseHook(offset, empty)
    if empty.len > 0: raise newException(ValueError, "expected an array or an empty Lua table")
    value = SavedSequence[T](emptyObject: true)
  else:
    value.emptyObject = false
    input.parseHook(offset, value.entries)

proc dumpHook*[T](wire: var string, value: SavedSequence[T]) =
  ## Preserve the distinction between old empty Lua tables and arrays.
  if value.emptyObject: wire.add "{}"
  else: wire.dumpHook(value.entries)

proc dumpHook*(wire: var string, point: DeliveryPoint) =
  ## Retain the verified delivery location and any observed label.
  wire.dumpPresent(point)

proc dumpHook*(wire: var string, point: ReachedPoint) =
  ## Preserve fractional positions and the presence of grounded evidence.
  wire.dumpPresent(point)

proc dumpHook*(wire: var string, value: ReachedRoute | AccessCut | AccessProgress | SearchProgress | RefusedFrontier |
    ExtractionCut | ExtractionProgress | ResourceTrip | ResourceProgress) =
  ## Write saved action evidence without adding fields absent from older records.
  wire.dumpPresent(value)
