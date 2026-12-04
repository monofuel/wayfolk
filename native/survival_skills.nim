## Minecraft survival decisions over freshly observed enemies and player state.

import
  std/[math, options, sets, tables],
  observations/entities

type
  HostileDelay* = object
    untilAt*, health*, x*, y*, z*: float64
    hidden*: bool

  DefensiveResponse* = object
    retreat*, sprint*, ranged*: bool

  RetreatOffset* = object
    x*, z*: float64

proc deferHostile*(enemy: Hostile, tick, health: float64): HostileDelay =
  ## Reconsider a hidden target when it moves, becomes visible or damages the actor.
  HostileDelay(untilAt: tick + 100, health: health, hidden: not enemy.visible.get(false),
    x: enemy.x.get(0), y: enemy.y.get(0), z: enemy.z.get(0))

proc staleHostileDelays*(enemies: openArray[Hostile], delays: Table[int, HostileDelay],
    tick: float64): seq[int] =
  ## Forget entities no longer observed and expired visible targets.
  var observed = initHashSet[int]()
  for enemy in enemies:
    if enemy.id.isSome: observed.incl enemy.id.get()
  for id, delay in delays:
    if id notin observed or (tick >= delay.untilAt and not delay.hidden):
      result.add id

proc cooling(enemy: Hostile, delay: HostileDelay, tick, health: float64): bool =
  let
    visible = enemy.visible.get(false)
    x = enemy.x.get(0) - delay.x
    y = enemy.y.get(0) - delay.y
    z = enemy.z.get(0) - delay.z
    unchangedHidden = delay.hidden and not visible and x*x + y*y + z*z <= 4
  (tick < delay.untilAt or unchangedHidden) and health >= delay.health and
    not (visible and (enemy.distance.get(Inf) <= 3 or delay.hidden))

proc selectThreat*(enemies: openArray[Hostile], delays: Table[int, HostileDelay],
    actor: int, tick, health: float64): Option[int] =
  ## Preserve observed order except for the immediate danger of a creeper.
  for index, enemy in enemies:
    if enemy.id.isNone: continue
    let id = enemy.id.get()
    if id in delays and enemy.cooling(delays[id], tick, health): continue
    let
      kind = enemy.`type`.get("")
      passive = enemy.neutral.get(false) or kind in ["enderman", "zombified_piglin", "piglin"]
      close = enemy.visible.get(false) and enemy.distance.get(Inf) <= 6
    if enemy.target != some(actor) and (not close or passive): continue
    if kind == "creeper" and close: return some(index)
    if result.isNone: result = some(index)

proc defensiveResponse*(enemy: Hostile, view: SurvivalRead, actor: int): DefensiveResponse =
  ## Choose the defensive action and sprint only when the actor can actually sprint.
  var nearby = 0
  for mob in view.hostiles.get(@[]):
    if mob.distance.get(Inf) <= 8 and
        (mob.target == some(actor) or (mob.visible.get(false) and not mob.neutral.get(false))):
      inc nearby
  let kind = enemy.`type`.get("")
  result.ranged = kind in ["skeleton", "witch"]
  result.retreat = view.health.get(0) <= 8 or view.food.get(0) <= 6 or
    enemy.attackable == some(false) or kind == "creeper" or result.ranged or nearby > 2
  result.sprint = kind == "creeper" and enemy.visible.get(false) and
    enemy.distance.get(Inf) <= 6 and view.food.get(0) > 6

proc retreatOffsets*(x, z: float64, enemy: Hostile): array[3, RetreatOffset] =
  ## Offer the direct escape first, followed by the same two side approaches.
  var
    dx = x - enemy.x.get(x)
    dz = z - enemy.z.get(z)
    length = sqrt(dx*dx + dz*dz)
  if length < 0.5: (dx, dz, length) = (1.0, 0.0, 1.0)
  for index, side in [0.0, 4.0, -4.0]:
    result[index] = RetreatOffset(x: dx / length * 8 - dz / length * side,
      z: dz / length * 8 + dx / length * side)

proc mayCounterstrike*(enemy: Hostile): bool =
  ## Check physical melee reach and avoid swinging at explosive mobs.
  enemy.visible.get(false) and enemy.distance.get(Inf) <= 2.5 and
    enemy.attackable != some(false) and enemy.`type`.get("") != "creeper"

proc needsCare*(view: SurvivalRead): bool =
  ## Eat when hungry enough, or when food would allow natural recovery.
  let food = view.food.get(20)
  food < 18 and (food <= 16 or view.health.get(0) < view.maxHealth.get(0))
