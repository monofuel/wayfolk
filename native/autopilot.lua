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
      key=decisionKey,index=1,started=wallClock(),origin={x=me.x,y=me.y,z=me.z},
      pointed=me.look and {x=me.look.x,y=me.look.y,z=me.look.z,block=me.look.block} or nil}
    save(r)
    local state='Goal: '..payload..'\nCarried items: '
    for _,s in ipairs(inventory) do state=state..s.count..' '..s.item..'; ' end
    state=state..'\nPersonal notes: '..table.concat(memory.get('autopilot_notes') or {},'; ')
    if not decide(decisionKey,
      'Interpret this local player goal as a supported action and an ordered list of exact Minecraft OUTPUT item IDs and quantities. '..
      'Find and harvest natural trees autonomously; the human does not have to point at resources. Craft requested outputs using real recipes and gather missing wood prerequisites when needed. '..
      'and walk to the pointed block. Do not claim execution. Output items are what the human asks to OBTAIN, never the ingredients they offer. '..
      'Crafting from carried logs requests the crafted output, NOT more logs. Preserve the distinction between inputs and outputs. '..
      'Select craft_items for crafting requested outputs; gather_wood for gathering logs; '..
      'gather_and_craft only when the human explicitly requests BOTH harvesting and crafting. List requested logs before crafted outputs in that combined case. '..
      'Preserve exact quantities; unquantified logs use 4. Use item="logs" for generic wood/logs with unspecified species; the executor finds a suitable real tree. Use an exact species ID only when requested. '..
      'Crafting prerequisites need not be listed; the recipe planner makes intermediates and obtains missing wood itself. '..
      'Use unsupported for combat, storage transfer, building, mining ore, autonomous exploration or questions. '..
      'Return items=[] for walk/unsupported. Never add unrelated tasks or turn existing ingredients into gathering orders.',
      {craft_items='Craft requested outputs, obtaining missing wood prerequisites as needed',gather_wood='Find natural trees and harvest the requested logs',
        gather_and_craft='Explicit request to harvest logs AND craft requested outputs',walk='Walk near the block the player pointed at',unsupported='Goal is outside these V1 actions'},
      state,{items=8}) then block(r,'The model queue could not accept this goal. Resume to try again.') end
  elseif command=='resume' then
    if not r or r.phase=='done' or r.phase=='cancelled' then return 'Enter a new goal.' end
    active=true
    if r.phase=='blocked' and not r.workBlock then r.avoidedTrees={};r.treeTries=0;save(r) end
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
  if choice=='unsupported' then block(r,'I can find and gather nearby wood, craft items, and walk nearby. That goal needs an ability I do not have yet.'); return end
  if choice~='craft_items' and choice~='gather_wood' and choice~='gather_and_craft' and choice~='walk' then block(r,'The model did not select a supported action.'); return end
  if choice~='walk' and #details.items==0 then block(r,'The model omitted the requested items and quantities.'); return end
  for _,item in ipairs(details.items) do
    local wood=item.item=='logs' or item.item:match('_log$')
    if choice=='craft_items' and wood or choice=='gather_wood' and not wood then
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

