## Describe the actor's observed state and recipient-visible work.

import
  std/[json, options, tables],
  jsony,
  ../[food_storage, game_actions, wire_fields],
  lua_lists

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

  Job = object
    kind, phase: Option[string]

  Blocker = object
    reason: Option[string]
    at: Option[int64]
    x, z: Option[float64]
    fresh: Option[bool]

  NavigationBlocker = ref object
    case movement: bool
    of true: message: string
    of false: location: Blocker

  Equipment = object
    item: string
    count: int
    damage, maxDamage: Option[int]
    custom: Option[bool]

  Survival = object
    at: int64
    health: Option[float64]
    food, hostileCount: Option[int]
    equipment: Option[Table[string, Equipment]]
    dimension, phase: Option[string]
    fresh: Option[bool]

  PendingChat = object
    key, sender, stage: Option[string]
    recipient: string
    at: int64
    receivedAt: Option[int64]
    suspended: bool
    providerFailures: int

  PendingStatus = object
    key, sender: Option[string]
    phase: string
    waiting_ticks: int64
    accepted, automatic_retry: bool

  SavedRoutine = object
    name, scope, source: Option[string]
    owner: string
    outputs: Option[seq[RequestedItem]]
    successes: Option[int]

  Routine = object
    name, scope, source: Option[string]
    outputs: Option[seq[RequestedItem]]
    successful_runs: Option[int]

  Transfer = object
    error: Option[string]

  VisibleRequest = object
    case typedFood: bool
    of true:
      food: FoodRequest
      explicitNullRecipient: bool
    of false:
      otherRequest: JsonNode

  StatusMemory = object
    display_name, mode, job, active_chore, last_chore, homestead_status: Option[string]
    checkpoint: Option[Job]
    survival_state: Option[Survival]
    survival_blocker, navigation_blocker: Option[Blocker]
    movement_blocker: Option[string]
    pending_chats: LuaList[PendingChat]
    craft_skills: LuaList[SavedRoutine]
    transfer: Option[Transfer]

  ActorStatus* = object
    ok: bool
    observed_at_tick: int64
    minecraft_version, name, identity: string
    position: Option[ActorPosition]
    inventory: seq[ActorInventoryEntry]
    survival: Option[Survival]
    survival_blocker: Option[Blocker]
    mode, job, phase, chore, last_chore, upkeep_status, last_chore_result: Option[string]
    work_paused, transfer_pending, waiting_for_transfer_recovery: bool
    navigation_blocker: NavigationBlocker
    requests: seq[VisibleRequest]
    pending_interpretations: seq[PendingStatus]
    crafting_routines: seq[Routine]

proc renameHook(memo: var StatusMemory, key: var string) =
  ## Decode the internal saved slot names without exposing them to chat.
  case key
  of "__job": key = "checkpoint"
  of "__transfer": key = "transfer"
  else: discard

proc dumpHook(text: var string, position: ActorPosition) =
  ## Omit missing axes from older test and tooling snapshots.
  text.dumpPresent(position)

proc dumpHook(text: var string, entry: ActorInventoryEntry) =
  ## Preserve the cleared inventory and any known slot numbers.
  text.dumpPresent(entry)

proc dumpHook(text: var string, blocker: Blocker) =
  ## Include coordinates or freshness only when present in the reported blocker.
  text.dumpPresent(blocker)

proc dumpHook(text: var string, blocker: NavigationBlocker) =
  ## Older movement blockers are plain strings and navigation blockers are structured.
  if blocker == nil: text.add "null"
  elif blocker.movement: text.dumpHook(blocker.message)
  else: text.dumpHook(blocker.location)

proc dumpHook(text: var string, entry: Equipment) =
  ## Keep absent durability and custom metadata distinct from observed values.
  text.dumpPresent(entry)

proc dumpHook(text: var string, survival: Survival) =
  ## Preserve only the supplied survival readings.
  text.dumpPresent(survival)

proc dumpHook(text: var string, request: VisibleRequest) =
  ## Serialize the recipient-visible request in its established shape.
  if request.typedFood: text.writeFoodRequest(request.food, request.explicitNullRecipient)
  else: text.dumpHook(request.otherRequest)

proc dumpHook(text: var string, status: ActorStatus) =
  ## Keep the existing nulls for unsupported or unavailable status fields.
  text.dumpPresent(status, ["position", "survival_blocker", "mode", "job", "phase", "chore",
    "last_chore", "upkeep_status", "last_chore_result", "navigation_blocker"])

