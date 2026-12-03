-- Local storage conversation. Model results are advice, not authority. This
-- compiled-in helper is separate from the four replaceable Lua policy files.
function makeStorageTurns(api)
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

  local function allowed(chat)
    return chat.actor and chat.actor~="" and api.authority(chat.actor)~="none"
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
  local function interrupts(chat,control,proposal,pendingProposals)
    if not allowed(chat) then return false end
    local ownerStop=control=="stop" and api.authority(chat.actor)=="owner"
    local function controls(record) return ownerStop or api.sameScope(record,chat) end
    for _,record in ipairs(memory.get("pending_chats") or {}) do
      if record.stage=="storage_plan" and controls(record) then return true end
    end
    for _,request in ipairs(memory.get("requests") or {}) do
      if active(request) and controls(request) then return true end
      if ownerStop and turns.recovering(request) then return true end
    end
    return proposal~=nil or ownerStop and pendingProposals
  end
  local function sameConversation(a,b)
    -- Public turns share a transcript; a private turn cannot consume or
    -- invalidate a different player's (or a public) conversation.
    return api.sameScope(a,b) or (a.recipient or "")=="" and (b.recipient or "")==""
  end
  local function takeProposal(chat)
    local proposals=memory.get("storage_proposals") or {}
    if #proposals==0 then return nil,proposals end
    local now,proposal,removed=wallClock(),nil,false
    for i=#proposals,1,-1 do
      local entry=proposals[i]
      if not entry.bound or type(entry.at)~="number" or now<entry.at or now-entry.at>120 then
        table.remove(proposals,i);removed=true
      elseif sameConversation(entry,chat) then
        if api.sameScope(entry,chat) then proposal=entry end
        table.remove(proposals,i);removed=true
      end
    end
    if removed then memory.set("storage_proposals",proposals) end
    return proposal,proposals
  end
  function turns.arrive(chat,chats)
    -- Every new inbound turn breaks the conversational link, even if the
    -- planner is still working or the legacy queue is too full to accept it.
    local changed=false
    for _,previous in ipairs(chats) do
      if previous.storageLatest and sameConversation(previous,chat) then
        previous.storageLatest=nil;changed=true
      end
    end
    if changed then memory.set("pending_chats",chats) end
    local proposal,proposals=takeProposal(chat)
    local control=turns.control(chat.text)
    if control and interrupts(chat,control,proposal,#proposals>0) then return control end
    if not proposal then return end
    -- Do not turn questions, quotations or added instructions into consent.
    local answer=chat.text:lower():gsub("^%s+",""):gsub("%s+$",""):gsub("[.!]$",""):gsub("%s+"," ")
    if answer=="go ahead" or answer=="yes, go ahead" or answer=="yes go ahead" or answer=="yes, do that" then
      return "approve",proposal
    end
    if answer=="no" or answer=="no thanks" or answer=="no, thanks" then return "decline" end
  end
  local function submit(chat,proposal)
    takeProposal(chat)
    if not allowed(chat) then say("I can take that job from my owner or a delegate.",chat.key);return false end
    if api.held(chat) then return false end
    for _,request in ipairs(memory.get("requests") or {}) do
      if active(request) then say("A food consolidation job is already on my list.",chat.key);return false end
    end
    local known={}
    for _,p in ipairs((memory.get("storage") or {}).food or {}) do known[p.x..","..p.y..","..p.z]=p.storageId end
    for _,p in ipairs(proposal.locations) do
      if not p.storageId or p.storageId~=known[p.x..","..p.y..","..p.z] then
        say("One of those food chests no longer matches its shared registration. Ask me to check again.",chat.key);return false
      end
    end
    local source=api.source(chat)
    if proposal.source then source.text=proposal.source.text;source.approvedBy=chat.messageKey end
    if api.enqueue(chat,{kind="consolidate_food",locations=proposal.locations,source=source}) then
      say("I'll check those food chests in person and only combine matching partial stacks.",chat.key)
      return true
    end
    return false
  end
  function turns.route(chat,action,proposal)
    local text=words(chat.text)
    if action=="approve" or action=="decline" then
      if action=="approve" then submit(chat,proposal)
      else say("Okay, I won't start that storage job.",chat.key) end
      close(chat);return true
    end
    local stop,cancel=action=="stop",action=="cancel"
    if stop or cancel then
      local proposals=memory.get("storage_proposals") or {}
      local requests=memory.get("requests") or {}
      local chats=memory.get("pending_chats") or {}
      local owner=api.authority(chat.actor)=="owner"
      local function controls(record) return api.sameScope(record,chat) or owner and stop end
      do
        if stop and not stopWork(chat) then close(chat);return true end
        for i=#proposals,1,-1 do if controls(proposals[i]) then table.remove(proposals,i) end end
        memory.set("storage_proposals",proposals)
        for i=#chats,1,-1 do
          local record=chats[i]
          if record.stage=="storage_plan" and controls(record) then table.remove(chats,i) end
        end
        memory.set("pending_chats",chats)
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
    if chat.stage and chat.stage~="storage_plan" then return nil end
    -- This selects the storage pilot, not whether a message means read or act.
    -- The planner may defer other skills back to the existing dispatcher.
    if chat.stage~="storage_plan" and not (text:match("%f[%a]chests?%f[%A]") or text:match("%f[%a]storage%f[%A]") or
      text:match("food stacks") or
      text:match("^how much .- do we have") or text:match("^how many .- do we have") or
      text:match("^do we have .+") or text:match("^where do we keep .+")) then return nil end
    local jobsInScope={}
    for _,request in ipairs(memory.get("requests") or {}) do
      if active(request) and api.sameScope(request,chat) then jobsInScope[#jobsInScope+1]=request.status end
    end
    local hint="This player has "..#jobsInScope.." active food consolidation requests on this route."
    if #jobsInScope>0 then hint=hint.." State: "..table.concat(jobsInScope,", ").."." end
    local queued=planStorage(chat.key:gsub("^intent:","storage_plan:"),chat.key,chat.text,hint)
    if queued==nil then return nil end -- No chat worker in this host (e.g. fixtures).
    chat.stage="storage_plan"
    local chats=memory.get("pending_chats") or {}
    for i,record in ipairs(chats) do if record.key==chat.key then chats[i]=chat;break end end
    memory.set("pending_chats",chats)
    return queued
  end
  function turns.finish(key,outcome)
    local chat
    for _,record in ipairs(memory.get("pending_chats") or {}) do
      if record.key==key and record.stage=="storage_plan" then chat=record;break end
    end
    if not chat then return end
    local function reply(text)
      takeProposal(chat)
      say(text,chat.key)
    end
    local action=type(outcome)=="table" and outcome.action or nil
    if action=="defer" then
      chat.stage="legacy"
      local chats=memory.get("pending_chats") or {}
      for i,record in ipairs(chats) do if record.key==chat.key then chats[i]=chat;break end end
      memory.set("pending_chats",chats)
      return api.dispatch(chat)
    elseif action=="reply" then reply(outcome.text)
    elseif (action=="propose_food" or action=="submit_food") and type(outcome.locations)=="table" and #outcome.locations>=2 then
      local text=words(chat.text):gsub("^can you ",""):gsub("^could you ",""):gsub("^please ","")
      local explicit=text=="consolidate the food stacks" or text=="consolidate food stacks" or text=="combine the partial food stacks"
      if api.held(chat) then close(chat);return end
      if not allowed(chat) then
        reply("I can show you what's in shared storage, but only my owner or their delegates can ask me to change it.")
      elseif action=="submit_food" and explicit then submit(chat,outcome)
      elseif chat.storageLatest then
        local proposals=memory.get("storage_proposals") or {}
        if #proposals>=4 then table.remove(proposals,1) end
        proposals[#proposals+1]={actor=chat.actor,recipient=chat.recipient,locations=outcome.locations,
          source=api.source(chat),bound=true,at=wallClock()}
        memory.set("storage_proposals",proposals)
        say("I can combine partial food stacks across "..#outcome.locations.." shared food chests without changing the labels. Shall I start if you reply 'go ahead'?",chat.key)
      end
    else reply("I couldn't finish checking shared storage just now. No items were moved.") end
    close(chat)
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
