## Describe the actor's observed state (position, inventory, active Nim task).

import
  std/[json, options],
  jsony,
  ../wire_fields,
  ./host_version

type
  ActorPosition* = object
    x*, y*, z*: Option[float64]

  ActorInventoryEntry* = object
    slot*: Option[int]
    item*: string
    count*: int

  ActorSnapshot* = object
    position*: Option[ActorPosition]
    inventory*: seq[ActorInventoryEntry]
    taskKind*: string
    taskStatus*: string
    bed*: Option[tuple[x,y,z:int]]

  ActorStatus* = object
    ok*: bool
    observed_at_tick*: int64
    minecraft_version*, name*, identity*: string
    position*: Option[ActorPosition]
    inventory*: seq[ActorInventoryEntry]
    mode*, task*, status*: Option[string]

proc dumpHook*(text: var string, position: ActorPosition) =
  ## Emit only present position axes.
  text.dumpPresent(position)

proc dumpHook*(text: var string, entry: ActorInventoryEntry) =
  ## Emit inventory item with slot and count.
  text.dumpPresent(entry)

proc dumpHook*(text: var string, status: ActorStatus) =
  ## Emit actor status cleanly for LLM and developer tools.
  text.dumpPresent(status, ["position", "mode", "task", "status"])

proc actorStatus*(memory: JsonNode, snapshot: ActorSnapshot, folk, recipient: string, tick: int64): ActorStatus =
  ## Build a concise status view from the live snapshot and actor memory.
  let displayName = if memory != nil and memory.kind == JObject:
    memory{"display_name"}.getStr(folk)
  else:
    folk
  let modeVal = if snapshot.taskKind != "" and snapshot.taskKind != "none":
    snapshot.taskKind
  elif memory != nil and memory.kind == JObject:
    memory{"mode"}.getStr("idle")
  else:
    "idle"
  ActorStatus(
    ok: true,
    observed_at_tick: tick,
    minecraft_version: minecraftVersion(),
    name: displayName,
    identity: folk,
    position: snapshot.position,
    inventory: snapshot.inventory,
    mode: some(modeVal),
    task: (if snapshot.taskKind != "" and snapshot.taskKind != "none": some(snapshot.taskKind) else: none(string)),
    status: (if snapshot.taskStatus != "": some(snapshot.taskStatus) else: some("idle"))
  )

proc actorStatusAnswer*(status: ActorStatus, tick: int64): ActorStatus =
  ## Stamp the observed tick onto the actor status.
  result = status
  result.observed_at_tick = tick

proc sameWork*(before, after: ActorStatus): bool =
  ## Compare whether two status snapshots represent the same active work.
  before.mode == after.mode and before.task == after.task and before.status == after.status
