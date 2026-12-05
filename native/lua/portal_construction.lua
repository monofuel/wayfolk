-- A requested new frame uses only observed empty land and ordinary supplies.
-- Existing portals/structures are never adopted, mined or relit by this job.
portal={}
local function portalOrder(id)
  for _,r in ipairs(memory.get('requests') or {}) do if r.id==id and r.kind=='portal' then return r end end
end
local portalCover,portalGround=nativePortalCover,nativePortalGround
function portal.plan(r)
  if r.portal then return true end
  local a=r.target
  local sites=r.exact and {{x=math.floor(a.x),y=math.floor(a.y)-1,z=math.floor(a.z)}} or
    settlement.levelSites(math.floor(a.x),math.floor(a.z),math.floor(a.y)-1,portalCover,portalGround,8,
      {x0=-2,x1=5,z0=-3,z1=3,origin=a,range=48})
  for _,s in ipairs(sites) do
    local area=nativePortalFootprint(s)
    if not settlement.protected(area) then
      local map=Site.new()
      local p=map:scan(area.x0,area.y0,area.z0,area.x1,area.y1,area.z1) and nativePortalPlan(s,map.cells)
      if p then
        r.portal=p;r.materials={};r.buildingId='portal_'..r.id
        local registry=settlement.get()
        registry.buildings[r.buildingId]={id=r.buildingId,purpose='shared Nether portal',state='planned',
          footprint=area,entrance={x=p.x+1,y=p.y,z=p.z-2},portalRequest=r.id}
        memory.set('settlement',registry);portal.save(r);return true
      end
    end
    coroutine.yield()
  end
  return false,'need an observed clear, supported portal site with room on both sides, away from crops, roads and existing builds'
end
function portal.resolvePlacement(pending)
  local r=portalOrder(pending.id)
  local c=r and r.portal and r.portal.cells[pending.index]
  if not c then return false,'the portal placement has no matching accepted request' end
  if c.placed then jobs.intent(nil);return true end
  local v,why=inspectBlock(c.x,c.y,c.z)
  local now=tools.observe() and crafting.plainCount('obsidian')
  if not v or now==nil then return false,why or 'portal placement observation unavailable' end
  local placed=nativePortalPlacement(v.block,pending.before,now)
  if placed then
    c.placed=true;r.materials.obsidian.used=r.materials.obsidian.used+1
    portal.save(r);jobs.intent(nil);return true
  end
  if placed==false then jobs.intent(nil);return true end
  return false,'the portal placement changed before confirmation; retaining its receipt without placing another block'
end
jobs.registerTransfer('portal_material',function(receipt,moved)
  local r=assert(portalOrder(receipt.payload.id),'missing portal material request')
  assert(receipt.direction=='withdraw','unexpected portal material direction')
  local m=assert(r.materials[receipt.item],'unexpected portal material')
  m.fetched=receipt.payload.fetched+moved;portal.save(r)
end)
function portal.observeConstruction(p,work)
  local b,map=work.bounds,Site.new()
  if not map:scan(b.x0,b.y0,b.z0,b.x1,b.y1,b.z1) then
    return nil,'the portal frame observation is unavailable'
  end
  local observed=nativeCheckPortalConstruction(p,map.cells)
  if observed.issue~='' then return nil,observed.issue end
  return observed
end
function portal.verify(r)
  local observed,why=portal.observeConstruction(r.portal,nativePortalConstruction(r.portal))
  if not observed then return false,why end
  if not observed.lit then return false,'the portal is not confirmed lit' end
  return true
end

local function placeFrameCell(r,index,map)
  local c=r.portal.cells[index]
  for _=1,2 do
    local seen=inspectInventory()
    local slot=seen and tools.plainSlot(seen,'obsidian')
    local before=slot and tools.observe() and crafting.plainCount('obsidian')
    local held=r.materials.obsidian.baseline
    if not before or before<=held then return r,false,'need more ordinary unreserved obsidian' end
    local pending={kind='portal placement',id=r.id,index=index,before=before}
    jobs.intent(pending)
    local _,reason=placeAt(map,c.x,c.y,c.z,'^obsidian$',{slot=slot,crouch=false,perform=function(selected,replaces)
      return interactBlock('placeOrdinaryBlock',c.x,c.y,c.z,
        {placement={item='obsidian',slot=selected,held=held,replaces=replaces}})
    end})
    local ok,why=portal.resolvePlacement(pending)
    sneak(false)
    if not ok then return r,false,why end
    r=portalOrder(r.id)
    if r.portal.cells[index].placed then return r,true end
    if reason~='the ordinary block supply changed' then return r,false,reason end
  end
  return r,false,'the ordinary obsidian changed before placement'
end

