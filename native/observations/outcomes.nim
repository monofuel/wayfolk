## Known game observations carried directly from the server to a conversation.

import
  std/options,
  jsony,
  ../wire_fields,
  ./[actor_status, entities, entity_sight, farms, loaded_chests, recipes, settlement, villagers]

type
  ReadFailure = object
    ok: bool
    complete: Option[bool]
    error: string

  ReadKind* = enum
    readFailure, readStock, readFarm, readRecipe, readVillagers, readLivestock, readEntitySight, readSelf, readSettlement

  ReadOutcome* = object
    case kind*: ReadKind
    of readFailure: failure: ReadFailure
    of readStock: stock*: LoadedStockAnswer
    of readFarm: farm*: FarmAnswer
    of readRecipe: recipe*: RecipeRead
    of readVillagers: villagers*: VillagerRead
    of readLivestock: livestock*: LivestockRead
    of readEntitySight: sight*: SightAnswer
    of readSelf: self*: ActorStatus
    of readSettlement: settlement*: SettlementRead

proc failedRead*(detail: string, complete = some(false)): ReadOutcome =
  ## Describe a failed read without inventing a world result.
  ReadOutcome(kind: readFailure, failure: ReadFailure(error: detail, complete: complete))

proc usable*(outcome: ReadOutcome): bool =
  ## Check whether the game supplied enough evidence to answer the question.
  case outcome.kind
  of readFailure: false
  of readStock: outcome.stock.usable()
  of readFarm: outcome.farm.usable
  of readRecipe: outcome.recipe.ok
  of readVillagers: outcome.villagers.ok
  of readLivestock: outcome.livestock.ok.get(false)
  of readEntitySight: outcome.sight.ok
  of readSelf: outcome.self.ok
  of readSettlement: true

proc dumpHook*(wire: var string, outcome: ReadOutcome) =
  ## Encode the selected tool's established schema at the model or developer boundary.
  case outcome.kind
  of readFailure: wire.dumpPresent(outcome.failure)
  of readStock: wire.dumpHook(outcome.stock)
  of readFarm: wire.dumpHook(outcome.farm)
  of readRecipe: wire.dumpHook(outcome.recipe)
  of readVillagers: wire.dumpHook(outcome.villagers)
  of readLivestock: wire.dumpHook(outcome.livestock)
  of readEntitySight: wire.dumpHook(outcome.sight)
  of readSelf: wire.dumpHook(outcome.self)
  of readSettlement: wire.dumpHook(outcome.settlement)
