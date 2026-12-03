do
  local HANDLER="food_consolidation"
  if not jobs.exactStackTransfer then return end
  local function coord(p)
    return type(p)=="table" and math.tointeger(p.x) and math.tointeger(p.y) and math.tointeger(p.z)
  end
  local function key(p) return ("%d,%d,%d"):format(p.x,p.y,p.z) end
  local function identified(p) return coord(p) and type(p.storageId)=="string" and #p.storageId==36 end

  local function findRequest(id)
    local requests=memory.get("requests") or {}
    for _,r in ipairs(requests) do if r.id==id then return r,requests end end
  end

  local function scope(r)
    local locations,approved={},{}
    if type(r.locations)~="table" or #r.locations>16 then return nil,nil,"invalid approved food storage locations" end
    for _,p in ipairs(r.locations) do
      if not identified(p) then return nil,nil,"a food chest needs an identity-verified registration and fresh approval" end
      if not approved[key(p)] then
        locations[#locations+1]={x=p.x,y=p.y,z=p.z,storageId=p.storageId};approved[key(p)]=p.storageId
      elseif approved[key(p)]~=p.storageId then return nil,nil,"conflicting approved food chest identities"
      end
    end
    return locations,approved
  end

  local function save(id,state)
    local r,requests=findRequest(id)
    assert(r,"the food consolidation request is missing")
    r.consolidation=state
    memory.set("requests",requests)
  end

  -- Custody is a real loan even after park/cancel. Keep it out of other work
  -- and survival meals, regardless of an accepted request's current status.
  function storage.foodCustody(item,exceptRequest,observed)
    local count=0
    for _,r in ipairs(goalSkills.reserveState("requests",observed) or {}) do
      local b=(r.consolidation or {}).batch
      if r.id~=exceptRequest and b and b.item==item then count=count+b.count end
    end
    return count
  end

  local function registered(p)
    if not identified(p) then return false end
    local registry=memory.get("storage") or {}
    local wanted,found=key(p),false
    for kind,chests in pairs(registry) do
      for _,c in ipairs(chests) do
        if coord(c) and key(c)==wanted then
          if kind~="food" or c.storageId~=p.storageId then return false end
          found=true
        end
      end
    end
    return found
  end

  local function chestSlots(p,seen)
    if not registered(p) then return nil,"the approved food chest is no longer registered at "..key(p) end
    local v,why=seen
    if not v then v,why=inspectBlock(p.x,p.y,p.z,p.storageId) end
    if not v then return nil,why or "cannot inspect the food chest at "..key(p) end
    if v.block~="chest" and v.block~="trapped_chest" then return nil,"the food chest changed at "..key(p) end
    if v.storageId~=p.storageId then return nil,"the food chest identity changed at "..key(p) end
    if v.chestPeer or v.containerSlots==54 then return nil,"the food chest is part of a double chest at "..key(p) end
    if v.containerProtected==true then return nil,"the food chest is protected at "..key(p) end
    if v.exactStackTransfer~=true then return nil,"the runtime cannot guard exact food transfers" end
    if v.containerProtected~=false then return nil,"the food chest is protected or its access is unverified at "..key(p) end
    if v.containerSlots~=27 or type(v.items)~="table" then return nil,"food chest slots are unverified at "..key(p) end
    local slots={}
    for _,s in ipairs(v.items) do
      local slot,count,max=math.tointeger(s.slot),math.tointeger(s.count),math.tointeger(s.maxCount)
      if not slot or slot<0 or slot>=27 or slots[slot] or not count or not max or count<1 or count>max or
          type(s.item)~="string" or type(s.custom)~="boolean" or type(s.food)~="boolean" then
        return nil,"food chest slots are unverified at "..key(p)
      end
      slots[slot]=s
    end
    -- Inspect may yield; never use an anchor revoked during the read.
    if not registered(p) then return nil,"the food chest registration changed at "..key(p) end
    return slots,v.block
  end

  local function plainFood(s)
    return s and s.custom==false and s.food==true and type(s.item)=="string" and s.item:match("^[a-z0-9_]+$")
  end

  local function matches(s,item,count,max)
    if count==0 then return s==nil end
    return plainFood(s) and s.item==item and s.count==count and s.maxCount==max
  end

  -- The guarded bridge requires full movement or no movement. A recovered
  -- receipt needs both the carried delta and the recorded slot's exact state.
  jobs.registerTransfer(HANDLER,function(receipt,moved)
    if moved==0 then return end
    local p=receipt.payload
    local r=findRequest(p.id)
    local state=assert(r and r.consolidation,"the food consolidation receipt lost its request")
    assert(moved==receipt.count and p.exactStack,"the guarded food transfer was not exact")
    local b=state.batch
    if not b and state.last and state.last.sequence==p.sequence and state.last.leg==p.leg then return end
    assert(b and b.sequence==p.sequence and receipt.item==b.item and b.count==moved,"food custody does not match its receipt")
    if p.leg=="take" then
      assert(receipt.direction=="withdraw")
      b.stage="carried"
    else
      assert(receipt.direction=="deposit" and b.stage=="carried" and (p.leg=="merge" or p.leg=="return"))
      if p.leg=="merge" then
        state.moved,state.transfers=state.moved+moved,state.transfers+1
        if b.sourceCount==moved then state.freedSlots=state.freedSlots+1 end
      else state.returned=state.returned+moved end
      state.last={sequence=b.sequence,leg=p.leg,item=b.item,count=moved,source=b.source,target=receipt.target,
        sourceSlot=b.sourceSlot,targetSlot=receipt.slot}
      state.batch=nil
    end
    save(p.id,state)
  end)
  function jobs.checkRecovery(receipt,moved,seen)
    if receipt.handler~=HANDLER then return end
    local g=receipt.payload.exactStack
    if not g or moved~=receipt.count then return "cannot reconcile a non-exact food transfer" end
    if not identified(receipt.target) or g.storageId~=receipt.target.storageId then return "the pending transfer has no matching chest identity" end
    local slots,block=chestSlots(receipt.target,seen)
    if not slots then return block end
    local expected=g.count+(receipt.direction=="withdraw" and -moved or moved)
    if block~=g.block or not matches(slots[receipt.slot],receipt.item,expected,g.maxCount) then
      return "the recorded food slot disagrees with the pending transfer"
    end
  end

  local function unreserved(item,id,observed)
    return storage.reserved(item,id,nil,observed)==0 and storage.requestedOutstanding(item,true,id,nil,observed)==0
  end

  local function carried(item,count)
    local view,why=inspectInventory()
    if not view or type(view.items)~="table" then return nil,why or "cannot inspect food custody" end
    local found
    for _,s in ipairs(view.items) do
      if s.item==item then
        local slot=math.tointeger(s.slot)
        if found or count==0 or s.custom~=false or s.count~=count or not slot or slot<0 or slot>=36 then
          return nil,"carried food disagrees with the exact custody record"
        end
        found=slot
      end
    end
    if count==0 then
      if #view.items<36 then return true end
      return nil,"no free carried inventory slot for the food transfer"
    end
    if found then return found end
    return nil,"cannot find the recorded ordinary food in inventory"
  end

  local function move(id,b,leg)
    local deposit=leg~="take"
    local toSource=leg~="merge"
    local p,slot,block,expected
    if toSource then
      p,slot,block=b.source,b.sourceSlot,b.sourceBlock
      expected=b.sourceCount-(deposit and b.count or 0)
    else p,slot,block,expected=b.target,b.targetSlot,b.targetBlock,b.targetCount end
    local _,approved=scope(findRequest(id) or {})
    if not approved or approved[key(p)]~=p.storageId or not registered(p) then
      return 0,"the recorded food chest is no longer approved and registered at "..key(p)
    end
    local fromSlot,why
    if deposit then
      fromSlot,why=carried(b.item,b.count)
      if not fromSlot then return 0,why end
    end
    local payload={id=id,sequence=b.sequence,leg=leg,beforeHave=deposit and b.count or 0}
    return jobs.transfer(HANDLER,p,b.item,deposit and "deposit" or "withdraw",b.count,slot,payload,fromSlot,true,function()
        if not deposit then
          local room,why=carried(b.item,0)
          if not room then return false,why end
        end
        local slots,actual=chestSlots(p)
        if not slots then return false,actual end
        if actual~=block or not matches(slots[slot],b.item,expected,b.maxCount) then
          return false,"the recorded food slot changed at "..key(p)
        end
        local live=findRequest(id)
        local _,approved=scope(live or {})
        if not approved or approved[key(p)]~=p.storageId then return false,"the approved food scope changed" end
        if leg~="return" then
          if live.cancelRequested then return false,"food consolidation was cancelled" end
          if approved[key(b.source)]~=b.source.storageId or approved[key(b.target)]~=b.target.storageId or not registered(b.source) or
              not registered(b.target) or not unreserved(b.item,id) then
            return false,"the food or its approved storage became unavailable or reserved"
          end
        end
        -- Java repeats these preconditions atomically with mutation. A normal
        -- deposit must never create a stack; only an exact source return can.
        payload.exactStack={block=block,storageId=p.storageId,count=expected,maxCount=b.maxCount,restore=leg=="return"}
        return true
      end)
  end

  local function proposal(views,id)
    local names,groups={},{}
    for _,v in ipairs(views) do
      for slot=0,26 do
        local s=v.slots[slot]
        if plainFood(s) and s.count<s.maxCount then
          if not groups[s.item] then groups[s.item]={};names[#names+1]=s.item end
          local group=groups[s.item]
          group[#group+1]={view=v,stack=s,order=#group+1}
        end
      end
    end
    table.sort(names)
    local observed=goalSkills.reservationSnapshot()
    local protected=false
    for _,item in ipairs(names) do
      local rows=groups[item]
      local allowed=countItem("^"..item.."$")==0 and unreserved(item,id,observed)
      table.sort(rows,function(a,b)
        return a.stack.count<b.stack.count or (a.stack.count==b.stack.count and a.order<b.order)
      end)
      for i,a in ipairs(rows) do
        -- Drain the smallest stack into a fuller one in a *different* chest.
        for j=#rows,i+1,-1 do
          local b=rows[j]
          if a.view~=b.view and a.stack.maxCount==b.stack.maxCount then
            if allowed then
              return {item=item,source=a.view.point,sourceSlot=a.stack.slot,sourceBlock=a.view.block,sourceCount=a.stack.count,
                target=b.view.point,targetSlot=b.stack.slot,targetBlock=b.view.block,targetCount=b.stack.count,
                maxCount=b.stack.maxCount,count=math.min(a.stack.count,b.stack.maxCount-b.stack.count),stage="planned"},a.view,b.view
            end
            protected=true
            break
          end
        end
      end
    end
    return nil,nil,nil,protected
  end

  -- Cancellation can happen with the write intent saved but the response
  -- uncommitted. Reconcile first, then compensate only that exact loan.
  function storage.cancelConsolidation(request)
    local id=request.id
    local r=id and findRequest(id)
    if not r then return false,"the accepted food storage request is missing" end
    local ok,why=jobs.resolveTransfer()
    local state=findRequest(id).consolidation
    local function result(success,reason)
      request.consolidation=state
      return success,reason,state
    end
    if not ok then return result(false,why) end
    if not state then return result(true) end
    if state.schema~=1 then return result(false,"unsupported food consolidation receipt") end
    local b=state.batch
    if b and b.stage=="carried" then
      state.phase="returning food from cancelled consolidation"
      save(id,state)
      jobs.checkpoint({phase=state.phase,moved=state.moved,freedSlots=state.freedSlots})
      local returned,reason=move(id,b,"return")
      state=findRequest(id).consolidation
      if returned~=b.count then
        return result(false,(reason or "the original food slot refused the return").."; "..b.count.." "..b.item.." remain in custody")
      end
    end
    state.batch,state.phase=nil,"food consolidation cancelled"
    save(id,state)
    return result(true)
  end

  -- request.id identifies a retained request with approved food anchors in
  -- request.locations. The receipt handler owns request.consolidation; callers
  -- must preserve it when saving status. No mutation occurs during the survey.
  function storage.consolidateSharedFood(request)
    local id=request.id
    local r=id and findRequest(id)
    local state=r and r.consolidation or {schema=1,sequence=0,moved=0,freedSlots=0,transfers=0,returned=0,scanned=0}
    local function finish(ok,why)
      if r then save(id,state) end
      request.consolidation=state
      return ok,why,state
    end
    if not r then return finish(false,"the accepted food storage request is missing") end
    if r.cancelRequested then return storage.cancelConsolidation(request) end
    if state.schema~=1 then return false,"unsupported food consolidation receipt",state end
    local settled,why=jobs.resolveTransfer()
    state=findRequest(id).consolidation or state
    if not settled then return finish(false,why) end
    local function checkpoint(phase)
      state.phase=phase
      save(id,state)
      jobs.checkpoint({phase=phase,moved=state.moved,freedSlots=state.freedSlots})
    end
    local locations,approved,invalid=scope(r)

    local function deliver(b)
      checkpoint("merging borrowed food into shared storage")
      local problem=invalid or (approved[key(b.source)]~=b.source.storageId or approved[key(b.target)]~=b.target.storageId) and "the approved food scope changed"
      local moved=0
      if not problem then moved,problem=move(id,b,"merge") end
      state=findRequest(id).consolidation
      if moved==b.count then return true end
      problem=problem or "the shared food destination refused the merge"
      if memory.get("__transfer") then return false,problem end
      -- Never pick another chest as a fallback. Only restore the exact stock
      -- to its original slot if that authorized single chest still matches.
      if not invalid and approved[key(b.source)]==b.source.storageId then
        local returned,reason=move(id,b,"return")
        state=findRequest(id).consolidation
        if returned==b.count then return false,problem.."; the borrowed food was returned to its original slot" end
        if reason then problem=problem.."; "..reason end
      end
      return false,problem.."; "..b.count.." "..b.item.." remain in custody"
    end

    if state.batch then
      if state.batch.stage=="carried" then
        local ok,reason=deliver(state.batch)
        if not ok then return finish(false,reason) end
      else
        -- Nothing left the source. Forget the stale plan and survey afresh.
        state.batch=nil
      end
    end
    if invalid then return finish(false,invalid) end
    if #locations<2 then return finish(false,"need at least two approved shared food chests") end

    state.scanned=0
    local views,unavailable={},nil
    for _,p in ipairs(locations) do
      local slots,block
      if registered(p) and approachContainer(p.x,p.y,p.z,600) then slots,block=chestSlots(p)
      else block="cannot reach a registered food chest at "..key(p) end
      if slots then views[#views+1]={point=p,slots=slots,block=block};state.scanned=state.scanned+1
      else unavailable=unavailable or block end
      checkpoint("checking approved shared food chests")
    end

    for _=1,12 do
      local b,source,target,reserved=proposal(views,id)
      if not b then
        if unavailable then return finish(false,unavailable) end
        if reserved then return finish(false,"remaining matching food is reserved or already carried") end
        state.phase="shared food consolidation complete"
        return finish(true)
      end
      state.sequence=state.sequence+1
      b.sequence=state.sequence;state.batch=b
      checkpoint("collecting a partial shared food stack")
      local moved,why=move(id,b,"take")
      state=findRequest(id).consolidation
      if moved~=b.count then
        if not memory.get("__transfer") then state.batch=nil end
        return finish(false,why or "the shared food source refused the transfer")
      end
      local ok,reason=deliver(state.batch)
      if not ok then return finish(false,reason) end
      -- The exact server receipt proves this delta. Re-read each chosen slot
      -- just before the next mutation; this local view only selects candidates.
      local stack=source.slots[b.sourceSlot]
      stack.count=stack.count-moved
      if stack.count==0 then source.slots[b.sourceSlot]=nil end
      target.slots[b.targetSlot].count=target.slots[b.targetSlot].count+moved
    end
    return finish(false,"the bounded food consolidation pass finished; remaining stacks need a fresh check")
  end
end
