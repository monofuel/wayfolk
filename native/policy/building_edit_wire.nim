## Decode managed footprints and player edit receipts at the Lua memory boundary.

import
  std/[json, math, options, strutils, tables],
  jsony

type
  ManagedFootprint* = object
    x0, x1, y0, y1, z0, z1: Option[float64]

  BuildingEdit* = object
    building*, action*: string
    actor*: int

  SavedValue[T] = object
    value: Option[T]
    legacy: RawJson

  BuildingEdits* = object
    actors*: seq[SavedValue[string]]
    cells*: OrderedTable[string, SavedValue[BuildingEdit]]
    overflow*: OrderedTable[string, SavedValue[int]]

proc covers*(bounds: ManagedFootprint, x, y, z: int): bool =
  ## Preserve inclusive footprint layers and the maintained wall ring.
  for edge in [bounds.x0, bounds.x1, bounds.y0, bounds.y1, bounds.z0, bounds.z1]:
    if edge.isNone or edge.get() != floor(edge.get()): return false
  let (x0, x1) = (bounds.x0.get(), bounds.x1.get())
  let (y0, y1) = (bounds.y0.get(), bounds.y1.get())
  let (z0, z1) = (bounds.z0.get(), bounds.z1.get())
  if x.float notin x0..x1 or y.float notin y0..y1 or z.float notin z0..z1: return false
  x.float in [x0, x1] or z.float in [z0, z1] or y.float in [y0, y0 + 1, y1]

proc parseHook(input: string, offset: var int, edit: var BuildingEdit) =
  ## Read the original pipe-separated receipt without carrying it as program state.
  var packed: string
  input.parseHook(offset, packed)
  let fields = packed.split('|')
  if fields.len != 3 or fields[0] == "" or fields[1] notin ["break", "place"]:
    raise newException(ValueError, "unknown saved building edit")
  edit = BuildingEdit(building: fields[0], action: fields[1], actor: parseInt(fields[2]))

proc dumpHook(wire: var string, edit: BuildingEdit) =
  ## Retain the saved string shape consumed by existing Lua building repairs.
  wire.dumpHook(edit.building & "|" & edit.action & "|" & $edit.actor)

proc parseHook[T](input: string, offset: var int, record: var SavedValue[T]) =
  ## Preserve an unrecognized legacy entry while decoding current entries by type.
  let at = offset
  var value: T
  try:
    input.parseHook(offset, value)
    record.value = some(value)
  except ValueError:
    offset = at
    input.parseHook(offset, record.legacy)

proc dumpHook[T](wire: var string, record: SavedValue[T]) =
  ## Other writers may retain historical extension values in these collections.
  if record.value.isSome: wire.dumpHook(record.value.get())
  else: wire.dumpHook(record.legacy)

proc noteOverflow*(edits: var BuildingEdits, building: string) =
  ## Keep the actual outstanding count under the same building key.
  let count = edits.overflow.getOrDefault(building).value.get(0) + 1
  edits.overflow[building] = SavedValue[int](value: some(count))

proc noteEdit*(edits: var BuildingEdits, cell, identity, building, action: string,
    actorCapacity, cellCapacity: int) =
  ## Preserve exact bounded actor indexing and existing edit records.
  var index = -1
  for i, known in edits.actors:
    if known.value == some(identity): index = i
  if index < 0 and edits.actors.len < actorCapacity:
    index = edits.actors.len
    edits.actors.add SavedValue[string](value: some(identity))
  if index < 0 or (cell notin edits.cells and edits.cells.len >= cellCapacity):
    edits.noteOverflow(building)
  else:
    let edit = BuildingEdit(building: building, action: action, actor: index)
    edits.cells[cell] = SavedValue[BuildingEdit](value: some(edit))

proc readFootprint*(saved: JsonNode): Option[ManagedFootprint] =
  ## Read one known shape from the policy's otherwise open memory.
  if saved == nil or saved.kind != JObject: return
  try: result = some(fromJson($saved, ManagedFootprint))
  except ValueError: discard

proc readBuildingEdits*(saved: JsonNode): BuildingEdits =
  ## Accept the established normalized shape and Lua's empty table representations.
  let actors = saved{"actors"}
  if actors != nil and actors.kind == JArray:
    result.actors = fromJson($actors, seq[SavedValue[string]])
  let cells = saved{"cells"}
  if cells != nil and cells.kind == JObject:
    result.cells = fromJson($cells, OrderedTable[string, SavedValue[BuildingEdit]])
  let overflow = saved{"overflow"}
  if overflow != nil and overflow.kind == JObject:
    result.overflow = fromJson($overflow, OrderedTable[string, SavedValue[int]])

proc writeBuildingEdits*(memory: JsonNode, key: string, edits: BuildingEdits, overflowOnly = false) =
  ## Merge just the fields this subsystem owns without touching other Lua keys.
  if memory{key} == nil or memory[key].kind != JObject: memory[key] = newJObject()
  let saved = memory[key]
  if not overflowOnly:
    saved["actors"] = fromJson(toJson(edits.actors), JsonNode)
    saved["cells"] = fromJson(toJson(edits.cells), JsonNode)
  saved["overflow"] = fromJson(toJson(edits.overflow), JsonNode)
