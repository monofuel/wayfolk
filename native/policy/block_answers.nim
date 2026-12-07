## Exact Minecraft block facts and container outcomes from both hosts.

import
  std/options,
  ../wire_fields

type
  WorldStack* = object
    item: Option[string]
    slot, count, damage, maxDamage, maxCount, nutrition: Option[int]
    custom, food: Option[bool]

  ChestPeer = object
    x, y, z: Option[int]

  ClientCooking = object
    lit: Option[bool]
    progress: Option[int]

  BlockAnswer* = object
    ok, visible, visibilityKnown, open, powered, waterlogged, exactStackTransfer, containerProtected: Option[bool]
    chestLabelObserved, ore, requiresTool, fluidAdjacent, fallingAbove, neighborsStable: Option[bool]
    caneRootSupported: Option[bool]
    `block`, error, axis, facing, slabType, storageId, chestLabel, oreItem: Option[string]
    light, age, maxAge, containerSlots, burnTicks, cookTicks, cookTotalTicks, storedFuelTicks: Option[int]
    moved, harvested: Option[int]
    oreKinds, oreDrops, harvestTools, front, back: Option[seq[string]]
    items: Option[seq[WorldStack]]
    chestPeer: Option[ChestPeer]
    cooking: Option[ClientCooking]

  CraftAnswer* = object
    ok: Option[bool]
    item, error: Option[string]
    crafted, count: Option[int]

proc dumpHook*(wire: var string, value: WorldStack | ChestPeer | ClientCooking | BlockAnswer | CraftAnswer) =
  ## Retain real metadata and field omissions, including client-side furnace progress.
  wire.dumpPresent(value)
