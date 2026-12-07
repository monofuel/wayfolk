## Read-only observations of villagers and the actual availability of offers.

import
  std/options,
  jsony,
  ../wire_fields,
  entity_sight

type
  Villager = object
    id: int
    uuid, `type`: string
    x, y, z, distance: float64
    visible, named, baby, busy: bool
    profession: Option[string]
    level: Option[int]

  TradeStack* = object
    item*: string
    count*: int
    custom: bool
    damage, maxDamage: Option[int]

  Offer = object
    index, uses, max_uses: int
    cost, cost_b, result: TradeStack
    out_of_stock: bool

  VillagerRead* = object
    ok*: bool
    complete, truncated, offers_known: Option[bool]
    radius: Option[int]
    scope, dimension, offers_reason, error: Option[string]
    villagers: Option[seq[Villager]]
    offers: Option[seq[Offer]]
    observed_at_tick: Option[int64]

  MerchantOffers* = object
    ok, offers_known: Option[bool]
    id: Option[int]
    uuid, error, scope: Option[string]
    offers: Option[seq[Offer]]

  TradeReceipt* = object
    ok, not_recorded: Option[bool]
    cancelled*: Option[bool]
    operation*: Option[string]
    error: Option[string]
    paid*, paid_b*, received*: Option[TradeStack]
    uses_before*, uses_after*: Option[int]

proc dumpHook(text: var string, villager: Villager) =
  ## Villager profession and level are absent for wandering traders.
  text.dumpPresent(villager)

proc dumpHook(text: var string, stack: TradeStack) =
  ## Emit wear only when supplied for a damageable item.
  text.dumpPresent(stack)

proc dumpHook*(text: var string, read: VillagerRead) =
  ## An unavailable population or shop remains explicitly unknown.
  text.dumpPresent(read, ["villagers", "offers"])

proc villagerQueryWire*(read: VillagerRead): string =
  ## Mirror the original server result saved in pending world queries.
  if read.offers_known.isSome: result.dumpPresent(read, ["offers"])
  else: result.dumpPresent(read)

proc dumpHook*(text: var string, read: MerchantOffers) =
  ## A real refused menu has null offers, while an observed empty menu has an empty list.
  text.dumpPresent(read, ["offers"])

proc dumpHook*(text: var string, receipt: TradeReceipt) =
  ## Preserve partial payment and durable operation identity without synthesizing a purchase.
  text.dumpPresent(receipt)

proc villagerAnswer*(read: VillagerRead, tick: int64): VillagerRead =
  ## Distinguish a complete visible group from a failed or truncated query.
  if not read.ok or read.villagers.isNone or read.truncated.isNone or read.offers_known.isNone:
    return VillagerRead(complete: some(false), offers_known: some(false),
      error: some("villager observations are unavailable"))
  var observed = read
  observed.complete = some(read.complete.get(true) and not read.truncated.get())
  observed.observed_at_tick = some(tick)
  observed

proc sightAnswer*(read: VillagerRead, farther: bool): SightAnswer =
  ## Summarize visible villagers and wandering traders by their actual types.
  if not read.ok or read.villagers.isNone:
    return unavailableSight(read.error.get("villager observations are unavailable"))
  var sightings: seq[Sighting]
  for villager in read.villagers.get():
    if villager.visible:
      sightings.add Sighting(kind: villager.`type`, distance: some(villager.distance))
  sightAnswer(sightings, read.complete.get(false), farther)
