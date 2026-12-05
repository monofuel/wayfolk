## Typed recipient-visible crafting requests and their prerequisite receipts.

import
  std/[options, tables],
  ../[crafting_skills, game_actions, wire_fields, work_requests],
  ./resource_progress

type
  TimberProgress = object
    x, y, z: int
    pass: string
    origin: ReachedPoint
    done, returned: Option[bool]

  BenchIngredients = object
    item: string
    ingredientReserve: Option[Table[string, int]]
    timber: Option[TimberProgress]

  StationPlacement = object
    before: int

  FieldStation = object
    cell: RequestTarget
    floor: string
    stand: ReachedPoint
    position: Option[RequestTarget]
    prior: Option[Table[string, int]]
    bench: Option[BenchIngredients]
    pending: Option[StationPlacement]

  MetalPreparation = object
    item: string
    count: int
    field: Option[bool]
    prior: Option[Table[string, int]]
    furnace: Option[RequestTarget]
    station: Option[FieldStation]
    stationStone: Option[ResourceProgress]
    finished: Option[int]

  CraftOutput* = object
    item: string
    count: int
    delivered, plainBaseline, craftTarget, planDelivered: Option[int]
    blocked, notice, unsupported, preparationBlocker, recipe: Option[string]
    gapRecorded: Option[bool]
    destination: Option[DeliveryPoint]
    missing: Option[SavedSequence[MissingIngredient]]
    ingredientReserve: Option[Table[string, int]]
    timber: Option[TimberProgress]
    fieldStation, fieldFurnace: Option[FieldStation]
    metalPreparation: Option[MetalPreparation]
    metalAcquisition: Option[ResourceProgress]
    recipeQuarry: Option[ResourceProgress]

  CraftRoutine = object
    key, name, owner, scope, source: Option[string]
    baseVersion, version, successes, lastRequest: Option[int]
    outputs: Option[SavedSequence[RequestedItem]]

  ToolMetalGoal = object
    item: string
    count, target: int

  SavedToolPreparation* = object
    item: string
    target, plainTarget: int
    upgrade: Option[bool]
    reserve, ingredientReserve: Option[Table[string, int]]
    materialOrigin: Option[ReachedPoint]
    metal: Option[ToolMetalGoal]
    metalPreparation: Option[MetalPreparation]
    toolAcquisition: Option[ResourceProgress]
    fieldStation, fieldFurnace: Option[FieldStation]
    timber: Option[TimberProgress]
    preparationBlocker: Option[string]

  CraftRequest* = object of SavedWorkRequest
    outputs: Option[SavedSequence[CraftOutput]]
    destination, skillNotice: Option[string]
    materialOrigin: Option[RequestTarget]
    skill: Option[CraftRoutine]
    learnSkill, skillRecorded: Option[bool]
    toolPreparation: Option[SavedToolPreparation]

proc dumpHook*(wire: var string, value: TimberProgress | BenchIngredients | FieldStation |
    MetalPreparation | CraftOutput | CraftRoutine | SavedToolPreparation) =
  ## Emit only the fields present on the actual saved recipe or receipt.
  wire.dumpPresent(value)
