## Plan ordinary supplies and confirm carried progress for the same portal frame.

import
  std/[options, sequtils],
  ../storage_skills/[recipe_budget, transfer_recovery]

type
  PortalIgnition* = object
    ignitionSlot*, toolDamage*, toolMaxDamage*: int

  PortalSupplyState* = object
    active*, returned*, returning*, exhaustedTrip*, returnedTrip*: bool
    pendingCut*, pendingApproach*, pendingDig*, pendingTool*, pendingExit*, pendingTransfer*: bool
    item*: string

  PortalSupplyRecovery* = enum readSupplies, resumeObsidian, restockAfterReturn

  PortalMaterialNeed* = object
    item*: string
    count*: int

  PortalMaterialLedger* = object
    needed*, used*, fetched*, baseline*: int

  PortalSupplyBalance* = object
    target*, deficit*, keepStored*: int

  PortalSupplyAction* = enum portalStockReady, minePortalObsidian, craftPortalIgnition

  PortalSupplyContinuation* = object
    action*: PortalSupplyAction
    remaining*: int
    problem*: Option[string]

  PortalIgnitionOutput* = object
    item*: string
    count*, delivered*: int

  PortalObsidianPass* = object
    quantity*: Option[int]
    problem*: Option[string]
    before*, attempts*: int
    exhausted*: bool

  PortalMiningToolBlocker* = object
    reason*, notice*: string

  PortalMaterialTransfer* = object
    id*, before*, count*, moved*: Option[int]
    direction*, item*: string

const PortalMaterialNeeds* = [
  PortalMaterialNeed(item: "obsidian", count: 14),
  PortalMaterialNeed(item: "dirt", count: 3),
  PortalMaterialNeed(item: "flint_and_steel", count: 1)
]

proc portalSupplyRecovery*(state: PortalSupplyState): PortalSupplyRecovery =
  ## Resume pending physical work before admitting stock after a completed finite return.
  if not state.active or state.returned: return readSupplies
  if state.exhaustedTrip and state.returnedTrip and not state.returning and state.item == "obsidian" and
      not (state.pendingCut or state.pendingApproach or state.pendingDig or state.pendingTool or
      state.pendingExit or state.pendingTransfer):
    return restockAfterReturn
  resumeObsidian

proc portalMaterialLedger*(needed, carried, reserved: int): PortalMaterialLedger =
  ## Hold original reserved inventory when recording a newly prepared material.
  PortalMaterialLedger(needed: needed, baseline: min(carried, reserved))

proc portalMaterialTarget*(ledger: PortalMaterialLedger): int =
  ## Keep the reserved baseline and the exact remaining placement quantity together.
  ledger.baseline + ledger.needed - ledger.used

proc portalIgnitionTool*(item: string, custom: Option[bool], damage, maximum: int): bool =
  ## Keep the ordinary observed working tool distinct from named or last-use copies.
  item == "flint_and_steel" and custom == some(false) and damage >= 0 and maximum - damage >= 2

proc portalSupplyReserve*(reserved, outstanding: int): int =
  ## Apply the same strongest active hold during discovery and at the transfer guard.
  max(reserved, outstanding)

proc portalSupplyDeficit*(target, carried: int): int =
  ## Allow an observed withdrawal to report that the carried count exceeds the target.
  target - carried

proc portalSupplyBalance*(ledger: PortalMaterialLedger; carried, reserved: int): PortalSupplyBalance =
  ## Keep the original ledger target and leave any uncarried reserve in storage.
  let target = portalMaterialTarget(ledger)
  PortalSupplyBalance(target: target, deficit: portalSupplyDeficit(target, carried),
    keepStored: workshopStockBalance(carried, reserved).keepStored)

proc portalWithdrawalIssue*(failure: Option[string]; pending: bool): Option[string] =
  ## Keep a transfer in custody until its physical result and receipt are settled.
  if pending: return some(failure.get("the portal supply transfer is still pending"))
  failure

proc portalSupplyContinuation*(item: string; remaining: Option[int];
    failure: Option[string]): PortalSupplyContinuation =
  ## Route the observed ordinary shortfall and keep a source refusal on unresolved stock.
  if remaining.isNone:
    return PortalSupplyContinuation(problem: some(failure.get("cannot verify the ordinary portal supplies")))
  let count = remaining.get()
  if count <= 0: return
  if failure.isSome: return PortalSupplyContinuation(problem: failure)
  case item
  of "obsidian": PortalSupplyContinuation(action: minePortalObsidian, remaining: count)
  of "dirt":
    PortalSupplyContinuation(problem: some("need " & $count & " more ordinary dirt for the portal scaffold"))
  of "flint_and_steel": PortalSupplyContinuation(action: craftPortalIgnition, remaining: count)
  else: PortalSupplyContinuation(problem: some("the portal material requirement changed"))

