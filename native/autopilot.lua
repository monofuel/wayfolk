-- The client supplies observations and ordinary player controls. Shared lib,
-- navigation, mining and recipe skills are loaded unchanged before this policy.
local active=false
local decisionKey=nil
local executing,walkingTask
local function current() return memory.get('autopilot') end
local function save(r) memory.set('autopilot',r) end
local sharedWalk=goTo
function goTo(...)
  local thread=coroutine.running()
  if walkingTask==thread then return sharedWalk(...) end
  local r=executing
  if not active or not r then return false,'Autopilot has no active goal' end
  walkingTask=thread
  local ok,why=goalSkills.walk(r,save,sharedWalk,...)
  walkingTask=nil
  return ok,why
end
local function phase(r,state,detail)
  r.phase,r.detail=state,detail
  save(r)
end
local function block(r,why)
  phase(r,'blocked',type(why)=='string' and why or 'The next action could not be confirmed. Your original goal and supplies are retained.')
  return false
end

function autopilotControl(command,payload)
  local r=current()
  if command=='pause' then
    active=false;executing=nil; tasks.cancel()
    if r and r.phase~='done' and r.phase~='cancelled' then
      r.previous=r.phase; phase(r,'paused',payload~='' and payload or 'You have control. Resume when ready.')
    end
  elseif command=='cancel' then
    active=false;executing=nil; decisionKey=nil; tasks.cancel()
    if r then phase(r,'cancelled','Task cancelled. You have control.') end
  elseif command=='goal' then
    if #payload==0 or #payload>1000 then return 'Enter a goal of at most 1000 characters.' end
    tasks.cancel(); active=true
    local sequence=(memory.get('autopilot_sequence') or 0)+1
    memory.set('autopilot_sequence',sequence)
    decisionKey='intent:autopilot:'..sequence
    r={id=sequence,goal=payload,phase='planning',detail='Waiting for the configured model to interpret your goal.',
      key=decisionKey,index=1,started=wallClock(),origin={x=me.x,y=me.y,z=me.z},
      travel=memory.get('autopilot_routes') or {nodes={},edges={}},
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
      'Use mine_resource for gathering natural terrain such as dirt, or extracting ore drops, diamonds or cobblestone. Keep the requested resource and count; use a batch of 8 only when mining quantity is unspecified. '..
      'Use build_structure for geometric construction. Its items contains exactly the structural material with count=1, not loose delivered items. '..
      'For build_structure, structure contains shape pyramid/platform/wall and exact width,height,depth. An unspecified stepped pyramid defaults to width=5,depth=5,height=3; an unspecified platform to 3,1,3; a wall to 5,3,1. Preserve explicitly requested dimensions. For all other actions structure=null. '..
      'Use unsupported for combat, storage transfer or questions. '..
      'Return items=[] for walk/unsupported. Never add unrelated tasks or turn existing ingredients into gathering orders.',
      {craft_items='Craft requested outputs, obtaining their missing materials, tools and workstations as needed',gather_wood='Find natural trees and harvest the requested logs',
        gather_and_craft='Explicit request to harvest logs AND craft requested outputs',mine_resource='Find safely reachable resources and mine the requested fresh drops',
        build_structure='Build the requested geometric structure from ordinary materials',walk='Walk near the block the player pointed at',unsupported='No offered action can do the requested goal'},
      state,{items=8,structure=true}) then block(r,'The model queue could not accept this goal. Resume to try again.') end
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
  if choice=='unsupported' then block(r,'The goal needs an action this executor cannot perform. Your original request is retained; no substitute task was started.'); return end
  if choice~='craft_items' and choice~='gather_wood' and choice~='gather_and_craft' and choice~='walk' and choice~='mine_resource' and choice~='build_structure' then block(r,'The model did not select a supported action.'); return end
  if choice~='walk' and #details.items==0 then block(r,'The model omitted the requested items and quantities.'); return end
  if choice=='walk' and #details.items>0 then block(r,'Walking alone cannot fulfill the requested item outputs. Your goal is retained.');return end
  local outputs,index={},{}
  for _,item in ipairs(details.items) do
    local canonical=item.item=='logs' and 'logs' or crafting.canonical(item.item)
    if not canonical then block(r,'I could not match '..tostring(item.item)..' to an unambiguous item in this world. Your goal is retained.');return end
    local entry=index[canonical]
    if entry then entry.count=entry.count+item.count
    else entry={item=canonical,count=item.count};index[canonical]=entry;outputs[#outputs+1]=entry end
    if entry.count>64 then block(r,'The combined requested quantity exceeds 64 per output; the original goal is retained.');return end
  end
  details.items=outputs
  if choice~='build_structure' and choice~='walk' then
    crafting.correctQuantities(details,r.goal)
    if details.quantityRefusals and #details.quantityRefusals>0 then block(r,'The requested quantity exceeds 64 per output; the original goal is retained.');return end
  end
  if details.structure and choice~='build_structure' then block(r,'The interpretation mixed construction with a different action. Your original goal is retained.');return end
  for _,item in ipairs(details.items) do
    local wood=item.item=='logs' or item.item:match('_log$')
    if choice=='craft_items' and wood or choice=='gather_wood' and not wood then
      block(r,'The model mixed up requested outputs and ingredients. Your goal is retained; no work was started.'); return
    end
    if choice=='mine_resource' then item.extractOnly=true end
  end
  if choice=='build_structure' then
    local geometry,why=goalSkills.geometry(details.structure)
    if not geometry or #details.items~=1 then block(r,why or 'The structure needs one exact material.');return end
    r.structure,r.material=details.structure,details.items[1].item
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
local function findTree(r,item,discover)
  if r.workBlock and r.pointed and r.treeVerified and not r.tree then r.tree=r.pointed end
  if r.tree and (item=='logs' or r.tree.block==item) then return r.tree end
  phase(r,'working','Looking for a natural tree and a safe walking route.')
  local checked,leaves={},{}
  for _,p in ipairs(findBlocks(item=='logs' and '*_log' or item,12) or {}) do
    local column=p.x..','..p.z
    local origin=r.origin or me
    if not checked[column] and not (r.avoidedTrees or {})[column] and goalSkills.searchInside(origin,p) then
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
            local count,knownTop=0,false
            for y=base,base+15 do
              local log=inspectBlock(p.x,y,p.z)
              if not log then break end
              if log.block~=species or log.axis~='y' then knownTop=true;break end
              count=count+1
            end
            phase(r,'working','Walking to a natural '..species:gsub('_log$','')..' tree.')
            -- Approach actual ground, not the trunk block's Y. A raised trunk
            -- is not a standing cell. Do not start a column we cannot finish
            -- from this reached ground without scaffolding.
            if knownTop and count<16 and goTo(p.x+0.5,p.z+0.5,1.3,240) and
                eyeDistance(p.x+.5,base+count-.5,p.z+.5)<=REACH-.2 then
              r.tree={x=p.x,y=base,z=p.z,block=species,logs=count,top=base+count-1};save(r);return r.tree
            end
            r.avoidedTrees=r.avoidedTrees or {};r.avoidedTrees[column]=true;save(r)
          end
        end
      end
    end
  end
  if discover==false then return nil end
  r.searches=r.searches or {}
  local key='wood:'..item
  r.searches[key]=r.searches[key] or {visited={},blocked={}}
  save(r)
  local advanced,why=goalSkills.searchHop(r,r.searches[key],'wood',save)
  if advanced then return findTree(r,item,true) end
  return nil,why
end

local function safeHarvestSlot(kind)
  local view=inspectInventory()
  if not view then return nil end
  local occupied,fallback={},nil
  for _,s in ipairs(view.items or {}) do
    occupied[s.slot]=true
    if s.slot<9 and s.custom==false then
      if s.item:match('_'..(kind or 'axe')..'$') and s.maxDamage>s.damage then return s.slot end
      if s.maxDamage==0 then fallback=s.slot end
    end
  end
  for slot=0,8 do if not occupied[slot] then return slot end end
  return fallback
end

local function gather(r,step)
  local target,why=findTree(r,step.item)
  if not target then return false,why or 'I could not find a reachable natural tree in the bounded search. Wooden buildings were left untouched.' end
  for _=1,16 do
    local carried,why=plainInventory()
    if not carried then return block(r,why) end
    if (carried[step.item] or 0)>=step.target and not target.started and not r.workBlock then return true end
    local chosen=r.workBlock
    if chosen and chosen.item~=step.item then return block(r,'The unfinished tree receipt belongs to another item. Your inventory is retained.') end
    if not chosen then
      -- A visible-only discovery query can omit the last log behind leaves.
      -- Recheck the received blocks of this already recorded natural column;
      -- an empty visible list is not evidence that the trunk is gone.
      local top=target.top or target.y+(target.logs or 6)-1
      for y=target.y,top do
        local seen=inspectBlock(target.x,y,target.z)
        if not seen then return block(r,'The remaining trunk could not be observed; its unfinished receipt is saved.') end
        if seen.block==step.item and seen.axis=='y' then chosen={x=target.x,y=y,z=target.z};break end
      end
      if chosen then
        chosen={x=chosen.x,y=chosen.y,z=chosen.z,item=step.item,before=carried[step.item] or 0,stage='mining'}
        r.workBlock=chosen;save(r)
      end
    end
    if not chosen then
      -- Finish this one selected trunk even when its last few logs exceed the
      -- requested minimum. Never call a partial floating trunk a completed job.
      if target.started and (carried[step.item] or 0)>=step.target then
        target.finished=true;save(r);return true
      end
      r.avoidedTrees=r.avoidedTrees or {};r.avoidedTrees[target.x..','..target.z]=true
      r.tree=nil;r.treeTries=(r.treeTries or 0)+1;save(r)
      if r.treeTries<4 then return gather(r,step) end
      return block(r,'The nearby reachable trees did not supply the requested amount. Your goal and collected wood are retained.')
    end
    if chosen.stage~='pickup' then
    phase(r,'working','Approaching the selected tree; '..(carried[step.item] or 0)..' / '..step.target..' '..step.item..' carried.')
    if not goTo(chosen.x+0.5,chosen.z+0.5,1.3,600) then
      if not target.started and not chosen.attempted then
        r.workBlock=nil;r.avoidedTrees=r.avoidedTrees or {};r.avoidedTrees[target.x..','..target.z]=true
        r.tree=nil;r.treeTries=(r.treeTries or 0)+1;save(r)
        if r.treeTries<4 then return gather(r,step) end
      end
      return block(r,'I could not reach the remaining trunk safely. Your wood and unfinished tree are saved.')
    end
    local slot=safeHarvestSlot()
    if not slot then return block(r,'The hotbar only has custom equipment. I left it untouched rather than spend its durability.') end
    selectSlot(slot)
    waitTicks(1)
    if not target.started then
      -- Old checkpoints may predate the full-column observation. Keep their
      -- accepted goal, but verify the current upper trunk before another cut.
      local top=target.top or chosen.y
      for _,p in ipairs(findBlocks(step.item,12) or {}) do
        if p.x==target.x and p.z==target.z and p.y>=target.y then top=math.max(top,p.y) end
      end
      if eyeDistance(target.x+.5,top+.5,target.z+.5)>REACH-.2 then
        return block(r,'This tree is too tall to finish safely from the reached ground. Its remaining trunk is saved; no new block was cut.')
      end
      target.top=top
    end
    phase(r,'working','Breaking the selected trunk with normal survival controls.')
    chosen.attempted=true;target.started=true;save(r)
    -- Clear only foliage obstructing this recorded natural trunk's ray. This
    -- uses the same ordinary survival mineAt as companion tree work; unrelated
    -- solid blocks and leaves outside this crown are never cleared here.
    for _=1,6 do
      lookAt(chosen.x+.5,chosen.y+.5,chosen.z+.5);waitTicks(2)
      local hit=me.look
      if not hit or hit.block~=step.item:gsub('_log$','_leaves') or
          math.abs(hit.x-target.x)>3 or math.abs(hit.z-target.z)>3 or
          hit.y<target.y+2 or hit.y>(target.top or chosen.y)+2 then break end
      if not mineAt(hit.x,hit.y,hit.z,100,hit.block) then return block(r,'The leaves blocking this trunk could not be cleared safely; the tree receipt is saved.') end
    end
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

-- Soil uses the same observed poses, survival breaking and pickup as wood;
-- it does not need a recipe or a pickaxe/tool-wear receipt to yield dirt.
local function gatherDirt(r,step)
  step.harvested=step.harvested or 0
  while step.harvested<step.count do
    local carried,why=plainInventory()
    if not carried then return false,why end
    local cut=step.cut
    if cut and cut.stage=='breaking' and not cut.attempted and
        (goalSkills.routeSupport(r,cut.x,cut.y,cut.z) or cut.x==math.floor(me.x) and cut.z==math.floor(me.z) and cut.y<me.y) then
      step.cut=nil;cut=nil;save(r)
    end
    if not cut then
      if not dropsComplete then return false,'Nearby loose-item observations are incomplete; no dirt was dug.' end
      for _,drop in ipairs(drops) do if drop.item=='dirt' then return false,'Loose dirt is already nearby; I have not counted it as newly harvested.' end end
      for _,pattern in ipairs({'dirt','grass_block'}) do
        for _,p in ipairs(findBlocks(pattern,12) or {}) do
          if goalSkills.searchInside(r.origin,p) and not goalSkills.routeSupport(r,p.x,p.y,p.z) then
            local seen=inspectBlock(p.x,p.y,p.z)
            if seen and (seen.block=='dirt' or seen.block=='grass_block') and seen.requiresTool==false and not mining.hazard(seen) then
              local site=Site.new()
              if site:scan(p.x-4,p.y-3,p.z-4,p.x+4,p.y+4,p.z+4) then
                local spots=mining.spots(site,p.x,p.y,p.z,settlement.get())
                table.sort(spots,function(a,b)
                  return (a.x+.5-me.x)^2+(a.y-me.y)^2+(a.z+.5-me.z)^2 < (b.x+.5-me.x)^2+(b.y-me.y)^2+(b.z+.5-me.z)^2
                end)
                for i,spot in ipairs(spots) do
                  if i>6 then break end
                  if goTo(spot.x+.5,spot.z+.5,.2,180,nil,spot.y) and not goalSkills.routeSupport(r,p.x,p.y,p.z) and
                      not (p.x==math.floor(me.x) and p.z==math.floor(me.z) and p.y<me.y) then
                    local arrived,why=plainInventory()
                    if not arrived then return false,why end
                    cut={x=p.x,y=p.y,z=p.z,item='dirt',block=seen.block,aimY=spot.aimY,before=arrived.dirt or 0,stage='breaking'}
                    break
                  end
                end
              end
            end
          end
          if cut then break end
        end
        if cut then break end
      end
      if not cut then return false,'I could not reach a safe patch of exposed dirt or grass nearby; crops, paths and supporting ground were left alone.' end
      step.cut=cut;save(r)
    end
    if cut.stage=='breaking' then
      local seen=inspectBlock(cut.x,cut.y,cut.z)
      if seen and seen.block=='air' and cut.attempted then cut.stage='pickup';save(r)
      else
      if not seen or seen.block~=cut.block or seen.requiresTool~=false or mining.hazard(seen) or
          goalSkills.routeSupport(r,cut.x,cut.y,cut.z) or
          settlement.protected({x0=cut.x,x1=cut.x,z0=cut.z,z1=cut.z}) or
          cut.x==math.floor(me.x) and cut.z==math.floor(me.z) and cut.y<me.y then
        return false,'The selected dirt is no longer safe to dig; your goal and supplies are retained.'
      end
      local slot=safeHarvestSlot('shovel')
      if not slot then return false,'There is no ordinary shovel or safe hotbar slot; custom equipment was left alone.' end
      selectSlot(slot);waitTicks(1)
      phase(r,'working','Digging dirt for your goal: '..step.harvested..' / '..step.count..' collected.')
      cut.attempted=true;save(r)
      if not mineAt(cut.x,cut.y,cut.z,120,cut.block,cut.aimY) then return false,'The selected dirt could not be broken from the safe standing place.' end
      cut.stage='pickup';save(r)
      end
    end
    collectDrops(4,100,{dirt=true},{x=cut.x+.5,z=cut.z+.5})
    local after,why=plainInventory()
    if not after then return false,why end
    if (after.dirt or 0)<=cut.before then return false,'The last dirt drop has not reached your inventory; its pickup is retained for Resume.' end
    step.harvested=step.harvested+1;step.cut=nil;save(r)
  end
  return true
end

local obtain,station
local function prepareCraft(r,step,available,depth)
  if r.workBlock and step.preparation and r.workBlock.item==step.preparation.item then
    if not gather(r,step.preparation) then return nil,current().detail end
    local fresh,why=plainInventory()
    if not fresh then return nil,why end
    available=fresh
  end
  local needed=step.target-(available[step.item] or 0)
  local chain,after,reason,permanent,plan=goalSkills.recipePlan(step.item,needed,available)
  if chain then return chain end
  if permanent then return nil,reason end
  -- Plan against a nearby real tree before cutting anything. A failed iron
  -- or other non-wood dependency must not trigger unrelated tree harvesting.
  local tree=findTree(r,'logs',false)
  if tree and ((tree.x-me.x)^2+(tree.z-me.z)^2>8^2 or math.abs(tree.y-me.y)>4) then
    if not goTo(tree.x+.5,tree.z+.5,2.5,900,nil,tree.y) then return nil,'the retained natural tree has no supported return route for recipe supplies' end
    available,reason=plainInventory()
    if not available then return nil,reason end
  end
  local possible={}
  for item,n in pairs(available) do possible[item]=n end
  local logs=tree and findBlocks(tree.block,12) or {}
  local count=0
  for _,p in ipairs(logs) do if p.x==tree.x and p.z==tree.z then count=count+1 end end
  if tree and count==0 and not r.workBlock then
    r.avoidedTrees=r.avoidedTrees or {};r.avoidedTrees[tree.x..','..tree.z]=true
    r.tree=nil;save(r)
    local nextTree,why=findTree(r,'logs',true)
    if not nextTree then return nil,why end
    return prepareCraft(r,step,available,depth)
  end
  if tree then possible[tree.block]=(possible[tree.block] or 0)+count end
  local missing
  chain,after,missing,permanent,plan=goalSkills.recipePlan(step.item,needed,possible)
  if not chain then
    if not plan or not plan.missing[1] then return nil,reason or missing end
    local part=plan.missing[1]
    local choices={}
    for item in pairs(part.accepted) do choices[#choices+1]=item end
    table.sort(choices)
    if #choices==0 then
      if tree then return nil,'The observed '..part.label..' has no supported acquisition candidate; the original goal and supplies are retained.' end
      local tree,why=findTree(r,'logs',true)
      if not tree then return nil,why or 'the recipe has no observed usable '..part.label end
      return prepareCraft(r,step,available,depth)
    end
    local item=choices[1]
    step.dependencies=step.dependencies or {}
    local child=step.dependencies[item]
    if not child then child={item=item,count=part.count,target=(available[item] or 0)+part.count};step.dependencies[item]=child;save(r) end
    local ok,why=obtain(r,child,(depth or 0)+1)
    if not ok then return nil,why end
    local fresh,why=plainInventory()
    if not fresh then return nil,why end
    return prepareCraft(r,step,fresh,(depth or 0)+1)
  end
  if not tree then return chain end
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
station=function(r,item,depth)
  r.stations=r.stations or {}
  local work=r.stations[item] or {};r.stations[item]=work
  if work.position then
    local p=work.position
    if not goTo(p.x+.5,p.z+.5,2,900,nil,p.y) then return nil,'the retained workstation has no currently supported return route' end
    local seen=inspectBlock(work.position.x,work.position.y,work.position.z)
    if seen and seen.block==item then return work.position end
    return nil,'the retained '..crafting.label(item)..' is missing or unavailable'
  end
  local available,why=plainInventory()
  if not available then return nil,why end
  if (available[item] or 0)==0 and not work.pending then
    work.acquire=work.acquire or {item=item,target=1,count=1};save(r)
    local ok,why=obtain(r,work.acquire,(depth or 0)+1)
    if not ok then return nil,why end
  end
  local pending=work.pending
  if pending then
    local view=inspectBlock(pending.x,pending.y,pending.z)
    local carried=plainInventory()
    if view and carried and view.block==item and (carried[item] or 0)==pending.before-1 then
      work.position={x=pending.x,y=pending.y,z=pending.z};work.pending=nil;save(r)
      if item=='crafting_table' then memory.set(item,work.position) end
      return work.position
    end
    if not view or not carried or view.block~='air' or (carried[item] or 0)~=pending.before then return nil,'the workstation placement receipt changed' end
  end
  local x,y,z=math.floor(me.x),math.floor(me.y),math.floor(me.z)
  local site=Site.new()
  if not site:scan(x-3,y-1,z-3,x+3,y+2,z+3) then return nil,'the nearby workstation site is unavailable' end
  local selected=pending
  if not selected then
    for _,d in ipairs({{2,0},{-2,0},{0,2},{0,-2},{2,2},{-2,-2}}) do
      local cx,cz=x+d[1],z+d[2]
      local floor=site:get(cx,y-1,cz)
      if site:solid(cx,y-1,cz) and floor~='farmland' and floor~='water' and floor~='lava' and
          site:get(cx,y,cz)==nil and site:get(cx,y+1,cz)==nil then selected={x=cx,y=y,z=cz};break end
    end
  end
  if not selected then return nil,'no empty supported nearby site fits the '..crafting.label(item) end
  local slot,why=goalSkills.plainSlot(item)
  if not slot then return nil,why end
  if not tools.observe() then return nil,'ordinary workstation item metadata is unavailable' end
  local stack
  for _,s in ipairs(inventory) do if s.slot==slot then stack=s end end
  if not stack or not tools.carried(stack) or tools.carried(stack).custom~=false then return nil,'the ordinary workstation stack changed' end
  local carried,why=plainInventory()
  if not carried then return nil,why end
  selected.before=selected.before or carried[item]
  work.pending=selected;save(r)
  phase(r,'working','Setting up a '..crafting.label(item)..' for this goal.')
  if not placeAt(site,selected.x,selected.y,selected.z,'^'..item..'$',{slot=slot}) then return nil,'the workstation placement is not confirmed' end
  local seen=inspectBlock(selected.x,selected.y,selected.z)
  carried=plainInventory()
  if not seen or seen.block~=item or not carried or (carried[item] or 0)~=selected.before-1 then return nil,'the workstation world/inventory receipt is not confirmed' end
  work.position={x=selected.x,y=selected.y,z=selected.z};work.pending=nil;save(r)
  if item=='crafting_table' then memory.set(item,work.position) end
  sneak(false);waitTicks(2);return work.position
end

function crafting.ensureStation()
  return station(executing or current(),'crafting_table',0)
end

local function furnaceView(p)
  sneak(false);waitTicks(2)
  if not goTo(p.x+.5,p.z+.5,2,180,nil,p.y) then return nil,'the owned furnace has no supported walking route' end
  return interactBlock('inspect',p.x,p.y,p.z)
end

local function smelt(r,step,depth)
  local batch=step.smelt
  if not batch then
    local available,why=plainInventory()
    if not available then return false,why end
    local tree=findTree(r,'logs',false)
    local fuels={'coal','charcoal'}
    local knownFuel={coal=true,charcoal=true}
    for item in pairs(available) do
      local plank=item:match('_log$') and item:gsub('_log$','_planks') or item:match('_planks$') and item
      if plank and not knownFuel[plank] then fuels[#fuels+1]=plank;knownFuel[plank]=true end
    end
    if tree then fuels[#fuels+1]=tree.block:gsub('_log$','_planks') end
    local candidates={'raw_iron','raw_gold','raw_copper','iron_ore','gold_ore','copper_ore'}
    for _,item in ipairs(fuels) do candidates[#candidates+1]=item end
    for item in pairs(available) do candidates[#candidates+1]=item end
    local observed,why=lookupRecipe(step.item,candidates)
    if not observed then return false,why end
    local recipe,input=goalSkills.cooking(observed,available)
    if not recipe then return false,'no observed ordinary furnace recipe for '..crafting.label(step.item) end
    local n=step.target-(available[step.item] or 0)
    step.raw=step.raw or {item=input,target=n,count=math.max(0,n-(available[input] or 0))};save(r)
    local ok,why=obtain(r,step.raw,depth+1)
    if not ok then return false,why end
    available,why=plainInventory()
    if not available then return false,why end
    local fuel,burn
    for _,item in ipairs(fuels) do
      local ticks=observed.fuels and observed.fuels[item]
      if ticks and (available[item] or 0)>=math.ceil(n*recipe.cooking_ticks/ticks) then fuel,burn=item,ticks;break end
    end
    if not fuel then
      local preferred=fuels[#fuels]:match('_planks$') and fuels[#fuels] or 'coal'
      if observed.fuels and observed.fuels[preferred] then fuel,burn=preferred,observed.fuels[preferred] end
    end
    if not fuel then return false,'no observed usable furnace fuel for this batch' end
    local fuelCount=math.ceil(n*recipe.cooking_ticks/burn)
    step.fuel=step.fuel or {item=fuel,target=fuelCount,count=math.max(0,fuelCount-(available[fuel] or 0))};save(r)
    ok,why=obtain(r,step.fuel,depth+1)
    if not ok then return false,why end
    local p,why=station(r,'furnace',depth+1)
    if not p then return false,why end
    local view,why=furnaceView(p)
    if not view then return false,why end
    if #view.items>0 then return false,'the newly placed furnace already contains other supplies; they were left untouched' end
    batch={position=p,input=input,fuel=fuel,amount=n,fuelCount=fuelCount,inputDeposited=0,fuelDeposited=0,collected=0,cookingTicks=recipe.cooking_ticks}
    step.smelt=batch;save(r)
  end
  local p=batch.position
  local function transfer(item,direction,n,fromSlot,toSlot,field)
    local available,why=plainInventory()
    if not available then return false,why end
    batch.pending={item=item,direction=direction,amount=n,before=available[item] or 0,field=field};save(r)
    local result,why=interactBlock('transfer',p.x,p.y,p.z,{item=item,direction=direction,count=n,fromSlot=fromSlot,toSlot=toSlot})
    if not result or result.moved~=n then return false,why or 'the exact furnace batch was not confirmed' end
    batch[field]=batch[field]+n;batch.pending=nil;save(r);return true
  end
  if batch.pending then
    local available,why=plainInventory()
    if not available then return false,why end
    local pending=batch.pending
    local change=(available[pending.item] or 0)-pending.before
    if pending.direction=='deposit' then change=-change end
    if change==pending.amount then batch[pending.field]=batch[pending.field]+change;batch.pending=nil;save(r)
    elseif change==0 then batch.pending=nil;save(r)
    else return false,'the interrupted furnace transfer has an ambiguous item count; its receipt is retained' end
  end
  for _,input in ipairs({{item=batch.input,amount=batch.amount,field='inputDeposited',slot=0},
      {item=batch.fuel,amount=batch.fuelCount,field='fuelDeposited',slot=1}}) do
    while batch[input.field]<input.amount do
      local view,why=furnaceView(p)
      if not view then return false,why end
      for _,s in ipairs(view.items) do
        local expected=s.slot==0 and batch.input or s.slot==1 and batch.fuel or step.item
        if s.custom~=false or s.item~=expected then return false,'the owned furnace now contains unrecognized supplies; they were left untouched' end
      end
      local slot,why=goalSkills.plainSlot(input.item)
      if not slot then return false,why end
      local n=math.min(8,input.amount-batch[input.field])
      local ok,why=transfer(input.item,'deposit',n,slot,input.slot,input.field)
      if not ok then return false,why end
    end
  end
  if not batch.cookStarted then
    batch.cookStarted=wallClock()
    batch.untilAt=batch.cookStarted+math.ceil((batch.amount*(batch.cookingTicks or 200)+400)/20)
    save(r)
  end
  while batch.collected<batch.amount do
    local view,why=furnaceView(p)
    if not view then return false,why end
    local output
    for _,s in ipairs(view.items) do if s.slot==2 then output=s end end
    if output then
      if output.item~=step.item or output.custom~=false or output.count>batch.amount-batch.collected or output.count>8 then
        return false,'the furnace output differs from its retained batch'
      end
      local ok,why=transfer(step.item,'withdraw',output.count,2,nil,'collected')
      if not ok then return false,why end
    elseif wallClock()>batch.untilAt then return false,'the furnace has not produced its expected output; retained inputs were not replaced'
    else phase(r,'working','Smelting the supplies for your original goal: '..batch.collected..' / '..batch.amount..' confirmed.');waitTicks(20) end
  end
  return true
end

obtain=function(r,step,depth)
  depth=depth or 0
  if depth>8 then return false,'the bounded prerequisite chain is too deep; the original goal and supplies are retained' end
  local available,why=plainInventory()
  if not available then return false,why end
  if not step.target then step.target=(available[step.item] or 0)+step.count;save(r) end
  if (available[step.item] or 0)>=step.target and not (r.tree and r.tree.started and not r.tree.finished) and not r.workBlock and not step.cut and not (step.smelt and step.smelt.pending) and
      (not step.extractOnly or (step.harvested or 0)>=step.count) then return true end
  if step.item=='logs' then
    local tree,why=findTree(r,'logs')
    if not tree then return false,why or 'no reachable natural tree found in the bounded search' end
    step.item=tree.block;save(r)
  end
  if step.item:match('_log$') then return gather(r,step) end
  if step.item=='dirt' then return gatherDirt(r,step) end
  if mining.kinds[step.item] or step.item=='cobblestone' then
    step.count=step.count or math.max(1,step.target-(available[step.item] or 0))
    step.patterns=goalSkills.resourcePatterns(step.item)
    phase(r,'working','Finding a safely reachable source of '..crafting.label(step.item)..' for your goal.')
    local function matches(seen)
      return goalSkills.resourceMatches(step.item,seen)
    end
    local function prepare(harvest)
      if mining.carriedTool(harvest) then return true end
      for _,tool in ipairs(harvest or {}) do
        if tool:match('_pickaxe$') and not tool:match('^golden_') then
          step.tools=step.tools or {}
          local have=plainInventory()
          if not have then return false,'tool inventory is unavailable' end
          if not step.tools[tool] or (have[tool] or 0)>=step.tools[tool].target then
            step.tools[tool]={item=tool,target=(have[tool] or 0)+1,count=1};save(r)
          end
          local ok,why=obtain(r,step.tools[tool],depth+1)
          if not ok then return false,why end
          if mining.carriedTool(harvest) then return true end
          return false,'the required healthy mining tool was not confirmed'
        end
      end
      return false,'no supported ordinary tool can harvest the observed resource'
    end
    r.searches=r.searches or {}
    r.searches[step.item]=r.searches[step.item] or {visited={},blocked={}}
    local search=r.searches[step.item]
    while true do
      local ok,why,kind=goalSkills.extract(r,step,save,matches,prepare)
      if ok or kind~='source_missing' then return ok,why end
      search.mineDomain=step.mineOrigin;save(r)
      local advanced,reason,state
      if not search.dig then advanced,reason,state=goalSkills.searchHop(r,search,'ore',save) end
      if not advanced then
        if state=='unknown' or state=='exhausted' or reason=='segment' then return false,reason end
        phase(r,'working','Opening a safe natural access step to look for '..crafting.label(step.item)..'.')
        advanced,reason=goalSkills.prospectLeg(r,search,save,prepare)
        if not advanced then return false,reason or why end
      end
    end
  end
  if step.item=='iron_ingot' or step.item=='gold_ingot' or step.item=='copper_ingot' then return smelt(r,step,depth) end
  local _,_,_,_,plan=goalSkills.recipePlan(step.item,step.target-(available[step.item] or 0),available)
  if plan and plan.table and not findCraftingTable() then
    local p,why=station(r,'crafting_table',depth+1)
    if not p then return false,why end
    available,why=plainInventory()
    if not available then return false,why end
  end
  local chain,why=prepareCraft(r,step,available,depth)
  if not chain then return false,why end
  for _,part in ipairs(chain) do
    if part.gather then return false,'the requested recipe needs an unavailable gathering adapter' end
    phase(r,'working','Crafting '..crafting.label(part.item)..' for your original goal.')
    local ok,why=crafting.make(part.item,countItem('^'..part.item..'$')+part.batches*part.output_count,part,{})
    if not ok then return false,why end
  end
  local final,why=plainInventory()
  return final and (final[step.item] or 0)>=step.target,why or 'the requested crafted output was not confirmed'
end

local function run()
  local r=current()
  executing=r
  for _,search in pairs(r.searches or {}) do
    if (search.workHops or 0)>=mining.explore.hops then search.workHops=0 end
  end
  save(r)
  if r.action=='build_structure' then
    phase(r,'working','Building the requested '..r.structure.width..' × '..r.structure.depth..' × '..r.structure.height..' '..r.material..' '..r.structure.shape..'.')
    local ok,why=goalSkills.structure(r,save,function(item,n)
      local have,why=plainInventory()
      if not have then return false,why end
      if (have[item] or 0)>=n and not (r.buildSupply and r.buildSupply.cut) then return true end
      if not r.buildSupply or r.buildSupply.harvested and r.buildSupply.harvested>=r.buildSupply.count then
        r.buildSupply={item=item,target=n,count=n-(have[item] or 0)}
      end
      r.buildSupply.target=n;save(r)
      return obtain(r,r.buildSupply,0)
    end)
    if not ok then if why=='segment' then return nil end;return block(r,why) end
  elseif r.action=='walk' then
    local p=r.pointed
    if not p then return block(r,'Point at a nearby destination before handing over control.') end
    phase(r,'working','Walking to the pointed destination.')
    if not goTo(p.x+0.5,p.z+0.5,2,300,nil,p.y+1) then return block(r,'No supported nearby walking route to that destination.') end
  else
    while r.index<=#r.plan do
      local step=r.plan[r.index]
      if step.item~='logs' then
        local canonical=crafting.canonical(step.item)
        if not canonical then return block(r,'The retained output '..tostring(step.item)..' is not an unambiguous item in this world.') end
        if canonical~=step.item then step.item=canonical;save(r) end
      end
      if step.item=='logs' then
        local tree,why=findTree(r,'logs')
        if not tree then if why=='segment' then return nil end;return block(r,why or 'No reachable natural tree found in the bounded search; wooden structures were left alone.') end
        step.item=tree.block;save(r)
      end
      local available,why=plainInventory()
      if not available then return block(r,why) end
      -- Persist the target before issuing actions. Pause/resume cannot turn
      -- an already confirmed batch into a second request for the same quantity.
      if not step.target then step.target=(available[step.item] or 0)+step.count; save(r) end
      if (available[step.item] or 0)<step.target or r.workBlock or (r.tree and r.tree.started and not r.tree.finished) or step.cut or step.smelt and step.smelt.pending or
          r.action=='mine_resource' and (step.harvested or 0)<step.count then
        local ok,why=obtain(r,step,0)
        if not ok then if why=='segment' then return nil end;return block(r,why or current().detail) end
      end
      local observed,why=plainInventory()
      if not observed then return block(r,why) end
      if (observed[step.item] or 0)<step.target then return block(r,'The requested '..step.item..' amount was not confirmed in your inventory.') end
      step.confirmed=observed[step.item]; r.index=r.index+1; save(r)
    end
  end
  for _,search in pairs(r.searches or {}) do
    local ok,why=goalSkills.resolveAccess(r,search,save)
    if not ok then return block(r,why) end
  end
  phase(r,'done',r.action=='build_structure' and 'Finished the requested structure; every block and material receipt was checked. You have control.' or 'Finished. Confirmed results are in your inventory; you have control.')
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
  if r and r.phase=='working' and walkingTask and executing and me.onGround then
    local key=math.floor(me.x)..','..(math.floor(me.y+.05)-1)..','..math.floor(me.z)
    executing.walkedSupports=executing.walkedSupports or {}
    if not executing.walkedSupports[key] then executing.walkedSupports[key]=true;save(executing) end
  end
  if r and r.phase=='planning' and wallClock()-(r.started or wallClock())>decisionTimeoutTicks()/20 then
    decisionKey=nil; block(r,'The configured model has not returned a plan. Resume to retry; no work was claimed.'); return
  end
  if r and r.phase=='working' and not tasks.current() then task('autopilot',run) end
  if r and r.phase=='working' then tasks.step() end
end
