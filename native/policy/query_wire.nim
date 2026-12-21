## World requests queued for the Minecraft host thread.

import
  jsony,
  ../observations/queries,
  ./[query_payloads, spatial_wire]

type
  QueryPayloadShape* = enum
    noPayload, emptyPayload, plainName, rawJson, searchPage, regionBox, blockRead,
    entityRead, heldUse, pathRead, recipeRead, recipeCraft, observationRead

  QueryPayload* = object
    case shape*: QueryPayloadShape
    of noPayload, emptyPayload: discard
    of plainName, rawJson: text*: string
    of searchPage: page*: BlockSearchPage
    of regionBox: region*: RegionBox
    of blockRead: blockLocation*: BlockRead
    of entityRead: entity*: EntityRead
    of heldUse: use*: HeldUse
    of pathRead: path*: PathRead
    of recipeRead: recipe*: RecipeRead
    of recipeCraft: craft*: RecipeCraft
    of observationRead: observation*: ObservationQuery

  QueryReq* = object
    id*: int
    folk*, kind*: string
    radius*: int
    payload*: QueryPayload

proc encoded*(payload: QueryPayload): string =
  ## Serialize the query payload for Java's Queries.answerPending.
  case payload.shape
  of noPayload: ""
  of emptyPayload: "{}"
  of plainName, rawJson: payload.text
  of searchPage: toJson(payload.page)
  of regionBox: regionArguments(payload.region)
  of blockRead: toJson(payload.blockLocation)
  of entityRead: toJson(payload.entity)
  of heldUse: toJson(payload.use)
  of pathRead: toJson(payload.path)
  of recipeRead: toJson(payload.recipe)
  of recipeCraft: toJson(payload.craft)
  of observationRead:
    if payload.observation.kind == oqRegion:
      let r = payload.observation.region
      $r.x1 & "," & $r.y1 & "," & $r.z1 & "," & $r.x2 & "," & $r.y2 & "," & $r.z2
    else:
      toJson(payload.observation)

proc name*(request: QueryReq): string =
  ## Expose the serialized payload under Query.name.
  request.payload.encoded
