-- The client supplies observations and ordinary player controls. Shared lib,
-- navigation, mining and recipe skills are loaded unchanged before this policy.
local active=false
local decisionKey=nil
local function current() return memory.get('autopilot') end
local function save(r) memory.set('autopilot',r) end
local function phase(r,state,detail)
  r.phase,r.detail=state,detail
  save(r)
end
local function block(r,why)
  phase(r,'blocked',why)
  return false
end

function autopilotControl(command,payload)
  local r=current()
  if command=='pause' then
    active=false; tasks.cancel()
    if r and r.phase~='done' and r.phase~='cancelled' then
      r.previous=r.phase; phase(r,'paused',payload~='' and payload or 'You have control. Resume when ready.')
    end
  elseif command=='cancel' then
    active=false; decisionKey=nil; tasks.cancel()
    if r then phase(r,'cancelled','Task cancelled. You have control.') end
  elseif command=='goal' then
    if #payload==0 or #payload>1000 then return 'Enter a goal of at most 1000 characters.' end
    tasks.cancel(); active=true
    local sequence=(memory.get('autopilot_sequence') or 0)+1
    memory.set('autopilot_sequence',sequence)
    decisionKey='intent:autopilot:'..sequence
    r={id=sequence,goal=payload,phase='planning',detail='Waiting for the configured model to interpret your goal.',
      key=decisionKey,index=1,started=wallClock(),pointed=me.look and {x=me.look.x,y=me.look.y,z=me.look.z,block=me.look.block} or nil}
    save(r)
    local state='Goal: '..payload..'\nCarried items: '
    for _,s in ipairs(inventory) do state=state..s.count..' '..s.item..'; ' end
    if r.pointed then state=state..'\nPointed block: '..r.pointed.block end
    state=state..'\nPersonal notes: '..table.concat(memory.get('autopilot_notes') or {},'; ')
    if not decide(decisionKey,
      'Interpret this local player goal as a supported action and an ordered list of exact Minecraft OUTPUT item IDs and quantities. '..
      'V1 can gather logs from a natural tree explicitly pointed at by the player, craft carried materials with actual recipes, '..
      'and walk to the pointed block. Do not claim execution. Output items are what the human asks to OBTAIN, never the ingredients they offer. '..
      'Crafting from carried logs requests the crafted output, NOT more logs. Preserve the distinction between inputs and outputs. '..
      'Select craft_items for crafting from carried supplies; gather_wood only for explicitly gathering logs; '..
      'gather_and_craft only when the human explicitly requests BOTH harvesting and crafting. List requested logs before crafted outputs in that combined case. '..
      'Preserve exact quantities; unquantified logs use 4. Resolve generic wood/logs to the pointed log species. '..
      'Crafting prerequisites already carried need not be listed; the recipe planner makes intermediates. '..
      'Use unsupported for combat, storage transfer, building, mining ore, autonomous exploration or questions. '..
      'Return items=[] for walk/unsupported. Never add unrelated tasks or turn existing ingredients into gathering orders.',
      {craft_items='Craft the requested output items using carried ingredients',gather_wood='Harvest the requested logs from the pointed natural tree',
        gather_and_craft='Explicit request to harvest logs AND craft requested outputs',walk='Walk near the block the player pointed at',unsupported='Goal is outside these V1 actions'},
      state,{items=8}) then block(r,'The model queue could not accept this goal. Resume to try again.') end
  elseif command=='resume' then
    if not r or r.phase=='done' or r.phase=='cancelled' then return 'Enter a new goal.' end
    active=true
    if not r.plan then
      -- Pending interpretations remain bound to their original request. A
      -- restart discards that pending key and asks again only on explicit resume.
      if decisionKey then phase(r,'planning','Waiting for the original interpretation.')
      else return autopilotControl('goal',r.goal) end
    else phase(r,'working','Rechecking the world and your inventory before continuing.') end
  elseif command=='remember' then
    local notes=memory.get('autopilot_notes') or {}
    if #payload==0 or #payload>300 or #notes>=20 then return 'Use up to 20 notes of 300 characters each.' end
    notes[#notes+1]=payload; memory.set('autopilot_notes',notes)
  elseif command=='forget' then
    local notes=memory.get('autopilot_notes') or {}
    local n=tonumber(payload)
    if n and n>=1 and n<=#notes and n==math.floor(n) then table.remove(notes,n); memory.set('autopilot_notes',notes) end
  elseif command=='edit' then
    local index,text=payload:match('^(%d+)\n(.+)$')
    local notes=memory.get('autopilot_notes') or {}
    index=tonumber(index)
    if not index or not notes[index] or #text>300 then return 'Select a note and enter up to 300 characters.' end
    notes[index]=text;memory.set('autopilot_notes',notes)
  end
  return 'ok'
end

function on_decision(key,choice,details)
  local r=current()
  if not r or key~=r.key or key~=decisionKey or r.phase=='cancelled' then return end
  decisionKey=nil
  if choice=='error' or not details or (details.malformed or 0)>0 then
    block(r,'The model did not return a valid action plan. Your inventory is unchanged.'); return
  end
  if choice=='unsupported' then block(r,'V1 supports a pointed natural tree, crafting from carried materials, and walking to a pointed block.'); return end
  if choice~='craft_items' and choice~='gather_wood' and choice~='gather_and_craft' and choice~='walk' then block(r,'The model did not select a supported action.'); return end
  if choice~='walk' and #details.items==0 then block(r,'The model omitted the requested items and quantities.'); return end
  for _,item in ipairs(details.items) do
    if choice=='craft_items' and item.item:match('_log$') or choice=='gather_wood' and not item.item:match('_log$') then
      block(r,'The model mixed up requested outputs and ingredients. Your goal is retained; no work was started.'); return
    end
  end
  r.plan,r.action,r.index=details.items,choice,1
  if active then phase(r,'working','Plan ready. Checking prerequisites before acting.')
  else phase(r,'paused','Plan ready. You have control; Resume to use it.') end
end

local function plainInventory()
  local seen,why=inspectInventory()
  if not seen then return nil,why end
  local result={}
  for _,s in ipairs(seen.items or {}) do
    if s.custom==false then result[s.item]=(result[s.item] or 0)+s.count end
  end
  return result
end

local function gather(r,step)
  local target=r.pointed
  if not target or target.block~=step.item or not step.item:match('_log$') or step.item:match('^stripped_') then
    return block(r,'Point at the trunk of a natural tree before handing over a wood-gathering goal.')
  end
  -- A human-selected trunk plus nearby leaves is a conservative natural-tree
  -- check. No village-wide search or assumed permission over wooden buildings.
  if not r.treeVerified then
    local leaves=findBlocks(step.item:gsub('_log$','_leaves'),8)
    local natural=false
    for _,p in ipairs(leaves or {}) do
      if math.abs(p.x-target.x)<=4 and math.abs(p.z-target.z)<=4 and p.y>=target.y then natural=true end
    end
    if not natural then return block(r,'I cannot verify leaves around that trunk. Choose a natural tree with visible leaves.') end
    r.treeVerified=true; save(r)
  end
  for _=1,16 do
    local carried,why=plainInventory()
    if not carried then return block(r,why) end
    if (carried[step.item] or 0)>=step.target then r.workBlock=nil;save(r);return true end
    local chosen=r.workBlock
    if chosen and chosen.item~=step.item then return block(r,'The unfinished tree receipt belongs to another item. Your inventory is retained.') end
    if not chosen then
      for _,p in ipairs(findBlocks(step.item,8) or {}) do
        if p.x==target.x and p.z==target.z and math.abs(p.y-target.y)<=6 then chosen=p; break end
      end
      if chosen then
        chosen={x=chosen.x,y=chosen.y,z=chosen.z,item=step.item,before=carried[step.item] or 0,stage='mining'}
        r.workBlock=chosen;save(r)
      end
    end
    if not chosen then return block(r,'No more reachable trunk blocks from the selected tree. Collected items remain in your inventory.') end
    if chosen.stage~='pickup' then
    phase(r,'working','Approaching the selected tree; '..(carried[step.item] or 0)..' / '..step.target..' '..step.item..' carried.')
    if not goTo(chosen.x+0.5,chosen.z+0.5,2.5,240) then return block(r,'The selected tree has no supported nearby walking route.') end
    -- Never wield a custom tool implicitly; bare hands are valid for logs.
    local empty=nil
    for slot=0,8 do
      local occupied=false
      for _,s in ipairs(inventory) do if s.slot==slot then occupied=true end end
      if not occupied then empty=slot; break end
    end
    if not empty then return block(r,'Leave one empty hotbar slot so I can gather wood without using your personal tools.') end
    selectSlot(empty)
    waitTicks(1)
    phase(r,'working','Breaking the selected trunk with normal survival controls.')
    if not mineAt(chosen.x,chosen.y,chosen.z,240,step.item) then return block(r,'That trunk block is out of reach or obstructed. Collected items are retained.') end
    chosen.stage='pickup';r.workBlock=chosen;r.breaks=(r.breaks or 0)+1;save(r)
    end
    phase(r,'working','Collecting the last trunk drop before breaking another block.')
    collectDrops(4,100,{[step.item]=true},{x=chosen.x+0.5,z=chosen.z+0.5})
    local received,why=plainInventory()
    if not received then return block(r,why) end
    if (received[step.item] or 0)<=chosen.before then
      return block(r,'The last trunk drop has not reached your inventory. Resume retries that pickup, without cutting another block.')
    end
    r.workBlock=nil;save(r)
  end
  return block(r,'The bounded tree attempt ended before the requested inventory amount was confirmed.')
end

local function run()
  local r=current()
  if r.action=='walk' then
    local p=r.pointed
    if not p then return block(r,'Point at a nearby destination before handing over control.') end
    phase(r,'working','Walking to the pointed destination.')
    if not goTo(p.x+0.5,p.z+0.5,2,300,nil,p.y+1) then return block(r,'No supported nearby walking route to that destination.') end
  else
    while r.index<=#r.plan do
      local step=r.plan[r.index]
      local available,why=plainInventory()
      if not available then return block(r,why) end
      -- Persist the target before issuing actions. Pause/resume cannot turn
      -- an already confirmed batch into a second request for the same quantity.
      if not step.target then step.target=(available[step.item] or 0)+step.count; save(r) end
      if (available[step.item] or 0)<step.target then
        if step.item:match('_log$') then
          if not gather(r,step) then return false end
        else
          phase(r,'working','Checking actual recipes and carried ingredients for '..step.item..'.')
          local candidates=crafting.candidates(available)
          local observation,reason=lookupRecipe(step.item,candidates)
          if not observation then return block(r,reason) end
          local plan,reason=crafting.choose(observation,step.target-(available[step.item] or 0),available,step.item,true)
          if not plan then return block(r,reason) end
          local chain=crafting.chain(plan,available,candidates,step.item)
          if not chain then return block(r,'Missing ordinary ingredients for '..step.item..'. Your custom items will not be used.') end
          for _,part in ipairs(chain) do
            if part.gather then return block(r,'This recipe needs materials that V1 cannot gather yet.') end
            phase(r,'working','Crafting '..part.item..' through Minecraft; waiting for confirmed inventory changes.')
            local ok,why=crafting.make(part.item,countItem('^'..part.item..'$')+part.batches*part.output_count,part,{})
            if not ok then return block(r,why) end
          end
        end
      end
      local observed,why=plainInventory()
      if not observed then return block(r,why) end
      if (observed[step.item] or 0)<step.target then return block(r,'The requested '..step.item..' amount was not confirmed in your inventory.') end
      step.confirmed=observed[step.item]; r.index=r.index+1; save(r)
    end
  end
  phase(r,'done','Finished. Confirmed results are in your inventory; you have control.')
  active=false
  return true
end

function on_task_done(_,ok,result)
  local r=current()
  if r and not ok and r.phase~='blocked' then block(r,'The action stopped before completion. Your goal and inventory are retained; Resume to recheck.') end
end

function update()
  local r=current()
  if not active then return end
  if r and r.phase=='planning' and wallClock()-(r.started or wallClock())>decisionTimeoutTicks()/20 then
    decisionKey=nil; block(r,'The configured model has not returned a plan. Resume to retry; no work was claimed.'); return
  end
  if r and r.phase=='working' and not tasks.current() then task('autopilot',run) end
  if r and r.phase=='working' then tasks.step() end
end
