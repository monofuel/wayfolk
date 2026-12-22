## Shared task kinds, execution stages and encounter records.

type
  TaskKind* = enum
    tkNone, tkGoto, tkFollow, tkMine, tkPlace, tkUseHeld, tkDropItem, tkCraft, tkSmelt, tkCollectFurnace,
    tkMineResource, tkTendCrops, tkEnchantGear, tkChestTransfer, tkHarvestTrees, tkBuild, tkDemolish,
    tkVisitNether, tkTendLivestock, tkBuildRoad, tkBaseUpkeep, tkTradeVillager, tkFishing, tkSailBoat,
    tkCombat, tkDeathRecovery, tkSleep, tkNetherScout, tkBarterPiglins, tkHuntMobs, tkEndPortal,
    tkEatFood, tkTidyBase, tkUpgradeNetherite, tkParty, tkExtinguish, tkLightBase, tkEscapePit,
    tkPlaceSign, tkLayRails, tkDwarvenHall, tkSalvageDrops, tkCrouch, tkUndergroundEscape

  EscapePhase* = enum
    ueSurvey, ueWalkStep, ueClearMine, uePlaceWalk, uePlaceStep, ueClimbRoute

  EscapeStep* = object
    pos*: tuple[x, y, z: int]
    clearBlocks*: seq[tuple[x, y, z: int]]
    placeBlocks*: seq[tuple[x, y, z: int]]

  EscapeState* = ref object
    phase*: EscapePhase
    steps*: seq[EscapeStep]
    stepIdx*: int
    placeQueue*: seq[tuple[x, y, z: int]]
    clearQueue*: seq[tuple[x, y, z: int]]
    routeIdx*: int
    placedCount*: int
    minedCount*: int
    retries*: int
    mineTicks*: int
    landingTicks*: int
    joinedRoute*: bool
    standPos*: tuple[x, y, z: int]
    targetLabel*: string
    failedLandings*: seq[tuple[x, y, z: int]]
    surveys*: int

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
    lbScan, lbScanGates, lbWalk, lbPlace, lbReadLight, lbWalkDoor, lbCloseDoor, lbWalkGate, lbCloseGate

  SignPhase* = enum
    sgCheckChests, sgWalkChest, sgWithdraw, sgFindTable, sgWalkTable, sgCraft,
    sgWalkSpot, sgInspectSpot, sgPlace, sgWrite, sgVerify

  RailPhase* = enum
    rlCheckChests, rlWalkChest, rlWithdraw, rlFindTable, rlWalkTable, rlCraft,
    rlWalkCell, rlInspectCol, rlPlaceBase, rlClearSnow, rlPlaceRail, rlPlacePower, rlRemoveCorner, rlVerifyCorner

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
    cbSneakWarden, cbRetreat, cbKiteCreeper, cbEngage, cbAttack, cbShootBow, cbPostEquipArmor, cbWallOff

  SleepPhase* = enum
    slCheckSurvival, slFindBed, slWalkBed, slCheckDoor, slCloseDoor, slSleep, slWaitMorning,
    slShelterSurvey, slShelterDig, slShelterCap, slShelterWaitDawn, slShelterUncap

  DeathPhase* = enum
    drInspect, drSiteCheck, drWalk, drLureCamper, drSweep, drEquipArmor, drClear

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

  UpkeepPhase* = enum
    ukReadIngredients, ukReadLabels, ukScanOpenDoors, ukCheckGear,
    ukWalkDropoff, ukTakeDropoff, ukWalkSortChest, ukDepositSort,
    ukWalkWithdrawSign, ukWithdrawSign, ukFindTable, ukWalkTable, ukCraftSign,
    ukWalkLabel, ukPlaceSign, ukWriteSign, ukChestFace, ukLabelSpace, ukCheckMount, ukReadBack,
    ukScanExpand, ukWalkExpand, ukPlaceChest, ukCraftTool, ukEquipGear, ukEquipShieldGear,
    ukWalkCloseDoor, ukCloseDoor, ukStorageRoom, ukRefreshStock, ukRecoverHealth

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
    fsScan, fsScout, fsInspectTrunk, fsWalk, fsChop, fsClimb, fsCrown, fsDescend, fsVerifyTree, fsPickup, fsReplant, fsFindChest, fsWalkChest, fsDeposit, fsCheckStump, fsOverhead, fsCheckReplant

  BuildPhase* = enum
    bsApproachAnchor, bsPickSite, bsRemodelScan, bsCheckSiteReach, bsSurveySite, bsCheckChests, bsGatherWood,
    bsWalkChest, bsWithdraw, bsFindTable, bsWalkTable, bsCraftMissing, bsClearWalk, bsClearMine,
    bsPickupDrops, bsPlaceWalk, bsPlaceBlock, bsScaffoldPlace, bsScaffoldCleanWalk, bsScaffoldCleanMine,
    bsVerifyBuild, bsIgnitePortal, bsExitBuilding,
    bsOpenEntry, bsCloseEntry, bsReadEntry, bsReadLintel, bsReadLight, bsStreet

  CraftPhase* = enum
    cfCheckChests, cfFindTable, cfWalkChest, cfWithdraw, cfWalkTable, cfCraft, cfPlace, cfWalkChestOut, cfDepositOut, cfWalkPlayer, cfDrop, cfFindChestOut

  SmeltPhase* = enum
    smCheckChests, smFindFurnace, smPlaceFurnace, smGatherWood, smWalkChest, smWithdraw,
    smWalkFurnace, smInspectFurnace, smClearOutput, smLoadInput, smLoadFuel,
    smCollect, smFindChestOut, smWalkChestOut, smDepositOut


  FarmPhase* = enum
    fmScan, fmInspect, fmWalk, fmHarvest, fmPickup, fmReplant, fmFindChestOut, fmWalkChestOut, fmDepositOut, fmBed, fmRim, fmCheckCrop,
    fmSurveyLevel, fmLowerLevel, fmCheckLevel, fmTillLevel, fmAudit, fmReturnCell, fmWalkReplant,
    fmCropLabels, fmCropInspect, fmPlanDeposit,
    fmCheckHoe, fmWalkHoeChest, fmTakeHoe, fmFindHoeTable, fmWalkHoeTable, fmCraftHoe
