-- Execute the shared Nim pickup approach with this actor's movement adapter.
pickup={}

-- The optional source keeps the radius centered on the original broken block.
function pickup.collect(radius,timeout,wanted,source,walkingAllowed)
  local deadline=tick+(timeout or 200)
  local limit=radius or 6
  local unreachable={}
  waitTicks(10)
  while tick<deadline do
    local approach,observed=nativePickupApproach(drops,me,limit,wanted,source,unreachable)
    if not approach and dropsComplete==false then
      local survey=inspectPickupDrops(limit,wanted,source,math.min(40,deadline-tick))
      if not survey or tick>=deadline then return false end
      approach,observed=nativePickupApproach(survey.drops,me,limit,wanted,source,unreachable)
      if not approach then return survey.complete and not observed end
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
