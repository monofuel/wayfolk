-- Immediate controls and recovery for already accepted food transfers.
function makeStorageTurns(api)
  if api.dispatch then
    error("obsolete companion chat policy: install the matching four-file Lua bundle with this native build")
  end
  local turns={}
  local function words(text)
    return (text:lower():gsub("[%s%p]+$",""):gsub("^%s+",""):gsub("%s+"," "))
  end
  function turns.control(text)
    text=words(text)
    if text=="stop" or text=="stay" or text=="please stop" or text=="stop working" or text=="stay here" then return "stop" end
    if text=="cancel food consolidation" or text=="cancel the food consolidation" or text=="cancel that storage job" then return "cancel" end
  end

  local function close(chat)
    local chats=memory.get("pending_chats") or {}
    for i,record in ipairs(chats) do
      if record.key==chat.key then table.remove(chats,i);memory.set("pending_chats",chats);return end
    end
  end

  local function stopWork(chat)
    if api.ownerHolds() then say("I'm keeping to my owner's instruction for now.",chat.key);return false end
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
  function turns.designatedChest(chat)
    local chest=chat and chat.observed and chat.observed.look
    local text=(chat and chat.text or ""):lower():gsub("^%s+",""):gsub("^please%s+",""):gsub("[%s.!]+$","")
    local label=text:gsub("^use%s+that%s+","use this "):match("^use%s+this%s+chest%s+for%s+(.+)$")
    local kind=chat and chat.category
    if chest and chest.storageId and kind and
        (label==kind or label==kind.." storage" or label==storage.labels[kind]:lower()) then return chest end
    say("To designate shared storage, point at an unlocked Overworld chest and say 'Use this chest for food' (or name another category).")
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
  function turns.running(requests)
    local job=memory.get("__job")
    local id=tasks.current()=="request" and job and job.kind=="request" and job.payload and job.payload.id
    if not id then return end
    for _,request in ipairs(requests) do
      -- Authority can disappear before its durable acknowledgement. Drop the
      -- normal executor now; a parked checkpoint may only settle and return.
      if request.id==id and active(request) and api.authority(request.actor)=="none" then
        tasks.cancel();return
      end
    end
    return id
  end
  function turns.interrupt(chat,action)
    local stop,cancel=action=="stop",action=="cancel"
    if stop or cancel then
      local proposals=memory.get("storage_proposals") or {}
      local requests=memory.get("requests") or {}
      local owner=api.authority(chat.actor)=="owner"
      local function controls(record) return api.sameScope(record,chat) or owner and stop end
      do
        if stop and not stopWork(chat) then close(chat);return true end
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
        close(chat);return true
      end
    end
  end
  function turns.run(request,load,save,recovery)
    local ok,why,progress
    if recovery or request.cancelRequested then ok,why,progress=storage.cancelConsolidation(request)
    else ok,why,progress=storage.consolidateSharedFood(request) end
    request=load(request.id)
    progress=progress or request.consolidation or {}
    request.status=recovery and "parked" or (ok and (request.cancelRequested and "cancelled" or "done") or "blocked")
    request.error=why
    if not ok then request.retryAt,request.blockedAt=tick+600,tick end
    local moved,freed=progress.moved or 0,progress.freedSlots or 0
    local notice="I moved "..moved.." food items and freed "..freed.." chest "..(freed==1 and "slot." or "slots.")
    if recovery and ok then
      request.retryAt,request.blockedAt=nil,nil
      notice="That storage job stays stopped. I'm no longer holding any food from it."
    elseif recovery then notice="That storage job stays stopped. Its food return is blocked because "..tostring(why).."."
    elseif request.cancelRequested and ok then notice=notice.." The job is cancelled and I'm not holding any of its food."
    elseif not ok then notice=notice.." I stopped because "..tostring(why).."."
    elseif moved==0 then notice="I didn't find ordinary partial food stacks I could combine." end
    local changed=notice~=request.notice
    request.notice=notice
    save(request)
    if changed then notifyRequester(request.id,notice) end
    return true
  end
  return turns
end
