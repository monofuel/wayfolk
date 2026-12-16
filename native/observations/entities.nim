## Game observations and receipts supplied by the Minecraft entity adapter.

import
  std/options,
  ../wire_fields,
  entity_sight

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

  DeathRecord* = object
    dimension*: Option[string]
    x*, y*, z*: Option[float64]
    tick*, droppedCount*: Option[int]
    keepInventory*: Option[bool]

  SurvivalRead* = object
    ok, usingItem, hostiles_truncated, keepInventory*: Option[bool]
    onFire*, inLava*, fireResistant*, poisoned*, withered*: Option[bool]
    shieldBlocking*, shieldCooldown*, wearingGold*: Option[bool]
    canSleepNow*, isSleeping*, isNight*, isThundering*, hasBedSpawn*, underRoof*: Option[bool]
    error, dimension, difficulty*: Option[string]
    health*, maxHealth*, saturation, attackCharge, x, y, z: Option[float64]
    food*, experience*, timeOfDay*, dayCount*, blockLight*, skyLight*: Option[int]
    equipment: Option[Equipment]
    hostiles*: Option[seq[Hostile]]
    lastDeath*: Option[DeathRecord]

  LivestockRead* = object
    ok*, complete, truncated: Option[bool]
    dimension, scope, error: Option[string]
    observed_at_tick: Option[int64]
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

proc dumpHook*(wire: var string, observed: Animal | Hostile | EquipmentStack | DeathRecord | SurvivalRead | HeldUse | AttackRead | NameRead) =
  ## Preserve absent observations and action fields without manufacturing values.
  wire.dumpPresent(observed)

proc dumpHook*(wire: var string, equipment: Equipment) =
  ## Vanilla publishes all six equipment cells; empty slots are explicit nulls.
  wire.dumpPresent(equipment, ["mainhand", "offhand", "feet", "legs", "chest", "head"])

proc dumpHook*(wire: var string, read: LivestockRead) =
  ## An unavailable group is distinct from an observed empty group.
  wire.dumpPresent(read, ["animals"])

proc livestockAnswer*(read: LivestockRead, tick: int64): LivestockRead =
  ## Preserve the adapter's scope and explicit incompleteness.
  if not read.ok.get(false) or read.animals.isNone or read.truncated.isNone:
    return LivestockRead(ok: some(false), complete: some(false),
      error: some("livestock observations are unavailable"))
  result = read
  result.complete = some(read.complete.get(true) and not read.truncated.get())
  result.observed_at_tick = some(tick)

proc sightAnswer*(read: LivestockRead, farther: bool): SightAnswer =
  ## Summarize only the visible livestock returned by the server.
  if not read.ok.get(false) or read.animals.isNone:
    return unavailableSight(read.error.get("livestock observations are unavailable"))
  var sightings: seq[Sighting]
  for animal in read.animals.get():
    if animal.visible.get(false):
      sightings.add Sighting(kind: animal.`type`.get(""), distance: animal.distance)
  sightAnswer(sightings, read.complete.get(false), farther)
