## Phases shared by the road, farm and yard task drivers.

type
  RoadPhase* = enum
    rdLocateVillage, rdFarmSurvey, rdCheckChests, rdWalkChest, rdWithdraw,
    rdFindWater, rdWalkWater, rdScoopWater,
    rdScanGrass, rdWalkGrass, rdBreakGrass,
    rdWalkCenter, rdDigCenter, rdPourWater,
    rdWalkCell, rdInspectCol, rdShaveDirt, rdPlaceDirt, rdTillGround, rdPlantSeed,
    rdFarmTorchWalk, rdFarmTorchPlace,
    rdWalkRoad, rdTrimRoad, rdReadRoad, rdRetryPath, rdShutRoadDoor, rdCheckRoadDoor, rdFlattenPath, rdPlaceCobble, rdReadCurb, rdPlaceTorch,
    rdTidyScan, rdTidySupport, rdTidyFill, rdTidyVerify, rdTidyAfterBlocks, rdTidyAfterLight,
    rdCavityWalk, rdCavityCheck, rdCavityPlace, rdCavityVerify, rdYardSigns, rdYardLabel, rdReviewFarm, rdCutBasin, rdBedSupport, rdHarvestTerrace, rdCollectTerrace, rdFindBed,
    rdGateScan, rdGateNeighbors, rdGateRead, rdGateApproach, rdGateConfirm, rdGateMine, rdGatePickup, rdGatePlace, rdGateVerify,
    rdGateClose, rdGateClosedRead,
    rdObstructionApproach, rdObstructionRead, rdObstructionMine, rdCavityReturn
