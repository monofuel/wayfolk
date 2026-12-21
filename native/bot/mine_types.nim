## Mining phases and observations shared between the task and its light checks.

import
  std/options

type
  BlockPos* = tuple[x, y, z: int]
  BaseHull* = object
    minX*, minZ*, maxX*, maxZ*: int
  MineLightPhase* = enum
    mlReady, mlMeasure, mlFloor, mlPlace, mlConfirm, mlCraft, mlRetreat
  MineLight* = object
    phase*: MineLightPhase
    pos*: Option[BlockPos]
    targets*: seq[BlockPos]
    checked*: int64
    crafted*: string
    before*: int
  MinePhase* = enum
    mnCheckChests, mnWalkChest, mnWithdraw, mnFindTable, mnWalkTable, mnCraftPick,
    mnScan, mnInspect, mnWalk, mnMine, mnPickup,
    mnFindMineSign, mnReadMineSign,
    mnPickShaft, mnWalkShaft, mnShaftCheck, mnShaftBridge, mnShaftDig,
    mnShaftStep, mnShaftDropJunk, mnBranchScan, mnReturnSurface,
    mnFindChestOut, mnWalkChestOut, mnDepositOut,
    mnFindCargoRoom, mnWalkToStow, mnStowCargo
  MineCargo* = object
    item*: string
    slot*, count*: int
    tried*: set[0..35]
    resume*: MinePhase
    retain*: bool
