## RPG Party Mode coordinator facade (docs/party.md).
## Splits shared helpers (`party_common`), async query replies (`party_replies`), and per-tick stepping (`party_steps`).

import
  std/[strformat, strutils],
  ./[party_common, party_replies, party_steps, types]

export
  party_common.normalizePartyRole, party_common.normalizePartyGoal,
  party_common.partyCompanionRank, party_common.findLeader,
  party_replies.handlePartyReply, party_steps.stepParty

proc startParty*(task: var BotTask, view: ActorView, leader: string, role = "buddy",
    goal = "escort", oreTarget = "", recipient = "") =
  ## Join the leader's RPG party with the requested role, shared objective, and optional ore focus.
  let normRole = normalizePartyRole(role)
  let normGoal = normalizePartyGoal(goal)
  let normOre = if oreTarget.strip() != "": normalizeOrePattern(oreTarget)
    elif normGoal == "mine_assist": "diamond_ore"
    else: ""
  let initPhase =
    if hasPartyArmor(view): ptEquipArmor
    elif view.findSlot("shield") >= 0 and not view.hasShieldOffhand: ptEquipShield
    else: ptPoll
  task = BotTask(
    kind: tkParty,
    status: &"in {leader}'s party ({normRole}/{normGoal})",
    startedTick: view.tick,
    deadlineTick: int64.high,
    partyPhase: initPhase,
    partyLeader: leader.strip(),
    partyRole: normRole,
    partyGoal: normGoal,
    partyOreTarget: normOre,
    partyLastPollTick: view.tick - 100,
    partyLastTorchTick: view.tick - 100,
    partyLastOreScanTick: view.tick - 100,
    partyLastAttackTick: view.tick - 30,
    partyLastShotTick: view.tick - 30,
    partyCreeperWarnTick: view.tick - 300,
    partyBlockLight: 15,
    partySkyLight: 15,
    partyAttackCharge: 1.0,
    partyHealth: view.health.float64,
    partyHasBow: hasPartyBowAndArrows(view),
    partyUnarmed: not isPartyArmed(view),
    replyRecipient: recipient
  )
