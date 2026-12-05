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
  function turns.recovering(request)
    return nativeRecoveringFood(request,memory.get("__transfer"))
  end
  function turns.interrupt(chat,action)
    local stop,cancel=action=="stop",action=="cancel"
    if not stop and not cancel then return end
    local proposals=memory.get("storage_proposals") or {}
    local requests=memory.get("requests") or {}
    local job=memory.get("__job")
    local activeId=tasks.current()=="request" and job and job.payload and job.payload.id
    local plan=nativeInterruptFood(proposals,requests,chat,cancel,activeId,tick)
    if stop then stopWork(chat) end
    memory.set("storage_proposals",proposals)
    if cancel then
      if plan.stopActive then tasks.cancel() end
      memory.set("requests",requests)
      say(plan.notice,chat.key)
    end
    return true
  end
  function turns.run(request,load,save,recovery)
    local ok,why,progress
    if recovery or request.cancelRequested then ok,why,progress=storage.cancelConsolidation(request)
    else ok,why,progress=storage.consolidateFood(request) end
    request=load(request.id)
    progress=progress or request.consolidation or {}
    local notice=nativeCommitFoodTurn(request,ok,recovery,why,progress,tick)
    save(request)
    if notice then notifyRequester(request.id,notice) end
    return true
  end
  return turns
end
