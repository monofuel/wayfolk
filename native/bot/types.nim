## Core data types for the unified Nim bot engine (shared by companion, autopilot, and remote).

import
  std/[math, options, strutils, tables],
  ../bridge

type
  BlockPos* = tuple[x, y, z: int]

  InvItem* = object
    slot*: int
    item*: string
    id*: int32
    count*: int

  DropInfo* = object
    x*, y*, z*: float64
    item*: string
    count*: int

  PlayerInfo* = object
    id*: int32
    name*: string
    x*, y*, z*: float64
    hasLook*: bool
    look*: BlockPos
    lookBlock*: string

  RedstoneTrigger* = object
    pos*: BlockPos
    isLever*: bool

  OpenedDoor* = object
    pos*: BlockPos
    startX*, startZ*: float64
    openedTick*: int64
    isTrapdoor*: bool
    isCeiling*: bool
    closing*: bool
    aimIdx*: int
    closingTicks*: int

  ActorView* = object
    tick*: int64
    name*: string
    entityId*: int32
    x*, y*, z*: float64
    vx*, vy*, vz*: float32
    yaw*, pitch*, health*, mining*: float32
    onGround*, blocked*: bool
    inWater*, headInWater*, inLava*, nearLava*, inFire*, hasNearWater*, iceOverhead*, carryingValuableGear*, hasClimbableShore*, inPit*, onLadder*, inCobweb*, inPowderSnow*: bool
    cobwebPos*, powderSnowPos*: Option[BlockPos]
    lavaRepelX*, lavaRepelZ*, nearWaterDx*, nearWaterDz*, shoreDx*, shoreDz*: float64
    pitEscapeDx*, pitEscapeDz*: int
    threatPresent*, threatCreeper*, threatCreeperSwelling*, threatRanged*: bool
    canSleepNow*, hasShieldOffhand*, shieldBlocking*, nonOverworld*: bool
    threatDist*, threatDx*, threatDz*: float32
    threatId*: int32
    threatCount*: int
    nearStructure*: bool
    structDx*, structDz*: float64
    safeDirMask*: uint8
    cliffDirMask*: uint8
    nearDropDirMask*: uint8
    onNarrowLedge*: bool
    ledgeCenterX*, ledgeCenterZ*: float64
    nearPressurePlates*: seq[BlockPos]
    nearRedstoneTriggers*: seq[RedstoneTrigger]
    nearIronPassage*: Option[BlockPos]
    ceilingTrapdoor*: Option[BlockPos]
    selectedSlot*: int
    hasLook*: bool
    look*: BlockPos
    lookFace*: uint8
    lookBlock*: string
    inventory*: seq[InvItem]
    drops*: seq[DropInfo]
    players*: seq[PlayerInfo]

  ActorInput* = object
    forward*, strafe*, yaw*, pitch*: float32
    jump*, sprint*, sneak*, mine*, use*, deposit*, withdraw*, craft*: bool
    selectSlot*, swapFrom*, swapTo*: int8
    depositItem*, withdrawItem*, craftItem*: int32

  PathPoint* = object
    x*, y*, z*: float64

  NavState* = object
    targetX*, targetY*, targetZ*, radius*: float64
    waypoints*: seq[PathPoint]
    waypointIdx*: int
    repathAt*: int64
    stuckTicks*: int
    bestDist*: float64
    noProgressTicks*: int
    repathRetries*: int
    lastTargetX*, lastTargetZ*: float64
    lastX*, lastZ*: float64
    waitingPath*: bool
    failed*: bool
    failReason*: string
    openedDoors*: seq[OpenedDoor]
    triggerTarget*: Option[RedstoneTrigger]
    triggerAimIdx*, triggerTicks*: int
    lastTriggerTick*: int64

  BlueprintCell* = object
    dx*, dy*, dz*: int
    item*: string
    facing*: string

  Blueprint* = object
    name*: string
    width*, height*, depth*: int
    cells*: seq[BlueprintCell]

  ChestInfo* = object
    pos*: BlockPos
    labels*: seq[string]
    items*: Table[string, int]

  TaskKind* = enum
    tkNone, tkGoto, tkFollow, tkMine, tkPlace, tkUseHeld, tkDropItem, tkCraft, tkSmelt, tkCollectFurnace,
    tkMineResource, tkTendCrops, tkEnchantGear, tkChestTransfer, tkHarvestTrees, tkBuild, tkDemolish,
    tkVisitNether, tkTendLivestock, tkBuildRoad, tkBaseUpkeep, tkTradeVillager, tkFishing, tkSailBoat,
    tkCombat, tkDeathRecovery, tkSleep, tkNetherScout, tkBarterPiglins, tkHuntMobs, tkEndPortal,
    tkEatFood, tkTidyBase, tkUpgradeNetherite, tkParty, tkExtinguish, tkLightBase, tkEscapePit,
    tkPlaceSign, tkLayRails, tkDwarvenHall, tkSalvageDrops

  NetherScoutPhase* = enum
    nsFindFortress, nsScanAhead, nsSneakToEdge, nsPlaceBridge, nsStepForward

  BarterPhase* = enum
    bpEquipGold, bpPoll, bpApproach, bpToss, bpWaitDrop, bpPickup

  HuntPhase* = enum
    hmEquipArmor, hmEquipShield, hmDrinkFireRes, hmDrinkMilk, hmPoll,
    hmEngage, hmAttack, hmShootBow, hmSweepDrops

  EndPortalPhase* = enum
    epInspect, epWalkSpawner, epBreakSpawner, epWalkFrame, epFillFrame,
    epThrowEye1, epTrackEye1, epWalkOffset, epThrowEye2, epTrackEye2, epWalkStronghold

  PartyPhase* = enum
    ptEquipArmor, ptEquipShield, ptEquipTotem, ptDismount, ptPoll, ptDrinkMilk, ptDrinkPotion, ptEatFood, ptRaiseShield, ptLowerShield,
    ptShootBow, ptEvadeCloud, ptBackoffCrystal, ptSnipeCrystal, ptKiteCreeper, ptSneakWarden, ptRetreat, ptPlaceTorch,
    ptScanOre, ptWalkOre, ptMineOre, ptSweepDrop, ptEngageMob, ptAttackMob, ptFollowLeader

  ExtinguishPhase* = enum
    exPoll, exThrowPearl, exJumpWater, exPourBucket, exScoopBucket, exFindWater, exWalkWater, exDrinkFireRes, exEatFood

  LightBasePhase* = enum
    lbScan, lbWalk, lbPlace, lbWalkDoor, lbCloseDoor

  SignPhase* = enum
    sgCheckChests, sgWalkChest, sgWithdraw, sgFindTable, sgWalkTable, sgCraft,
    sgWalkSpot, sgInspectSpot, sgPlace, sgWrite

  RailPhase* = enum
    rlCheckChests, rlWalkChest, rlWithdraw, rlFindTable, rlWalkTable, rlCraft,
    rlWalkCell, rlInspectCol, rlPlaceBase, rlClearSnow, rlPlaceRail, rlPlacePower

  DwarvenPhase* = enum
    dwCheckChests, dwWalkChest, dwWithdraw, dwWalkStart, dwScanSlice,
    dwDigCell, dwPlaceTrim, dwStepForward

  EndCrystalEntry* = object
    id*: int
    x*, y*, z*, distance*: float64
    visible*: bool

  HostileEntry* = object
    id*: int
    kind*: string
    x*, y*, z*, distance*, height*, width*: float64
    visible*, baby*, flying*, inWater*: bool
    swelling*, charged*, ranged*, axeWielder*, targetingMe*, targetingVillager*, bowBlockedByAlly*, projectileImmune*, neutral*: bool

  CombatPhase* = enum
    cbEquipArmor, cbEquipShield, cbEquipTotem, cbDismount, cbThrowPearl, cbDrinkMilk, cbDrinkPotion, cbEatFood, cbPoll, cbRaiseShield, cbLowerShield,
    cbDeflect, cbEvadeCloud, cbBackoffCrystal, cbSnipeCrystal, cbFindShelter, cbWalkShelter, cbOpenShelterDoor, cbCloseShelterDoor,
    cbSneakWarden, cbRetreat, cbKiteCreeper, cbEngage, cbAttack, cbShootBow, cbPostEquipArmor

  SleepPhase* = enum
    slCheckSurvival, slFindBed, slWalkBed, slCheckDoor, slCloseDoor, slSleep, slWaitMorning

  DeathPhase* = enum
    drInspect, drWalk, drLureCamper, drSweep, drEquipArmor, drClear

  SalvagePhase* = enum
    svSweep, svFindChest, svWalkChest, svFindTable, svWalkTable, svCraftChest,
    svPlaceChest, svDeposit, svScanCrater, svWalkCrater, svFillCrater, svEquipArmor

  VillagerEntry* = object
    id*: int
    uuid*, profession*: string
    x*, y*, z*: float64

  TradePhase* = enum
    trResolvePrev, trCheckChests, trWalkChest, trWithdraw, trScanVillagers,
    trWalkVillager, trReadOffers, trExecuteTrade

  FishPhase* = enum
    fiCheckChests, fiWalkChest, fiWithdraw, fiFindTable, fiWalkTable, fiCraftRod,
    fiFindWater, fiSurveyShore, fiWalkShore, fiCast, fiWaitBite, fiReel,
    fiSweepDrops, fiFindChestOut, fiWalkChestOut, fiDepositOut

  BoatPhase* = enum
    btCheckChests, btWalkChest, btWithdraw, btFindWater, btWalkShore,
    btPlaceBoat, btFindBoat, btBoardBoat, btSail, btDismount, btWalkLand

  RoadPhase* = enum
    rdLocateVillage, rdFarmSurvey, rdCheckChests, rdWalkChest, rdWithdraw,
    rdFindWater, rdWalkWater, rdScoopWater,
    rdScanGrass, rdWalkGrass, rdBreakGrass,
    rdWalkCenter, rdDigCenter, rdPourWater,
    rdWalkCell, rdInspectCol, rdShaveDirt, rdPlaceDirt, rdTillGround, rdPlantSeed,
    rdFarmTorchWalk, rdFarmTorchPlace,
    rdFlattenPath, rdPlaceCobble, rdPlaceTorch,
    rdTidyScan, rdTidyFill

  UpkeepPhase* = enum
    ukReadIngredients, ukReadLabels, ukScanOpenDoors, ukCheckGear,
    ukWalkDropoff, ukTakeDropoff, ukWalkSortChest, ukDepositSort,
    ukWalkWithdrawSign, ukWithdrawSign, ukFindTable, ukWalkTable, ukCraftSign,
    ukWalkLabel, ukPlaceSign, ukWriteSign,
    ukScanExpand, ukWalkExpand, ukPlaceChest, ukCraftTool, ukEquipGear, ukEquipShieldGear,
    ukWalkCloseDoor, ukCloseDoor

  NetherPhase* = enum
    ntCheckDim, ntFindPortal, ntEnterPortal, ntNetherFindPortal, ntNetherRegion,
    ntNetherStepOut, ntReturnPortal, ntReturnHome

  LivestockEntry* = object
    id*: int
    kind*: string
    x*, y*, z*: float64
    named*, leashed*, baby*, inLove*: bool

  LivestockPhase* = enum
    lvCheckChests, lvWalkChest, lvWithdraw, lvScan, lvWalkAnimal, lvInteractAnimal,
    lvLurePasture, lvPickupDrops, lvFindChestOut, lvWalkChestOut, lvDepositOut

  EnchantPhase* = enum
    enCheckSurvival, enCheckChests, enFindTable, enFindCraftTable,
    enWalkChest, enWithdraw, enWalkCraftTable, enCraft,
    enPlaceTable, enPlaceBookshelves, enWalkEnchantTable, enEnchant,
    enEquipArmor, enWalkPlayer, enDrop

  ForestryPhase* = enum
    fsScan, fsScout, fsInspectTrunk, fsWalk, fsChop, fsPickup, fsReplant, fsFindChest, fsWalkChest, fsDeposit

  BuildPhase* = enum
    bsApproachAnchor, bsPickSite, bsSurveySite, bsCheckChests, bsGatherWood,
    bsWalkChest, bsWithdraw, bsFindTable, bsWalkTable, bsCraftMissing, bsClearWalk, bsClearMine,
    bsPickupDrops, bsPlaceWalk, bsPlaceBlock, bsVerifyBuild, bsIgnitePortal, bsExitBuilding

  CraftPhase* = enum
    cfCheckChests, cfFindTable, cfWalkChest, cfWithdraw, cfWalkTable, cfCraft, cfPlace, cfWalkChestOut, cfDepositOut, cfWalkPlayer, cfDrop

  SmeltPhase* = enum
    smCheckChests, smFindFurnace, smPlaceFurnace, smGatherWood, smWalkChest, smWithdraw,
    smWalkFurnace, smInspectFurnace, smClearOutput, smLoadInput, smLoadFuel,
    smCollect, smFindChestOut, smWalkChestOut, smDepositOut

  MinePhase* = enum
    mnCheckChests, mnWalkChest, mnWithdraw, mnFindTable, mnWalkTable, mnCraftPick,
    mnScan, mnInspect, mnWalk, mnMine, mnPickup, mnCaveTorch,
    mnFindMineSign, mnReadMineSign,
    mnPickShaft, mnWalkShaft, mnShaftCheck, mnShaftBridge, mnShaftDig,
    mnShaftStep, mnShaftTorch, mnShaftDropJunk, mnBranchScan, mnReturnSurface,
    mnFindChestOut, mnWalkChestOut, mnDepositOut

  FarmPhase* = enum
    fmScan, fmInspect, fmWalk, fmHarvest, fmPickup, fmReplant, fmFindChestOut, fmWalkChestOut, fmDepositOut

  BotQueryReq* = object
    kind*, payload*: string
    radius*: int

  BotTask* = object
    kind*: TaskKind
    status*: string
    startedTick*: int64
    deadlineTick*: int64
    waitingQueryId*: int
    waitingQueryKind*: string
    nav*: NavState
    # Follow / Goto
    targetPlayer*: string
    goalX*, goalY*, goalZ*, goalRadius*: float64
    # Mine / Place / Craft / Transfer
    targetPos*: BlockPos
    targetItem*: string
    targetCount*: int
    transferDeposit*: bool
    craftPhase*: CraftPhase
    craftBatchesDone*: int
    craftNeedsTable*: bool
    craftStartCount*: int
    deliverPlayer*: string
    tablePos*: Option[BlockPos]
    # Smelting
    smeltPhase*: SmeltPhase
    smeltInput*: string
    smeltFuel*: string
    smeltFuelCount*: int
    smeltStaleOut*: string
    smeltLoaded*: int
    smeltCollected*: int
    smeltJobDone*: bool
    asyncJobId*: int
    furnacePos*: Option[BlockPos]
    # Mining & Farming
    minePhase*: MinePhase
    mineBlocks*: seq[string]
    mineDropItem*: string
    mineGained*: int
    mineStartCount*: int
    mineScanIdx*: int
    mineSignChecked*: bool
    mineMinTier*: int
    mineTargetY*: int
    mineUnderground*: bool
    mineDirX*, mineDirZ*: int
    mineLastDirX*, mineLastDirZ*: int
    mineAscending*: bool
    mineSteps*: int
    mineTurns*: int
    mineEmptySteps*: int
    mineBypassSteps*: int
    mineShaftRetries*: int
    mineNextPos*: BlockPos
    mineBridgePos*: Option[BlockPos]
    mineLastTorchPos*: Option[BlockPos]
    mineWaypoints*: seq[BlockPos]
    farmPhase*: FarmPhase
    farmCropPos*: Option[BlockPos]
    farmSeedItem*: string
    farmHarvested*: int
    farmSilent*: bool
    # Enchanting
    enchantPhase*: EnchantPhase
    enchantTargets*: seq[string]
    enchantIdx*: int
    enchantApplied*: seq[string]
    enchantTablePos*: Option[BlockPos]
    bookshelfIdx*: int
    xpLevel*: int
    # Forestry
    forestPhase*: ForestryPhase
    species*: string
    chestHint*: string
    logsWanted*, logsGained*, startLogs*: int
    forestScoutIdx*: int
    forestOrigin*: BlockPos
    trunkCells*: seq[BlockPos]
    trunkIdx*: int
    stumpPos*: Option[BlockPos]
    candidates*: seq[BlockPos]
    candidateIdx*: int
    skippedTrees*: seq[BlockPos]
    chopTicks*: int
    pickupTicks*: int
    targetChest*: Option[BlockPos]
    # Builder
    buildPhase*: BuildPhase
    buildHasExplicitOrigin*: bool
    buildAnchorPlayer*: string
    buildAnchorPos*: Option[BlockPos]
    buildFacing*: int
    siteTileIdx*: int
    siteBlocks*: Table[BlockPos, string]
    roadConnector*: seq[BlockPos]
    buildingKind*: string
    blueprint*: Blueprint
    origin*: BlockPos
    woodPrefix*: string
    chests*: seq[ChestInfo]
    withdrawQueue*: seq[tuple[pos: BlockPos, item: string, count: int]]
    craftQueue*: seq[tuple[item: string, count: int]]
    clearCells*: seq[BlockPos]
    clearIdx*: int
    placeIdx*: int
    placedCount*: int
    placeRetries*: int
    buildVerifyPasses*: int
    subHarvest*: bool
    # Nether travel
    netherPhase*: NetherPhase
    netherVisited*: bool
    netherDepartPos*: BlockPos
    netherPortalPos*: BlockPos
    netherSafePos*: BlockPos
    netherArrivalPos*: BlockPos
    netherWaitTicks*: int
    netherLastPollTick*: int64
    # Livestock care & pasture herding
    livestockPhase*: LivestockPhase
    livestockHerd*: bool
    livestockSpecies*: string
    livestockPasturePos*: BlockPos
    livestockSeen*: seq[LivestockEntry]
    livestockTarget*: LivestockEntry
    livestockHandledIds*: seq[int]
    livestockBred*, livestockHerded*, livestockSheared*: int
    # Roads, village roads, base tidying, & farm plots (#15, #58, #61)
    roadPhase*: RoadPhase
    roadIsFarm*: bool
    roadIsVillage*: bool
    roadCells*: seq[BlockPos]
    roadIdx*, roadPlaced*, roadTorchesPlaced*: int
    roadCenter*: BlockPos
    farmWaterPlaced*: bool
    farmWaterSource*: BlockPos
    farmTorchCells*: seq[BlockPos]
    farmTorchIdx*: int
    farmGrassCandidates*: seq[BlockPos]
    farmGrassIdx*, farmGrassTicks*: int
    farmSurveyQuadrant*: int
    farmSurveyBlocks*: Table[BlockPos, string]
    farmAlreadyPlanted*: int
    farmCenterDigTicks*: int
    farmGrassDone*: bool
    farmWaterDone*: bool
    tidyCenter*: BlockPos
    tidyRadius*, tidyTileIdx*, tidyFilled*: int
    tidyBlocks*: Table[BlockPos, string]
    # Base upkeep (#8)
    upkeepPhase*: UpkeepPhase
    upkeepLabel*: string
    upkeepDoneNotes*: seq[string]
    upkeepCraftedTool*: bool
    upkeepOpenDoors*: seq[BlockPos]
    upkeepClosedDoors*: int
    upkeepDoorAimIdx*, upkeepDoorTicks*: int
    upkeepSortItem*: string
    upkeepSortCount*: int
    upkeepSortDest*: Option[BlockPos]
    upkeepSortedItems*: int
    upkeepStashedItems*: int
    upkeepStashSkipped*: seq[string]
    upkeepSignChecked*: bool
    upkeepExpandChecked*: bool
    upkeepKitChecked*: bool
    upkeepBreadChecked*: bool
    upkeepArmorTier*: array[4, int]
    upkeepArmorEnchanted*: array[4, bool]
    upkeepArmorWorn*: array[4, bool]
    upkeepHasHealthyArmor*: array[4, bool]
    upkeepOffhandItem*: string
    upkeepOffhandEnchanted*: bool
    upkeepOffhandWorn*: bool
    upkeepHasHealthyShield*: bool
    upkeepHealthyWeaponTier*: int
    upkeepWornWeaponSlot*: int
    upkeepHasHealthyBow*: bool
    upkeepHasGearAudit*: bool
    upkeepNeedEquip*: bool
    upkeepNeedSwapFreshWeapon*: bool
    upkeepCraftPurpose*: string
    # Villager trading (#25)
    tradePhase*: TradePhase
    tradePrevOp*: string
    tradeVillagers*: seq[VillagerEntry]
    tradeTarget*: VillagerEntry
    tradeVisitedIds*: seq[int]
    tradeOfferJson*: string
    tradeDone*, tradeReceivedCount*: int
    tradeReceivedSummary*: string
    # Fishing (#23)
    fishPhase*: FishPhase
    fishWaterPos*, fishShorePos*: BlockPos
    fishStartCount*, fishCaught*, fishCasts*: int
    fishCastActive*: bool
    fishCastTick*: int64
    # Boat travel (#24)
    boatPhase*: BoatPhase
    boatEntityId*, boatSailTicks*, boatStallTicks*: int
    boatLastX*, boatLastZ*: float64
    # Combat & hostile survival (#14)
    combatPhase*: CombatPhase
    combatHostiles*: seq[HostileEntry]
    combatTarget*: HostileEntry
    combatHealth*, combatAttackCharge*: float64
    combatFood*: int
    combatEatPrefer*: string
    combatRetreatTicks*, combatDefeated*, combatHits*: int
    combatFireballId*: int
    combatFireballKind*: string
    combatFireballDist*: float64
    combatFireballX*, combatFireballY*, combatFireballZ*: float64
    combatPoisoned*, combatWithered*, combatLevitating*, combatHungry*, combatSlowed*, combatShieldCooldown*, combatWearingGold*, combatHasPiglin*: bool
    combatFireResistant*, combatHasFireResPotion*, combatHasHealingPotion*, combatHasRegenPotion*, combatRegenerating*, combatOnFire*, combatNeedAir*: bool
    combatHasTotemOffhand*, combatHasLoyaltyTrident*, combatTridentInFlight*, combatBlinded*, combatFreezing*, combatRiding*: bool
    combatDifficulty*: string
    combatInHarmCloud*: bool
    combatCloudX*, combatCloudZ*, combatCloudRadius*: float64
    combatCloudTicks*: int
    combatCrystals*: seq[EndCrystalEntry]
    combatTargetCrystal*: EndCrystalEntry
    combatCrystalsDestroyed*, combatCrystalTicks*: int
    combatLastPearlTick*: int64
    combatPotionEffect*: string
    combatAirSupply*, combatMaxAirSupply*: int
    combatShieldRaised*, combatHasBow*, combatUnarmed*: bool
    combatLastShotTick*, combatShieldTick*, combatLastAttackTick*: int64
    combatCreeperBackoffTicks*, combatNavFails*: int
    combatUnreachableIds*: seq[int]
    combatShelterChecked*, combatShelterDoorOpen*, combatUnderRoof*: bool
    combatShelterDoor*, combatShelterInside*: Option[BlockPos]
    # Night-time bed sleeping
    sleepPhase*: SleepPhase
    sleepBedPos*, sleepDoorPos*: Option[BlockPos]
    sleepWaitTicks*: int
    # Post-death recovery (#26) & spilled-loot salvage (creeper chest explosions)
    deathPhase*: DeathPhase
    deathPos*: BlockPos
    deathStartInvCount*, deathDroppedCount*, deathRetries*: int
    deathLureTicks*, deathLureAttempts*, deathSnatchGrace*: int
    deathLureSide*, deathArmorEquipped*, deathLastArmorTick*: int
    deathSummary*: string
    salvagePhase*: SalvagePhase
    salvageCollected*, salvageFilled*, salvageSurfaceY*: int
    salvageCraftedChest*, salvageRepairCrater*: bool
    salvageCenter*: Option[BlockPos]
    salvageCraterCells*: seq[BlockPos]
    salvageCraterIdx*: int
    salvageItems*: seq[string]
    # Endgame progression (Nether bridging/fortress scout, Piglin bartering, Blaze/Enderman hunt, Stronghold/End Portal)
    scoutPhase*: NetherScoutPhase
    scoutDirX*, scoutDirZ*, scoutSteps*, scoutMaxSteps*, scoutBridged*: int
    scoutNextBlock*: BlockPos
    scoutFortressPos*: Option[BlockPos]
    barterPhase*: BarterPhase
    barterPiglinId*: int
    barterPiglinX*, barterPiglinY*, barterPiglinZ*: float64
    barterTossed*, barterTarget*, barterWaitTicks*, barterCollected*: int
    barterStartItems*: Table[string, int]
    huntPhase*: HuntPhase
    huntKind*, huntDropItem*: string
    huntStartDrops*, huntWanted*, huntDefeated*: int
    huntFireResistant*, huntHasFireRes*, huntPoisoned*: bool
    huntLastShotTick*: int64
    endPhase*: EndPortalPhase
    endFrames*: seq[BlockPos]
    endSpawners*: seq[BlockPos]
    endTargetPos*: BlockPos
    endFilled*: int
    endEyeId*: int
    endEyeTick*: int64
    endRay1X*, endRay1Z*, endRay1Dx*, endRay1Dz*: float64
    endRay2X*, endRay2Z*, endRay2Dx*, endRay2Dz*: float64
    endStrongholdPos*: Option[tuple[x, z: float64]]
    # Food & Netherite Smithing (#55, #59)
    eatPrefer*: string
    netheriteTarget*: string
    netheriteTablePos*: Option[BlockPos]
    # RPG Party Mode (docs/party.md)
    partyPhase*: PartyPhase
    partyLeader*, partyRole*, partyGoal*, partyOreTarget*: string
    partyLastPollTick*, partyLastTorchTick*, partyLastOreScanTick*: int64
    partyBlockLight*, partySkyLight*: int
    partyIsNight*: bool
    partyTargetMob*: HostileEntry
    partyOrePos*: Option[BlockPos]
    partyTorchesPlaced*, partyOresMined*, partyMobsDefeated*: int
    partyAttackCharge*, partyHealth*: float64
    partyPoisoned*, partyShieldCooldown*, partyShieldRaised*, partyHasBow*, partyUnarmed*: bool
    partyFireResistant*, partyHasFireResPotion*, partyHasHealingPotion*, partyHasRegenPotion*, partyRegenerating*, partyOnFire*: bool
    partyHasTotemOffhand*, partyHasLoyaltyTrident*, partyTridentInFlight*, partyBlinded*, partyFreezing*, partyRiding*: bool
    partyDifficulty*: string
    partyInHarmCloud*: bool
    partyCloudX*, partyCloudZ*, partyCloudRadius*: float64
    partyCloudTicks*: int
    partyTargetCrystal*: EndCrystalEntry
    partyCrystalTicks*: int
    partyPotionEffect*: string
    partyLastAttackTick*, partyLastShotTick*, partyCreeperWarnTick*: int64
    partyRetreatTicks*, partyHits*: int
    # Extinguish / fire safety state
    extPhase*: ExtinguishPhase
    extWaterPlaced*: Option[BlockPos]
    extWaterTarget*: Option[BlockPos]
    extWaitTicks*: int
    extDidEat*: bool
    extDidPearl*: bool
    # Base lighting & security audit state
    lightPhase*: LightBasePhase
    lightRadius*: int
    lightSpots*: seq[BlockPos]
    lightIdx*: int
    lightPlaced*: int
    lightOpenDoors*: int
    lightDoors*: seq[BlockPos]
    lightDoorIdx*: int
    lightClosedDoors*: int
    # Creative landmarks: sign plaques, minecart rails, and dwarven mining halls
    signPhase*: SignPhase
    signLines*: array[4, string]
    railPhase*: RailPhase
    railCells*: seq[BlockPos]
    railIdx*, railPlaced*, railPoweredPlaced*: int
    railSurfaceY*: int
    railPowerPos*: Option[BlockPos]
    dwarvenPhase*: DwarvenPhase
    dwarvenStart*: BlockPos
    dwarvenDirX*, dwarvenDirZ*: int
    dwarvenLen*, dwarvenStep*: int
    dwarvenDigQueue*: seq[BlockPos]
    dwarvenTrimQueue*: seq[tuple[pos: BlockPos, item: string]]
    dwarvenCarved*, dwarvenTrimPlaced*: int
    # Completion / announcement
    finished*: bool
    ok*: bool
    message*: string
    replyRecipient*: string

