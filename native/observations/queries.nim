## Requests understood by the Minecraft observation adapter.

import
  jsony

const NearbyEntityRadius* = 24

type
  BlockPosition* = object
    x*, y*, z*: int

  RegionBounds* = object
    x1*, y1*, z1*, x2*, y2*, z2*: int

  InspectItem* = object
    item*: string

  ObservationQueryKind* = enum
    oqBlock, oqItem, oqLivestock, oqRegion

  ObservationQuery* = object
    case kind*: ObservationQueryKind
    of oqBlock: cell*: BlockPosition
    of oqItem: item*: InspectItem
    of oqLivestock: nearby*: bool
    of oqRegion: region*: RegionBounds

proc dumpHook*(text: var string, query: ObservationQuery) =
  ## Encode each Minecraft request with the fields its adapter expects.
  case query.kind
  of oqBlock: text.dumpHook(query.cell)
  of oqItem: text.dumpHook(query.item)
  of oqLivestock: text.add "{}"
  of oqRegion:
    let r = query.region
    text.add $r.x1 & "," & $r.y1 & "," & $r.z1 & "," & $r.x2 & "," & $r.y2 & "," & $r.z2

proc radius*(query: ObservationQuery): int =
  ## Zero requests discovery through the current observation scope.
  if query.kind == oqLivestock and query.nearby: NearbyEntityRadius else: 0
