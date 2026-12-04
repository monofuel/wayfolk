## Read recipient-visible work from the saved Lua request list.

import
  std/[json, options],
  jsony,
  ../[food_storage, work_requests]

type
  RequestCoordinate = distinct float64

  RequestTarget = object
    x, y, z: RequestCoordinate

  SiteRequest = object of SavedWorkRequest
    name, chosenName, buildingId, material, locationSource, destination: Option[string]
    siteStrict, repairNetwork: Option[bool]
    target: Option[RequestTarget]

  RequestFamily = enum
    rfFood, rfSite, rfLegacy

  VisibleRequest* = object
    explicitNullRecipient: bool
    case family: RequestFamily
    of rfFood: food: FoodRequest
    of rfSite: site: SiteRequest
    of rfLegacy: legacy: JsonNode

proc dumpHook*(wire: var string, coordinate: RequestCoordinate) =
  ## Match the Lua memory format for integral coordinates and retain fractions.
  let value = float64(coordinate)
  if abs(value) < 1e15 and float64(int64(value)) == value: wire.dumpHook(int64(value))
  else: wire.dumpHook(value)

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
    of "road", "name", "survival", "house_building", "farm_building", "storage_building":
      result.add VisibleRequest(family: rfSite, site: fromJson($row, SiteRequest),
        explicitNullRecipient: nullRecipient)
    else:
      result.add VisibleRequest(family: rfLegacy, legacy: row)
