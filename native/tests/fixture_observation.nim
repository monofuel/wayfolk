## Decode existing observation fixtures into the same snapshot type as Minecraft.

import
  std/[json, options],
  jsony,
  ../[chattools, observations]

proc beginFixtureObservation*(request: ToolRequest, memory, inventory, position: JsonNode, tick: int64): Observation =
  ## Build the actor snapshot from saved fixture JSON and run the production read.
  beginObservation(request, memory, ActorSnapshot(position: fromJson($position, Option[ActorPosition]),
    inventory: fromJson($inventory, seq[ActorInventoryEntry])), tick)
