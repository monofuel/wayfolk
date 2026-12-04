## Keep human edits associated with the actor's managed buildings.

import
  std/[json, options, strutils, tables],
  ./[actors, building_edit_wire, logging, memory_store]

const
  ManagedBuildingIds = ["home", "storage_shed", "workshop", "bulk_store"]
  BuildingEditsKey = "building_edits"
  BuildingEditActions = ["break", "place"]
  MaxBuildingEdits = 128
  MaxBuildingEditActors = 8
  PlayerUuidLength = 36

proc managedBuildingAt(memory: JsonNode, x, y, z: int): string =
  ## Name the managed bot building whose maintained cells include a position,
  ## or return an empty string. Maintained cells are the floor and roof
  ## layers, the wall ring and the furnished layer inside the recorded
  ## footprint; the human's own house is never managed.
  let buildings = memory{"settlement", "buildings"}
  if buildings == nil or buildings.kind != JObject: return ""
  for id in ManagedBuildingIds:
    let bounds = readFootprint(buildings{id, "footprint"})
    if bounds.isSome and bounds.get().covers(x, y, z): return id

proc recordBuildingEdit*(folkName, actor: string, x, y, z: int32, action, luaDir: string,
    despawnedMemory: var Table[string, JsonNode], writes: var seq[MemoryWrite]) =
  ## Record an authoritative human block edit for a bot's managed buildings.
  ## Java forwards break/place events from non-bot players in the bot's level;
  ## edits outside managed building cells are ignored. Records persist in
  ## the bot's memory under `building_edits` and are never evicted: past the
  ## bound, or when memory is full, the building is marked as overflowed.
  ## The `overflow` action marks every managed building after lost events.
  if action notin BuildingEditActions and action != "overflow":
    raise newException(ValueError, "unknown building edit action: " & action)
  if action != "overflow" and actor.len != PlayerUuidLength:
    raise newException(ValueError, "building edits need the player's UUID")
  let live = folkName in folkByName
  if not live and not despawnedMemory.hasKey(folkName): return
  let memory = if live: folkByName[folkName].memory else: despawnedMemory[folkName]
  var ids: seq[string]
  if action == "overflow":
    for id in ManagedBuildingIds:
      if memory{"settlement", "buildings", id, "footprint"} != nil: ids.add id
  else:
    let id = memory.managedBuildingAt(x.int, y.int, z.int)
    if id != "": ids.add id
  if ids.len == 0: return
  var candidate = memory.copy()
  var edits = readBuildingEdits(memory{BuildingEditsKey})
  if action == "overflow":
    for id in ids: edits.noteOverflow(id)
  else:
    let key = $x & "," & $y & "," & $z
    edits.noteEdit(key, actor, ids[0], action, MaxBuildingEditActors, MaxBuildingEdits)
  var accepted: JsonNode
  try:
    candidate.writeBuildingEdits(BuildingEditsKey, edits)
    accepted = memoryDocument($candidate)
  except ValueError:
    # Memory is full: keep only an overflow count so the building is reviewed.
    candidate = memory.copy()
    edits = readBuildingEdits(memory{BuildingEditsKey})
    for id in ids: edits.noteOverflow(id)
    candidate.writeBuildingEdits(BuildingEditsKey, edits, overflowOnly = true)
    accepted = memoryDocument($candidate)
  if live:
    folkByName[folkName].memory = accepted
    folkByName[folkName].memoryDirty = true
  else:
    despawnedMemory[folkName] = accepted
    if luaDir != "":
      writes.add memoryWrite(luaDir, folkName, accepted)
  log(folkName & ": recorded human " & action & " in " & ids.join(", ") & " at " & $x & "," & $y & "," & $z)
