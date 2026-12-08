## Bind ordinary torch preparation and recipe observations to the actor runtime.

import
  std/options,
  ../[lua53, lua_fields],
  torch

proc observedCount(L: PState; index: cint): Option[int] =
  ## Preserve an unavailable ordinary count as unknown.
  if L.kind(index) == TNUMBER: result = some(L.toInt(index).int)

proc luaTorchBatches(L: PState): cint {.cdecl.} =
  ## Keep the prior bundle's batch calculation during a native-first reload.
  L.pushinteger(torchBatches(L.toInt(1).int, L.toInt(2).int))
  1

proc luaTorchFuelPlan(L: PState): cint {.cdecl.} =
  ## Keep the prior bundle's observed fuel allocation.
  L.pushRecord(torchFuelPlan(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaTorchWork(L: PState): cint {.cdecl.} =
  ## Keep the prior bundle's fuel work decision during a native-first reload.
  L.pushRecord(torchWork(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc luaTorchAdmission(L: PState): cint {.cdecl.} =
  ## Quote the ordinary batches or report why they cannot be started.
  L.pushRecord(torchAdmission(L.toInt(1).int, L.observedCount(2)))
  1

proc luaBeginTorchFuel(L: PState): cint {.cdecl.} =
  ## Start with the two independently observed ordinary fuel counts.
  L.pushRecord(torchFuelTurn(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaTorchFuelReceipt(L: PState): cint {.cdecl.} =
  ## Fold the observed active fuel's count into the next acquisition turn.
  let turn = TorchFuelTurn(batches: L.intField(1, "batches").get(), coal: L.intField(1, "coal").get(),
    charcoal: L.intField(1, "charcoal").get(), pass: L.intField(1, "pass").get())
  L.pushRecord(torchFuelReceipt(turn, L.toString(2), L.observedCount(3)))
  1

proc luaTorchRecipeBudget(L: PState): cint {.cdecl.} =
  ## Request only the fuel and sticks allotted to this recipe pass.
  L.pushRecord(torchRecipeBudget(TorchFuelBatch(item: L.textField(1, "item"),
    batches: L.intField(1, "batches").get())))
  1

proc luaTorchRecipeGain(L: PState): cint {.cdecl.} =
  ## Decode the selected Minecraft recipe's verified output, or preserve its blocker.
  var batches, outputCount: int
  var complete = false
  if L.kind(1) == TTABLE:
    batches = L.intField(1, "batches").get(0)
    outputCount = L.intField(1, "output_count").get(0)
    complete = not L.boolField(1, "incomplete") and L.getfield(1, "missing") == TTABLE and L.rawLen(-1) == 0
  let issue = if L.kind(2) == TSTRING: some(L.toString(2)) else: none(string)
  let gain = torchRecipeGain(batches, outputCount, complete, issue)
  L.pushRecord(gain.count)
  L.pushRecord(gain.reason)
  2

proc luaTorchCraftOutput(L: PState): cint {.cdecl.} =
  ## Give the shared crafting executor an ordinary output target from the verified baseline.
  let target = torchCraftOutput(L.observedCount(1), L.toInt(2).int)
  L.pushRecord(target)
  if target.isNone:
    L.pushstring("ordinary carried torches are unverified")
    return 2
  1

proc luaTorchRemaining(L: PState): cint {.cdecl.} =
  ## Compare the wanted output against actual ordinary stock net of any caller reserve.
  L.pushRecord(torchRemaining(L.toInt(1).int, L.observedCount(2)))
  1

proc registerTorchCrafting*(L: PState) =
  ## Expose the shared torch preparation and output rules to actor adapters.
  L.register("nativeTorchBatches", luaTorchBatches)
  L.register("nativeTorchFuelPlan", luaTorchFuelPlan)
  L.register("nativeTorchWork", luaTorchWork)
  L.register("nativeTorchAdmission", luaTorchAdmission)
  L.register("nativeBeginTorchFuel", luaBeginTorchFuel)
  L.register("nativeTorchFuelReceipt", luaTorchFuelReceipt)
  L.register("nativeTorchRecipeBudget", luaTorchRecipeBudget)
  L.register("nativeTorchRecipeGain", luaTorchRecipeGain)
  L.register("nativeTorchCraftOutput", luaTorchCraftOutput)
  L.register("nativeTorchRemaining", luaTorchRemaining)