local SOIL={grass_block=true,dirt=true,coarse_dirt=true,podzol=true,rooted_dirt=true,mycelium=true,moss_block=true,mud=true}
local function findTree(r,item)
  if r.workBlock and r.pointed and r.treeVerified and not r.tree then r.tree=r.pointed end
  if r.tree and (item=='logs' or r.tree.block==item) then return r.tree end
  phase(r,'working','Looking for a natural tree and a safe walking route.')
  local checked,leaves={},{}
  for _,p in ipairs(findBlocks(item=='logs' and '*_log' or item,12) or {}) do
    local column=p.x..','..p.z
    local origin=r.origin or me
    if not checked[column] and not (r.avoidedTrees or {})[column] and
        math.abs(p.x-origin.x)<=12 and math.abs(p.z-origin.z)<=12 then
      checked[column]=true
      local base,seen=p.y,inspectBlock(p.x,p.y,p.z)
      local species=seen and seen.block
      if species and species:match('_log$') and not species:match('^stripped_') and seen.axis=='y' then
        for _=1,6 do
          local below=inspectBlock(p.x,base-1,p.z)
          if not below or below.block~=species or below.axis~='y' then break end
          base=base-1
        end
        local soil=inspectBlock(p.x,base-1,p.z)
        if soil and SOIL[soil.block] then
          if not leaves[species] then leaves[species]=findBlocks(species:gsub('_log$','_leaves'),12) or {} end
          local natural=false
          for _,leaf in ipairs(leaves[species]) do
            if math.abs(leaf.x-p.x)<=3 and math.abs(leaf.z-p.z)<=3 and leaf.y>=base+2 and leaf.y<=base+8 then natural=true;break end
          end
          if natural then
            local count=0
            for y=base,base+5 do
              local log=inspectBlock(p.x,y,p.z)
              if not log or log.block~=species or log.axis~='y' then break end
              count=count+1
            end
            phase(r,'working','Walking to a natural '..species:gsub('_log$','')..' tree.')
            if goTo(p.x+0.5,p.z+0.5,2.5,240) then
              r.tree={x=p.x,y=base,z=p.z,block=species,logs=count};save(r);return r.tree
            end
            r.avoidedTrees=r.avoidedTrees or {};r.avoidedTrees[column]=true;save(r)
          end
        end
      end
    end
  end
  return nil
end

local function safeHarvestSlot()
  local view=inspectInventory()
  if not view then return nil end
  local occupied,fallback={},nil
  for _,s in ipairs(view.items or {}) do
    occupied[s.slot]=true
    if s.slot<9 and s.custom==false then
      if s.item:match('_axe$') and s.maxDamage>s.damage then return s.slot end
      if s.maxDamage==0 then fallback=s.slot end
    end
  end
  for slot=0,8 do if not occupied[slot] then return slot end end
  return fallback
end

local function gather(r,step)
  local target=findTree(r,step.item)
  if not target then return block(r,'I could not find a reachable natural tree nearby. I left wooden buildings and your supplies untouched.') end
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
    if not chosen then
      r.avoidedTrees=r.avoidedTrees or {};r.avoidedTrees[target.x..','..target.z]=true
      r.tree=nil;r.treeTries=(r.treeTries or 0)+1;save(r)
      if r.treeTries<4 then return gather(r,step) end
      return block(r,'The nearby reachable trees did not supply the requested amount. Your goal and collected wood are retained.')
    end
    if chosen.stage~='pickup' then
    phase(r,'working','Approaching the selected tree; '..(carried[step.item] or 0)..' / '..step.target..' '..step.item..' carried.')
    if not goTo(chosen.x+0.5,chosen.z+0.5,2.5,240) then return block(r,'The selected tree has no supported nearby walking route.') end
    local slot=safeHarvestSlot()
    if not slot then return block(r,'The hotbar only has custom equipment. I left it untouched rather than spend its durability.') end
    selectSlot(slot)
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

local function prepareCraft(r,step,available)
  if r.workBlock and step.preparation and r.workBlock.item==step.preparation.item then
    if not gather(r,step.preparation) then return nil,current().detail end
    local fresh,why=plainInventory()
    if not fresh then return nil,why end
    available=fresh
  end
  local needed=step.target-(available[step.item] or 0)
  local chain,after,reason,permanent=goalSkills.recipePlan(step.item,needed,available)
  if chain then return chain end
  if permanent then return nil,reason end
  -- Plan against a nearby real tree before cutting anything. A failed iron
  -- or other non-wood dependency must not trigger unrelated tree harvesting.
  local tree=findTree(r,'logs')
  if not tree then return nil,reason or 'no reachable source for the missing ingredients' end
  local possible={}
  for item,n in pairs(available) do possible[item]=n end
  local logs=findBlocks(tree.block,12) or {}
  local count=0
  for _,p in ipairs(logs) do if p.x==tree.x and p.z==tree.z then count=count+1 end end
  possible[tree.block]=(possible[tree.block] or 0)+count
  chain,after=goalSkills.recipePlan(step.item,needed,possible)
  if not chain then return nil,reason or 'missing ingredients that nearby wood cannot supply' end
  local take=(possible[tree.block] or 0)-(after[tree.block] or 0)
  if take<=0 then return nil,reason end
  step.preparation={item=tree.block,target=(available[tree.block] or 0)+take,count=take};save(r)
  if not gather(r,step.preparation) then return nil,current().detail end
  local fresh,why=plainInventory()
  if not fresh then return nil,why end
  chain,after,reason=goalSkills.recipePlan(step.item,needed,fresh)
  return chain,reason
