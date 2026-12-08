## Project saved Autopilot task state into the fields displayed by the client monitor UI.

import
  std/[json, options],
  jsony,
  ../[game_actions, wire_fields],
  ../observations/lua_lists

type
  MonitorStep = object
    item: string
    count: int
    confirmed: Option[int]

  MonitorCell = object
    x, y, z: int
    placed: Option[bool]

  MonitorStructurePlan = object
    placed: Option[int]
    bounds: Option[seq[int]]
    cells: Option[seq[MonitorCell]]

  MonitorTask = object
    id: int
    goal, phase, detail: string
    plan: Option[seq[MonitorStep]]
    structure: Option[StructureSpec]
    material: Option[string]
    structurePlan: Option[MonitorStructurePlan]

  PilotMonitor* = object
    task: Option[MonitorTask]
    memories: seq[string]
    workstation: Option[WorkstationCell]

  WorkstationCell = object
    x, y, z: int

proc dumpHook(wire: var string, step: MonitorStep) =
  ## Omit unconfirmed step receipts.
  wire.dumpPresent(step)

proc dumpHook(wire: var string, cell: MonitorCell) =
  ## Omit unplaced markers.
  wire.dumpPresent(cell)

proc dumpHook(wire: var string, plan: MonitorStructurePlan) =
  ## Emit structure progress cleanly.
  wire.dumpPresent(plan)

proc dumpHook(wire: var string, task: MonitorTask) =
  ## Emit active monitor task fields.
  wire.dumpPresent(task)

proc dumpHook*(wire: var string, monitor: PilotMonitor) =
  ## Always emit task (null when idle) and memories list.
  wire.dumpPresent(monitor, ["task"])

proc pilotMonitor*(memory: JsonNode): PilotMonitor =
  ## Read display fields from the Autopilot actor's Lua memory document.
  let task = memory{"autopilot"}
  if task != nil and task.kind == JObject:
    result.task = some(fromJson($task, MonitorTask))
  let notes = memory{"autopilot_notes"}
  if notes != nil and notes.kind in {JArray, JObject}:
    result.memories = seq[string](fromJson($notes, LuaList[string]))
  let station = memory{"crafting_table"}
  if station != nil and station.kind == JObject:
    result.workstation = some(fromJson($station, WorkstationCell))
