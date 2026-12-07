-- Execute the shared Nim pickup approach with this actor's movement adapter.
pickup={}

local function observe(radius,wanted,source,timeout)
  if dropsComplete==true then return drops,true end
  local survey=inspectPickupDrops(radius,wanted,source,timeout)
  if not survey then return {},false end
  return survey.drops,survey.complete
end

local function oreDropSource(cell)
  return {x=cell.x+.5,z=cell.z+.5}
end

function pickup.oreDrops(cell,wanted)
  local rows,complete=observe(4,wanted,oreDropSource(cell))
  return nativeMiningDropCounts(cell,wanted,rows),complete
end

function pickup.dirtEvidence(aim)
  local evidence=nativeScaffoldDirtEvidence(drops,dropsComplete,aim)
  if evidence~="unknown" then return evidence end
  -- Survey the cut's pickup area when unrelated entities fill the snapshot.
  local rows,complete=observe(4,{dirt=true},aim)
  return nativeScaffoldDirtEvidence(rows,complete,aim)
end

function treeHarvest.canopySupport(tree,item)
  local rows,complete=observe(6,{[item]=true},{x=tree.x+.5,z=tree.z+.5})
  for _,cell in ipairs(nativeCanopySupports(tree,item,me.y,rows,complete)) do
    local seen=inspectBlock(cell.x,cell.y,cell.z)
    if seen then
      cell.block=seen.block
      if treeHarvest.crownLeaf(tree,item,cell) then return cell end
    end
  end
end

-- The optional source keeps the radius centered on the original broken block.
function pickup.collect(radius,timeout,wanted,source,walkingAllowed)
  local deadline=tick+(timeout or 200)
  local limit=radius or 6
  local unreachable={}
  waitTicks(10)
  while tick<deadline do
    local approach,observed=nativePickupApproach(drops,me,limit,wanted,source,unreachable)
    if not approach and dropsComplete==false then
      local rows,complete=observe(limit,wanted,source,math.min(40,deadline-tick))
      if tick>=deadline then return false end
      approach,observed=nativePickupApproach(rows,me,limit,wanted,source,unreachable)
      if not approach then return complete and not observed end
    end
    if not approach then return not observed end
    local best=approach.drop
    local reached
    if approach.mode=="jumpFromBelow" then
      jump()
      waitTicks(6)
    elseif approach.mode=="approachLedge" then
      reached=goTo(best.x,best.z,1.2,math.max(1,deadline-tick))
    elseif approach.mode=="checkLowerGround" and standable(approach.dx,approach.dy,approach.dz) then
      reached=goTo(math.floor(best.x)+0.5,math.floor(best.z)+0.5,0.15,
        math.max(1,deadline-tick),math.floor(best.y))
    else
      reached=goTo(best.x,best.z,0.35,math.max(1,deadline-tick))
      -- Use vanilla pickup reach from beside protected crops.
      if not reached and not walkingAllowed(math.floor(best.x),math.floor(best.z)) and tick<deadline then
        reached=goTo(best.x,best.z,1.2,math.max(1,deadline-tick))
        waitTicks(2)
      end
    end
    if reached==false then unreachable[approach.cellKey]=true end
    coroutine.yield()
  end
  return false
end

-- Collect from a neighboring verified stance if the item cell is too short.
function mining.collect(active,wanted)
  local source=oreDropSource(active)
  if collectDrops(4,30,wanted,source) then return true end
  local site=Site.new()
  if not site:scan(active.x-4,active.y-3,active.z-4,active.x+4,active.y+4,active.z+4) then return false end
  local deadline=tick+240
  for _,spot in ipairs(mining.spots(site,active.x,active.y,active.z,settlement.get(),true)) do
    if tick>=deadline then break end
    local rows=observe(4,wanted,source,math.min(40,deadline-tick))
    if tick<deadline and nativePickupInReach(rows,spot,wanted,source,4) and
        goTo(spot.x+.5,spot.z+.5,.15,math.max(1,deadline-tick),nil,spot.y) then
      waitTicks(6)
      if tick>=deadline then break end
      local remaining,complete=observe(4,wanted,source,math.min(40,deadline-tick))
      if complete and not next(nativeMiningDropCounts(active,wanted,remaining)) then return true end
    end
  end
  return false
end