end

-- The shared recipe executor asks its host policy for a workstation. Obtain
-- and place an ordinary table through the same recipes/placement primitives;
-- this remains a substep of the accepted goal, never a replacement goal.
function crafting.ensureStation()
  local r=current()
  local available,why=plainInventory()
  if not available then return nil end
  if (available.crafting_table or 0)==0 and not r.stationPending then
    r.workstationPlan=r.workstationPlan or {item='crafting_table',target=1,count=1};save(r)
    local steps=prepareCraft(r,r.workstationPlan,available)
    if not steps then return nil end
    for _,part in ipairs(steps) do
      if part.table then return nil end
      local ok=crafting.make(part.item,countItem('^'..part.item..'$')+part.batches*part.output_count,part,{})
      if not ok then return nil end
    end
  end
  local pending=r.stationPending
  if pending then
    local view=inspectBlock(pending.x,pending.y,pending.z)
    local carried=plainInventory()
    if view and carried and view.block=='crafting_table' and (carried.crafting_table or 0)==pending.before-1 then
      memory.set('crafting_table',{x=pending.x,y=pending.y,z=pending.z});r.stationPending=nil;save(r)
      return {x=pending.x,y=pending.y,z=pending.z}
    end
    if not view or not carried or view.block~='air' or (carried.crafting_table or 0)~=pending.before then return nil end
  end
  local x,y,z=math.floor(me.x),math.floor(me.y),math.floor(me.z)
  local site=Site.new()
  if not site:scan(x-3,y-1,z-3,x+3,y+2,z+3) then return nil end
  local selected=pending
  if not selected then
    for _,d in ipairs({{2,0},{-2,0},{0,2},{0,-2},{2,2},{-2,-2}}) do
      local cx,cz=x+d[1],z+d[2]
      local floor=site:get(cx,y-1,cz)
      if site:solid(cx,y-1,cz) and floor~='farmland' and floor~='water' and floor~='lava' and
          site:get(cx,y,cz)==nil and site:get(cx,y+1,cz)==nil then selected={x=cx,y=y,z=cz};break end
    end
  end
  if not selected then return nil end
  local slot=toHotbar('^crafting_table$')
  if not slot or not tools.observe() then return nil end
  local stack
  for _,s in ipairs(inventory) do if s.slot==slot then stack=s end end
  if not stack or not tools.carried(stack) or tools.carried(stack).custom~=false then return nil end
  local carried=plainInventory()
  selected.before=selected.before or carried.crafting_table
  r.stationPending=selected;save(r)
  phase(r,'working','Setting up a crafting table for this goal.')
  if not placeAt(site,selected.x,selected.y,selected.z,'^crafting_table$',{slot=slot}) then return nil end
  local seen=inspectBlock(selected.x,selected.y,selected.z)
  carried=plainInventory()
  if not seen or seen.block~='crafting_table' or not carried or (carried.crafting_table or 0)~=selected.before-1 then return nil end
  memory.set('crafting_table',{x=selected.x,y=selected.y,z=selected.z})
  r.stationPending=nil;save(r);return {x=selected.x,y=selected.y,z=selected.z}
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
      if step.item=='logs' then
        local tree=findTree(r,'logs')
        if not tree then return block(r,'No reachable natural tree found in the nearby loaded area; wooden structures were left alone.') end
        step.item=tree.block;save(r)
      end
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
          local chain,reason=prepareCraft(r,step,available)
          if not chain then return block(r,reason or 'Missing ordinary ingredients for '..step.item..'. Your custom items will not be used.') end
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
