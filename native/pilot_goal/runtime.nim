## Keep the active Autopilot goal and its receipts across explicit handovers.

import
  std/[math, options, strutils],
  ../terrain_skills,
  ../furnace_skills/workshop,
  ../mining_skills/ore_kinds

type
  PilotControlState* = object
    exists*, planned*, pending*, retainsCut*: bool
    phase*, previous*: string

  PilotControlDecision* = object
    active*: Option[bool]
    phase*, detail*, previous*: string
    cancelTask*, clearActor*, clearInterpretation*, restartDiscovery*, submit*, newGoal*: bool
    error*: string

  PilotStepReceipt* = object
    requested*, harvested*: int
    target*: Option[int]
    treeStarted*, cutPending*, furnacePending*, extracting*: bool

  PilotOutputProgress* = object
    target*: int
    needsBaseline*, needsWork*: bool

  PilotOutputConfirmation* = object
    index*: int
    count*: Option[int]
    problem*: string

  PilotResourceSource* = enum
    carriedStock, discoverTree, harvestLog, digDirt, extractMineral, smeltMetal, craftRecipe

  PilotAcquisition* = object
    progress*: PilotOutputProgress
    source*: PilotResourceSource
    shortfall*: int

  PilotSupplyWork* = object
    acquire*, newBatch*: bool
    count*: int

  PilotTurn* = enum
    idle, waitForPlan, planUnavailable, startTask, stepTask

  PilotCell* = object
    x*, y*, z*: int

const MaxGoalLength = 1000

proc pilotControlDecision*(command, payload: string, state: PilotControlState): PilotControlDecision =
  ## Translate an explicit control into a state transition and adapter calls.
  let terminal = state.phase in ["done", "cancelled"]
  case command
  of "pause":
    result = PilotControlDecision(active: some(false), cancelTask: true, clearActor: true)
    if state.exists and not terminal:
      result.phase = "paused"
      result.previous = state.phase
      result.detail = if payload == "": "You have control. Resume when ready." else: payload
  of "cancel":
    result = PilotControlDecision(active: some(false), cancelTask: true, clearActor: true, clearInterpretation: true)
    if state.exists:
      result.phase = "cancelled"
      result.detail = "Task cancelled. You have control."
  of "goal":
    if payload.len notin 1 .. MaxGoalLength:
      result.error = "Enter a goal of at most 1000 characters."
    else:
      result = PilotControlDecision(active: some(true), cancelTask: true,
        clearInterpretation: true, submit: true, newGoal: true)
  of "resume":
    if not state.exists or terminal:
      result.error = "Enter a new goal."
    else:
      result.active = some(true)
      result.restartDiscovery = not state.retainsCut and (state.phase == "blocked" or state.previous == "blocked")
      if state.planned:
        result.phase = "working"
        result.detail = "Rechecking the world and your inventory before continuing."
      elif state.pending:
        result.phase = "planning"
        result.detail = "Waiting for the original interpretation."
      else:
        result.submit = true
  else: discard

proc pilotOutputProgress*(receipt: PilotStepReceipt, carried: int): PilotOutputProgress =
  ## A saved target counts once. In-flight world effects still need settlement.
  result.needsBaseline = receipt.target.isNone()
  result.target = receipt.target.get(carried + receipt.requested)
  result.needsWork = carried < result.target or receipt.treeStarted or receipt.cutPending or receipt.furnacePending or
    (receipt.extracting and receipt.harvested < receipt.requested)

proc pilotOutputConfirmation*(item: string, target: Option[int],
    carried, currentIndex: int): PilotOutputConfirmation =
  ## Advance the saved goal only after a fresh reading meets its original target.
  result.index = currentIndex
  if target.isNone or carried < target.get():
    result.problem = "The requested " & item & " amount was not confirmed in your inventory."
    return
  result.count = some(carried)
  inc result.index

proc pilotAcquisition*(item: string, receipt: PilotStepReceipt, carried: int): PilotAcquisition =
  ## Use the same retained target for the final output and for in-flight prerequisites.
  result.progress = pilotOutputProgress(receipt, carried)
  if not result.progress.needsWork: return
  result.shortfall = max(1, result.progress.target - carried)
  result.source = case item
    of "logs": discoverTree
    of "dirt": digDirt
    of "cobblestone": extractMineral
    else:
      if item.endsWith("_log"): harvestLog
      elif item.miningFamily() != "": extractMineral
      elif item.isWorkshopMetal(): smeltMetal
      else: craftRecipe

proc pilotSupplyWork*(hasBatch, pendingCut: bool, requested, harvested, target, carried: int): PilotSupplyWork =
  ## Keep an unsettled cut even when an inventory observation meets the target.
  if carried >= target and not pendingCut: return
  result.acquire = true
  result.newBatch = not hasBatch or (not pendingCut and harvested >= requested)
  if result.newBatch: result.count = max(0, target - carried)

proc farthestBuildCell*(low, high: PilotCell, feet: Feet): PilotCell =
  ## Use the opposite corner to confirm that the entire original worksite can be read.
  proc far(a, b: int, at: float): int =
    if abs(b.float - at) > abs(a.float - at): b else: a
  PilotCell(x: far(low.x, high.x, feet.x), y: far(low.y, high.y, feet.y), z: far(low.z, high.z, feet.z))

proc recordedWalkSupport*(feet: Feet): string =
  ## Keep the exact support coordinate used by the walking adapter.
  $floor(feet.x).int & "," & $(floor(feet.y + 0.05).int - 1) & "," & $floor(feet.z).int

proc pilotTurn*(phase: string, awaitingPlan, hasTask: bool): PilotTurn =
  ## Advance only after explicit activation and while the original goal is working.
  case phase
  of "planning":
    if awaitingPlan: waitForPlan else: planUnavailable
  of "working":
    if hasTask: stepTask else: startTask
  else: idle
