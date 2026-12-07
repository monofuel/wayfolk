## Plan the exact block offsets for supported player-requested structures.

import std/options

type
  StructureSpec* = object
    shape*: string
    width*, height*, depth*: int

  StructureSupplyLedger* = object
    baseline*, fetched*, mined*, used*: int

  StructureSupplyRead* = object
    deficit*: Option[int]
    ready*: bool
    reason*: string

  StructureQuarryState* = enum
    noQuarry, resumeQuarry, returnedQuarry, exhaustedQuarry

  StructureQuarryAction* = enum
    suppliesReady, ordinaryStockNeeded, quarryMore, quarrySearchExhausted, quarryBlocked

  StructureQuarryPlan* = object
    action*: StructureQuarryAction
    reason*: string

proc structureProblem*(spec: StructureSpec): string =
  ## Validate the shape dimensions before any terrain or material is changed.
  let (w, h, d) = (spec.width, spec.height, spec.depth)
  if w < 1 or h < 1 or d < 1: return "invalid structure dimensions"
  if w > 9 or d > 9 or h > 5: return "structure exceeds the bounded building size"
  case spec.shape
  of "pyramid":
    if w != d or w mod 2 != 1 or h > (w + 1) div 2:
      return "a stepped pyramid needs an odd square base and a fitting height"
  of "platform":
    if h != 1: return "a platform is one block high"
  of "wall":
    if w != 1 and d != 1: return "a wall needs a one-block thickness"
  else:
    return "unsupported structure shape"

proc structureCells*(spec: StructureSpec): seq[tuple[x, y, z: int]] =
  ## Return the original bottom-up placement order with one entry per block.
  let problem = structureProblem(spec)
  if problem != "": raise newException(ValueError, problem)
  for y in 0..<spec.height:
    let inset = if spec.shape == "pyramid": y else: 0
    for x in inset..<spec.width - inset:
      for z in inset..<spec.depth - inset:
        result.add (x, y, z)

proc structureSupplyRead*(ledger: StructureSupplyLedger, carried: Option[int], needed: int): StructureSupplyRead =
  ## Credit only confirmed acquisitions that still exist above the held baseline.
  if carried.isNone:
    return StructureSupplyRead(reason: "ordinary building inventory is unavailable")
  if carried.get() < ledger.baseline:
    return StructureSupplyRead(reason: "the original carried building stock changed")
  let credited = min(carried.get() - ledger.baseline, ledger.fetched + ledger.mined - ledger.used)
  StructureSupplyRead(deficit: some(needed - credited), ready: credited >= needed)

proc structureQuarryState*(started, returned, tripExhausted, tripReturned, pendingCut: bool): StructureQuarryState =
  ## An issued cut or an unfinished return still needs its original receipt.
  if not started: return noQuarry
  if tripExhausted and tripReturned and not pendingCut: return exhaustedQuarry
  if returned: returnedQuarry else: resumeQuarry

proc structureQuarryPlan*(item: string, state: StructureQuarryState, deficit, passes: int,
    previousDeficit: Option[int]): StructureQuarryPlan =
  ## Continue only the remaining original material requirement after confirmed progress.
  if previousDeficit.isSome and deficit >= previousDeficit.get():
    return StructureQuarryPlan(action: quarryBlocked, reason: "the acquired cobblestone was not confirmed in ordinary inventory")
  if deficit <= 0: return StructureQuarryPlan(action: suppliesReady)
  if item != "cobblestone": return StructureQuarryPlan(action: ordinaryStockNeeded)
  if state == exhaustedQuarry:
    return StructureQuarryPlan(action: quarrySearchExhausted)
  if passes >= 2:
    return StructureQuarryPlan(action: quarryBlocked,
      reason: "some cobblestone is ready at the building site; more exposed stone is still needed")
  StructureQuarryPlan(action: quarryMore)
