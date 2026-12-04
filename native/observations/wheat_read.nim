## Preserve the actual cells returned for a loaded wheat plot.

import
  std/options,
  jsony,
  ../wire_fields

type
  WheatPlotReadRequest* = object
    x0*, x1*, y*, z0*, z1*: int

  WheatCellRead* = object
    `block`*: string
    age*, maxAge*: Option[int]

  WheatPlotRead* = object
    ok*: bool
    error*: Option[string]
    cells*: Option[seq[WheatCellRead]]

proc dumpHook*(wire: var string, cell: WheatCellRead) =
  wire.dumpPresent(cell)

proc dumpHook*(wire: var string, reply: WheatPlotRead) =
  wire.dumpPresent(reply)
