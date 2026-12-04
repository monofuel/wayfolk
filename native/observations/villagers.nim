## Read-only observations of villagers and the actual availability of offers.

import
  std/options,
  jsony,
  ../wire_fields

type
  Villager = object
    id: int
    uuid, `type`: string
    x, y, z, distance: float64
    visible, named, baby, busy: bool
    profession: Option[string]
    level: Option[int]

  TradeStack = object
    item: string
    count: int
    custom: bool
    damage, maxDamage: Option[int]

  Offer = object
    index, uses, max_uses: int
    cost, cost_b, result: TradeStack
    out_of_stock: bool

  VillagerRead* = object
    ok: bool
    complete, truncated, offers_known: Option[bool]
    radius: Option[int]
    scope, dimension, offers_reason, error: Option[string]
    villagers: Option[seq[Villager]]
    offers: Option[seq[Offer]]
    observed_at_tick: Option[int64]

proc dumpHook(text: var string, villager: Villager) =
  ## Villager profession and level are absent for wandering traders.
  text.dumpPresent(villager)

proc dumpHook(text: var string, stack: TradeStack) =
  ## Emit wear only when supplied for a damageable item.
  text.dumpPresent(stack)

proc dumpHook(text: var string, read: VillagerRead) =
  ## An unavailable population or shop remains explicitly unknown.
  text.dumpPresent(read, ["villagers", "offers"])

proc villagerWire*(read: VillagerRead, tick: int64): string =
  ## Distinguish a complete visible group from a failed or truncated query.
  if not read.ok or read.villagers.isNone or read.truncated.isNone or read.offers_known.isNone:
    return toJson(VillagerRead(complete: some(false), offers_known: some(false),
      error: some("villager observations are unavailable")))
  var observed = read
  observed.complete = some(not read.truncated.get())
  observed.observed_at_tick = some(tick)
  toJson(observed)
