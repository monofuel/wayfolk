## Read recipient-visible work from the saved Lua request list.

import
  std/[json, options, tables],
  jsony,
  ../[food_storage, wire_fields, work_requests],
  ./[construction_requests, craft_requests, farms, lua_lists, mining_requests, resource_progress,
    settlement_requests]

type
  PlacedChest* = object
    x*, y*, z*: Option[int]
    placed*: Option[bool]
    beforeHave, beforePlain: Option[int]
    stand: Option[RequestTarget]

  ChestPlan* = object
    cells*: Option[LuaList[PlacedChest]]

  SiteRequest = object of SavedWorkRequest
    name, chosenName, buildingId, material, locationSource, destination: Option[string]
    siteStrict, repairNetwork, nearTable: Option[bool]
    target: Option[RequestTarget]
    chestPlan: Option[ChestPlan]
    chestBaseline, chestPlainBaseline, chestFetched, chestConsumed: Option[int]

  ProductionRequest = object of SavedWorkRequest
    destination, smeltTarget: Option[DeliveryPoint]
    craftTarget, planted, requestedCount: Option[int]
    requestedDestination: Option[string]
    canePlan: Option[CanePatch]

  WoodDestination = object
    case isLabel: bool
    of true: label: string
    of false: point: DeliveryPoint

  WoodGoal = object
    item, skill, destination: Option[string]
    count: Option[int]

  WoodProgress = object
    phase, pass: Option[string]
    goal, felledBefore: Option[int]
    anchor: Option[DeliveryPoint]
    original, stored, `yield`: Option[Table[string, int]]

  WoodRequest = object of SavedWorkRequest
    requestedDestination: Option[string]
    exactWood: Option[WoodGoal]
    target: Option[RequestObservation]
    destination: Option[WoodDestination]
    wood: Option[WoodProgress]

  RequestFamily = enum
    rfFood, rfSite, rfProduction, rfWood, rfCraft, rfStructure, rfMining, rfPasture, rfPortal, rfLegacy

  VisibleRequest* = object
    explicitNullRecipient: bool
    case family: RequestFamily
    of rfFood: food: FoodRequest
    of rfSite: site: SiteRequest
    of rfProduction: production: ProductionRequest
    of rfWood: wood: WoodRequest
    of rfCraft: craft: CraftRequest
    of rfStructure: construction: StructureRequest
    of rfMining: mining: MiningRequest
    of rfPasture: pasture: PastureRequest
    of rfPortal: portal: PortalRequest
    of rfLegacy: legacy: RawJson

  RecipientShape = enum
    recipientAbsent, recipientNull, recipientLabel, recipientLegacy

  RequestHeader = object
    kind: string
    recipient: RecipientShape

proc parseHook(input: string, offset: var int, recipient: var RecipientShape) =
  ## Preserve the distinct absent, null and private-recipient encodings.
  input.eatSpace(offset)
  if offset >= input.len:
    raise newException(ValueError, "missing saved recipient")
  case input[offset]
  of '"':
    var label: string
    input.parseHook(offset, label)
    recipient = recipientLabel
  of 'n':
    var value: RawJson
    input.parseHook(offset, value)
    recipient = recipientNull
  else:
    var legacy: RawJson
    input.parseHook(offset, legacy)
    recipient = recipientLegacy

proc dumpHook*(wire: var string, cell: PlacedChest) =
  ## Preserve the actual placement stance and pending or completed slot evidence.
  wire.dumpPresent(cell)

proc dumpHook*(wire: var string, plan: ChestPlan) =
  ## Encode the selected cells when an existing request has reached placement.
  wire.dumpPresent(plan)

proc parseHook*(input: string, offset: var int, destination: var WoodDestination) =
  ## A requested chest name becomes an observed coordinate after delivery.
  input.eatSpace(offset)
  if offset < input.len and input[offset] == '"':
    var label: string
    input.parseHook(offset, label)
    destination = WoodDestination(isLabel: true, label: label)
  else:
    var point: DeliveryPoint
    input.parseHook(offset, point)
    destination = WoodDestination(isLabel: false, point: point)

proc dumpHook*(wire: var string, destination: WoodDestination) =
  ## Emit the saved name or the verified delivery position.
  if destination.isLabel: wire.dumpHook(destination.label)
  else: wire.dumpHook(destination.point)

proc dumpHook*(wire: var string, goal: WoodGoal) =
  ## Keep the remote actor's explicit species, quantity and requested label.
  wire.dumpPresent(goal)

