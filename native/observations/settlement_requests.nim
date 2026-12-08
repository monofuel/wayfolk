## Saved pasture and portal field work, separate from the settlement registry.

import
  std/[options, tables],
  ../[wire_fields, work_requests],
  ./[construction_requests, craft_requests, resource_progress]

type
  Footprint = object
    x0, x1, y0, y1, z0, z1: int

  SiteSurvey = object
    x, y, z, candidateWindows: int

  FieldCell = object
    x, y, z: int
    item: string
    barrier: Option[string]
    placed: Option[bool]

  PastureAnimal = object
    `type`: string

  AnimalSearch = object
    next: int
    observed: Option[SavedSequence[ReachedPoint]]

  PasturePlan = object
    x, y, z: int
    footprint: Footprint
    wood, target: Option[string]
    enclosed, complete: Option[bool]
    cells: SavedSequence[FieldCell]
    chest, inner, outer: Option[int]
    innerGroup, outerGroup: Option[SavedSequence[int]]
    feed: Option[Table[string, int]]
    animals: Option[Table[string, PastureAnimal]]
    search: Option[Table[string, AnimalSearch]]

  PortalPlan = object
    x, y, z: int
    footprint: Footprint
    cells: SavedSequence[FieldCell]
    framed, lit: Option[bool]

  PortalFrame = object
    x, y, z: int
    axis: string

  PortalTrip* = object
    stage*: string
    home: ReachedPoint
    entry, arrival, returnArrival: Option[PortalFrame]
    entered*, returned*: Option[bool]
    remaining*: Option[int]

  FieldRequest* = object of SavedWorkRequest
    buildingId, locationSource: Option[string]
    exact: Option[bool]
    target: Option[RequestObservation]
    siteSurvey: Option[SavedSequence[SiteSurvey]]
    materials: Option[Table[string, MaterialReceipt]]
    materialCraft: Option[CraftOutput]
    materialOrigin: Option[ReachedPoint]
    toolPreparation: Option[SavedToolPreparation]

  PastureRequest* = object of FieldRequest
    pasture: Option[PasturePlan]

  PortalRequest* = object of FieldRequest
    portal: Option[PortalPlan]
    portalMining: Option[ResourceProgress]
    tripRequested: Option[bool]
    trip: Option[PortalTrip]

proc dumpHook*(wire: var string, value: FieldCell | AnimalSearch | PasturePlan | PortalPlan | PortalTrip) =
  ## Retain partial structures, observed animals and actual dimension progress.
  wire.dumpPresent(value)
