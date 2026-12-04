## Keep human edits associated with the actor's managed buildings.

import
  std/[json, math, strutils, tables],
  ./[actors, logging, memory_store]

const
  ManagedBuildingIds = ["home", "storage_shed", "workshop", "bulk_store"]
  BuildingEditsKey = "building_edits"
  BuildingEditActions = ["break", "place"]
  MaxBuildingEdits = 128
  MaxBuildingEditActors = 8
  PlayerUuidLength = 36

proc jsonCoordinate(node: JsonNode, field: string): (bool, int) =
  ## Read an integral coordinate field from a memory object.
  let value = node{field}
  if value != nil and value.kind == JInt: return (true, value.getInt())
  if value != nil and value.kind == JFloat and value.getFloat() == floor(value.getFloat()):
    return (true, value.getFloat().int)
  (false, 0)

proc managedBuildingAt(memory: JsonNode, x, y, z: int): string =
  ## Name the managed bot building whose maintained cells include a position,
  ## or return an empty string. Maintained cells are the floor and roof
  ## layers, the wall ring and the furnished layer inside the recorded
  ## footprint; the human's own house is never managed.
  let buildings = memory{"settlement", "buildings"}
  if buildings == nil or buildings.kind != JObject: return ""
  for id in ManagedBuildingIds:
    let box = buildings{id, "footprint"}
    if box == nil or box.kind != JObject: continue
    var bounds: array[6, int]
    var complete = true
    for i, field in ["x0", "x1", "z0", "z1", "y0", "y1"]:
      let (ok, value) = box.jsonCoordinate(field)
      if ok: bounds[i] = value else: complete = false
    if not complete: continue
    let (x0, x1, z0, z1, y0, y1) = (bounds[0], bounds[1], bounds[2], bounds[3], bounds[4], bounds[5])
    if x notin x0 .. x1 or z notin z0 .. z1 or y notin y0 .. y1: continue
    let ring = x == x0 or x == x1 or z == z0 or z == z1
    if ring or y == y0 or y == y0 + 1 or y == y1: return id

proc markBuildingOverflow(edits: JsonNode, id: string) =
  ## Count an edit that could not be recorded; the building then needs review.
  if not edits.hasKey("overflow") or edits["overflow"].kind != JObject:
    edits["overflow"] = newJObject()
  edits["overflow"][id] = %(edits["overflow"]{id}.getInt(0) + 1)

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
  if not candidate.hasKey(BuildingEditsKey) or candidate[BuildingEditsKey].kind != JObject:
    candidate[BuildingEditsKey] = newJObject()
  let edits = candidate[BuildingEditsKey]
  # Lua writes an empty table back as an object, so normalize each field.
  if not edits.hasKey("actors") or edits["actors"].kind != JArray: edits["actors"] = newJArray()
  for field in ["cells", "overflow"]:
    if not edits.hasKey(field) or edits[field].kind != JObject: edits[field] = newJObject()
  if action == "overflow":
    for id in ids: edits.markBuildingOverflow(id)
  else:
    let key = $x & "," & $y & "," & $z
    var actorIndex = -1
    for i, known in edits["actors"].elems:
      if known.getStr() == actor: actorIndex = i
    if actorIndex < 0 and edits["actors"].len < MaxBuildingEditActors:
      edits["actors"].add %actor
      actorIndex = edits["actors"].len - 1
    if actorIndex < 0 or (not edits["cells"].hasKey(key) and edits["cells"].len >= MaxBuildingEdits):
      edits.markBuildingOverflow(ids[0])
    else:
      edits["cells"][key] = %(ids[0] & "|" & action & "|" & $actorIndex)
  var accepted: JsonNode
  try:
    accepted = memoryDocument($candidate)
  except ValueError:
    # Memory is full: keep only an overflow count so the building is reviewed.
    candidate = memory.copy()
    if not candidate.hasKey(BuildingEditsKey) or candidate[BuildingEditsKey].kind != JObject:
      candidate[BuildingEditsKey] = newJObject()
    for id in ids: candidate[BuildingEditsKey].markBuildingOverflow(id)
    accepted = memoryDocument($candidate)
  if live:
    folkByName[folkName].memory = accepted
    folkByName[folkName].memoryDirty = true
  else:
    despawnedMemory[folkName] = accepted
    if luaDir != "":
      writes.add memoryWrite(luaDir, folkName, accepted)
  log(folkName & ": recorded human " & action & " in " & ids.join(", ") & " at " & $x & "," & $y & "," & $z)
