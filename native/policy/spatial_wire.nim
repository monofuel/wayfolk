## Adapt the existing compact Minecraft block-query protocol to typed records.

import
  std/[options, strutils],
  jsony,
  ../wire_fields,
  ../observations/queries

type
  RegionBox* = object
    low*, high*: BlockPosition

  BlockObservation* = object
    x*, y*, z*: int
    `block`*: Option[string]

  BlockScan* = object
    error*: Option[string]
    complete*, truncated*: Option[bool]
    scope*: Option[string]
    rows*: seq[BlockObservation]

proc regionArguments*(region: RegionBox): string =
  ## Validate dimensions and send the original packed coordinates to the JNI host.
  let low = [region.low.x, region.low.y, region.low.z]
  let high = [region.high.x, region.high.y, region.high.z]
  for index in 0..2:
    if low[index] notin int32.low.int..int32.high.int or high[index] notin int32.low.int..int32.high.int:
      raise newException(ValueError, "region coordinates must be Minecraft block coordinates")
    if abs(low[index].int64 - high[index].int64) >= 16:
      raise newException(ValueError, "region sides must be at most 16 blocks")
  $low[0] & "," & $low[1] & "," & $low[2] & "," & $high[0] & "," & $high[1] & "," & $high[2]

proc readBlockScan*(wire: string): BlockScan =
  ## Keep an unavailable region distinct from a successful observation of no blocks.
  if wire.startsWith("{"): return fromJson(wire, BlockScan)
  if wire.startsWith("error:"):
    result.error = some(wire)
    return
  for row in wire.split(';'):
    let fields = row.split(',')
    if fields.len notin 3..4: continue
    try:
      let pos = BlockObservation(x: parseInt(fields[0]), y: parseInt(fields[1]), z: parseInt(fields[2]),
        `block`: if fields.len == 4: some(fields[3]) else: none(string))
      result.rows.add pos
    except ValueError: discard

proc blockScanWire*(scan: BlockScan): string =
  ## Keep the same checkpoint payload used by the prior native generation.
  if scan.error.isSome: return scan.error.get()
  if scan.scope.isSome:
    result.dumpPresent(scan)
    return
  for row in scan.rows:
    if result.len > 0: result.add ';'
    result.add $row.x & "," & $row.y & "," & $row.z
    if row.`block`.isSome: result.add "," & row.`block`.get()