proc neutralInput*(yaw, pitch: float32): ActorInput =
  ## Construct a safe zero-motion input frame keeping current look angles.
  ActorInput(yaw: yaw, pitch: pitch, selectSlot: -1, swapFrom: -1, swapTo: 0)

proc isSalvageValuable*(item: string): bool =
  ## True when a loose dropped item on the ground is valuable gear, ore, storage, or station loot
  ## that must be rescued immediately (e.g. after a creeper destroys a chest) before 5-minute despawn.
  item in ["diamond", "diamond_block", "emerald", "emerald_block", "netherite_ingot", "netherite_scrap",
    "netherite_block", "ancient_debris", "iron_ingot", "iron_block", "raw_iron", "gold_ingot",
    "gold_block", "raw_gold", "copper_ingot", "lapis_lazuli", "redstone", "coal", "charcoal",
    "chest", "trapped_chest", "barrel", "ender_chest", "crafting_table", "furnace", "blast_furnace",
    "smoker", "enchanting_table", "anvil", "smithing_table", "brewing_stand", "beacon",
    "enchanted_book", "totem_of_undying", "elytra", "ender_pearl", "ender_eye", "blaze_rod",
    "golden_apple", "enchanted_golden_apple", "saddle", "name_tag", "bucket", "water_bucket",
    "lava_bucket", "flint_and_steel", "shield", "bow", "crossbow", "trident", "fishing_rod", "shears"] or
    item.endsWith("_pickaxe") or item.endsWith("_axe") or item.endsWith("_shovel") or
    item.endsWith("_sword") or item.endsWith("_hoe") or item.endsWith("_helmet") or
    item.endsWith("_chestplate") or item.endsWith("_leggings") or item.endsWith("_boots") or
    item.endsWith("_shulker_box") or item.endsWith("shulker_box")

