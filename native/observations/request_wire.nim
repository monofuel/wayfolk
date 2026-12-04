## Read recipient-visible work from the saved Lua request list.

import
  std/[json, options],
  jsony,
  ../[food_storage, wire_fields, work_requests],
  ./lua_lists

type
  RequestTarget = object
    x, y, z: RequestCoordinate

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

  RequestFamily = enum
    rfFood, rfSite, rfLegacy

  VisibleRequest* = object
    explicitNullRecipient: bool
    case family: RequestFamily
    of rfFood: food: FoodRequest
    of rfSite: site: SiteRequest
    of rfLegacy: legacy: JsonNode

proc dumpHook*(wire: var string, cell: PlacedChest) =
  ## Preserve the actual placement stance and pending or completed slot evidence.
  wire.dumpPresent(cell)

proc dumpHook*(wire: var string, plan: ChestPlan) =
  ## Encode the selected cells when an existing request has reached placement.
  wire.dumpPresent(plan)

proc dumpHook*(wire: var string, request: VisibleRequest) =
  ## Preserve the established actor status response shape for each kind of work.
  case request.family
  of rfFood: wire.writeSavedRequest(request.food, request.explicitNullRecipient)
  of rfSite: wire.writeSavedRequest(request.site, request.explicitNullRecipient)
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
    else:
      result.add VisibleRequest(family: rfLegacy, legacy: row)
