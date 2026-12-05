## Plan the ordinary fuel and batch size for vanilla torch recipes.

type
  TorchFuelBatch = object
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

proc torchBatches*(target, carried: int): int =
  ## A vanilla torch recipe yields four torches per fuel and stick.
  let deficit = max(0, target - carried)
  deficit div 4 + ord(deficit mod 4 != 0)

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