proc countCarried*(view: ActorView, item: string): int =
  ## Count carried items matching exact name or suffix wildcard like "*_log".
  if item.startsWith("*"):
    let suffix = item[1..^1]
    for entry in view.inventory:
      if entry.item.endsWith(suffix): result += entry.count
  else:
    for entry in view.inventory:
      if entry.item == item: result += entry.count

proc findSlot*(view: ActorView, item: string): int =
  ## Return the first inventory slot holding the item, or -1 if absent.
  for entry in view.inventory:
    if entry.item == item and entry.count > 0: return entry.slot
  -1

proc findBestAxe*(view: ActorView): int =
  ## Return the best carried axe slot, or -1 if no axe is carried.
  const axes = ["netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "golden_axe", "wooden_axe"]
  for axe in axes:
    let slot = view.findSlot(axe)
    if slot >= 0: return slot
  -1

proc pickaxeTier*(item: string): int =
  ## Vanilla harvest tier for pickaxes (-1=not a pickaxe, 0=wood/gold, 1=stone, 2=iron, 3=diamond, 4=netherite).
  case item
  of "netherite_pickaxe": 4
  of "diamond_pickaxe": 3
  of "iron_pickaxe": 2
  of "stone_pickaxe": 1
  of "wooden_pickaxe", "golden_pickaxe": 0
  else: -1

proc findBestPickaxe*(view: ActorView): int =
  ## Return the best carried pickaxe slot, or -1 if none is carried.
  const picks = ["netherite_pickaxe", "diamond_pickaxe", "iron_pickaxe", "stone_pickaxe", "golden_pickaxe", "wooden_pickaxe"]
  for pick in picks:
    let slot = view.findSlot(pick)
    if slot >= 0: return slot
  -1

proc findPickaxeOfTier*(view: ActorView, minTier: int): int =
  ## Return the highest-tier carried pickaxe slot meeting minTier (0=wood, 1=stone, 2=iron, 3=diamond), or -1.
  const picks = ["netherite_pickaxe", "diamond_pickaxe", "iron_pickaxe", "stone_pickaxe", "wooden_pickaxe", "golden_pickaxe"]
  for pick in picks:
    if pickaxeTier(pick) >= minTier:
      let slot = view.findSlot(pick)
      if slot >= 0: return slot
  -1

proc findAnySapling*(view: ActorView): string =
  ## Return the item name of any carried sapling, or empty if none.
  for entry in view.inventory:
    if entry.item.endsWith("_sapling") and entry.count > 0:
      return entry.item
  ""

proc findAnyWoodPrefix*(view: ActorView): string =
  ## Detect the most abundant wood species prefix (e.g. "oak", "spruce") in plank-equivalents, defaulting to "oak".
  var totals = initTable[string, int]()
  for entry in view.inventory:
    if entry.count <= 0: continue
    if entry.item.endsWith("_planks"):
      let p = entry.item[0 ..< entry.item.len - "_planks".len]
      totals[p] = totals.getOrDefault(p) + entry.count
    elif entry.item.endsWith("_log"):
      let p = entry.item[0 ..< entry.item.len - "_log".len]
      totals[p] = totals.getOrDefault(p) + entry.count * 4
  var best = ""
  var bestQty = 0
  for p, qty in totals:
    if qty > bestQty:
      bestQty = qty
      best = p
  if best != "": best else: "oak"

proc dist3*(ax, ay, az, bx, by, bz: float64): float64 =
  ## Euclidean distance between two 3D world points.
  sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

proc dist2*(ax, az, bx, bz: float64): float64 =
  ## Horizontal distance between two XZ world points.
  hypot(ax - bx, az - bz)

proc readActorView*(world: Buffer, slot, playerCount: int, tick: int64, name: string, entityId: int32,
    blockNames, itemNames: seq[string], playerNames: Table[int32, string]): ActorView =
  ## Decode one actor's tick snapshot from the shared direct buffer.
  proc short(names: seq[string], id: int32): string =
    if id >= 0 and id < names.len: names[id].replace("minecraft:", "") else: ""

  result.tick = tick
  result.name = name
  result.entityId = entityId
  result.x = world.read[:float64](slot + FolkPosX)
  result.y = world.read[:float64](slot + FolkPosY)
  result.z = world.read[:float64](slot + FolkPosZ)
  result.vx = world.read[:float32](slot + FolkVelX)
  result.vy = world.read[:float32](slot + FolkVelY)
  result.vz = world.read[:float32](slot + FolkVelZ)
  result.yaw = world.read[:float32](slot + FolkYaw)
  result.pitch = world.read[:float32](slot + FolkPitch)
  result.health = world.read[:float32](slot + FolkHealth)
  result.mining = world.read[:float32](slot + FolkMining)
  result.selectedSlot = world.read[:int32](slot + FolkSelectedSlot).int
  result.onGround = world.read[:uint8](slot + FolkOnGround) != 0
  result.blocked = world.read[:uint8](slot + FolkHorizontalCollision) != 0
  result.hasLook = world.read[:uint8](slot + FolkLookHit) != 0
  if result.hasLook:
    result.look = (
      world.read[:int32](slot + FolkLookX).int,
      world.read[:int32](slot + FolkLookY).int,
      world.read[:int32](slot + FolkLookZ).int
    )
    result.lookFace = world.read[:uint8](slot + FolkLookFace)
    result.lookBlock = short(blockNames, world.read[:int32](slot + FolkLookBlock))

  # Scan the local 9x5x9 block grid for immediate water/lava hazards (zero extra queries).
  proc gridBlock(dx, dy, dz: int): string =
    ## Read the short block name at a relative offset inside the actor's local snapshot grid.
    let idx = (dx + 4) + (dz + 4) * GridWidth + (dy + 2) * GridWidth * GridDepth
    short(blockNames, world.read[:int32](slot + FolkGrid + idx * 4))

  result.headInWater = gridBlock(0, 1, 0) == "water"
  result.inWater = gridBlock(0, 0, 0) == "water" or result.headInWater or
    ((not result.onGround) and gridBlock(0, -1, 0) == "water")
  result.iceOverhead = result.inWater and (
    gridBlock(0, 1, 0) in ["ice", "packed_ice", "frosted_ice", "blue_ice"] or
    gridBlock(0, 2, 0) in ["ice", "packed_ice", "frosted_ice", "blue_ice"])
  result.inFire = gridBlock(0, 0, 0) in ["fire", "soul_fire"] or gridBlock(0, 1, 0) in ["fire", "soul_fire"]
  result.inLava = gridBlock(0, 0, 0) == "lava" or gridBlock(0, 1, 0) == "lava" or gridBlock(0, -1, 0) == "lava"
  for dy in -1 .. 1:
    for dx in -3 .. 3:
      for dz in -3 .. 3:
        if gridBlock(dx, dy, dz) == "lava":
          # Ignore lava safely capped under solid stone at dy = -1.
          if dy == -1:
            let above = gridBlock(dx, 0, dz)
            if above notin ["", "air", "cave_air", "void_air", "lava", "water"]:
              continue
          result.nearLava = true
          let w = 1.0 / max(1.0, hypot(dx.float64, dz.float64))
          result.lavaRepelX -= dx.float64 * w
          result.lavaRepelZ -= dz.float64 * w
  # Locate nearest accessible water block in local 9x5x9 grid for rapid fire extinguishing.
  var bestWaterD = 1e9
  for dy in -1 .. 1:
    for dx in -4 .. 4:
      for dz in -4 .. 4:
        if gridBlock(dx, dy, dz) == "water":
          let d = hypot(dx.float64, dz.float64) + abs(dy.float64) * 0.5
          if d < bestWaterD:
            bestWaterD = d
            result.hasNearWater = true
            result.nearWaterDx = dx.float64
            result.nearWaterDz = dz.float64

  # Read fast 20 Hz hostile & night/shield snapshot fields.
  let tFlags = world.read[:uint8](slot + FolkThreatFlags)
  result.threatPresent = (tFlags and 1'u8) != 0
  result.threatCreeper = (tFlags and 2'u8) != 0
  result.threatCreeperSwelling = (tFlags and 4'u8) != 0
  result.threatRanged = (tFlags and 8'u8) != 0
  result.canSleepNow = (tFlags and 16'u8) != 0
  result.hasShieldOffhand = (tFlags and 32'u8) != 0
  result.shieldBlocking = (tFlags and 64'u8) != 0
  result.nonOverworld = (tFlags and 128'u8) != 0
  result.threatDist = world.read[:float32](slot + FolkThreatDist)
  result.threatDx = world.read[:float32](slot + FolkThreatDx)
  result.threatDz = world.read[:float32](slot + FolkThreatDz)
  result.threatId = world.read[:int32](slot + FolkHostileId)
  result.threatCount = world.read[:uint8](slot + FolkThreatCount).int

  # Scan local 9x5x9 grid for nearby player structures (to kite creepers away),
  # pressure plates, redstone buttons/levers, and overhead wooden trapdoors.
  let baseBx = floor(result.x).int
  let baseBy = floor(result.y).int
  let baseBz = floor(result.z).int
  result.onLadder = gridBlock(0, 0, 0) in ["ladder", "vine", "scaffolding"] or
    gridBlock(0, 1, 0) in ["ladder", "vine", "scaffolding"]
  if gridBlock(0, 0, 0) == "cobweb":
    result.inCobweb = true
    result.cobwebPos = some((baseBx, baseBy, baseBz))
  elif gridBlock(0, 1, 0) == "cobweb":
    result.inCobweb = true
    result.cobwebPos = some((baseBx, baseBy + 1, baseBz))
  if gridBlock(0, 0, 0) == "powder_snow":
    result.inPowderSnow = true
    result.powderSnowPos = some((baseBx, baseBy, baseBz))
  elif gridBlock(0, 1, 0) == "powder_snow":
    result.inPowderSnow = true
    result.powderSnowPos = some((baseBx, baseBy + 1, baseBz))
  for dy in 1 .. 2:
    let overhead = gridBlock(0, dy, 0)
    if overhead.endsWith("_trapdoor") and overhead != "iron_trapdoor":
      result.ceilingTrapdoor = some((baseBx, baseBy + dy, baseBz))
      break
  var structCount = 0
  var bestIronDist = 1e9
  for dy in -1 .. 2:
    for dx in -4 .. 4:
      for dz in -4 .. 4:
        let b = gridBlock(dx, dy, dz)
        if b.endsWith("_pressure_plate"):
          result.nearPressurePlates.add (baseBx + dx, baseBy + dy, baseBz + dz)
        elif b.endsWith("_button") or b == "lever":
          result.nearRedstoneTriggers.add RedstoneTrigger(
            pos: (baseBx + dx, baseBy + dy, baseBz + dz),
            isLever: b == "lever"
          )
        elif (b == "iron_door" or b == "iron_trapdoor") and dy in 0 .. 1 and abs(dx) <= 2 and abs(dz) <= 2:
          let dIron = hypot(dx.float64, dz.float64) + (if dy == 0: 0.0 else: 0.25)
          if dIron < bestIronDist:
            bestIronDist = dIron
            result.nearIronPassage = some((baseBx + dx, baseBy + dy, baseBz + dz))
        if b in ["chest", "trapped_chest", "barrel", "furnace", "blast_furnace", "smoker",
                 "crafting_table", "enchanting_table", "bookshelf", "anvil"] or
            b.endsWith("_planks") or b.endsWith("_bed") or b.endsWith("_door") or b.endsWith("_wall_sign"):
          result.nearStructure = true
          result.structDx += dx.float64
          result.structDz += dz.float64
          inc structCount
  if structCount > 0:
    result.structDx /= structCount.float64
    result.structDz /= structCount.float64

  proc passableBlock(b: string): bool =
    b in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "snow", "torch", "wall_torch", "wheat", "carrots", "potatoes"] or b.endsWith("_door")

  # When in water, scan the local 9x5x9 grid for the nearest 1-block-climbable dry shoreline bank.
  # If a solid overhang sits directly over our head, steer out to open-sky water first instead of bonking into the ledge.
  if result.inWater:
    const nonShoreBlocks = ["water", "flowing_water", "lava", "flowing_lava", "lily_pad", "vine",
      "seagrass", "tall_seagrass", "kelp", "kelp_plant", "sugar_cane"]
    let overhangAbove = (not passableBlock(gridBlock(0, 1, 0)) and gridBlock(0, 1, 0) notin ["water", "flowing_water"]) or
      (not passableBlock(gridBlock(0, 2, 0)) and gridBlock(0, 2, 0) notin ["water", "flowing_water"])
    var bestShoreD = 1e9
    for dx in -4 .. 4:
      for dz in -4 .. 4:
        if dx == 0 and dz == 0: continue
        let b0 = gridBlock(dx, 0, dz)
        let b1 = gridBlock(dx, 1, dz)
        let b2 = gridBlock(dx, 2, dz)
        let bm1 = gridBlock(dx, -1, dz)
        if overhangAbove:
          if b0 in ["water", "flowing_water", "", "air", "cave_air"] and passableBlock(b1) and passableBlock(b2):
            let d = hypot(dx.float64, dz.float64)
            if d < bestShoreD:
              bestShoreD = d
              result.hasClimbableShore = true
              result.shoreDx = dx.float64
              result.shoreDz = dz.float64
          continue
        let climbStep0 = (not passableBlock(b0)) and b0 notin nonShoreBlocks and
          passableBlock(b1) and passableBlock(b2)
        let flatBank = (not passableBlock(bm1)) and bm1 notin nonShoreBlocks and
          passableBlock(b0) and passableBlock(b1)
        if climbStep0 or flatBank:
          let d = hypot(dx.float64, dz.float64) + (if flatBank: 0.0 else: 0.5)
          if d < bestShoreD:
            bestShoreD = d
            result.hasClimbableShore = true
            result.shoreDx = dx.float64
            result.shoreDz = dz.float64

  const compassDirs = [(0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1), (1, 0), (1, 1)]
  var safeMask = 0'u8
  var cliffMask = 0'u8
  var nearDropMask = 0'u8
  var nearDropCount = 0
  var centerX = 0.0
  var centerZ = 0.0
  for i, d in compassDirs:
    let (dx, dz) = d
    let b0 = gridBlock(dx, 0, dz)
    let b1 = gridBlock(dx, 1, dz)
    let g1 = gridBlock(dx, -1, dz)
    let g2 = gridBlock(dx, -2, dz)
    let noLava = b0 != "lava" and b1 != "lava" and g1 != "lava" and g2 != "lava"
    let hasFloor = (not passableBlock(g1) and g1 != "water") or (not passableBlock(g2) and g2 != "water")
    let headClear = (passableBlock(b0) and passableBlock(b1)) or (not passableBlock(b0) and passableBlock(b1) and passableBlock(gridBlock(dx, 2, dz)))
    if noLava and hasFloor and headClear:
      safeMask = safeMask or (1'u8 shl i)
    let step1Hazard = (not noLava) or (passableBlock(g1) and passableBlock(g2))
    if step1Hazard:
      cliffMask = cliffMask or (1'u8 shl i)
    # Also check step 2 along this direction so a 3-wide bridge over lava/drops is detected from its centerline.
    let dx2 = dx * 2
    let dz2 = dz * 2
    let b0_2 = gridBlock(dx2, 0, dz2)
    let b1_2 = gridBlock(dx2, 1, dz2)
    let g1_2 = gridBlock(dx2, -1, dz2)
    let g2_2 = gridBlock(dx2, -2, dz2)
    let step2Hazard = b0_2 == "lava" or b1_2 == "lava" or g1_2 == "lava" or g2_2 == "lava" or
      (passableBlock(g1_2) and passableBlock(g2_2))
    if step1Hazard or step2Hazard:
      nearDropMask = nearDropMask or (1'u8 shl i)
      inc nearDropCount
      let w = if step1Hazard: 2.0 else: 1.0
      let dn = max(1.0, hypot(dx.float64, dz.float64))
      centerX -= (dx.float64 / dn) * w
      centerZ -= (dz.float64 / dn) * w
  result.safeDirMask = safeMask
  result.cliffDirMask = cliffMask
  result.nearDropDirMask = nearDropMask
  let bridgeNS = (nearDropMask and 0b00010001'u8) == 0b00010001'u8
  let bridgeEW = (nearDropMask and 0b01000100'u8) == 0b01000100'u8
  result.onNarrowLedge = bridgeNS or bridgeEW or (result.nearLava and cliffMask != 0'u8)
  result.ledgeCenterX = centerX
  result.ledgeCenterZ = centerZ

  # Detect being trapped in a >=2-block natural pit (all 4 cardinals blocked, at least 1 natural wall to stair out).
  proc naturalPitBlock(b: string): bool =
    b in ["dirt", "grass_block", "coarse_dirt", "podzol", "gravel", "sand", "red_sand", "clay",
          "stone", "cobblestone", "andesite", "diorite", "granite", "deepslate", "cobbled_deepslate",
          "netherrack", "snow_block"]

  if result.onGround and (not result.inWater) and (safeMask and 0b01010101'u8) == 0'u8:
    for (dx, dz) in [(0, -1), (0, 1), (-1, 0), (1, 0)]:
      let b0 = gridBlock(dx, 0, dz)
      let b1 = gridBlock(dx, 1, dz)
      let b2 = gridBlock(dx, 2, dz)
      if (not passableBlock(b0)) and b0 notin ["water", "lava"] and
          (naturalPitBlock(b1) or passableBlock(b1)) and
          (naturalPitBlock(b2) or passableBlock(b2)):
        result.inPit = true
        result.pitEscapeDx = dx
        result.pitEscapeDz = dz
        break

  for i in 0 ..< InventorySize:
    let itemId = world.read[:int32](slot + FolkInventory + i * 8)
    let count = world.read[:int32](slot + FolkInventory + i * 8 + 4).int
    if count > 0:
      let nm = short(itemNames, itemId)
      if nm.startsWith("diamond_") or nm.startsWith("netherite_"):
        result.carryingValuableGear = true
      result.inventory.add InvItem(slot: i, item: nm, id: itemId, count: count)

  let dropCount = clamp(world.read[:int32](slot + FolkDropCount).int, 0, MaxDrops)
  for i in 0 ..< dropCount:
    let d = slot + FolkDrops + i * DropSize
    result.drops.add DropInfo(
      x: world.read[:float64](d + DropPosX),
      y: world.read[:float64](d + DropPosY),
      z: world.read[:float64](d + DropPosZ),
      item: short(itemNames, world.read[:int32](d + DropItem)),
      count: world.read[:int32](d + DropCount).int
    )

  for i in 0 ..< clamp(playerCount, 0, MaxPlayers):
    let p = playerSlot(i)
    let pid = world.read[:int32](p + PlayerEntityId)
    var info = PlayerInfo(
      id: pid,
      name: playerNames.getOrDefault(pid),
      x: world.read[:float64](p + PlayerPosX),
      y: world.read[:float64](p + PlayerPosY),
      z: world.read[:float64](p + PlayerPosZ),
      hasLook: world.read[:uint8](p + PlayerLookHit) != 0
    )
    if info.hasLook:
      info.look = (
        world.read[:int32](p + PlayerLookX).int,
        world.read[:int32](p + PlayerLookY).int,
        world.read[:int32](p + PlayerLookZ).int
      )
      info.lookBlock = short(blockNames, world.read[:int32](p + PlayerLookBlock))
    result.players.add info

proc isBuildingBlock*(name: string): bool =
  ## Detect player-placed structural blocks so forestry, mining, and site selection protect player builds.
  if name == "" or name in ["air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern", "large_fern"]:
    return false
  if name.endsWith("_planks") or name.endsWith("_stairs") or name.endsWith("_slab") or
     name.endsWith("_door") or name.endsWith("_trapdoor") or name.endsWith("_fence") or
     name.endsWith("_fence_gate") or name.endsWith("_wall") or name.endsWith("_glass") or
     name.endsWith("_glass_pane") or name.endsWith("_bed") or name.endsWith("_sign") or
     name.endsWith("_wall_sign") or name.endsWith("_wool") or name.endsWith("_carpet") or
     name.startsWith("stripped_"):
    return true
  name in ["cobblestone", "mossy_cobblestone", "stone_bricks", "bricks", "glass", "glass_pane",
    "crafting_table", "chest", "trapped_chest", "barrel", "furnace", "blast_furnace", "smoker",
    "torch", "wall_torch", "lantern", "soul_lantern", "bookshelf", "ladder", "campfire",
    "anvil", "enchanting_table", "brewing_stand", "iron_bars"]

proc findBestShovel*(view: ActorView): int =
  ## Return slot index of best carried shovel, or -1 if none.
  const tiers = ["netherite_shovel", "diamond_shovel", "iron_shovel", "stone_shovel", "golden_shovel", "wooden_shovel"]
  for t in tiers:
    for entry in view.inventory:
      if entry.item == t: return entry.slot
  -1

proc findBestSword*(view: ActorView): int =
  ## Return slot index of best carried sword (for combat or slicing cobwebs into string), or -1 if none.
  const tiers = ["netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "golden_sword", "wooden_sword"]
  for t in tiers:
    for entry in view.inventory:
      if entry.item == t: return entry.slot
  -1

const CompassDirVecs* = [
  (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
  (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
]

proc nearestCompassIdx*(dx, dz: float64): int =
  ## Map a horizontal direction vector (dx, dz) to the nearest 8-way compass bit index (0..7).
  var bestIdx = 0
  var bestDot = -2.0
  for i, d in CompassDirVecs:
    let dot = d[0] * dx + d[1] * dz
    if dot > bestDot:
      bestDot = dot
      bestIdx = i
  bestIdx

proc isStrafeDirSafe*(view: ActorView, yawDeg: float32, strafeSign: float64): bool =
  ## True when strafing laterally (strafeSign > 0 = left, < 0 = right) stays safely inside walkable ground with 2-block drop/lava clearance.
  let yr = degToRad(yawDeg.float64)
  let sx = cos(yr) * strafeSign
  let sz = sin(yr) * strafeSign
  let bit = 1'u8 shl nearestCompassIdx(sx, sz)
  (view.cliffDirMask and bit) == 0'u8 and
    (view.nearDropDirMask and bit) == 0'u8 and
    (view.safeDirMask == 0'u8 or (view.safeDirMask and bit) != 0'u8)

proc isBackpedalDirSafe*(view: ActorView, yawDeg: float32): bool =
  ## True when stepping backward from yawDeg stays on solid non-lava footing (allowing along-bridge backpedal while blocking drop-offs).
  let yr = degToRad(yawDeg.float64)
  let bx = sin(yr)
  let bz = -cos(yr)
  let bit = 1'u8 shl nearestCompassIdx(bx, bz)
  (view.cliffDirMask and bit) == 0'u8 and
    (view.safeDirMask == 0'u8 or (view.safeDirMask and bit) != 0'u8)

proc isForwardDirSafe*(view: ActorView, yawDeg: float32): bool =
  ## True when walking forward along yawDeg does not step directly into a cliff drop or lava.
  let yr = degToRad(yawDeg.float64)
  let fx = -sin(yr)
  let fz = cos(yr)
  let bit = 1'u8 shl nearestCompassIdx(fx, fz)
  (view.cliffDirMask and bit) == 0'u8

proc chooseSafeDirectionYaw*(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick the safest walkable compass yaw aligned with (wantX, wantZ), strictly staying within safeDirMask on bridges/ledges.
  var dx = wantX
  var dz = wantZ
  if view.nearLava:
    dx += view.lavaRepelX * 2.0
    dz += view.lavaRepelZ * 2.0
  if abs(dx) + abs(dz) < 0.05:
    dx = 1.0
    dz = 0.0
  let norm = hypot(dx, dz)
  dx /= norm
  dz /= norm

  if view.safeDirMask != 0'u8:
    var bestScore = -1e9
    var bestX = dx
    var bestZ = dz
    for i, d in CompassDirVecs:
      if (view.safeDirMask and (1'u8 shl i)) == 0'u8: continue
      var score = d[0] * dx + d[1] * dz
      # Strongly prefer centerline bridge directions that also have 2-block drop/lava clearance!
      if (view.nearDropDirMask and (1'u8 shl i)) == 0'u8:
        score += 0.35
      if score > bestScore:
        bestScore = score
        bestX = d[0]
        bestZ = d[1]
    return radToDeg(arctan2(-bestX, bestZ)).float32
  radToDeg(arctan2(-dx, dz)).float32

proc applyLedgeGuard*(view: ActorView, input: var ActorInput) =
  ## 20 Hz narrow-bridge & lava-ledge combat guard: forbids unsafe lateral strafing, disables edge jumps/sprints
  ## on narrow bridges or lava ledges, sneaks near lethal drop edges so Minecraft's crouch-clamp prevents stepping off,
  ## and steers forward/backpedal motion onto safe footing without throttling normal Overworld sprinting.
  if view.inWater: return
  if view.cliffDirMask == 0'u8 and not view.onNarrowLedge: return

  # 1. Never strafe toward a 1-2 block drop-off or lava.
  if abs(input.strafe) > 0.05'f32:
    let sign = if input.strafe > 0.0'f32: 1.0 else: -1.0
    if not isStrafeDirSafe(view, input.yaw, sign):
      input.strafe = 0.0'f32

  # 2. Immediately adjacent (1 block) to a cliff or lava drop-off: block stepping off, and crouch-clamp on narrow bridges/lava!
  if view.cliffDirMask != 0'u8:
    let fwdUnsafe = input.forward > 0.05'f32 and not isForwardDirSafe(view, input.yaw)
    let backUnsafe = input.forward < -0.05'f32 and not isBackpedalDirSafe(view, input.yaw)
    if view.onNarrowLedge or view.nearLava or fwdUnsafe or backUnsafe:
      input.sneak = true
      input.sprint = false
      input.jump = false
    if fwdUnsafe:
      let yr = degToRad(input.yaw.float64)
      let wantX = -sin(yr)
      let wantZ = cos(yr)
      if view.safeDirMask != 0'u8:
        let safeYaw = chooseSafeDirectionYaw(view, wantX + view.ledgeCenterX * 0.6, wantZ + view.ledgeCenterZ * 0.6)
        let syr = degToRad(safeYaw.float64)
        let align = (-sin(syr)) * wantX + cos(syr) * wantZ
        if align > -0.15:
          input.yaw = safeYaw
        else:
          input.forward = 0.0'f32
      else:
        input.forward = 0.0'f32
    elif backUnsafe:
      input.forward = 0.0'f32
  elif view.onNarrowLedge:
    # Centerline of a narrow bridge: never jump while backpedaling or strafing, and sneak if backpedaling toward a 2-block drop.
    if input.forward < -0.05'f32:
      input.jump = false
      let yr = degToRad(input.yaw.float64)
      let bit = 1'u8 shl nearestCompassIdx(sin(yr), -cos(yr))
      if (view.nearDropDirMask and bit) != 0'u8:
        input.sneak = true
        input.sprint = false
