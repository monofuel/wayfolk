## Requests understood by the Minecraft observation adapter.

import
  jsony,
  wheat_read

export wheat_read

type
  BlockPosition* = object
    x*, y*, z*: int

  InspectItem* = object
    item*: string

  ObservationQueryKind* = enum
    oqBlock, oqItem, oqVillagers, oqWheatPlot

  ObservationQuery* = object
    case kind*: ObservationQueryKind
    of oqBlock: cell*: BlockPosition
    of oqItem: item*: InspectItem
    of oqVillagers: discard
    of oqWheatPlot: wheat*: WheatPlotReadRequest

proc dumpHook*(text: var string, query: ObservationQuery) =
  ## Encode each Minecraft request with the fields its adapter expects.
  case query.kind
  of oqBlock: text.dumpHook(query.cell)
  of oqItem: text.dumpHook(query.item)
  of oqVillagers: text.add "{}"
  of oqWheatPlot: text.dumpHook(query.wheat)
