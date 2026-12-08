## Plan the ordinary fuel and batch size for vanilla torch recipes.

import
  std/[options, tables]

type
  TorchFuelBatch* = object
    item*: string
    batches*: int

  TorchFuelPlan* = object
    fuels*: seq[TorchFuelBatch]
    missing*: int

  TorchWorkKind = enum
    twCraft = "craft", twFetch = "fetch", twCharcoal = "charcoal", twShort = "short"

  TorchWork* = object
    action*: TorchWorkKind
    item*: string
    wanted*, nextPass*: int
    fuels*: seq[TorchFuelBatch]

  TorchAdmission* = object
    batches*: int
    reason*: Option[string]

  TorchFuelTurn* = object
    batches*, coal*, charcoal*, pass*: int
    work*: TorchWork

  TorchRecipeBudget* = object
    ingredients*: seq[string]
    available*: Table[string, int]
    count*: int

  TorchCraftOutput* = object
    ordinary*: int

const
  TorchesPerBatch = 4
  MaxTorchBatches = 32

proc torchRemaining*(target: int; ordinary: Option[int]): Option[int] =
  ## Compare the requested quantity only against known ordinary stock.
  if ordinary.isSome: result = some(max(0, target - ordinary.get()))

proc torchBatches*(target, carried: int): int =
  ## A vanilla torch recipe yields four torches per fuel and stick.
  let deficit = max(0, target - carried)
  deficit div TorchesPerBatch + ord(deficit mod TorchesPerBatch != 0)

proc torchAdmission*(target: int; ordinary: Option[int]): TorchAdmission =
  ## Admit only the unchanged batch limit, after confirming the ordinary stock baseline.
  if ordinary.isNone:
    return TorchAdmission(reason: some("ordinary carried torches are unverified"))
  let batches = torchBatches(target, ordinary.get())
  if batches > MaxTorchBatches:
    return TorchAdmission(reason: some("need a smaller torch batch"))
  TorchAdmission(batches: batches)

proc torchFuelPlan*(batches, coal, charcoal: int): TorchFuelPlan =
  ## Allocate available ordinary fuel across the two separate recipes.
  result.missing = max(0, batches)
  for (item, count) in [("coal", coal), ("charcoal", charcoal)]:
    let use = min(result.missing, max(0, count))
    if use > 0:
      result.fuels.add TorchFuelBatch(item: item, batches: use)
      result.missing -= use

proc torchWork*(batches, coal, charcoal, pass: int): TorchWork =
  ## Try observed coal and charcoal sources once before making the exact shortfall.
  let plan = torchFuelPlan(batches, coal, charcoal)
  if plan.missing == 0: return TorchWork(action: twCraft, fuels: plan.fuels)
  case pass
  of 0: TorchWork(action: twFetch, item: "coal", wanted: batches - max(0, charcoal), nextPass: 1)
  of 1: TorchWork(action: twFetch, item: "charcoal", wanted: batches - max(0, coal), nextPass: 2)
  of 2: TorchWork(action: twCharcoal, item: "charcoal", wanted: plan.missing, nextPass: 3)
  else: TorchWork(action: twShort)

proc torchFuelTurn*(batches, coal, charcoal: int; pass = 0): TorchFuelTurn =
  ## Keep the observed fuel counts and the next request together across yields.
  TorchFuelTurn(batches: batches, coal: coal, charcoal: charcoal, pass: pass,
    work: torchWork(batches, coal, charcoal, pass))

proc torchFuelReceipt*(turn: TorchFuelTurn; item: string; ordinary: Option[int]): Option[TorchFuelTurn] =
  ## Advance the active acquisition pass using only the observed count of the requested fuel.
  let work = torchWork(turn.batches, turn.coal, turn.charcoal, turn.pass)
  if work.action notin {twFetch, twCharcoal} or work.item != item or ordinary.isNone: return
  let
    coal = if item == "coal": ordinary.get() else: turn.coal
    charcoal = if item == "charcoal": ordinary.get() else: turn.charcoal
  some(torchFuelTurn(turn.batches, coal, charcoal, work.nextPass))

proc torchRecipeBudget*(batch: TorchFuelBatch): TorchRecipeBudget =
  ## Ask for the exact sticks and selected fuel for this batch of the observed torch recipe.
  TorchRecipeBudget(ingredients: @[batch.item, "stick"], count: batch.batches * TorchesPerBatch,
    available: {batch.item: batch.batches, "stick": batch.batches}.toTable)

proc torchRecipeGain*(batches, outputCount: int; complete: bool; issue: Option[string]):
    tuple[count: Option[int], reason: Option[string]] =
  ## Use only the selected, complete recipe's output for the ordinary target.
  if complete and batches > 0 and outputCount > 0:
    result.count = some(batches * outputCount)
  else:
    result.reason = some(issue.get("need ordinary fuel and sticks for torches"))

proc torchCraftOutput*(ordinary: Option[int]; gain: int): Option[TorchCraftOutput] =
  ## Request the actual increase over a confirmed ordinary carried count.
  if ordinary.isSome: result = some(TorchCraftOutput(ordinary: ordinary.get() + gain))
