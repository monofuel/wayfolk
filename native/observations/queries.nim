## Requests understood by the Minecraft observation adapter.

import
  std/[options, tables],
  jsony,
  ../wire_fields

type
  BlockPosition* = object
    x*, y*, z*: int

  InspectBlock* = object
    x*, y*, z*: int
    storageId*, labelSide*: Option[string]
    sharedPeerIds*: Option[Table[string, string]]

  InspectItem* = object
    item*: string

  ObservationQueryKind* = enum
    oqBlock, oqItem, oqVillagers

  ObservationQuery* = object
    case kind*: ObservationQueryKind
    of oqBlock: cell*: InspectBlock
    of oqItem: item*: InspectItem
    of oqVillagers: discard

proc position*(query: InspectBlock): BlockPosition =
  ## Return the block coordinates without any container metadata.
  BlockPosition(x: query.x, y: query.y, z: query.z)

proc positionKey*(p: BlockPosition): string =
  ## Match the coordinate keys used in saved labels and connected containers.
  $p.x & "," & $p.y & "," & $p.z

proc dumpHook*(text: var string, query: ObservationQuery) =
  ## Encode each Minecraft request with the fields its adapter expects.
  case query.kind
  of oqBlock: text.dumpPresent(query.cell)
  of oqItem: text.dumpHook(query.item)
  of oqVillagers: text.add "{}"
