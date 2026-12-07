## Fixed Lua and observation requests queued for the Minecraft host.

import
  jsony,
  ../observations/queries,
  ../terrain_skills/pickup,
  ./[block_interaction, query_payloads, spatial_wire]

type
  QueryPayloadShape* = enum
    noPayload, emptyPayload, plainName, searchPage, regionBox, blockRead, blockAction,
    entityRead, merchantTrade, merchantRecovery, latestMerchantReceipt, heldUse, pathRead,
    recipeRead, recipeCraft, observationRead, pickupRead

  QueryPayload* = object
    case shape*: QueryPayloadShape
    of noPayload, emptyPayload: discard
    of plainName: text*: string
    of searchPage: page*: BlockSearchPage
    of regionBox: region*: RegionBox
    of blockRead: blockLocation*: BlockRead
    of blockAction: interaction*: BlockInteraction
    of entityRead: entity*: EntityRead
    of merchantTrade: trade*: MerchantTrade
    of merchantRecovery: recovery*: MerchantRecovery
    of latestMerchantReceipt: latest*: LatestMerchantReceipt
    of heldUse: use*: HeldUse
    of pathRead: path*: PathRead
    of recipeRead: recipe*: RecipeRead
    of recipeCraft: craft*: RecipeCraft
    of observationRead: observation*: ObservationQuery
    of pickupRead: pickup*: PickupRead

  QueryReq* = object
    id*: int
    folk*, kind*: string
    radius*: int
    payload*: QueryPayload

proc encoded*(payload: QueryPayload): string =
  ## Serialize only the selected payload in the existing Java/JNI field format.
  case payload.shape
  of noPayload: ""
  of emptyPayload: "{}"
  of plainName: payload.text
  of searchPage: toJson(payload.page)
  of regionBox: regionArguments(payload.region)
  of blockRead: toJson(payload.blockLocation)
  of blockAction: toJson(payload.interaction)
  of entityRead: toJson(payload.entity)
  of merchantTrade: toJson(payload.trade)
  of merchantRecovery: toJson(payload.recovery)
  of latestMerchantReceipt: toJson(payload.latest)
  of heldUse: toJson(payload.use)
  of pathRead: toJson(payload.path)
  of recipeRead: toJson(payload.recipe)
  of recipeCraft: toJson(payload.craft)
  of observationRead: toJson(payload.observation)
  of pickupRead: toJson(payload.pickup)

proc name*(request: QueryReq): string =
  ## Present the payload under the established host's query name field.
  request.payload.encoded
