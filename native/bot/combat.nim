## Survival hostile mob handling, per-mob combat tactics, gear-aware shelter retreat, and creeper-safe kiting (#14).
## Uses the Java Survival bridge (`survival`, `attackEntity`, `equipArmor`, `equipOffhand`,
## `raiseShield`, `shootBow`, `drinkMilk`, `deflectProjectile`, `findShelter`, `openDoor`, `closeDoor`):
## - Proper vanilla weapon recharge (`attackCharge >= 0.9` + per-weapon cooldown ticks) and hit-and-move spacing.
## - Real A* `stepNav` engagement around walls, fences, pillars, and doorways.
## - Gear-aware retreat: unarmed or low-HP bots seek a nearby roofed shelter and close its door behind them,
##   or sprint-kite away from live pursuers when no shelter is reachable.
## - Ranged mobs (Skeleton/Stray/Pillager/Drowned/Blaze): shield block while closing, drop to land full-charge
##   strikes, re-raise between swings (never holding shield against axe-wielding Vindicators/Piglin Brutes).
## - Creepers: never melee near chests/builds; lure well clear of structures, bow in open ground, and keep
##   handling secondary non-creeper threats without letting the creeper detonate.


import
  ./[combat_common, combat_replies, combat_steps, types]

export combat_replies.handleCombatReply, combat_steps.stepCombat

proc startCombat*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start active hostile defense, creeper-safe kiting, or gear-aware shelter/tactical retreat.
  let urgentCreeper = view.threatCreeperSwelling or (view.threatCreeper and view.threatDist <= 7.5'f32)
  let urgentTotem = view.health <= 8.0'f32 and view.findSlot("totem_of_undying") >= 0
  let initialPhase =
    if urgentTotem: cbEquipTotem
    elif urgentCreeper: cbKiteCreeper
    elif hasCarriedArmor(view) or (view.findSlot("shield") >= 0 and not view.hasShieldOffhand): cbEquipArmor
    else: cbPoll
  var initTarget = HostileEntry()
  if urgentCreeper:
    initTarget = HostileEntry(
      id: view.threatId.int,
      kind: "creeper",
      x: view.x + view.threatDx.float64,
      y: view.y,
      z: view.z + view.threatDz.float64,
      distance: view.threatDist.float64,
      height: 1.7,
      swelling: view.threatCreeperSwelling
    )
  task = BotTask(
    kind: tkCombat,
    status: if urgentCreeper: "kiting creeper away" else: "scanning for hostile mobs",
    startedTick: view.tick,
    deadlineTick: view.tick + 1200,
    combatPhase: initialPhase,
    combatTarget: initTarget,
    combatHealth: view.health.float64,
    combatFood: 20,
    combatAttackCharge: 1.0,
    combatRetreatTicks: 0,
    combatDefeated: 0,
    combatHits: 0,
    combatHasBow: hasBowAndArrows(view),
    combatHasPiglin: view.nonOverworld,
    combatUnarmed: not isArmedForCombat(view),
    combatAirSupply: 300,
    combatMaxAirSupply: 300,
    combatLastAttackTick: view.tick - 30,
    combatShelterChecked: false,
    replyRecipient: recipient
  )
