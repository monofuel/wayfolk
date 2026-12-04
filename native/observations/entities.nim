## Game observations and receipts supplied by the Minecraft entity adapter.

import
  std/options,
  ../wire_fields

type
  ObservedEntity = object of RootObj
    id*: Option[int]
    uuid, `type`*: Option[string]
    x*, y*, z*, distance*: Option[float64]
    visible*: Option[bool]

  Animal = object of ObservedEntity
    named, leashed, passenger, baby, inLove: Option[bool]

  Hostile* = object of ObservedEntity
    health: Option[float64]
    attackable*, neutral*: Option[bool]
    target*: Option[int]

  EquipmentStack = object
    item, slot, nbt: Option[string]
    count, damage, maxDamage, defense: Option[int]
    custom, nbt_truncated: Option[bool]

  Equipment = object
    mainhand, offhand, feet, legs, chest, head: Option[EquipmentStack]

  SurvivalRead* = object
    ok, usingItem, hostiles_truncated: Option[bool]
    error, dimension: Option[string]
    health*, maxHealth*, saturation, attackCharge, x, y, z: Option[float64]
    food*: Option[int]
    experience: Option[int]
    equipment: Option[Equipment]
    hostiles*: Option[seq[Hostile]]

  LivestockRead* = object
    ok, truncated: Option[bool]
    dimension, error: Option[string]
    radius: Option[int]
    animals: Option[seq[Animal]]

  HeldUse* = object
    ok, usingItem: Option[bool]
    error, result: Option[string]
    held: Option[EquipmentStack]

  AttackRead* = object
    ok, performed, alive: Option[bool]
    reason, error: Option[string]
    healthBefore, healthAfter: Option[float64]

  NameRead* = object
    ok: Option[bool]
    name, error: Option[string]

proc dumpHook*(wire: var string, observed: Animal | Hostile | EquipmentStack | SurvivalRead | LivestockRead | HeldUse | AttackRead | NameRead) =
  ## Preserve absent observations and action fields without manufacturing values.
  wire.dumpPresent(observed)

proc dumpHook*(wire: var string, equipment: Equipment) =
  ## Vanilla publishes all six equipment cells; empty slots are explicit nulls.
  wire.dumpPresent(equipment, ["mainhand", "offhand", "feet", "legs", "chest", "head"])