proc pendingStatus(chat: PendingChat, tick: int64): PendingStatus =
  ## Describe a waiting chat turn without exposing its private text.
  result = PendingStatus(key: chat.key, sender: chat.sender,
    waiting_ticks: max(0'i64, tick - chat.receivedAt.get(chat.at)), automatic_retry: not chat.suspended)
  if chat.suspended:
    result.phase = if chat.providerFailures >= 3: "model request failed; retained without starting work"
      else: "request not understood; retained without starting work"
  else:
    result.phase = case chat.stage.get("")
      of "action": "selecting the requested action"
      of "arguments": "checking the requested quantities or name"
      else: "interpreting the message"

proc actorStatus*(memory: JsonNode, snapshot: ActorSnapshot, folk, recipient: string, tick: int64): ActorStatus =
  ## Decode known status fields from Lua memory and preserve existing request receipts.
  let memo = fromJson($memory, StatusMemory)
  let job = memo.checkpoint.get(Job())
  let mode = memo.mode.get("")
  let movement = mode in ["stay", "come", "follow"]
  result = ActorStatus(ok: true, observed_at_tick: tick, minecraft_version: "1.20.1",
    name: memo.display_name.get(folk), identity: folk, position: snapshot.position,
    inventory: snapshot.inventory, survival: memo.survival_state,
    survival_blocker: memo.survival_blocker, mode: memo.mode, job: (if job.kind.isSome: job.kind else: memo.job),
    phase: job.phase, chore: memo.active_chore, last_chore: memo.last_chore, upkeep_status: memo.homestead_status,
    last_chore_result: memo.homestead_status, transfer_pending: memo.transfer.isSome,
    waiting_for_transfer_recovery: memo.transfer.isSome and memo.transfer.get().error.isSome)
  if memo.movement_blocker.isSome:
    result.navigation_blocker = NavigationBlocker(movement: true, message: memo.movement_blocker.get())
  elif memo.navigation_blocker.isSome:
    result.navigation_blocker = NavigationBlocker(movement: false, location: memo.navigation_blocker.get())
  if not movement and memo.checkpoint.isSome:
    result.mode = some(if job.phase.get("") == "resting": "waiting" else: "working")
  result.work_paused = movement and memo.checkpoint.isSome and
    not (mode in ["come", "follow"] and job.kind.get("") == "approach_player")
  case mode
  of "stay": result.upkeep_status = some("waiting as requested")
  of "come": result.upkeep_status = some("going to the requesting player")
  of "follow": result.upkeep_status = some("following the requesting player")
  else:
    if memo.active_chore.isSome:
      result.upkeep_status = some("running " & memo.active_chore.get() & "; " & job.phase.get(""))
    elif job.kind.get("") == "homestead" and job.phase.get("") != "resting":
      result.upkeep_status = some("checking base supplies; " & job.phase.get(""))
  if result.survival.isSome:
    let at = result.survival.get().at
    result.survival.get().fresh = some(at <= tick and tick - at <= 60)
  if result.survival_blocker.isSome:
    let at = result.survival_blocker.get().at.get(0)
    result.survival_blocker.get().fresh = some(at <= tick and tick - at <= 600)
  let requests = memory{"requests"}
  if requests != nil and requests.kind == JArray:
    for queued in requests:
      let owner = queued{"recipient"}
      if owner == nil or owner.kind == JNull or
          (owner.kind == JString and owner.getStr() in ["", recipient]):
        if queued{"kind"}.getStr() == "consolidate_food":
          result.requests.add VisibleRequest(typedFood: true, food: fromJson($queued, FoodRequest),
            explicitNullRecipient: owner != nil and owner.kind == JNull)
        else:
          result.requests.add VisibleRequest(typedFood: false, otherRequest: queued)
  var retrying = false
  for chat in seq[PendingChat](memo.pending_chats):
    if result.pending_interpretations.len >= 8: break
    if chat.recipient != "" and chat.recipient != recipient: continue
    result.pending_interpretations.add pendingStatus(chat, tick)
    retrying = retrying or not chat.suspended
  if result.pending_interpretations.len > 0 and memo.checkpoint.isNone and mode == "idle":
    result.mode = some(if retrying: "thinking" else: "waiting for clarification")
  for skill in seq[SavedRoutine](memo.craft_skills):
    if skill.scope.get("") == "shared" or (recipient != "" and skill.owner == recipient):
      result.crafting_routines.add Routine(name: skill.name, scope: skill.scope, source: skill.source,
        outputs: skill.outputs, successful_runs: skill.successes)

proc actorStatusWire*(status: ActorStatus, tick: int64): string =
  ## Encode the status for both the model and the developer interface.
  var status = status
  status.observed_at_tick = tick
  toJson(status)
