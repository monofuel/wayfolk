## Do not deposit pre-carried ore or create replacement chests after routine pickups.
import
  std/[json, options, tables],
  bot/[death_recovery, party, types]

var
  input: ActorInput
  query: Option[BotQueryReq]
  t: BotTask
  v = ActorView(inventory: @[InvItem(item:"lapis_lazuli",count:20), InvItem(item:"raw_iron",count:3)])
for recipient in ["", "visitor"]:
  let initial = v
  t.startSalvageDrops(v, recipient = recipient)
  v.inventory.add InvItem(item:"chest",count:1)
  v.inventory.add InvItem(item:"oak_sign",count:1)
  for tick in 1..9:
    v.tick = tick
    t.stepSalvageDrops(v,input,query,initTable[string,int32]())
    if t.finished: break
  doAssert t.finished and query.isNone and t.salvageCollected == 2
  doAssert "lapis_lazuli" notin t.salvageItems and "raw_iron" notin t.salvageItems
  v = initial

t.startSalvageDrops(v)
v.drops = @[DropInfo(x:1,item:"dirt",count:5), DropInfo(x:6,item:"diamond",count:8)]
t.stepSalvageDrops(v,input,query,initTable[string,int32]())
doAssert t.targetPos == (6,0,0)
t.clearCells = @[(6,0,0)]
t.stepSalvageDrops(v,input,query,initTable[string,int32]())
doAssert t.clearCells.len == 0 and t.salvagePhase == svSweep

# A dropped container far behind the actor must not delay storing the recovered contents.
t.startSalvageDrops(ActorView(), repairCrater = true)
t.salvageCenter = some((0,0,0))
t.pickupTicks = 60
v.x = 8
v.drops = @[DropInfo(x:0,item:"chest",count:1)]
v.inventory = @[InvItem(item:"diamond",count:8)]
t.stepSalvageDrops(v,input,query,initTable[string,int32]())
doAssert query.get.kind == "survival"
query = none(BotQueryReq)
t.handleSalvageReply(v, "survival", """{"difficulty":"normal"}""")
doAssert t.salvagePhase == svFindChest
doAssert t.salvageItems == @["diamond"]

# A stale policy default must not allow a remote deposit before Peaceful is known.
for reply in ["", """{"difficulty":"peaceful"}"""]:
  t.startSalvageDrops(ActorView(), repairCrater = true)
  t.pickupTicks = 60
  t.stepSalvageDrops(v,input,query,initTable[string,int32]())
  doAssert query.get.kind == "survival"
  query = none(BotQueryReq)
  t.handleSalvageReply(v, "survival", reply)
  doAssert t.finished and t.targetChest.isNone

# One block below the floor, a bounced stack can remain above ordinary pickup height.
v = ActorView(onGround: true, drops: @[DropInfo(x: 0.5, y: 1.5, item: "diamond", count: 8)])
t.startSalvageDrops(v)
input = neutralInput(0, 0)
query = none(BotQueryReq)
t.stepSalvageDrops(v, input, query, initTable[string, int32]())
doAssert input.jump and input.forward > 0 and not input.mine
doAssert t.salvagePhase == svSweep and not t.finished

# Slow cargo recovery must not skip the spilled wood for the only lost chest.
v = ActorView(onGround: true, inventory: @[InvItem(item: "diamond", count: 8)],
  drops: @[DropInfo(x: 1.5, item: "oak_planks", count: 16)])
t.startSalvageDrops(ActorView(), repairCrater = true)
t.salvageCenter = some((0, 0, 0))
t.pickupTicks = 96
t.stepSalvageDrops(v, input, query, initTable[string, int32]())
doAssert t.salvagePhase == svSweep and t.targetPos == (1, 0, 0)
v.inventory.add InvItem(item: "oak_planks", count: 12)
t.stepSalvageDrops(v, input, query, initTable[string, int32]())
doAssert query.get.kind == "survival"
query = none(BotQueryReq)
t.handleSalvageReply(v, "survival", """{"difficulty":"normal"}""")
doAssert t.salvagePhase == svFindChest

# TraderFolk kept three emeralds from a trade before unrelated drops appeared.
v = ActorView(inventory: @[InvItem(item: "emerald", count: 3)])
t.startSalvageDrops(v)
v.inventory.add InvItem(item: "emerald", count: 2)
t.targetChest = some((1, 0, 0))
t.salvagePhase = svDeposit
t.salvageItems = @["emerald"]
query = none(BotQueryReq)
t.stepSalvageDrops(v, input, query, initTable[string, int32]())
doAssert parseJson(query.get().payload)["count"].getInt == 2

# Split-module smoke checks: death_recovery & party facades wire start/reply/step cleanly.
block deathRecoverySplitSmoke:
  var dt: BotTask
  let dv = ActorView(x: 0, y: 64, z: 0, tick: 100, health: 20, onGround: true)
  dt.startDeathRecovery(dv)
  doAssert dt.kind == tkDeathRecovery and dt.deathPhase == drInspect
  var dq = none(BotQueryReq)
  var di = neutralInput(0, 0)
  dt.stepDeathRecovery(dv, di, dq)
  doAssert dq.isSome and dq.get().kind == "survival"
  dt.handleDeathReply(dv, "survival", """{"dimension":"minecraft:overworld","lastDeath":{"x":12,"y":64,"z":-8,"droppedCount":4,"keepInventory":false,"dimension":"minecraft:overworld"}}""")
  doAssert dt.deathPhase == drSiteCheck and dt.deathPos == (12, 64, -8)
  dt.handleDeathReply(dv, "region", "12,64,-8,stone")
  doAssert dt.deathPhase == drWalk

block partySplitSmoke:
  var pt: BotTask
  let pv = ActorView(x: 0, y: 64, z: 0, tick: 200, health: 20, onGround: true,
    inventory: @[InvItem(item: "iron_sword", count: 1, slot: 0)],
    players: @[PlayerInfo(id: 7, name: "Monofuel", x: 10, y: 64, z: 0)])
  pt.startParty(pv, "Monofuel", role = "bodyguard", goal = "adventure")
  doAssert pt.kind == tkParty and pt.partyRole == "vanguard" and pt.partyGoal == "explore"
  doAssert findLeader(pv, "Monofuel").isSome
  var pq = none(BotQueryReq)
  var pi = neutralInput(0, 0)
  pt.stepParty(pv, pi, pq)
  doAssert pq.isSome and pq.get().kind == "survival"
  pt.handlePartyReply(pv, "survival", """{"health":20,"food":20,"difficulty":"easy","hostiles":[]}""")
  doAssert pt.partyPhase == ptFollowLeader
