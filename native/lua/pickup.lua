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

function pickup.oreDrops(cell,wanted,timeout)
  local rows,complete=observe(4,wanted,oreDropSource(cell),timeout)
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
  local contact
  local function select(rows,complete,canSurvey)
    local selected=nativePickupStep(rows,me,limit,wanted,source,unreachable,contact,complete,canSurvey)
    if selected.stalledCell then unreachable[selected.stalledCell]=true end
    return selected
  end
  waitTicks(10)
  while tick<deadline do
    local selected=select(drops,dropsComplete,true)
    if selected.action=="pickupSurvey" then
      local rows,complete=observe(limit,wanted,source,math.min(40,deadline-tick))
      if tick>=deadline then return false end
      selected=select(rows,complete,false)
    end
    if selected.action~="pickupMove" then return selected.action=="pickupDone" end
    local approach=selected.approach
    local lower=approach.mode=="checkLowerGround" and standable(approach.dx,approach.dy,approach.dz)
    local motion=nativePickupMotion(approach,lower)
    contact=nil
    if motion.jumpTicks>0 then
      jump()
      waitTicks(motion.jumpTicks)
    else
      local reached=goTo(motion.x,motion.z,motion.distance,math.max(1,deadline-tick),nil,motion.y)
      -- Use vanilla pickup reach from beside protected crops.
      if not reached and motion.cropEdgeDistance and
          not walkingAllowed(math.floor(motion.x),math.floor(motion.z)) and tick<deadline then
        reached=goTo(motion.x,motion.z,motion.cropEdgeDistance,math.max(1,deadline-tick))
      end
      if reached and motion.contact then
        contact=approach.drop
        waitTicks(2)
      end
      if reached==false then unreachable[approach.cellKey]=true end
    end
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
    local motion=nativePickupStance(rows,spot,wanted,source,4)
    if tick<deadline and motion and
        goTo(motion.x,motion.z,motion.distance,math.max(1,deadline-tick),nil,motion.y) then
      waitTicks(6)
      if tick>=deadline then break end
      if nativePickupStanceReached(me,spot) and
          nativePickupGroundState(pickup.oreDrops(active,wanted,math.min(40,deadline-tick)))=="clearGround" then
        return true
      end
    end
  end
  return false
end
