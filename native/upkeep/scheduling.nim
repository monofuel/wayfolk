## Schedule routine chores and resume actual batches using retained outcomes.

import
  std/[options, tables],
  ../upkeep,
  chore_outcome

type
  ChorePlan* = object
    choice*: string
    resources*: Option[string]
    cooling*: Option[bool]

  ChoreObservation* = object
    stockFacts*: string
    delivery*: Option[string]
    tick*: int
    timberReady*, pendingTimber*, expandingFarm*: bool

  ChoreAdmission* = object
    choice*, resources*: string
    cooling*, stageTimber*, keepPlan*: bool
    rebase*: seq[string]

const ChoreCooldown = 6000

proc choreAdmission*(offered: Table[string, bool], blocked: Table[string, BlockedChore],
    observed: ChoreObservation, previous: ChorePlan): ChoreAdmission =
  ## Filter unchanged blockers, then use the existing chore order on the remaining work.
  result.resources = resourceKey(observed.stockFacts)
  var options = offered
  for choice, blocker in blocked:
    if not options.getOrDefault(choice): continue
    let same = if blocker.delivery.isSome: blocker.delivery == observed.delivery
      else: blocker.state.isSome and resourceKey(blocker.state.get()) == result.resources
    if not same: continue
    if blocker.tick > observed.tick: result.rebase.add choice
    if observed.tick - blocker.tick < ChoreCooldown:
      options.del(choice)
      result.cooling = true
  if options.len == 0:
    let prior = blocked.getOrDefault("stage_timber")
    result.stageTimber = observed.timberReady and (prior.state.isNone or
      resourceKey(prior.state.get()) != result.resources or observed.tick < prior.tick or
      observed.tick - prior.tick >= ChoreCooldown)
    options["wait"] = true
  result.choice = nextUrgentChore(options, observed.pendingTimber, observed.expandingFarm)
  if result.choice == "": result.choice = nextRoutineChore(options)
  result.keepPlan = options.getOrDefault("wait") and previous.choice == "wait" and
    previous.cooling == some(result.cooling) and previous.resources.isSome and
    resourceKey(previous.resources.get()) == result.resources

proc retainedChore*(balancePurpose: string, delivery: Option[string],
    blocked: Table[string, BlockedChore], tick: int): ChoreAdmission =
  ## Finish actual held stock before an unrelated survey, respecting the cooldown for this batch.
  let choice = case balancePurpose
    of "worksite_timber": "stage_timber"
    of "drop_off": "sort_drop_off"
    else: ""
  if choice != "":
    let prior = blocked.getOrDefault(choice)
    if choice notin blocked or tick < prior.tick or tick - prior.tick >= ChoreCooldown:
      result.choice = choice
      return
  if delivery.isNone: return
  let prior = blocked.getOrDefault("smelt_metals")
  if prior.delivery == delivery and prior.tick > tick:
    result.rebase.add "smelt_metals"
    return
  if prior.delivery != delivery or tick - prior.tick >= ChoreCooldown:
    result.choice = "smelt_metals"
    result.resources = "owned metal delivery " & delivery.get()
