## Choose workshop actions from freshly observed furnace slots.

import
  std/[options, strutils],
  ./batch

type
  FurnaceContents* = object
    input*, fuel*, output*: Option[FurnaceStack]

  WorkshopStart* = object
    startup*: Option[FurnaceBatch]
    input*, existingFuel*, problem*: string
    amount*: int

  WorkshopCollection* = object
    count*: int
    problem*: string

  WorkshopFuelRead* = object
    fuel*: Option[FurnaceStack]
    problem*: string

  CharcoalRead* = object
    hasInput*, hasOutput*: bool
    available*: int
    problem*: string

const
  MetalRecipes* = [
    ("raw_iron", "iron_ingot"), ("iron_ore", "iron_ingot"), ("deepslate_iron_ore", "iron_ingot"),
    ("raw_copper", "copper_ingot"), ("copper_ore", "copper_ingot"), ("deepslate_copper_ore", "copper_ingot"),
    ("raw_gold", "gold_ingot"), ("gold_ore", "gold_ingot"), ("deepslate_gold_ore", "gold_ingot")]
  ProtectedInput = "the furnace has custom or unverified input; I left it in place"
  ProtectedFuel = "the furnace has custom or unverified fuel; I left it in place"
  ProtectedOutput = "the furnace has custom or unverified output; I left it in place"

proc furnaceContents*(stacks: openArray[FurnaceStack]): FurnaceContents =
  for stack in stacks:
    case stack.slot
    of 0: result.input = some(stack)
    of 1: result.fuel = some(stack)
    of 2: result.output = some(stack)
    else: discard

proc ordinaryMetalOutput*(stack: FurnaceStack): bool =
  stack.item.endsWith("_ingot") and stack.ordinary and stack.count > 0

proc metalOutput(item: string): string =
  for (input, output) in MetalRecipes:
    if item == input: return output

proc isWorkshopMetal*(item: string): bool =
  ## These are the metals supported by the ordinary supplied-ore and player furnace paths.
  for (_, output) in MetalRecipes:
    if item == output: return true

proc workshopStart*(contents: FurnaceContents, wanted: string, counted: bool): WorkshopStart =
  ## Settle old output independently before considering inputs for the new order.
  if contents.output.isSome:
    let stack = contents.output.get()
    if not stack.ordinaryMetalOutput():
      return WorkshopStart(problem: ProtectedOutput)
    return WorkshopStart(startup: some(FurnaceBatch(output: stack.item, remaining: stack.count)))
  if contents.fuel.isSome:
    let fuel = contents.fuel.get()
    if not fuel.ordinary: return WorkshopStart(problem: ProtectedFuel)
    result.existingFuel = fuel.item
  if contents.input.isNone: return
  let stack = contents.input.get()
  if counted: return WorkshopStart(problem: "the furnace already holds input from an earlier batch")
  if not stack.ordinary: return WorkshopStart(problem: ProtectedInput)
  let output = metalOutput(stack.item)
  if output == "": return WorkshopStart(problem: "the furnace is already processing another material")
  if wanted != "" and wanted != output: return WorkshopStart(problem: "the furnace is processing a different metal")
  result.input = stack.item
  result.amount = min(SmeltBatchCapacity, stack.count)

proc workshopFuelRead*(contents: FurnaceContents): WorkshopFuelRead =
  if contents.input.isSome and not contents.input.get().ordinary: return WorkshopFuelRead(problem: ProtectedInput)
  if contents.fuel.isSome and not contents.fuel.get().ordinary: return WorkshopFuelRead(problem: ProtectedFuel)
  WorkshopFuelRead(fuel: contents.fuel)

proc workshopCollection*(contents: FurnaceContents, batch: FurnaceBatch, startup: bool): WorkshopCollection =
  if not startup and contents.input.isSome:
    let input = contents.input.get()
    if not input.ordinary: return WorkshopCollection(problem: ProtectedInput)
    if input.item != batch.input:
      return WorkshopCollection(problem: "the furnace input changed during metal smelting")
  if contents.output.isNone: return
  let output = contents.output.get()
  if output.item != batch.output:
    return WorkshopCollection(problem: "the furnace output changed during metal smelting")
  if batch.remaining <= 0: return
  if not output.ordinary: return WorkshopCollection(problem: ProtectedOutput)
  result.count = min(output.count, batch.remaining)

proc charcoalRead*(contents: FurnaceContents; expectedInput: string; wanted: int): CharcoalRead =
  ## Read the existing fuel upkeep batch without crediting unrelated or custom output.
  result.hasInput = contents.input.isSome
  result.hasOutput = contents.output.isSome
  if expectedInput != "" and result.hasInput and contents.input.get().item != expectedInput:
    result.problem = "the furnace input changed during charcoal smelting"
    return
  if result.hasOutput:
    let output = contents.output.get()
    if output.item != "charcoal" or not output.ordinary:
      result.problem = "the furnace has other or protected output; I left it in place"
      return
    result.available = min(output.count, max(0, wanted))

proc workshopFurnaceDeadline*(now: int64; remaining: int): int64 =
  ## Keep the existing workshop observation margin for charcoal and metals.
  now + 300'i64 * remaining.int64 + 200