function portal.build(r)
  local p=r.portal
  if settlement.protected(p.footprint,r.buildingId) then return false,'the portal site now overlaps protected work' end
  for i,c in ipairs(p.cells) do
    local v,why=inspectBlock(c.x,c.y,c.z)
    if not v then return false,why or 'cannot inspect the portal frame cell' end
    local issue=nativePortalFrameCellIssue(c.placed,v.block)
    if issue then return false,issue end
    if not c.placed then
      local m=r.materials.obsidian
      if not tools.observe() or (crafting.plainCount('obsidian') or 0)<m.baseline+1 then return false,'need more ordinary unreserved obsidian' end
      local placed=false
      local problem
      local step=nativePortalFrameStep(p,c)
      for _,approach in ipairs(step.approaches) do
        if goTo(approach.x,approach.z,.15,600,nil,approach.y) then
          local pillar,can={},true
          local height=step.lift
          if height>0 then
            for y=p.y,p.y+height+2 do
              local v=inspectBlock(math.floor(me.x),y,math.floor(me.z))
              if not v or type(v.block)~='string' or not portalCover(v.block) then can=false;break end
            end
          end
          if can then for h=1,height do
            local seen=inspectInventory();local slot=seen and tools.plainSlot(seen,'dirt')
            if not slot then can=false;break end
            local x,y,z=pillarStep('^dirt$',slot)
            if not x then can=false;break end
            pillar[x..','..y..','..z]=true
          end end
          local map=Site.new()
          if can and map:scan(c.x-2,c.y-1,c.z-2,c.x+2,c.y+2,c.z+2) then
            r,placed,problem=placeFrameCell(r,i,map)
            p,c=r.portal,r.portal.cells[i]
          end
          if not pillarDown(pillar) then return false,'the owned portal scaffold still needs recovery' end
          if height>0 then collectDrops(3) end
          if not placed and problem then return false,problem end
          if placed then break end
        end
      end
      if not placed then return false,'cannot reach a safe visible face for the portal frame' end
    end
    jobs.checkpoint({phase='building the requested portal frame',cell=i})
  end
  p.framed=true;portal.save(r);return true
end
portal.usableIgnition=nativePortalIgnitionTool
function portal.light(r)
  local p=r.portal
  local work=nativePortalConstruction(p)
  local observed,why=portal.observeConstruction(p,work)
  if not observed then return false,why end
  if observed.lit then p.lit=true;portal.save(r);return true end
  if storage.requestedOutstanding('flint_and_steel',true,r.id)>0 then return false,'the ignition tool is reserved for other work' end
  local approach,aim,target=work.approach,work.aim,work.ignition
  if not goTo(approach.x,approach.z,.15,600,nil,approach.y) then return false,'cannot reach the safe portal approach' end
  local deadline,lit
  for _=1,2 do
    local seen=inspectInventory()
    local slot=seen and tools.plainSlot(seen,'flint_and_steel',portal.usableIgnition)
    seen=slot and inspectInventory()
    local ignition=seen and nativePortalIgnitionSlot(seen.items,slot)
    if not ignition then return false,'need a usable ordinary ignition tool' end
    jobs.checkpoint({phase='lighting the requested portal'})
    deadline=deadline or tick+40
    if tick>=deadline or not waitUntil(function()
      lookAt(aim.x,aim.y,aim.z)
      return lookingAt(target.x,target.y,target.z) and me.look.face==1
    end,deadline-tick) then return false,'cannot see the portal bottom frame safely' end
    if storage.requestedOutstanding('flint_and_steel',true,r.id)>0 then return false,'the ignition tool is reserved for other work' end
    ignition.frame=work.frame
    lit,why=interactBlock('ignitePortal',target.x,target.y,target.z,ignition)
    if lit then break end
    if why~='the ordinary ignition tool changed' then return false,why end
  end
  if not lit then return false,why end
  local ok
  ok,why=portal.verify(r)
  if not ok then return false,why end
  p.lit=true;portal.save(r);return true
end
function portal.run(r)
  jobs.plan({portal=true})
  local scene,why=inspectSurvival()
  if not scene or scene.dimension~='minecraft:overworld' then return false,why or 'portal construction needs the known Overworld worksite' end
  local ok;ok,why=jobs.resolveTransfer();if not ok then return false,why end
  ok,why=portal.plan(r);if not ok then return false,why end
  r=portalOrder(r.id)
  local notice
  ok,why,notice=portal.prepare(r);if not ok then return false,why,notice end
  r=portalOrder(r.id)
  ok,why=portal.build(r);if not ok then return false,why end
  r=portalOrder(r.id)
  ok,why=portal.light(r);if not ok then return false,why end
  local approach=nativePortalConstruction(r.portal).approach
  if not goTo(approach.x,approach.z,.15,600,nil,approach.y) then return false,'the lit portal still needs a verified safe approach' end
  return portal.verify(portalOrder(r.id))
end