proc dumpHook*(wire: var string, progress: WoodProgress) =
  ## Preserve the harvest and delivery ledgers independently.
  wire.dumpPresent(progress)

proc dumpHook*(wire: var string, request: VisibleRequest) =
  ## Preserve the established actor status response shape for each kind of work.
  case request.family
  of rfFood: wire.writeSavedRequest(request.food, request.explicitNullRecipient)
  of rfSite: wire.writeSavedRequest(request.site, request.explicitNullRecipient)
  of rfProduction: wire.writeSavedRequest(request.production, request.explicitNullRecipient)
  of rfWood: wire.writeSavedRequest(request.wood, request.explicitNullRecipient)
  of rfCraft: wire.writeSavedRequest(request.craft, request.explicitNullRecipient)
  of rfStructure: wire.writeSavedRequest(request.construction, request.explicitNullRecipient)
  of rfMining: wire.writeSavedRequest(request.mining, request.explicitNullRecipient)
  of rfPasture: wire.writeSavedRequest(request.pasture, request.explicitNullRecipient)
  of rfPortal: wire.writeSavedRequest(request.portal, request.explicitNullRecipient)
  of rfLegacy: wire.dumpHook(request.legacy)

proc readRequest(wire: string): VisibleRequest =
  ## Decode each known request directly while retaining open historical records.
  var header: RequestHeader
  try: header = fromJson(wire, RequestHeader)
  except ValueError: return VisibleRequest(family: rfLegacy, legacy: RawJson(wire))
  let nullRecipient = header.recipient == recipientNull
  if header.recipient == recipientLegacy:
    return VisibleRequest(family: rfLegacy, legacy: RawJson(wire))
  case header.kind
  of "consolidate_food":
    VisibleRequest(family: rfFood, food: fromJson(wire, FoodRequest), explicitNullRecipient: nullRecipient)
  of "road", "name", "survival", "house_building", "farm_building", "storage_building", "place_chests":
    VisibleRequest(family: rfSite, site: fromJson(wire, SiteRequest), explicitNullRecipient: nullRecipient)
  of "sugar_cane", "torches", "iron_pickaxe", "smelt_iron":
    VisibleRequest(family: rfProduction, production: fromJson(wire, ProductionRequest),
      explicitNullRecipient: nullRecipient)
  of "wood":
    VisibleRequest(family: rfWood, wood: fromJson(wire, WoodRequest), explicitNullRecipient: nullRecipient)
  of "craft":
    VisibleRequest(family: rfCraft, craft: fromJson(wire, CraftRequest), explicitNullRecipient: nullRecipient)
  of "structure":
    VisibleRequest(family: rfStructure, construction: fromJson(wire, StructureRequest), explicitNullRecipient: nullRecipient)
  of "mine_ore":
    VisibleRequest(family: rfMining, mining: fromJson(wire, MiningRequest), explicitNullRecipient: nullRecipient)
  of "pasture":
    VisibleRequest(family: rfPasture, pasture: fromJson(wire, PastureRequest), explicitNullRecipient: nullRecipient)
  of "portal":
    VisibleRequest(family: rfPortal, portal: fromJson(wire, PortalRequest), explicitNullRecipient: nullRecipient)
  else:
    VisibleRequest(family: rfLegacy, legacy: RawJson(wire))

proc savedRequest*(row: JsonNode): VisibleRequest =
  ## The actor memory map also accepts arbitrary keys and values from Lua.
  readRequest($row)

proc developerRequest*(row: JsonNode): VisibleRequest =
  ## Keep a malformed historical row visible to the local developer journal.
  try: result = readRequest($row)
  except ValueError:
    result = VisibleRequest(family: rfLegacy, legacy: RawJson($row))

proc parseHook*(input: string, offset: var int, request: var VisibleRequest) =
  ## Read the tagged row at the journal boundary, retaining unsupported shapes.
  var wire: RawJson
  input.parseHook(offset, wire)
  try: request = readRequest(string(wire))
  except ValueError: request = VisibleRequest(family: rfLegacy, legacy: wire)

proc visibleRequests*(requests: JsonNode, recipient: string): seq[VisibleRequest] =
  ## Keep private records and malformed recipient fields out of other conversations.
  if requests == nil or requests.kind != JArray: return
  for row in requests:
    let owner = row{"recipient"}
    if owner != nil and owner.kind != JNull and
        (owner.kind != JString or owner.getStr() notin ["", recipient]): continue
    result.add savedRequest(row)
