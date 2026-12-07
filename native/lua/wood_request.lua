-- Observe and execute the retained wood order through the ordinary skill adapters.
function makeWoodRequest(api)
  local function reachChest(chest,item)
    if not approachContainer(chest.x,chest.y,chest.z,600) then return false end
    return nativeOrdinaryChestRoom(inspectBlock(chest.x,chest.y,chest.z),item)==true
  end

  local function felled()
    return (((memory.get("forestry_ledger") or {}).total or {}).felled or 0)
  end

  local function observedTimber(species,unavailable)
    if not tools.observe() then return nil,unavailable end
    return nativeObservedTimber(nativeCarriedStock(tools.slotObservations()),species)
  end

  return function(request)
    local function blocked(reason)
      request=api.load(request.id)
      reason=tostring(reason)
      nativeFinishAcceptedWork(request,false,reason,tick,600)
      local notice="Wood gathering is blocked: "..reason.."."
      if notice~=request.notice then request.notice=notice;say(notice) end
      api.save(request)
      return true
    end

    local order=nativeBeginWoodOrder(request,api.trip)
    api.save(request)
    local work=request.wood
    local species=order.species
    local destinationName=order.destination
    if order.stage=="prepareWood" then
      jobs.checkpoint({phase="checking the axe and requested log destination"})
      local destinations,why=storage.destinations("wood",destinationName)
      if not destinations then return blocked(why or "I couldn't inspect loaded chests") end
      if #destinations==0 then
        return blocked(destinationName and "I couldn't find a loaded chest labeled "..destinationName or "there is no loaded chest for the logs")
      end
      storage.discoverFarms()
      if not ensureAxe(destinations[1]) then return blocked("I couldn't find or craft a usable axe") end
      local destination
      for _,chest in ipairs(destinations) do
        if reachChest(chest,species or "") then destination=chest;break end
      end
      if not destination then return blocked("I couldn't reach a destination chest with room for logs") end
      local carried,readError=observedTimber(species,"I couldn't inspect carried logs before harvesting")
      if not carried then return blocked(readError or "carried log metadata is unavailable") end
      nativePrepareWoodHarvest(work,carried,countItem(order.pattern),order.requested,felled(),destination,api.beginPass())
      order.stage="harvestWood"
      api.save(request)
    end
    if order.stage=="harvestWood" then
      jobs.checkpoint({phase="harvesting and replanting trees"})
      local found,why=api.harvest(work.goal,work.pass,work.anchor,species,true)
      local carried,readError=observedTimber(species,"I couldn't inspect carried harvest metadata")
      if not carried then return blocked(readError or "carried harvest metadata is unavailable") end
      if not nativeRecordWoodHarvest(work,carried,request.exactWood,found) then
        return blocked(why or "I couldn't find a safe reachable tree to harvest")
      end
      api.save(request)
    end
    jobs.checkpoint({phase="storing harvested logs"})
    local destinations,why
    if destinationName and work.anchor then destinations={work.anchor}
    else destinations,why=storage.destinations("wood",destinationName) end
    if not destinations then return blocked(why or "I couldn't inspect the destination chest") end
    for _,delivery in ipairs(nativePlanWoodDelivery(work)) do
      local item,need=delivery.item,delivery.count
      for _,chest in ipairs(destinations) do
        if need<=0 then break end
        if reachChest(chest,item) then
          local verify=api.verify("wood",destinationName,chest)
          while need>0 do
            local carried=inspectInventory()
            if not carried then return blocked("I couldn't inspect the log stack for delivery") end
            local slot=nativeStagedTimberDeposit(carried.items,item,need,work.original[item] or 0)
            if not slot then return blocked("the carried logs do not match the retained harvest") end
            local moved,failure=jobs.transfer("wood_delivery",chest,item,"deposit",slot.count,nil,
              {id=request.id,stored=work.stored[item] or 0},slot.slot,true,verify)
            request=api.load(request.id);work=request.wood
            need=work.yield[item]-(work.stored[item] or 0)
            why=failure or why
            if memory.get("__transfer") then return blocked(why or "the log delivery is awaiting confirmation") end
            if moved==0 then break end
          end
        end
      end
      if need>0 then return blocked(why or "I couldn't store all harvested logs in the destination chest") end
    end
    forestry.settle(work.pass,4)
    local due,waiting,plantingIssue=forestry.debt()
    local cut=forestry.pendingCut()
    local finish=nativeFinishHarvest(work.stored,request.exactWood,{carried=countItem(order.pattern),replants=due+waiting,
      pendingCut=not not cut,plantingIssue=plantingIssue,pickupIssue=cut and cut.pickupProblem,
      felledBefore=work.felledBefore,felledNow=felled()})
    if finish.blocker~="" then
      if finish.retryHarvest then
        work.phase="harvesting"
        if finish.retryGoal then work.goal=finish.retryGoal end
        api.save(request)
      end
      return blocked(finish.blocker)
    end
    nativeFinishAcceptedWork(request,true,nil,tick,600)
    request.delivered,request.retryAt,request.blockedAt=finish.delivered,nil,nil
    work.phase="complete";api.save(request)
    say("I stored "..finish.delivered.." logs in "..(destinationName or "the destination").." chest and finished replanting.")
    return true
  end
end
