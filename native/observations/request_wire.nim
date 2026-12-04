## Read recipient-visible work from the saved Lua request list.

import
  std/[json, options],
  jsony,
  ../[food_storage, wire_fields, work_requests],
  ./[farms, lua_lists]

type
  PlacedChest* = object
    x*, y*, z*: Option[int]
    placed*: Option[bool]
    beforeHave: Option[int]
    stand: Option[RequestTarget]

  ChestPlan* = object
    cells*: Option[LuaList[PlacedChest]]

  SiteRequest = object of SavedWorkRequest
    name, chosenName, buildingId, material, locationSource, destination: Option[string]
    siteStrict, repairNetwork, nearTable: Option[bool]
    target: Option[RequestTarget]
    chestPlan: Option[ChestPlan]
    chestBaseline, chestPlainBaseline, chestFetched, chestConsumed: Option[int]

  DeliveryPoint = object
    x, y, z: Option[RequestCoordinate]
    storageId, label: Option[string]

  ProductionRequest = object of SavedWorkRequest
    destination: Option[DeliveryPoint]
    craftTarget, planted: Option[int]
    canePlan: Option[CanePatch]

  RequestFamily = enum
    rfFood, rfSite, rfProduction, rfLegacy

  VisibleRequest* = object
    explicitNullRecipient: bool
    case family: RequestFamily
    of rfFood: food: FoodRequest
    of rfSite: site: SiteRequest
    of rfProduction: production: ProductionRequest
    of rfLegacy: legacy: JsonNode

proc dumpHook*(wire: var string, cell: PlacedChest) =
  ## Preserve the actual placement stance and pending or completed slot evidence.
  wire.dumpPresent(cell)

proc dumpHook*(wire: var string, plan: ChestPlan) =
  ## Encode the selected cells when an existing request has reached placement.
  wire.dumpPresent(plan)

proc dumpHook*(wire: var string, point: DeliveryPoint) =
  ## Preserve the optional storage identity attached to an actual delivery.
  wire.dumpPresent(point)

proc dumpHook*(wire: var string, request: VisibleRequest) =
  ## Preserve the established actor status response shape for each kind of work.
  case request.family
  of rfFood: wire.writeSavedRequest(request.food, request.explicitNullRecipient)
  of rfSite: wire.writeSavedRequest(request.site, request.explicitNullRecipient)
  of rfProduction: wire.writeSavedRequest(request.production, request.explicitNullRecipient)
  of rfLegacy: wire.dumpHook(request.legacy)

proc visibleRequests*(requests: JsonNode, recipient: string): seq[VisibleRequest] =
  ## Keep private records and malformed recipient fields out of other conversations.
  if requests == nil or requests.kind != JArray: return
  for row in requests:
    let owner = row{"recipient"}
    if owner != nil and owner.kind != JNull and
        (owner.kind != JString or owner.getStr() notin ["", recipient]): continue
    let nullRecipient = owner != nil and owner.kind == JNull
    case row{"kind"}.getStr()
    of "consolidate_food":
      result.add VisibleRequest(family: rfFood, food: fromJson($row, FoodRequest),
        explicitNullRecipient: nullRecipient)
    of "road", "name", "survival", "house_building", "farm_building", "storage_building", "place_chests":
      result.add VisibleRequest(family: rfSite, site: fromJson($row, SiteRequest),
        explicitNullRecipient: nullRecipient)
    of "sugar_cane", "torches", "iron_pickaxe", "smelt_iron":
      result.add VisibleRequest(family: rfProduction, production: fromJson($row, ProductionRequest),
        explicitNullRecipient: nullRecipient)
    else:
      result.add VisibleRequest(family: rfLegacy, legacy: row)