proc preparePortalIgnitionOutput*(remaining: int; retained: Option[PortalIgnitionOutput]): Option[PortalIgnitionOutput] =
  ## Requote the measured deficit while keeping an existing ignition recipe and its holds.
  if remaining <= 0: return
  if retained.isSome and (retained.get().item != "flint_and_steel" or retained.get().delivered != 0): return
  some(PortalIgnitionOutput(item: "flint_and_steel", count: remaining))

proc portalIgnitionRecipeTarget*(output: PortalIgnitionOutput; recipe: string; batches, outputCount: int;
    carried: Option[int]; blocked, unsupported: Option[string]): tuple[target: Option[int], problem: string] =
  ## Count the exact additional production above all existing copies, including worn and named ones.
  if recipe.len == 0:
    return (none(int), blocked.get(unsupported.get("need an ordinary usable flint and steel")))
  if output.item != "flint_and_steel" or output.count <= 0 or output.delivered != 0 or
      batches <= 0 or outputCount <= 0 or batches < (output.count - 1) div outputCount + 1:
    return (none(int), "the ignition recipe no longer matches the portal supply")
  if carried.isNone or carried.get() < 0 or carried.get() > int.high - output.count:
    return (none(int), "cannot verify the carried ignition tools")
  (some(carried.get() + output.count), "")

proc confirmPortalIgnitionSupply*(target: int; usable: Option[int]; pending: bool): Option[string] =
  ## Clear recipe custody only after the actual usable count covers the retained target.
  let problem = portalWithdrawalIssue(none(string), pending)
  if problem.isSome: return problem
  if usable.isNone or usable.get() < target:
    return some("the usable ignition tool is not confirmed")

proc portalFrameHeld*(baseline, observed: Option[int]): Option[int] =
  ## A portal spends one observed ordinary obsidian above its original carried reserve.
  if baseline.isSome and observed.isSome and observed.get() > baseline.get(): result = baseline

proc portalMaterialCredit*(transfer: PortalMaterialTransfer; requestId, fetched: Option[int]):
    tuple[fetched: Option[int], problem: string] =
  ## Settle the exact withdrawal once, changing only the accepted material's fetched count.
  if requestId.isNone or transfer.id != requestId:
    return (none(int), "the portal transfer has no matching accepted request")
  if transfer.direction != "withdraw" or
      not PortalMaterialNeeds.anyIt(it.item == transfer.item) or
      transfer.count.get(0) <= 0 or transfer.moved.isNone or
      not validTransferConfirmation(transfer.moved.get(), transfer.count.get()):
    return (none(int), "invalid portal material withdrawal receipt")
  if fetched.isNone or transfer.before.get(-1) < 0 or transfer.before.get() > int.high - transfer.moved.get():
    return (none(int), "the portal transfer has no matching material receipt")
  let after = transfer.before.get() + transfer.moved.get()
  if fetched == some(after): return (none(int), "")
  if fetched != transfer.before:
    return (none(int), "the portal material receipt changed during withdrawal")
  (some(after), "")

proc nextPortalObsidianPass*(recovery: PortalSupplyRecovery; target: int;
    carried: Option[int]; prior: Option[PortalObsidianPass]): PortalObsidianPass =
  ## Count only a positive observed gain and retain the two-pass acquisition bound.
  if carried.isNone:
    return PortalObsidianPass(problem: some("ordinary portal supply metadata is unavailable"))
  let count = carried.get()
  if count >= target: return
  if recovery == restockAfterReturn: return PortalObsidianPass(exhausted: true)
  let attempts = prior.get(PortalObsidianPass()).attempts
  if prior.isSome and count <= prior.get().before:
    return PortalObsidianPass(problem: some("the acquired obsidian is not confirmed in ordinary inventory"))
  if attempts >= 2:
    return PortalObsidianPass(problem: some("the bounded obsidian work has not supplied the full portal yet"))
  PortalObsidianPass(quantity: some(portalSupplyDeficit(target, count)), before: count, attempts: attempts + 1)

proc portalObsidianTools*(active, returned: bool): Option[seq[string]] =
  ## Resume the owned mining work before starting another tool prerequisite.
  if not active or returned: result = some(@["diamond_pickaxe", "netherite_pickaxe"])

proc portalMiningToolBlocker*(reason: Option[string]; exhaustedReason, ingredient: string;
    exhausted, returned: bool): PortalMiningToolBlocker =
  ## Mention a diamond shortage only after that prerequisite search actually returned exhausted.
  result.reason = reason.get("cannot prepare a healthy diamond or netherite pickaxe for obsidian")
  result.notice = "I still need a usable diamond or netherite pickaxe to mine obsidian for the portal."
  if reason == some(exhaustedReason) and ingredient == "diamond" and exhausted and returned:
    result.notice = "The portal still needs obsidian. I couldn't find enough diamonds in the area I checked to make a pickaxe that can mine it."
