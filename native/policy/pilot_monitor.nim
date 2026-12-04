## Project the controller's saved task into the fields its client monitor displays.

import
  std/[json, options],
  jsony,
  ../[structure_skills, wire_fields],
  ../observations/[construction_requests, lua_lists]

type
  MonitorStep = object
    item: string
    count: int
    confirmed: Option[int]

  MonitorTask = object
    id: int
    goal, phase, detail: string
    plan: Option[seq[MonitorStep]]
    structure: Option[StructureSpec]
    material: Option[string]
    structurePlan: Option[StructurePlan]

  PilotMonitor* = object
    task: Option[MonitorTask]
    memories: seq[string]
    workstation: Option[WorkstationCell]

  WorkstationCell = object
    x, y, z: int

proc dumpHook(wire: var string, step: MonitorStep) =
  ## An unconfirmed step omits the ordinary inventory receipt.
  wire.dumpPresent(step)

proc dumpHook(wire: var string, task: MonitorTask) =
  ## Use the existing Task, Activity and structure monitor keys.
  wire.dumpPresent(task)

proc dumpHook*(wire: var string, monitor: PilotMonitor) =
  ## No active goal is explicitly null; no notes is an empty display list.
  wire.dumpPresent(monitor, ["task"])

proc pilotMonitor*(memory: JsonNode): PilotMonitor =
  ## Read only the fixed display fields from the open Lua memory document.
  let task = memory{"autopilot"}
  if task != nil and task.kind == JObject:
    result.task = some(fromJson($task, MonitorTask))
  let notes = memory{"autopilot_notes"}
  if notes != nil and notes.kind in {JArray, JObject}:
    result.memories = seq[string](fromJson($notes, LuaList[string]))
  let station = memory{"crafting_table"}
  if station != nil and station.kind == JObject:
    result.workstation = some(fromJson($station, WorkstationCell))
