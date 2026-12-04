## Saved material and placement evidence for a requested structure.

import
  std/[options, tables],
  ../[structure_skills, wire_fields, work_requests],
  ./[craft_requests, resource_progress]

type
  StructureCell = object
    x, y, z: int
    before: Option[int]
    placed: Option[bool]

  StructurePlan* = object
    cells: SavedSequence[StructureCell]
    bounds: seq[int]
    spots: Option[SavedSequence[ReachedPoint]]
    placed: int

  MaterialReceipt* = object
    baseline, fetched, used, needed: int
    mined: Option[int]
    supplyAt: Option[ReachedPoint]
    structureAcquisition: Option[ResourceProgress]

  StructureRequest* = object of SavedWorkRequest
    structure: Option[StructureSpec]
    structurePlan: Option[StructurePlan]
    material: Option[string]
    materialOrigin: Option[ReachedPoint]
    materials: Option[Table[string, MaterialReceipt]]
    target: Option[RequestObservation]
    toolPreparation: Option[SavedToolPreparation]

proc dumpHook*(wire: var string, value: StructureCell | StructurePlan | MaterialReceipt) =
  ## Preserve pending placements and distinct withdrawn and mined quantities.
  wire.dumpPresent(value)
