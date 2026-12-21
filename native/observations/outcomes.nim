## Known game observations carried directly from the server to a conversation.

import
  std/options,
  jsony,
  ../wire_fields,
  ./[actor_status, block_map, entities, entity_sight, loaded_chests, recipes]

type
  ReadFailure = object
    ok: bool
    complete: Option[bool]
    error: string

  CropRead* = object
    ok*: bool
    mature*, growing*, other*: int
    observed_at_tick*: int64

  ReadKind* = enum
    readFailure, readStock, readRecipe, readLivestock, readEntitySight, readFarm, readSelf, readBlockMap

  ReadOutcome* = object
    case kind*: ReadKind
    of readFailure: failure: ReadFailure
    of readStock: stock*: LoadedStockAnswer
    of readRecipe: recipe*: RecipeRead
    of readLivestock: livestock*: LivestockRead
    of readEntitySight: sight*: SightAnswer
    of readFarm: farm*: CropRead
    of readSelf: self*: ActorStatus
    of readBlockMap: blocks*: BlockMap

proc failedRead*(detail: string, complete = some(false)): ReadOutcome =
  ## Describe a failed read without inventing a world result.
  ReadOutcome(kind: readFailure, failure: ReadFailure(error: detail, complete: complete))

proc failureReason*(outcome: ReadOutcome): string =
  ## Return the failure description when `outcome` is a failed read.
  if outcome.kind == readFailure: outcome.failure.error else: ""

proc usable*(outcome: ReadOutcome): bool =
  ## Check whether the game supplied usable evidence.
  case outcome.kind
  of readFailure: false
  of readStock: outcome.stock.usable()
  of readRecipe: outcome.recipe.ok
  of readLivestock: outcome.livestock.ok.get(false)
  of readEntitySight: outcome.sight.ok
  of readFarm: outcome.farm.ok
  of readSelf: outcome.self.ok
  of readBlockMap: outcome.blocks.ok

proc dumpHook*(wire: var string, outcome: ReadOutcome) =
  ## Encode the selected observation outcome cleanly.
  case outcome.kind
  of readFailure: wire.dumpPresent(outcome.failure)
  of readStock: wire.dumpHook(outcome.stock)
  of readRecipe: wire.dumpHook(outcome.recipe)
  of readLivestock: wire.dumpHook(outcome.livestock)
  of readEntitySight: wire.dumpHook(outcome.sight)
  of readFarm: wire.dumpHook(outcome.farm)
  of readSelf: wire.dumpHook(outcome.self)
  of readBlockMap: wire.dumpHook(outcome.blocks)
