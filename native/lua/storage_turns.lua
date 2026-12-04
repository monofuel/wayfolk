-- Immediate controls and recovery for already accepted food transfers.
function makeStorageTurns(api)
  if api.dispatch then
    error("obsolete companion chat policy: install the matching four-file Lua bundle with this native build")
  end
  local turns={}
  local function stopWork(chat)
    tasks.cancel()
    for _,key in ipairs({"job","background_job","active_chore","movement_blocker","movement_attempts","movement_retry"}) do
      memory.set(key,nil)
    end
    memory.set("movement_request",{recipient=chat.recipient,actor=chat.actor,sender=chat.sender,stopSequence=api.sequence(chat)})
    memory.set("movement_speaker",chat.senderId)
    api.setMode("stay","waiting where I am")
    say("I'll wait right here.",chat.key)
    return true
  end
  local function active(request)
    return request.kind=="consolidate_food" and (request.status=="queued" or request.status=="working" or request.status=="blocked")
  end
  function turns.recovering(request)
    if request.kind~="consolidate_food" or request.status~="parked" then return false end
    if request.consolidation and request.consolidation.batch then return true end
    local t=memory.get("__transfer")
    return t and t.handler=="food_consolidation" and t.payload and t.payload.id==request.id
  end
  function turns.readyRecovery(requests)
    for _,request in ipairs(requests) do
      if turns.recovering(request) and (request.retryAt or 0)<=tick then return request end
    end
  end
  function turns.interrupt(chat,action)
    local stop,cancel=action=="stop",action=="cancel"
    if stop or cancel then
      local proposals=memory.get("storage_proposals") or {}
      local requests=memory.get("requests") or {}
      local function controls(record) return api.sameScope(record,chat) end
      do
        if stop and not stopWork(chat) then return true end
        for i=#proposals,1,-1 do if controls(proposals[i]) then table.remove(proposals,i) end end
        memory.set("storage_proposals",proposals)

        if cancel then
          local job=memory.get("__job")
          local custody=false
          for _,request in ipairs(requests) do
            if active(request) and controls(request) then
              request.cancelRequested=true
              if tasks.current()=="request" and job and job.payload and job.payload.id==request.id then tasks.cancel() end
              if request.consolidation and request.consolidation.batch then
                request.status="queued"
                custody=true
              else request.status,request.finishedAt="cancelled",tick end
            end
          end
          memory.set("requests",requests)
          say(custody and "I stopped consolidating. I'll try to return any borrowed food to its original slot when I can work again."
            or "Food consolidation is cancelled.",chat.key)
        end
        return true
      end
    end
  end
  function turns.run(request,load,save,recovery)
    local ok,why,progress
    if recovery or request.cancelRequested then ok,why,progress=storage.cancelConsolidation(request)
    else ok,why,progress=storage.consolidateFood(request) end
    request=load(request.id)
    progress=progress or request.consolidation or {}
    local status,notice,blockedAt,retryAt=nativeFinishFoodTurn(ok,recovery,request.cancelRequested,tostring(why),
      progress.moved,progress.freedSlots,tick)
    request.status=status
    request.error=why
    if blockedAt or recovery then request.retryAt,request.blockedAt=retryAt,blockedAt end
    local changed=notice~=request.notice
    request.notice=notice
    save(request)
    if changed then notifyRequester(request.id,notice) end
    return true
  end
  return turns
end
