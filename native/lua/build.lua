-- Building under survival rules: a site map from region scans, placing a
-- block by aiming at a visible face of a neighbour (like a player), and
-- building a blueprint ({x, y, z, item} cells) from a set of standing spots.

local NEIGHBOURS = {
  {0, -1, 0}, {0, 1, 0}, {0, 0, -1}, {0, 0, 1}, {-1, 0, 0}, {1, 0, 0},
}

local PLACE_EYE_HEIGHT = 1.27

-- Site map: block names by position, kept current as we change things.
Site = {}
Site.__index = Site

function Site.new()
  return setmetatable({cells = {}}, Site)
end

local replaceableSite=nativeReplaceableBuildingSite

function Site:get(x, y, z)
  return self.cells[x .. "," .. y .. "," .. z]
end

function Site:set(x, y, z, name)
  self.cells[x .. "," .. y .. "," .. z] = name
end

function Site:solid(x, y, z)
  local n = self:get(x, y, z)
  return n ~= nil and not passableName(n)
end

-- Yielding: (re)scan a box into the map. False if a query timed out.
function Site:scan(x1, y1, z1, x2, y2, z2)
  self.bounds = {x1, y1, z1, x2, y2, z2}
  local piece=nativeNextSiteWindow(self.bounds)
  while piece do
    local observed=regionBlocks(table.unpack(piece))
    if not observed then return false end
    nativeApplySiteWindow(self.cells,piece,observed)
    piece=nativeNextSiteWindow(self.bounds,piece)
  end
  return true
end

-- Hotbar slot holding an item matching pattern, swapping it up from the
-- main inventory if needed. Yielding when it swaps.
function toHotbar(pattern, keep)
  local slot = hotbarSlot(pattern)
  if slot then return slot end
  local slots={}
  for _,s in ipairs(inventory) do
    slots[#slots+1]={slot=s.slot,matching=not not s.item:match(pattern),
      retained=not not (s.item:match("_axe$") or keep and s.item:match(keep))}
  end
  local swap=nativePatternHotbarSwap(slots)
  if not swap then return nil end
  swapSlots(swap.source,swap.hotbar)
  waitTicks(2)
  return hotbarSlot(pattern)
end

-- The support and aim point for placing at (x, y, z) from an eye position,
-- or nil when no visible face of a solid neighbour is in reach.
function placementFrom(site, ex, ey, ez, x, y, z, after, visible, belowOnly)
  return nativePlacementFrom(site.cells, ex, ey, ez, x, y, z, REACH, after, visible, belowOnly)
end

-- Yielding: place an item matching pattern at (x, y, z) from where we
-- stand. True once the block is there.
local function placeOnce(site, x, y, z, pattern, options)
  if site:solid(x, y, z) then return true end
  local slot = options and options.slot or toHotbar(pattern, "^dirt$")
  if not slot then return false end
  local crouch=not options or options.crouch~=false
  local eyeHeight=crouch and PLACE_EYE_HEIGHT or EYE_HEIGHT
  sneak(crouch)
  coroutine.yield()
  if bodyOverlaps(me.x, me.y, me.z, x, y, z) then return false end
  local vegetation=site:get(x,y,z)
  if vegetation=="tall_grass" or vegetation=="large_fern" then
    sneak(false)
    if not mineAt(x,y,z,100,vegetation) then return false end
    site:set(x,y,z,nil)
    sneak(crouch)
    coroutine.yield()
  end
  if site:get(x, y, z) == "snow" then
    local probe=nativeSnowPlacementProbe(me.x,me.y,me.z,x,y,z)
    sneak(crouch)
    lookAt(probe.x,probe.y,probe.z,eyeHeight)
    coroutine.yield()
    if not nativeSnowRayContinues(probe,me.look) then
      sneak(false)
      coroutine.yield()
      if not mineAt(x, y, z, 60, "snow") then return false end
      local seen = regionBlocks(x, y, z, x, y, z)
      if not seen or (seen[1] and seen[1].block == "snow") then return false end
      site:set(x, y, z, seen[1] and seen[1].block or nil)
      if seen[1] then return seen[1].block:match(pattern) ~= nil end
      sneak(crouch)
      coroutine.yield()
    end
  end
  local ex, ey, ez = me.x,me.y+eyeHeight,me.z
  local belowOnly=pattern:find("_slab",1,true)~=nil or options and options.belowOnly
  local nx, ny, nz, face, px, py, pz, support = placementFrom(site, ex, ey, ez, x, y, z,nil,nil,belowOnly)
  if not nx then return false end
  local aimed,axUsed,ayUsed,azUsed=false,nil,nil,nil
  local function aimConfirmed(ax,ay,az)
    sneak(crouch)
    selectSlot(slot)
    lookAt(ax,ay,az,eyeHeight)
    return nativePlacementHit(me.look,x,y,z,nx,ny,nz,face)
  end
  while nx and not aimed do
    for _, aim in ipairs(nativePlacementAims(site.cells,ex,ey,ez,px,py,pz,nx,ny,nz,face,REACH)) do
      sneak(crouch)
      selectSlot(slot)
      lookAt(aim.x,aim.y,aim.z,eyeHeight)
      coroutine.yield()
      if waitUntil(function() return aimConfirmed(aim.x,aim.y,aim.z) end,5) then
        aimed,axUsed,ayUsed,azUsed=true,aim.x,aim.y,aim.z
        break
      end
    end
    if not aimed then
      sneak(crouch)
      coroutine.yield()
      nx, ny, nz, face, px, py, pz, support = placementFrom(site, ex, ey, ez, x, y, z, support,nil,belowOnly)
    end
  end
  if not aimed then return false end
  if options and options.verify then
    local verified,why=options.verify(slot)
    if not verified then sneak(false);return false,why end
    -- A yielding verification can release the crouched pose and shift the ray.
    if not waitUntil(function() return aimConfirmed(axUsed,ayUsed,azUsed) end,5) then sneak(false);return false end
  end
  sneak(crouch)
  if options and options.perform then
    local ok,reason=options.perform(slot,site:get(x,y,z) or "air",x,y,z)
    if not ok then return false,reason end
  else
    use()
    coroutine.yield()
  end
  local placedName
  local placed = waitUntil(function()
    sneak(crouch)
    lookAt(x + 0.5, y + 0.5, z + 0.5, eyeHeight)
    placedName = blocks.name(x - math.floor(me.x), y - math.floor(me.y), z - math.floor(me.z))
    if placedName and placedName:match(pattern) then return true end
    if lookingAt(x, y, z) and me.look.block:match(pattern) then
      placedName = me.look.block
      return true
    end
    return false
  end, 6)
  if not placed then
    local result = regionBlocks(x, y, z, x, y, z)
    if result and result[1] and result[1].block:match(pattern) then
      placedName, placed = result[1].block, true
    end
  end
  if placed then
    site:set(x, y, z, placedName)
    jobs.checkpoint({phase = "building", placed = {x = x, y = y, z = z, block = placedName}})
  end
  return placed
end

function placeAt(site,x,y,z,pattern,options)
  local ok,why=placeOnce(site,x,y,z,pattern,options)
  if nativeOrdinaryPlacementNeedsSlotRefresh(ok,why) and options and options.refreshSlot then
    local slot=options.refreshSlot()
    if slot then
      options.slot=slot
      return placeOnce(site,x,y,z,pattern,options)
    end
  end
  return ok,why
end

function ordinaryPlacementOptions(item,held,options)
  options.perform=function(selected,replaces,x,y,z)
    -- Request custody can change while this actor approaches and aims.
    local floor,reason=held,nil
    if type(held)=="function" then floor,reason=held() end
    if floor==nil then return false,reason end
    return interactBlock("placeOrdinaryBlock",x,y,z,
      {placement={item=item,slot=selected,held=floor,replaces=replaces}})
  end
  return options
end

function ordinaryFixtureOptions(item,held)
  local function chooseSlot() return goalSkills.plainSlot(item) end
  local slot,why=chooseSlot()
  if not slot then return nil,why end
  return ordinaryPlacementOptions(item,held,{slot=slot,refreshSlot=chooseSlot})
end

function placeOrdinaryAt(site,x,y,z,item,slot,held,options)
  options.slot=slot
  return placeAt(site,x,y,z,"^"..item.."$",ordinaryPlacementOptions(item,held,options))
end

-- Standing spots: {x, z, h} where h is how many pillar blocks to stand on
-- above the ground at floorY.

-- Yielding: mine our own pillar back down and forget it in the site map.
function comeDown(site, pillar)
  if not next(pillar) then return end
  local keys = {}
  for k in pairs(pillar) do keys[#keys + 1] = k end
  pillarDown(pillar)
  for _, k in ipairs(keys) do
    if not pillar[k] then site.cells[k] = nil end
  end
  collectDrops(3)
end

local function nextLayer(site, cells)
  local pending=nativePendingBuildingLayer(site.cells,cells)
  local layer = {}
  for _,index in ipairs(pending.indices) do layer[#layer+1]=cells[index] end
  return layer,pending.remaining
end

local function walkSite(site, x, z, floorY)
  local path=nativeBuildingFloorPath(site.cells,math.floor(me.x),math.floor(me.z),math.floor(x),math.floor(z),floorY)
  if not path then return false end
  for _,p in ipairs(path) do
    if not goTo(p.x + 0.5, p.z + 0.5, 0.15, 100, floorY + 1) then return false end
  end
  return goTo(x, z, 0.15, 100, floorY + 1)
end

-- Yielding: build every cell of a blueprint, choosing standing spots as
-- needed. Pillars (dirt) are taken down again. True when complete.
function buildBlueprint(site, cells, spots, floorY, supply)
  local pillar = {}
  local progress=nativeBlueprintProgress()
  for _ = 1, 200 do
    while true do
      local offer=nativeImmediatePlacement(site.cells,cells,me,progress.stance,progress.failed,REACH,PLACE_EYE_HEIGHT)
      if not offer then break end
      local c=cells[offer.index]
      local options=supply and storage.materialPlacement(supply)
      if supply and not options then comeDown(site,pillar);return false end
      local placed=placeAt(site,c.x,c.y,c.z,c.item,options)
      nativeBlueprintPlacement(progress,offer,placed)
      if not placed and not supply and not toHotbar(c.item,"^dirt$") then
        log("build: out of " .. c.item)
        comeDown(site, pillar)
        return false
      end
    end
    if site.bounds then
      local previous = site.cells
      site.cells = {}
      if not site:scan(table.unpack(site.bounds)) then
        comeDown(site, pillar)
        return false
      end
      nativeBlueprintRefresh(progress,previous,site.cells)
    end
    local layer,left = nextLayer(site,cells)
    log("build: choosing a spot for " .. left .. " blocks")
    if left == 0 then
      comeDown(site, pillar)
      return true
    end
    jobs.checkpoint({phase = "choosing building position", remaining = left})
    local bestIndex,bestScore=nil,0
    local scaffoldCount=countItem("^dirt$")+countItem("_planks$")
    for _ in pairs(pillar) do scaffoldCount=scaffoldCount+1 end
    local options={floorY=floorY,scaffolds=scaffoldCount,current=progress.active,reach=REACH,eye=PLACE_EYE_HEIGHT}
    for first=1,#spots,8 do
      coroutine.yield()
      local index,score=nativeBestShellStand(site.cells,layer,spots,progress.failed,progress.unreachable,options,first,math.min(first+7,#spots))
      if score>bestScore then bestIndex,bestScore=index,score end
    end
    if not bestIndex then
      log("build: stuck with " .. left .. " blocks left")
      for _, c in ipairs(layer) do
        log(string.format("build: unplaced %d %d %d", c.x, c.y, c.z))
      end
      comeDown(site, pillar)
      return false
    end
    local best=spots[bestIndex]
    log(string.format("build: moving to %d %d, pillar %d, score %d", best.x, best.z, best.h, bestScore))
    comeDown(site, pillar)
    local walked=walkSite(site,best.x+0.5,best.z+0.5,floorY)
    local climbed=walked
    if not walked then
      log(string.format("build: can't reach spot %d %d from %.2f %.2f %.2f, ground %s", best.x, best.z, me.x, me.y, me.z, tostring(blocks.name(0, -1, 0))))
    else
      for _ = 1, best.h do
        local scaffoldPattern=countItem("^dirt$") > 0 and "^dirt$" or "_planks$"
        local px, py, pz, material = pillarStep(scaffoldPattern)
        if not px then climbed=false; break end
        pillar[px .. "," .. py .. "," .. pz] = true
        site:set(px, py, pz, material)
      end
    end
    nativeBlueprintStand(progress,best,bestIndex,walked,climbed)
  end
  return false
end

-- A house -------------------------------------------------------------

-- A plan for a box house: outer footprint x0..x1, z0..z1 standing on the
-- ground at floorY, walls `height` blocks high, a flat roof, and a door in
-- the middle of one wall ("west", "east", "north" or "south").
housePlan=nativeHousePlan
houseCells=nativeHouseCells
local inside=nativeHouseInside

function houseSpots(site, plan)
  return nativeHouseSpots(plan,site.cells)
end

local function scanSite(site, plan)
  return site:scan(plan.x0 - 2, plan.floorY - 1, plan.z0 - 2,
    plan.x1 + 2, plan.floorY + plan.height + 4, plan.z1 + 2)
end

-- Yielding: clear the footprint and a 2-block margin: whole trees, leaves,
-- plants, and any lumps inside the house. False if something
-- couldn't be cleared.
function clearSite(site, plan)
  local unclearable = {}
  for _ = 1, 30 do
    if not scanSite(site, plan) then return false end
    local nextWork=nativeSiteClearance(plan,site.cells,unclearable,me)
    local candidate=nextWork.tree
    if candidate then
      local treeSite=Site.new()
      local x,y,z=candidate.x,candidate.y,candidate.z
      local observed=treeSite:scan(x-3,y-3,z-3,x+4,y+32,z+4)
      local tree=observed and nativeSiteClearanceTree(candidate,treeSite.bounds,treeSite.cells)
      if tree then status("clearing a tree off the house site") end
      if not tree or chopTree(tree.x,tree.y,tree.z,tree)==0 then
        unclearable[candidate.key]=true
        log("clearSite: existing log or unreachable tree at " .. x .. " " .. y .. " " .. z)
      end
    elseif #nextWork.work==0 then
      return not nextWork.blocked
    else
      status("clearing the house site")
      for _,b in ipairs(nextWork.work) do
        if distanceTo(b.x + 0.5, b.z + 0.5) > 3 then
          goTo(b.x + 0.5, b.z + 0.5, 2.5, 200)
        end
        local cleared=mineAt(b.x,b.y,b.z,200,b.blockName)
        if not cleared then
          for _,stance in ipairs(nativeCanopyStances(site.bounds,site.cells,b,plan.floorY,me,EYE_HEIGHT,REACH)) do
            if goTo(stance.x,stance.z,.3,200,nil,stance.y) and mineAt(b.x,b.y,b.z,100,b.blockName) then
              cleared=true;break
            end
          end
        end
        if not cleared then
          unclearable[b.key]=true
          if b.x >= plan.x0 and b.x <= plan.x1 and b.z >= plan.z0 and b.z <= plan.z1 then
            log("clearSite: can't clear " .. b.x .. " " .. b.y .. " " .. b.z)
          end
        end
      end
      collectDrops(6)
    end
  end
  return false
end

-- Yielding: craft until carrying `count` of an item (craftItem stops after
-- 16 batches). False when it stops making progress.
local function craftUpTo(name, count)
  while countItem("^" .. name .. "$") < count do
    local before = countItem("^" .. name .. "$")
    craftItem(name, count)
    if countItem("^" .. name .. "$") <= before then return false end
  end
  return true
end

-- Yielding: hang the door from inside the house, on the floor block.
function placeDoor(site, plan, options)
  local work=nativeHouseDoorPlacement(plan,site.cells)
  if work.existing then return true end
  local lower,upper,stand=work.lower,work.upper,work.inside
  if not walkSite(site,stand.x+0.5,stand.z+0.5,stand.y) then return false end
  local function observe()
    local blocks=regionBlocks(lower.x,lower.y,lower.z,upper.x,upper.y,upper.z)
    return nativeObserveHouseDoor(plan,blocks)
  end
  local before=observe()
  if not before then return false end
  if before.existing then return true end
  if not before.clear then return false end
  site:set(lower.x,lower.y,lower.z,before.lower)
  site:set(upper.x,upper.y,upper.z,before.upper)
  if not placeAt(site,lower.x,lower.y,lower.z,"^"..plan.door.."$",options) then return false end
  local after=observe()
  if not after or not after.confirmed then return false end
  site:set(upper.x,upper.y,upper.z,after.upper)
  return true
end

-- Yielding: the whole job. Clear, gather, build, hang the door. Safe to
-- rerun; it picks up wherever the world is.
function buildHouse(plan)
  local site = Site.new()
  log("house: clearing")
  if not clearSite(site, plan) then
    log("house: couldn't clear the site")
    return false
  end
  local materials=plan.houseMaterials or {}
  plan.houseMaterials=materials
  local ready,why=settlement.buildingMaterials(site,materials,function() jobs.plan(plan) end,plan)
  if not ready then log("house: "..tostring(why));return false end
  status("building the house")
  -- Get inside through the doorway before the walls go up around us.
  if not inside(plan, math.floor(me.x), math.floor(me.z)) then
    local door=nativeHouseDoorPlacement(plan)
    goTo(door.outside.x+0.5,door.outside.z+0.5,0.6,400)
    goTo(door.inside.x+0.5,door.inside.z+0.5,0.6,400)
  end
  if not scanSite(site, plan) then return false end
  log("house: building")
  local ok = buildBlueprint(site,houseCells(plan),houseSpots(site,plan),plan.floorY,materials.shellSupply)
  if not ok then
    log("house: blueprint unfinished")
    return false
  end
  status("hanging the door")
  local options
  if not (site:get(plan.doorX,plan.floorY+1,plan.doorZ) or ""):find("_door",1,true) then
    options=storage.materialPlacement(materials.doorSupply)
    if not options then return false end
  end
  if not placeDoor(site,plan,options) then
    log("house: couldn't place the door")
    return false
  end
  log("house: done")
  return true
end

local WheatSeeds="wheat_seeds"

local function farmSeedReserve()
  return storage.requestedOutstanding(WheatSeeds,true)
end

local function farmSeedStock()
  if countItem("^wheat_seeds$")==0 then return 0 end
  if not tools.observe() then return nil end
  return crafting.plainCount(WheatSeeds)
end

jobs.registerTransfer("farm_seed_supply",function() end)

local function prepareFarmSeeds(wanted)
  local carried=farmSeedStock()
  if carried==nil then return false,"cannot verify ordinary carried wheat seeds" end
  local reserve=farmSeedReserve()
  local plan=nativePlantingSupply(carried,wanted,reserve)
  if plan.missing==0 then return true end
  local function staysReserved() return farmSeedReserve()<=reserve end
  local left,why=storage.transferOrdinaryStock(WheatSeeds,plan.missing,plan.keepStored,staysReserved,"farm_seed_supply")
  if left==nil then return false,why end
  carried=farmSeedStock()
  if carried==nil then return false,"cannot verify the seed withdrawal" end
  if carried-farmSeedReserve()>=wanted then return true end
  return false,why or ("need %d more ordinary wheat seeds for these cells"):format(wanted-math.max(0,carried-farmSeedReserve()))
end

local function useOnTop(x, y, z, item, resultY, expected, ordinarySeed, original)
  local aim=nativeTopUseAim(x,y,z,ordinarySeed)
  for _=1,aim.attempts do
    local slot
    if ordinarySeed then slot=goalSkills.plainSlot(WheatSeeds)
    else slot=toHotbar(item) end
    if not slot then return false end
    if not waitUntil(function()
      selectSlot(slot)
      lookAt(aim.x,aim.y,aim.z)
      return nativeTopUseHit(me.look,x,y,z,original)
    end, 20) then
      local hit = me.look
      log("planting aim failed: target " .. x .. "," .. y .. "," .. z .. " feet " .. me.x .. "," .. me.y .. "," .. me.z ..
        " hit " .. (hit and (hit.x .. "," .. hit.y .. "," .. hit.z .. " " .. hit.block .. " face " .. hit.face) or "none"))
      return false
    end
    if ordinarySeed then
      local planted,reason=interactBlock("placeOrdinaryBlock",x,resultY,z,
        {placement={item=WheatSeeds,slot=slot,held=farmSeedReserve(),replaces="air"}})
      local outcome=nativeOrdinaryTopUseOutcome(planted,expected,reason)
      if outcome~="topUseRetry" then return outcome=="topUseApplied" end
    else
      use()
      coroutine.yield()
      local function resultBlock()
        return blocks.name(nativePlacementReadOffset(me.x,me.y,me.z,x,resultY,z))
      end
      local used=waitUntil(function() return resultBlock()==expected end,10)
      if not used then log("planting confirmation failed: "..tostring(resultBlock())) end
      return used
    end
  end
  return false
end

local function surveyWheatPlot(plan,margin)
  local site=Site.new()
  local m=margin or 0
  local y=plan.floorY
  if not site:scan(plan.x0-m,y,plan.z0-m,plan.x1+m,y+2,plan.z1+m) then return nil end
  local observed=nativeWheatPlotStudy(site.bounds,site.cells,plan)
  if observed.observed then return observed,site end
end

local applyWheatPlantSteps

local function plantWheatCell(x,y,z,seedbed,supplyHoe,radius,timeout)
  local function approach() return goTo(x+.5,z+.5,radius,timeout) end
  if not approach() then return false,"cannot reach farm cell" end
  return applyWheatPlantSteps(x,y,z,seedbed,supplyHoe and approach or nil)
end

function beginFarm(plan)
  jobs.plan(plan)
  local light=nativeWheatTorchCell(plan)
  if not light or not goTo(light.x+.5,light.z+.5,2,600) then return false end
  local observed,site=surveyWheatPlot(plan,1)
  local work=nativeWheatFieldWork(observed,false)
  if work.problem~="" then return false,work.problem end
  if work.action=="wheatFetchTorch" then
    local ready,why=storage.prepareTorches(1,storage.lightingReserve)
    if not ready then return false,why end
    if not goTo(light.x+.5,light.z+.5,2,600) then return false,"cannot return to the farm with the torch" end
    observed,site=surveyWheatPlot(plan,1)
    work=nativeWheatFieldWork(observed,true)
    if work.problem~="" then return false,work.problem end
    if work.action=="wheatPlaceTorch" then
      local options,why=ordinaryFixtureOptions("torch",storage.lightingReserve)
      if not options then return false,why end
      local placed,reason=placeAt(site,light.x,light.y,light.z,"^torch$",options)
      if not placed then return false,reason or "cannot place the ordinary torch in the farm" end
    end
  end
  local planted=observed.wheat
  for _,cell in ipairs(observed.cells) do
    if nativePlantingSupply(farmSeedStock() or 0,1,farmSeedReserve()).missing>0 then break end
    local ok,why=plantWheatCell(cell.x,plan.floorY,cell.z,cell,false,2,300)
    if not ok then return false,why end
    planted=planted+1
    jobs.checkpoint({phase="planting",planted=planted})
  end
  memory.set("farm_planted", planted)
  log("farm: " .. planted .. " wheat crops planted")
  return planted > 0
end

function placeFurniture(site, x, y, z, pattern, feetY, allowed, options)
  feetY = feetY or y
  local ownsIntent=options and options.ownsIntent
  for _, spot in ipairs(nativeSideAccessStances(site.cells,{x=x,y=feetY,z=z},me,"furniture")) do
    local sx, sz = spot.x, spot.z
    if (not allowed or allowed(sx, sz)) and
        goTo(sx + 0.5, sz + 0.5, 0.2, 400) and goTo(sx + 0.5, sz + 0.5, 0.2, 100, feetY) then
      if not ownsIntent then jobs.intent({kind="furniture placement",x=x,y=y,z=z}) end
      local placed,why=placeAt(site,x,y,z,pattern,options)
      if not ownsIntent then jobs.intent(nil) end
      if placed then return true end
      if ownsIntent and options.pending then return false,why end
    end
  end
  return false
end

local function observeCropForUpkeep(x,y,z)
  local crop,why=inspectBlock(x,y,z)
  if crop or eyeDistance(x+.5,y+.5,z+.5)<=23 then return crop,why end
  if not goTo(x+.5,z+.5,5,600,nil,y) then return nil,"cannot reach the farm to inspect its crops" end
  return inspectBlock(x,y,z)
end

function maintainFarm(plan,deferStorage,harvest)
  if not plan then return false, "need a remembered farm" end
  jobs.plan(plan)
  local harvested, planted = 0, 0
  local cell=nativeNextWheatCell(plan)
  while cell do
    local x,y,z=cell.x,cell.y,cell.z
    local crop, error = observeCropForUpkeep(x, y, z)
    if not crop then return false, error end
    local care=nativeWheatCare(crop,harvest~=false,(memory.get("storage_capacity_needed") or {}).food)
    if care=="harvestCrop" then
      if not goTo(x + 0.5, z + 0.5, 0.25) then return false, "cannot reach mature wheat" end
      local before=tools.observe() and storage.observeFarmWheat(crafting.plainCount("wheat"),false)
      if not waitUntil(function() lookAt(x + 0.5, y + 0.45, z + 0.5); return lookingAt(x, y, z) end, 20) then
        return false, "cannot aim at mature wheat"
      end
      local result,why=interactBlock("harvest",x,y,z)
      local after,readError
      if not result then after,readError=inspectBlock(x,y,z) end
      local cut=nativeSettleWheatCut(result,after)
      if not cut.resolved then return false,readError or why or "cannot confirm what happened to the wheat" end
      if cut.confirmed>0 then
        if before then jobs.wheatHarvest(nativeRecordWheatCut(before,cut.confirmed),true) end
        harvested=harvested+cut.confirmed
        memory.set("farm_harvested",(memory.get("farm_harvested") or 0)+cut.confirmed)
      end
      if cut.collect then
        collectDrops(3,160,{wheat=true,wheat_seeds=true},{x=x+.5,z=z+.5})
        crop=inspectBlock(x,y,z)
      else crop=after end
      if not crop then return false, "cannot confirm harvest" end
      care=nativeWheatCare(crop,false,false)
    end
    if care=="checkSeedbed" then
      local seedbed=nativeWheatPlanting(crop,inspectBlock(x,plan.floorY,z))
      if seedbed.ready then
        if (farmSeedStock() or 0)<=farmSeedReserve() then
          local observed=surveyWheatPlot(plan,0)
          local ready,why=prepareFarmSeeds(math.max(1,observed and #observed.cells or 0))
          if not ready and (memory.get("__transfer") or (farmSeedStock() or 0)<=farmSeedReserve()) then
            return false,why or "need ordinary seeds to replant this farm"
          end
        end
        local ok,why=plantWheatCell(x,plan.floorY,z,seedbed,true,.25)
        if not ok then return false,why end
        planted = planted + 1
      end
    end
    jobs.checkpoint({phase = "maintaining farm", x = x, z = z, harvested = harvested, planted = planted})
    cell=nativeNextWheatCell(plan,cell)
  end
  if deferStorage then return true,nil,harvested end
  return storage.storeFarmStock()
end

function maintainAllFarms(harvest)
  for _,plot in ipairs(farmPlots()) do
    if plot.state~="reserved" then
      local ok,why=maintainFarm(plot,true,harvest)
      if not ok then return false,why end
    end
  end
  return storage.storeFarmStock()
end

local function readLabel(seen,category)
  return nativeLabelState(seen,category,storage.labels[category] or "")
end

function storage.labelQueue()
  return memory.get("storage_label_retry") or {}
end

function storage.queueLabel(category,chest,reason,expected,retrying)
  local queue=storage.labelQueue()
  if nativeQueueChestLabel(queue,chest,category,reason,tick,expected,retrying) then
    memory.set("storage_label_retry",queue)
    memory.set("storage_labeled",nil)
  end
end

local function labelDone(chest,expected)
  local queue=memory.get("storage_label_retry")
  if nativeFinishChestLabel(queue,chest,expected) then
    memory.set("storage_label_retry",queue)
  end
end

local function labelTargetIssue(chest,seen)
  local state=nativeChestLabelTargetState(chest,seen)
  if state=="labelTargetMissing" then return "labeled chest is missing" end
  if state=="labelTargetReplaced" then return "the chest awaiting its label was replaced" end
end

-- Yielding: label one chest on a side that is clear or already carries its
-- label. A side taken by a player's block or sign is left alone and another
-- side is chosen. The third result marks failures local to this chest.
local function labelChest(category,chest,species,plans)
  local signItem=species.."_sign"
  local x,y,z=chest.x,chest.y,chest.z
  local current,why=inspectBlock(x,y,z)
  if not current and approachContainer(x,y,z) then
    current,why=inspectBlock(x,y,z)
  end
  if not current then return false,why end
  local issue=labelTargetIssue(chest,current)
  if issue then return false,issue,true end
  chest.storageId=current.storageId
  local key=nativeChestLabelKey(chest)
  local lines=nativeLabelLines(category,storage.labels[category] or "")
  local tried={}
  local blocked
  for _=1,2 do
    local site=Site.new()
    if not site:scan(x-2,y-2,z-2,x+2,y+2,z+2) then return false,"cannot survey chest label" end
    if site:get(x,y,z)~="chest" then return false,"labeled chest is missing",true end
    local saved=plans[key]
    local sides=nativeLabelStances(site.bounds,site.cells,chest,me,saved)
    local p
    for _,side in ipairs(sides) do
      local block=site:get(side.x,y,side.z)
      local usable=true
      if block and block:match("_wall_sign$") then
        local seen=inspectBlock(side.x,y,side.z)
        local label=readLabel(seen,category)
        usable=seen and seen.facing==side.facing and
          (label=="labelExact" or label=="labelCustom" or label=="labelEmpty" and saved and saved.face==side.face)
      end
      if not tried[side.face] and usable and goTo(side.x+0.5,side.z+0.5,0.2,600,nil,side.standY) then
        p=side
        plans[key]=p
        memory.set("storage_signs",plans)
        break
      end
    end
    if not p then return false,blocked or "no accessible chest side for a label",true end
    tried[p.face]=true
    local seen,reason=inspectBlock(p.x,p.y,p.z)
    if not seen then return false,reason end
    if seen.block=="snow" then
      jobs.intent({kind="clear chest label snow",x=p.x,y=p.y,z=p.z})
      local cleared=mineAt(p.x,p.y,p.z,100,"snow")
      jobs.intent(nil)
      if not cleared then return false,"cannot clear snow at the chest label",true end
      seen,reason=inspectBlock(p.x,p.y,p.z)
      if not seen then return false,reason end
    end
    blocked=nil
    if not seen.block:match("_wall_sign$") then
      if seen.block~="air" then blocked="chest label site is occupied"
      else
        local supplied,why=storage.prepareWorkshopSigns(signItem,1)
        if not supplied then return false,why end
        if not goTo(p.x+0.5,p.z+0.5,0.2,600,nil,p.standY) then return false,"cannot return to chest label",true end
        local target,why=inspectBlock(x,y,z)
        if not target then return false,why end
        local issue=labelTargetIssue(chest,target)
        if issue then return false,issue,true end
        local slot,why=goalSkills.plainSlot(signItem)
        if not slot then return false,why end
        jobs.intent({kind="chest side sign",x=p.x,y=p.y,z=p.z})
        sneak(true)
        coroutine.yield()
        if not waitUntil(function()
          sneak(true); selectSlot(slot)
          lookAt(x+0.5+p.dx*0.44,y+0.55,z+0.5+p.dz*0.44,PLACE_EYE_HEIGHT)
          return lookingAt(x,y,z) and me.look.face==p.face
        end,20) then jobs.intent(nil); return false,"cannot aim at chest side",true end
        local carried=inspectInventory()
        local supply={item=signItem,held=storage.workshopReserve(signItem)}
        if not carried or not nativeMaterialSlotReady(carried.items,supply,slot) or
            not lookingAt(x,y,z) or me.look.face~=p.face then
          jobs.intent(nil);sneak(false)
          return false,"the ordinary sign or placement face changed before labeling",true
        end
        sneak(true);selectSlot(slot);use();coroutine.yield();sneak(false)
        seen=inspectBlock(p.x,p.y,p.z)
        jobs.intent(nil)
        if not seen or seen.block~=species.."_wall_sign" or seen.facing~=p.facing then
          return false,"side sign placement was not confirmed",true
        end
      end
    elseif seen.facing~=p.facing then
      blocked="the sign is attached to a different block"
    end
    local label=readLabel(seen,category)
    if not blocked and label~="labelExact" and label~="labelCustom" then
      if label=="labelEmpty" then
        if not waitUntil(function()
          lookAt(p.x+0.5-p.dx*0.4375,y+0.5,p.z+0.5-p.dz*0.4375)
          return lookingAt(p.x,p.y,p.z)
        end,20) then return false,"cannot aim at chest sign",true end
        local result
        result,reason=interactBlock("sign",p.x,p.y,p.z,{lines=lines})
        if not result then return false,reason end
      elseif label=="labelUnknown" then blocked="cannot read the chest sign"
      else blocked="chest label was changed by a player" end
    end
    if not blocked then
      local above=inspectBlock(x,y+1,z)
      if above and above.block:match("_sign$") and not above.block:match("_wall_sign$") and readLabel(above,category)=="labelExact" then
        jobs.intent({kind="remove old chest label",x=x,y=y+1,z=z})
        if not mineAt(x,y+1,z,100,above.block) then jobs.intent(nil); return false,"cannot remove old chest label",true end
        jobs.intent(nil)
        collectDrops(2,80)
      end
      jobs.checkpoint({phase="labeling storage",category=category})
      return true
    end
    plans[key]=nil
    memory.set("storage_signs",plans)
  end
  return false,blocked,true
end

-- Finish planned labels and retry local failures without changing other signs.
function labelStorage(house,only)
  local queue=storage.labelQueue()
  if not only and not nativeStorageLabelsDue(queue,memory.get("storage_labeled"),memory.get("storage_label_style")) then return true end
  local species=(house or {}).wood or "oak"
  local plans=memory.get("storage_signs") or {}
  local failed
  local buildings=not only and settlement.get().buildings
  for _,chest in ipairs(nativeStorageLabelTargets(buildings,queue,only,storage.categories)) do
    local expected=queue[nativeChestLabelKey(chest)]
    local ok,reason,local_=labelChest(chest.category,chest,species,plans)
    if ok then labelDone(chest,expected)
    else
      storage.queueLabel(chest.category,chest,reason,expected,true)
      if not local_ then return false,reason end
      failed=failed or reason
    end
  end
  if failed then return false,failed end
  if not only and next(storage.labelQueue())==nil then
    memory.set("storage_labeled",true)
    memory.set("storage_label_style","wall")
  end
  return true
end

function storage.surveyCooling(category)
  return nativeStorageSurveyCooling((memory.get("storage_expansion_blocked") or {})[category],tick)
end

local function surveyBlocked(category,reason)
  local blocked=memory.get("storage_expansion_blocked") or {}
  nativeSetStorageSurveyBlock(blocked,category,tick,reason)
  memory.set("storage_expansion_blocked",blocked)
end

local function storageReservedCells()
  return nativeStorageExpansionReservations(settlement.get().buildings,memory.get("crafting_table"),
    memory.get("furnace"),memory.get("drop_off"))
end

local function changeStorageSite(pending,reason,failedAttempt)
  local current=memory.get("storage_expansion")
  local needed=memory.get("storage_capacity_needed") or {}
  local blocked=memory.get("storage_expansion_blocked") or {}
  local change=nativeChangeCapacitySite(current,pending,needed,blocked,tick,reason,failedAttempt)
  if change=="capacitySiteUnchanged" then return false,"the storage placement checkpoint changed" end
  if change=="capacitySiteRetry" then
    memory.set("storage_expansion",current)
    return true
  end
  memory.set("storage_capacity_needed",needed)
  if change=="capacitySiteCooldown" then memory.set("storage_expansion_blocked",blocked) end
  storage.finishCapacityFixture(current)
  memory.set("storage_expansion",nil)
  log("storage: released planned "..pending.category.." capacity at "..pending.x..","..pending.y..","..pending.z..": "..reason)
  return true
end

local function storageSiteAttempt(pending,reason)
  local _,why=changeStorageSite(pending,reason,true)
  return false,why or reason
end

local function holdUnresolvedStorage(pending,reason)
  local held=memory.get("storage_expansion_unresolved") or {}
  pending.reason=reason
  held[pending.category]=pending
  memory.set("storage_expansion_unresolved",held)
  memory.set("storage_expansion",nil)
  log("storage: "..reason)
end

-- Adopt confirmed placement and retain the furniture and its label.
local function adoptStorage(pending,view)
  pending.storageId=view.storageId
  storage.finishCapacityFixture(pending)
  storage.recordCapacityOverflow(pending)
  storage.observeCapacity(pending.category,pending,view)
  local registry=settlement.get()
  local entry=registry.buildings[pending.building]
  if entry then
    entry.furniture=entry.furniture or {}
    if nativeAdoptStorageExpansionFurniture(entry.furniture,pending) then memory.set("settlement",registry) end
  end
  storage.queueLabel(pending.category,pending,"new storage needs a label")
  surveyBlocked(pending.category,nil)
  memory.set("storage_expansion",pending)
end

-- Confirm empty single-chest placement plus exactly one consumed chest.
-- Untouched plans retry; ambiguous outcomes retain their placement evidence.
function storage.resolvePlacement()
  local pending=memory.get("storage_expansion")
  if not pending or pending.phase~="placing" then return true end
  if pending.schema~=1 or type(pending.beforeChests)~="number" or
      (pending.beforePlain~=nil and type(pending.beforePlain)~="number") then
    holdUnresolvedStorage(pending,"unsupported storage placement receipt")
    return true
  end
  local view,reason=inspectBlock(pending.x,pending.y,pending.z)
  if not view then return false,reason or "cannot inspect the storage placement" end
  local carried,ordinary=countItem("^chest$")
  if pending.beforePlain~=nil then
    local seen,why
    seen,why,ordinary,carried=storage.fixtureInventory()
    if not seen then return false,why end
  end
  local current=memory.get("storage_expansion")
  if not nativeSameCapacityChestPlan(current,pending) then return false,"the storage placement checkpoint changed" end
  pending=current
  local receipt=nativeCapacityChestReceipt(pending,view,view.items and #view.items==0,carried,ordinary)
  if nativeSettleCapacityChest(pending,receipt) then
    if receipt=="wpConfirmed" then adoptStorage(pending,view)
    else memory.set("storage_expansion",pending) end
  else
    holdUnresolvedStorage(pending,"storage placement at "..pending.x..","..pending.y..","..pending.z..
      " is ambiguous ("..tostring(view.block)..", "..carried.." chests carried, "..pending.beforeChests..
      " before); preserving the placement receipt")
  end
  return true
end

-- Close placed capacity; failed labels remain queued independently.
local function finishPlacedStorage(pending)
  local ok,reason=labelStorage(memory.get("house") or {wood="oak"},pending)
  if ok and pending.labelsComplete and next(storage.labelQueue())==nil then memory.set("storage_labeled",true) end
  storage.clearCapacity(pending.category)
  memory.set("storage_expansion",nil)
  if ok then log("storage: added labeled "..pending.category.." capacity at "..pending.x..","..pending.y..","..pending.z)
  else log("storage: added "..pending.category.." capacity; its label waits for a retry: "..tostring(reason)) end
end

-- Yielding: survey managed buildings for a chest cell and record the plan.
local function planStorageSite(category,chests)
  local home=memory.get("house")
  if not memory.get("settlement") and not (home and home.x0 and home.x1 and home.z0 and home.z1 and home.floorY) then
    return nil,"need a surveyed managed building for storage expansion"
  end
  local buildings,group=storage.expansionBuildings(category,chests)
  local reserved=storageReservedCells()
  for _,entry in ipairs(buildings) do
    local p=entry.plan
    local ix,iz=p.doorX*2-entry.entrance.x,p.doorZ*2-entry.entrance.z
    if goTo(ix+0.5,iz+0.5,0.3,600,nil,entry.entrance.y) then
      local site=Site.new()
      if site:scan(p.x0,p.floorY,p.z0,p.x1,p.floorY+3,p.z1) then
        for _,candidate in ipairs(nativeStorageExpansionSites(site.cells,p,reserved,chests,me)) do
          local cell=candidate.cell
          local lower=candidate.raised and inspectBlock(cell.x,cell.y-1,cell.z)
          local pending=nativeStorageExpansionPlan(candidate,category,entry.id,lower,group,
            group and storage.capacityPoolGroup(category,entry.id),memory.get("storage_labeled"))
          if pending then
            memory.set("storage_expansion",pending)
            surveyBlocked(category,nil)
            return pending
          end
        end
      end
    end
  end
  return nil,"no safe storage space inside managed buildings"
end

storage.capacityFull=nativeStorageCapacityFull

-- Add capacity to full managed storage, retaining placement/label custody.
-- Release obsolete plans and replan an obstructed site at most once.
function storage.expand(category,replanned)
  local balancing=memory.get("storage_balance")
  if category=="stone" and balancing and not balancing.purpose then
    return storage.balanceBuildingMaterials(balancing.source)
  end
  if not storage.labels[category] then return false,"unsupported storage expansion" end
  local resolved,reason=storage.resolvePlacement()
  if not resolved then return false,reason end
  local pending=memory.get("storage_expansion")
  if pending and pending.phase=="placed" then
    finishPlacedStorage(pending)
    if pending.category==category then return true end
    pending=nil
  end
  local held=(memory.get("storage_expansion_unresolved") or {})[category]
  if held then return false,held.reason end
  if pending and pending.category~=category then
    local released,why=changeStorageSite(pending,"another category needs capacity first")
    if not released then return false,why end
    pending=nil
  end
  local source=(memory.get("storage_capacity_sources") or {})[category]
  local group=source and storage.capacityPool(category,source)
  local bulk=((memory.get("settlement") or {}).buildings or {}).bulk_store
  local canBalance=category=="stone" and not balancing and not pending and source and bulk and bulk.state=="complete" and group~="bulk_store"
  if not pending then
    if storage.surveyCooling(category) then return false,memory.get("storage_expansion_blocked")[category].reason end
    local observed,why=storage.loadedDestinations()
    if not observed then return false,why end
    if source and #storage.destinations(category,nil,observed,source)==0 then
      return false,"the chest that ran out of room is no longer loaded"
    end
    local chests=category=="inbox" and nativeDropOffChests(observed,me) or storage.destinations(category,nil,observed)
    if #chests==0 then return false,"there is no loaded chest to inspect for expansion" end
    local item=source and source.item
    local unavailable
    for _,chest in ipairs(chests) do
      if (not group or group==storage.capacityPool(category,chest)) and
          storage.capacityFull(category,inspectBlock(chest.x,chest.y,chest.z),item)~=true then
        local reached=approachContainer(chest.x,chest.y,chest.z)
        local full,sortable
        if reached then full,sortable=storage.capacityFull(category,inspectBlock(chest.x,chest.y,chest.z),item) end
        local probe=nativeReachedStorageCapacity(reached,full,sortable)
        if probe.available then
          local current=(memory.get("storage_capacity_sources") or {})[category]
          if not nativeSameStorageCapacitySource(source,current) or (group and group~=storage.capacityPool(category,chest)) then
            return false,"the storage capacity source changed"
          end
          storage.clearCapacity(category)
          if probe.sortable then return false,"sort recognized Drop Off loot before adding capacity" end
          return true
        end
        if probe.reason~="" then unavailable=probe.reason end
      end
    end
    if unavailable then return false,unavailable end
    if canBalance then return storage.balanceBuildingMaterials(source) end
    pending,reason=planStorageSite(category,chests)
    if not pending then
      surveyBlocked(category,reason)
      return false,reason
    end
  end
  local function replan(reason,failed)
    local released,why=changeStorageSite(pending,reason)
    if not released then return false,why end
    if replanned then return false,failed or reason end
    return storage.expand(category,true)
  end
  local entry=settlement.get().buildings[pending.building]
  if not entry or not entry.plan then
    return replan("its building is no longer managed","new storage site is no longer managed")
  end
  local plan=entry.plan
  local function recheck(prefer)
    if pending.overflowFrom and not storage.overflowBuilding(pending.building,settlement.get().buildings[pending.building]) then return nil,"the overflow building is no longer available",true end
    local site=Site.new()
    if pending.raised then
      local lower=inspectBlock(pending.x,pending.y-1,pending.z)
      if not nativeStorageExpansionSupport(lower) then return nil,"storage support changed",true end
    end
    if not site:scan(pending.x-2,pending.raised and pending.y-2 or pending.y-1,pending.z-2,pending.x+2,pending.y+2,pending.z+2) then
      return nil,"cannot recheck storage site"
    end
    local stand,why=nativeStorageExpansionStance(site.cells,plan,storageReservedCells(),pending,
      pending.floor,prefer,pending.raised and pending.y-1 or pending.y)
    if not stand then return nil,why,true end
    return site,stand
  end
  local site,stand,obstructed=recheck(pending.stand)
  if obstructed then return replan(stand) end
  if not site then return false,stand end
  local wanted,materialError=storage.capacityFixtures(pending)
  if not wanted then return false,materialError end
  local current=memory.get("storage_expansion")
  if not nativeSameCapacityChestPlan(current,pending) then return false,"the storage placement checkpoint changed" end
  pending=current
  pending.chestTarget=wanted
  memory.set("storage_expansion",pending)
  if countItem("^chest$")<wanted then
    local species=(memory.get("house") or {}).wood or "oak"
    local planks=species.."_planks"
    local wanted=8+storage.reserved(planks)
    storage.fetch("wood","^"..planks.."$",math.max(0,wanted-countItem("^"..planks.."$")))
    if countItem("^"..planks.."$")<wanted then
      storage.fetch("wood","^"..species.."_log$",math.ceil((wanted-countItem("^"..planks.."$"))/4))
      if not craftUpTo(planks,wanted) then
        surveyBlocked(category,"need wood to expand storage")
        return false,"need wood to expand storage"
      end
    end
    if not craftItem("chest",pending.chestTarget) then
      surveyBlocked(category,"cannot craft storage capacity")
      return false,"cannot craft storage capacity"
    end
  end
  if not goTo(stand.x+0.5,stand.z+0.5,0.2,600) or not goTo(stand.x+0.5,stand.z+0.5,0.2,100,stand.y or pending.y) then
    return storageSiteAttempt(pending,"cannot reach new storage site")
  end
  local here
  site,here,obstructed=recheck(stand)
  if obstructed then return replan(here) end
  if not site then return false,here end
  if here.x~=stand.x or here.z~=stand.z then return storageSiteAttempt(pending,"storage standing space changed") end
  local allocation=memory.get("furnish_stock")
  local slot,slotError,ordinary,total=storage.capacityFixtureSlot(pending,allocation)
  if not slot then return false,slotError end
  local reserved=storage.capacityChestReserve()
  local key=storage.capacityFixtureKey(pending)
  local function sameAllocation(plain,count)
    return nativeCapacityFurnishReady(memory.get("furnish_stock"),allocation,key,count,plain,pending)
  end
  local function samePlan()
    return nativeSameCapacityChestPlan(memory.get("storage_expansion"),pending)
  end
  if not samePlan() or not sameAllocation(ordinary,total) or not nativeStartCapacityChest(pending,stand,total,ordinary) then
    return false,"the storage placement checkpoint changed"
  end
  memory.set("storage_expansion",pending)
  jobs.intent({kind="storage expansion placement",x=pending.x,y=pending.y,z=pending.z})
  local function verify()
    local seen,why,plain,count=storage.fixtureInventory()
    if not seen then return false,why end
    if not samePlan() or not sameAllocation(plain,count) then return false,"the storage placement checkpoint changed" end
    return nativeVerifyCapacityChest(pending,count,plain,reserved,storage.capacityChestReserve())
  end
  local function held()
    if not samePlan() or not sameAllocation(ordinary,total) then return nil,"the storage placement checkpoint changed" end
    return nativeCapacityChestFloor(pending.chestTarget,total,ordinary,reserved,storage.capacityChestReserve())
  end
  local function refreshSlot()
    return storage.capacityFixtureSlot(pending,allocation)
  end
  local _,placementError=placeOrdinaryAt(site,pending.x,pending.y,pending.z,"chest",slot,held,
    {crouch=true,belowOnly=true,verify=verify,refreshSlot=refreshSlot})
  if not samePlan() then return false,"the storage placement checkpoint changed" end
  resolved,reason=storage.resolvePlacement()
  if resolved then jobs.intent(nil) end
  if not resolved then return false,reason end
  pending=memory.get("storage_expansion")
  if not pending then return false,"additional storage placement is unresolved" end
  if pending.phase~="placed" then return storageSiteAttempt(pending,placementError or "cannot place additional storage") end
  jobs.checkpoint({phase="expanding storage",category=category})
  finishPlacedStorage(pending)
  return true
end

jobs.registerTransfer("storage_balance",function(receipt,moved)
  local batch=assert(memory.get("storage_balance"),"storage movement has no receipt")
  local progress=assert(nativeConfirmedMovement(batch,receipt,moved),"the transfer does not match the retained storage movement")
  batch.collected,batch.stored=progress.collected,progress.stored
  memory.set("storage_balance",batch)
end)

local function approachFurnace(furnace)
  if eyeDistance(furnace.x + 0.5, furnace.y + 0.5, furnace.z + 0.5) <= 23 then return true end
  return approachContainer(furnace.x, furnace.y, furnace.z)
end

function ensureFurnace(house)
  return goalSkills.ensureFurnace(house,approachFurnace)
end

jobs.registerTransfer("charcoal",function(receipt,moved)
  local batch=assert(memory.get("charcoal_batch"),"charcoal transfer has no batch")
  local patch=nativeConfirmCharcoalTransfer(batch,receipt,moved)
  assert(patch.problem=="",patch.problem)
  batch.remaining=patch.remaining or batch.remaining
  batch.inputRemaining=patch.inputRemaining or batch.inputRemaining
  batch.fuelRemaining=patch.fuelRemaining or batch.fuelRemaining
  memory.set("charcoal_batch",batch)
end)

local function charcoalView(furnace,batch,wanted)
  local seen,why=storage.checkFurnaceFuel(furnace)
  if not seen then return nil,why end
  local state=nativeCharcoalRead(seen,batch and batch.input or "",wanted or 0)
  if state.problem~="" then return nil,state.problem end
  return seen,nil,state
end

local function charcoalTransfer(operation,target,item,direction,count,slot,fromSlot)
  local ok,reason=jobs.resolveTransfer()
  if not ok then return 0,reason end
  local batch=assert(memory.get("charcoal_batch"))
  return jobs.transfer("charcoal",target,item,direction,count,slot,
    {operation=operation,remaining=batch.remaining,inputRemaining=batch.inputRemaining or 0,fuelRemaining=batch.fuelRemaining or 0},
    fromSlot,true,function() return charcoalView(target,batch) end)
end

local function depositCharcoalInput(operation,furnace,item,slot,field)
  for _=1,36 do
    local left=memory.get("charcoal_batch")[field] or 0
    if left<=0 then return true end
    local available,why=storage.workshopAvailable(item)
    local stack=storage.plainStack(item)
    if not stack or not available or available<left then return false,why or "need ordinary unreserved "..item end
    local moved,error=charcoalTransfer(operation,furnace,item,"deposit",math.min(left,stack.count),slot,stack.slot)
    if moved==0 or error then return false,error or "the charcoal furnace did not accept "..item end
  end
  return false,"the charcoal input transfer did not finish"
end

local function smeltCharcoalBatch(count, house)
  local resolved,transferError=jobs.resolveTransfer()
  if not resolved then return false,transferError end
  if memory.get("metal_batch") then return false,"the furnace is finishing a supplied metal batch" end
  local furnace, error = ensureFurnace(house)
  if not furnace then return false, error end
  local batch = memory.get("charcoal_batch")
  local seen,why,state=charcoalView(furnace,batch,count)
  if not seen then return false,why end
  if not batch then
    if state.hasInput then return false,"the furnace already contains another batch" end
    if state.available>0 then
      local moved,why=storage.transfer(furnace,"charcoal","withdraw",state.available,2,nil,true)
      if why then return false,why end
      count=count-moved
      if count<=0 then return true end
    end
    local input,available,why=storage.prepareCharcoalLogs(math.min(8,count))
    if not input then return false,why or "need ordinary unreserved logs to make charcoal" end
    count=available
    if not approachFurnace(furnace) then return false,"cannot reach the furnace" end
    local fresh,why,state=charcoalView(furnace)
    if not fresh then return false,why end
    if state.hasInput or state.hasOutput then return false,"the furnace changed while collecting charcoal materials" end
    local fuelRemaining=nativeCharcoalFuel(fresh,count,false).needed
    local fuel="stick"
    if fuelRemaining>0 then
      local ready,why=storage.prepareWorkshopSticks(fuelRemaining,input,count)
      if not ready then return false,why end
    end
    batch = {remaining = 0,inputRemaining=count,furnace=furnace,input=input,fuel=fuel,fuelRemaining=fuelRemaining}
    memory.set("charcoal_batch", batch)
  end
  if batch.furnace.x ~= furnace.x or batch.furnace.y ~= furnace.y or batch.furnace.z ~= furnace.z then
    return false, "charcoal batch belongs to a different furnace"
  end
  if (batch.inputRemaining or 0)>0 then
    local loaded,reason=depositCharcoalInput("load",furnace,batch.input,0,"inputRemaining")
    if not loaded then return false,reason end
    batch=memory.get("charcoal_batch")
  end
  local fuelDeadline=nativeWorkshopFurnaceDeadline(tick,batch.remaining)
  while tick<fuelDeadline do
    local current,why=charcoalView(furnace,batch)
    if not current then return false,why end
    local fuel=nativeCharcoalFuel(current,batch.remaining,true)
    local needed=fuel.needed
    batch.fuel,batch.fuelRemaining="stick",needed
    memory.set("charcoal_batch",batch)
    if needed==0 then break end
    if fuel.canLoad then
      local ready,why=storage.prepareWorkshopSticks(needed)
      if not ready then return false,why end
      local fueled,reason=depositCharcoalInput("fuel",furnace,"stick",1,"fuelRemaining")
      if not fueled then return false,reason end
      batch=memory.get("charcoal_batch")
      break
    end
    waitTicks(20)
    jobs.checkpoint({phase="waiting for the charcoal fuel slot",furnace=furnace})
  end
  if (batch.fuelRemaining or 0)>0 then return false,"the charcoal fuel slot remains occupied" end
  local deadline=nativeWorkshopFurnaceDeadline(tick,batch.remaining)
  while tick < deadline do
    local output,why,state=charcoalView(furnace,batch,batch.remaining)
    if not output then return false,why end
    if state.available>0 then
      local _,reason=charcoalTransfer("collect",furnace,"charcoal","withdraw",state.available,2)
      batch=memory.get("charcoal_batch")
      if reason then return false,reason end
    end
    if batch.remaining <= 0 then memory.set("charcoal_batch", nil); return true end
    waitTicks(20)
    jobs.checkpoint({phase = "smelting charcoal", furnace = furnace})
  end
  return false, "charcoal smelting did not finish"
end

function finishCharcoal(house)
  local ok,reason=jobs.resolveTransfer()
  if not ok then return false,reason end
  local batch=memory.get("charcoal_batch")
  if not batch then return true end
  if batch.remaining<=0 and (batch.inputRemaining or 0)<=0 then memory.set("charcoal_batch",nil); return true end
  return smeltCharcoalBatch(0,house or memory.get("house"))
end

function makeCharcoal(count, house)
  local before = countItem("^charcoal$")
  for _ = 1, 36 do
    local needed = count - (countItem("^charcoal$") - before)
    if needed <= 0 then return true end
    local previous = countItem("^charcoal$")
    local ok, error = smeltCharcoalBatch(needed, house)
    if not ok then return false, error end
    if countItem("^charcoal$") <= previous then return false, "charcoal smelting made no progress" end
  end
  return false, "charcoal requires too many separate batches"
end

settlement = settlement or {}

local function decodeRoadNodes(route, fallback)
  return assert(nativeRoadTiles(fallback,route))
end

local function roadNodes(road)
  return assert(nativeRoadTiles(road.block,road.route,road.shoulder,road.retained,road.steps))
end

function settlement.recordedRoadNodes(road) return roadNodes(road) end

local buildingEntry=nativeBuildingEntry

function settlement.get()
  local value = memory.get("settlement") or {schema = 1, buildings = {}, roads = {}}
  assert(value.schema == 1, "unsupported settlement memory schema")
  if not value.buildings.home then
    local home = memory.get("house")
    if home and type(home.x0)=="number" and type(home.x1)=="number" and type(home.z0)=="number" and
        type(home.z1)=="number" and type(home.floorY)=="number" then
      value.buildings.home = buildingEntry("home", "Wayfarer's house",
        housePlan(home.x0, home.z0, home.x1, home.z1, home.floorY, home.wood or "oak", home.door), "existing")
      memory.set("settlement", value)
    end
  end
  return value
end

local function saveBuilding(entry)
  local value = settlement.get()
  value.buildings[entry.id] = entry
  memory.set("settlement", value)
end

function settlement.protected(plan, except, registry, exactFarm)
  registry = registry or settlement.get()
  local cane=memory.get("sugar_cane_patch")
  return nativeProtectedSite(plan,registry.buildings,registry.roads,except,cane and cane.cells,farmPlots(),exactFarm)
end

local naturalFloor=nativeNaturalBuildingFloor

local function quarryCellSafe(site, x, y, z, registry)
  if site:get(x,y,z) ~= "stone" or not naturalFloor(site:get(x,y-1,z)) or
      not replaceableSite(site:get(x,y+1,z)) or not replaceableSite(site:get(x,y+2,z)) or
      settlement.protected({x0=x,x1=x,z0=z,z1=z}, nil, registry) then return false end
  for _, d in ipairs(NEIGHBOURS) do
    local block = site:get(x+d[1],y+d[2],z+d[3])
    if block == "water" or block == "lava" or block == "sand" or block == "gravel" then return false end
  end
  return true
end

local function collectQuarryDrops(cells)
  for _,cell in ipairs(cells) do
    if not goTo(cell.x+0.5,cell.z+0.5,2.5,240) then return false end
    local above=inspectBlock(cell.x,cell.y+1,cell.z)
    if not above then return false end
    if above.block=="snow" and not mineAt(cell.x,cell.y+1,cell.z,100,"snow") then return false end
    if not goTo(cell.x+0.5,cell.z+0.5,0.15,240,cell.y+1) then return false end
    collectDrops(6,200,{cobblestone=true})
  end
  return true
end

function gatherCobblestone(count)
  jobs.plan({quarry=true,target=count})
  local batch=memory.get("surface_stone_batch")
  if batch then
    if not collectQuarryDrops(batch.cells) then return false,"cannot reach the pending stone pickup" end
    if countItem("^cobblestone$")>=batch.goal then memory.set("surface_stone_batch",nil); return true end
    if #batch.cells>=batch.limit then return false,"mined stone is still awaiting collection; no additional ground will be opened" end
  else
    collectDrops(3,80)
    if countItem("^cobblestone$") >= count then return true end
  end
  local ok, reason = ensureTool("pickaxe")
  if not ok then return false, reason end
  local needed = math.min(8, count - countItem("^cobblestone$"))
  if countItem("^dirt$") < needed then storage.fetch("stone", "^dirt$", needed - countItem("^dirt$")) end
  local limit = math.min(needed, countItem("^dirt$"))
  if batch then limit=batch.limit
  elseif limit == 0 then return false, "need dirt to restore the stone gathering site"
  else
    batch={goal=countItem("^cobblestone$")+limit,limit=limit,cells={}}
    memory.set("surface_stone_batch",batch)
  end
  local home = memory.get("house")
  if not home then return false, "need a remembered base for local stone gathering" end
  local x0, z0 = math.floor((home.x0+home.x1)/2)-16, math.floor((home.z0+home.z1)/2)-16
  local y = home.floorY
  local site = Site.new()
  status("surveying exposed stone near the base")
  if not site:scan(x0,y-1,z0,x0+31,y+3,z0+31) then return false, "local stone terrain is unavailable" end
  local registry = settlement.get()
  local candidates = {}
  for x = x0+1, x0+30 do
    for z = z0+1, z0+30 do
      if quarryCellSafe(site,x,y,z,registry) then
        local cell={x=x,y=y,z=z,distance=(x+0.5-me.x)^2+(z+0.5-me.z)^2}
        local position=#candidates+1
        for i,value in ipairs(candidates) do if cell.distance < value.distance then position=i; break end end
        if position <= 24 then
          table.insert(candidates,position,cell)
          if #candidates > 24 then table.remove(candidates) end
        end
      end
    end
    coroutine.yield()
  end
  local mined = #batch.cells
  local reachable=0
  for i=1,math.min(24,#candidates) do
    local cell = candidates[i]
    if mined >= limit or countItem("^cobblestone$") >= batch.goal then break end
    local localSite = Site.new()
    if not localSite:scan(cell.x-2,y-1,cell.z-2,cell.x+2,y+3,cell.z+2) then return false, "stone gathering site is unavailable" end
    local currentRegistry = settlement.get()
    if quarryCellSafe(localSite,cell.x,y,cell.z,currentRegistry) then
      local spots={{cell.x-1,cell.z},{cell.x+1,cell.z},{cell.x,cell.z-1},{cell.x,cell.z+1}}
      table.sort(spots,function(a,b) return distanceTo(a[1]+0.5,a[2]+0.5) < distanceTo(b[1]+0.5,b[2]+0.5) end)
      local positioned = false
      for _, spot in ipairs(spots) do
        local sx,sz=spot[1],spot[2]
        local ground=localSite:get(sx,y,sz)
        if naturalFloor(ground) and ground ~= "sand" and ground ~= "gravel" and
            replaceableSite(localSite:get(sx,y+1,sz)) and replaceableSite(localSite:get(sx,y+2,sz)) and
            not settlement.protected({x0=sx,x1=sx,z0=sz,z1=sz},nil,currentRegistry) and
            goTo(sx+0.5,sz+0.5,0.2,400) and goTo(sx+0.5,sz+0.5,0.2,100,y+1) then
          positioned = true
          break
        end
      end
      if positioned then
        reachable=reachable+1
        if not localSite:scan(cell.x-1,y-1,cell.z-1,cell.x+1,y+3,cell.z+1) or
            not quarryCellSafe(localSite,cell.x,y,cell.z,settlement.get()) then return false, "stone site changed before mining" end
        local tool
        ok,reason=ensureTool("pickaxe")
        if not ok then return false,reason end
        tool=bestTool("pickaxe")
        local slot=tool and toHotbar("^"..tool.item.."$")
        if slot == nil then return false,"cannot equip the stone gathering tool" end
        selectSlot(slot)
        coroutine.yield()
        status("gathering cobblestone and restoring the ground")
        jobs.intent({kind="mine surface stone",x=cell.x,y=y,z=cell.z})
        mineAt(cell.x,y,cell.z,160,"stone")
        local seen
        seen,reason=inspectBlock(cell.x,y,cell.z)
        if not seen then return false,reason end
        if seen.block == "air" or seen.block == "snow" then
          jobs.confirmExcavation(cell.x,y,cell.z)
          mined = mined+1
          batch.cells[#batch.cells+1]={x=cell.x,y=y,z=cell.z}
          memory.set("surface_stone_batch",batch)
          memory.set("surface_stone_mined",(memory.get("surface_stone_mined") or 0)+1)
          if not refillPits({{x=cell.x,y=y,z=cell.z}},localSite) then
            error("cannot restore the owned stone excavation")
          end
          if not collectQuarryDrops({cell}) then return false,"cannot collect stone from the restored quarry cell" end
          jobs.checkpoint({phase="collecting cobblestone",mined=mined})
        else
          jobs.intent(nil)
          log("stone: target did not open at "..cell.x..","..y..","..cell.z.."; saw "..seen.block..
            "; selected slot "..me.slot.."; feet "..me.x..","..me.y..","..me.z)
        end
      end
    end
    coroutine.yield()
  end
  if countItem("^cobblestone$")<batch.goal then collectQuarryDrops(batch.cells) end
  if countItem("^cobblestone$")>=batch.goal then memory.set("surface_stone_batch",nil); return true end
  if mined>=limit then
    local items={}
    for _,d in ipairs(drops) do
      if d.item=="cobblestone" then items[#items+1]=d.count.." at "..d.x..","..d.y..","..d.z end
    end
    return false,"awaiting mined cobblestone: held "..countItem("^cobblestone$").."/"..batch.goal..
      "; feet "..me.x..","..me.y..","..me.z.."; drops "..table.concat(items,";")
  end
  return false,"no reachable exposed stone with safe restorable ground was found ("..#candidates.." candidates, "..reachable.." reachable, "..mined.." mined)"
end


function settlement.survey(plan, entry)
  if settlement.protected(plan, entry and entry.id) then return nil, "building footprint overlaps a protected home or farm" end
  local site = Site.new()
  if not scanSite(site, plan) then return nil, "building site is unloaded or unavailable" end
  local survey=nativeBeginBuildingSurvey(plan,entry,entry and settlement.get().roads,memory.get("storage_signs"))
  while true do
    local slab,reason=nativeNextBuildingSurvey(plan,site.cells,survey)
    if not slab then
      if reason then return nil,reason end
      return site
    end
    local seen,why=inspectBlock(slab.x,slab.y,slab.z)
    local problem=nativeRecordBuildingFloor(survey,site.cells,slab,seen,why)
    if problem then return nil,problem end
  end
end

function settlement.reserve(id, purpose, plan)
  local retained=nativeReserveBuildingSite(settlement.get().buildings,id,purpose,plan,false,nil)
  if retained then return retained end
  local site,reason=settlement.survey(plan)
  local value=settlement.get()
  local entry,outcome=nativeReserveBuildingSite(value.buildings,id,purpose,plan,site~=nil,reason)
  if not entry then return nil,outcome end
  if outcome then
    memory.set("settlement",value)
    jobs.checkpoint(outcome)
  end
  return entry
end

function settlement.findSite(id, purpose, anchor, material)
  local retained,search,why=nativeBeginBuildingSite(settlement.get().buildings,id,memory.get("house"),anchor)
  if not search then return retained,why end
  local sites=search.lots
  if search.surveyTerrain then
    local center=search.center
    sites=settlement.levelSites(center.x,center.z,center.y,'building')
  end
  local problem
  while true do
    local attempt,reason=nativeNextBuildingSite(search,sites,id,material,me,problem)
    if not attempt then return nil,reason end
    local entry
    entry,problem=settlement.reserve(id,purpose,attempt.plan)
    if entry then return entry end
    jobs.checkpoint(attempt.refusal)
    -- Protected candidates fail without a world query; spread them over ticks.
    coroutine.yield()
  end
end

local function enterBuilding(entry)
  local doorway=nativeEnterBuilding(entry,me)
  if not doorway then return false,"the retained building entrance is unavailable" end
  local entrance=doorway.approach
  if entrance and
      not goTo(entrance.x + 0.5, entrance.z + 0.5, 0.3, 600) then
    return false, "cannot reach the building entrance"
  end
  local inside=doorway.inside
  if not goTo(inside.x + 0.5, inside.z + 0.5, 0.3, 200, inside.y) then
    return false, "cannot enter the building site"
  end
  return true
end

function settlement.buildShell(entry)
  local site, reason = settlement.survey(entry.plan, entry)
  if not site then return false, reason end
  if nativeBuildingShellMode(entry)=="shellCheck" then
    if not scanSite(site,entry.plan) then return false,"cannot inspect the building shell" end
    return nativeHouseComplete(entry.plan,site.cells),"building shell has changed"
  end
  local ok
  ok, reason = settlement.buildingMaterials(site, entry, saveBuilding)
  if not ok then return false, reason end
  site, reason = settlement.survey(entry.plan, entry)
  if not site then return false, reason end
  ok, reason = enterBuilding(entry)
  if not ok then return false, reason end
  local job=nativeStageBuildingShell(entry)
  if not job then return false,"cannot resume the retained building shell" end
  saveBuilding(entry)
  jobs.plan(job)
  status("building " .. entry.purpose)
  if not buildBlueprint(site, houseCells(entry.plan), houseSpots(site, entry.plan), entry.plan.floorY, entry.shellSupply) then
    return false, "building shell is unfinished"
  end
  local doorOptions
  local currentDoor=site:get(entry.plan.doorX,entry.plan.floorY+1,entry.plan.doorZ)
  if nativeShellDoorSupply(entry,currentDoor) then
    doorOptions=storage.materialPlacement(entry.doorSupply)
    if not doorOptions then return false,"no ordinary door is available to place" end
  end
  if not placeDoor(site, entry.plan, doorOptions) then return false, "building door is unfinished" end
  if not scanSite(site,entry.plan) then return false,"cannot inspect the building shell" end
  local checkpoint=nativeFinishBuildingShell(entry,site.cells)
  if not checkpoint then return false,"building shell could not be verified" end
  saveBuilding(entry)
  jobs.checkpoint(checkpoint)
  return true
end

function settlement.summary()
  local entries = {}
  for id, entry in pairs(settlement.get().buildings) do
    if entry.entrance then
    entries[#entries + 1] = id .. ": " .. (entry.purpose or id) .. ", " .. (entry.state or "unknown") ..
      ", entrance " .. entry.entrance.x .. "," .. entry.entrance.y .. "," .. entry.entrance.z
    end
  end
  for id, road in pairs(settlement.get().roads) do
    entries[#entries + 1] = "road to " .. (road.destination or id) .. ": " .. (road.surface or "boardwalk") ..
      ", " .. (road.state or "unknown") .. ", " .. (road.progress or 0) .. " tiles verified" ..
      (road.width==2 and ", both lanes walked" or ", needs widening to two lanes")
  end
  for _,plot in ipairs(memory.get("farm_plots") or {}) do
    if plot.requested then entries[#entries+1]=plot.id..": requested wheat farm, "..plot.state end
  end
  table.sort(entries)
  return table.concat(entries, "; ")
end

local function furnishMaterials(cell, plan, wanted)
  wanted=wanted or 1
  if cell.item=="crafting_table" then return crafting.prepareTable() end
  if cell.item=="furnace" then return goalSkills.prepareFurnace() end
  if cell.item=="torch" then return storage.prepareTorches(wanted,storage.lightingReserve) end
  if countItem("^" .. cell.item .. "$") >= wanted then return true end
  local needed = (cell.item == "chest" and 8 or 4)*(wanted-countItem("^"..cell.item.."$"))
  storage.fetch("wood", "^" .. plan.planks .. "$", math.max(0, needed - countItem("^" .. plan.planks .. "$")))
  if countItem("^" .. plan.planks .. "$") < needed then
    storage.fetch("wood", "^" .. plan.log .. "$", math.ceil((needed - countItem("^" .. plan.planks .. "$")) / 4))
    if not craftItem(plan.planks, needed) then return false, "need wood for building furniture "..cell.item..
      "; carried planks="..countItem("^"..plan.planks.."$")..", doors="..countItem("^"..plan.door.."$")..", chests="..countItem("^chest$") end
  end
  if not craftItem(cell.item, wanted) then return false, "cannot craft " .. cell.item end
  return true
end

function settlement.furnish(entry)
  local plan = entry.plan
  if not entry.furniture then
    local furniture,why=goalSkills.newFurniture(entry)
    if not furniture then return false,why end
    entry.furniture=furniture
    saveBuilding(entry)
  end
  local observed={}
  for _,cell in ipairs(entry.furniture) do
    local seen=inspectBlock(cell.x,cell.y,cell.z)
    if not seen then return false,"cannot inspect building furniture supplies" end
    observed[#observed+1]={item=cell.item,block=seen.block}
  end
  local remaining=nativeFurnitureRemaining(observed)
  if not remaining then return false,"cannot inspect building furniture supplies" end
  local ok,why=storage.fixtures(remaining,entry.id)
  if not ok then return false,why end
  local heldChests=countItem("^chest$")
  local signItem=((memory.get("house") or {}).wood or "oak").."_sign"
  local signNeed=0
  local signs=memory.get("storage_signs") or {}
  for _,cell in ipairs(entry.furniture) do
    if cell.category then
      local p=signs[cell.x..","..cell.y..","..cell.z]
      local seen=p and inspectBlock(p.x,p.y,p.z)
      local label=readLabel(seen,cell.category)
      if label~="labelExact" and label~="labelCustom" then signNeed=signNeed+1 end
    end
  end
  if signNeed>countItem("^"..signItem.."$") then storage.fetch("wood","^"..signItem.."$",signNeed-countItem("^"..signItem.."$")) end
  local budget=nativeFurnitureBudget(remaining.chest or 0,heldChests,signNeed,countItem("^"..signItem.."$"),countItem("^stick$"))
  local planks=budget.planks
  if planks>countItem("^"..plan.planks.."$") then
    storage.fetch("wood","^"..plan.planks.."$",planks-countItem("^"..plan.planks.."$"))
    if countItem("^"..plan.planks.."$")<planks then
      storage.fetch("wood","^"..plan.log.."$",math.ceil((planks-countItem("^"..plan.planks.."$"))/4))
      if not craftUpTo(plan.planks,planks) then return false,"need wood for the remaining building furniture" end
    end
  end
  if budget.signBatches>0 and not ensureSticks(budget.signBatches) then return false,"need sticks for the building's chest labels" end
  if (remaining.crafting_table or 0)>0 then
    for _,cell in ipairs(entry.furniture) do
      if cell.item=="crafting_table" then
        local current,why=inspectBlock(cell.x,cell.y,cell.z)
        if not current then return false,why or "cannot inspect the building's crafting table site" end
        if current.block~="crafting_table" then
          local prepared,why=crafting.prepareTable()
          if not prepared then return false,why end
          local reached,reason=enterBuilding(entry)
          if not reached then return false,reason end
          local site=Site.new()
          if not scanSite(site,plan) or not storage.placeFixture(site,cell) then
            return false,"cannot place the crafting table before crafting the remaining furniture"
          end
          memory.set("crafting_table",{x=cell.x,y=cell.y,z=cell.z})
        end
      end
    end
    remaining.crafting_table=0
  end
  for _,item in ipairs({"crafting_table","furnace","torch","chest"}) do
    if (remaining[item] or 0)>countItem("^"..item.."$") then
      local ok,reason=furnishMaterials({item=item},plan,remaining[item])
      if not ok then return false,reason end
    end
  end
  if signNeed>countItem("^"..signItem.."$") and not craftItem(signItem,signNeed) then return false,"cannot prepare the building's chest labels" end
  log("furnishing batch ready: "..(remaining.chest or 0).." chests, "..signNeed.." labels")
  -- Fetching supplies may leave a remote building outside observation range.
  local reached, reason = enterBuilding(entry)
  if not reached then return false, reason end
  for _, cell in ipairs(entry.furniture) do
    local seen, reason = inspectBlock(cell.x, cell.y, cell.z)
    local state=nativeFurnitureObservation(cell,seen)
    if state=="fixtureUnknown" then return false,reason or "cannot inspect the building furniture" end
    if state=="fixtureOccupied" then return false,"building furniture site is occupied" end
    if state=="fixturePlaceable" then
      local ok
      ok, reason = furnishMaterials(cell, plan)
      if not ok then return false, reason end
      ok, reason = enterBuilding(entry)
      if not ok then return false, reason end
      local site = Site.new()
      if not scanSite(site, plan) or not storage.placeFixture(site,cell,entry.id) then
        return false, "cannot place " .. cell.item .. " in " .. entry.purpose
      end
      seen, reason = inspectBlock(cell.x, cell.y, cell.z)
    end
    local receipt=nativeFurnitureReceipt(entry,cell,seen)
    if not receipt then return false,reason or "building furniture was not confirmed" end
    if receipt.station then memory.set(receipt.station.key,receipt.station.position) end
    jobs.checkpoint(receipt.checkpoint)
  end
  saveBuilding(entry)
  for _, cell in ipairs(entry.furniture) do
    if cell.category then
      local ok, reason = labelStorage(memory.get("house"), cell)
      if not ok then return false, reason end
    end
  end
  return true
end

function settlement.work(id, anchor, kind, material)
  local work=nativePlanBuildingWork(id,kind,anchor,me,settlement.get().buildings[id]~=nil)
  if work.approach then
    status("walking to the requested building site")
    if not goTo(work.approach.x,work.approach.z,3,1200) then return false,"cannot reach the requested building area" end
  end
  local entry, reason = settlement.findSite(id, work.purpose, anchor, material)
  if not entry then return false, reason end
  local admission=nativeAdmitBuildingWork(entry,material,kind,anchor~=nil)
  if admission.problem then return false,admission.problem end
  if admission.requestedKind then saveBuilding(entry) end
  local reached,why=enterBuilding(entry)
  if not reached then return false,why end
  local ok
  ok, reason = settlement.buildShell(entry)
  if ok then ok, reason = settlement.furnish(entry) end
  local outcome=nativeFinishBuildingWork(entry,id,ok,reason)
  if outcome.announce then log("building complete: " .. entry.id) end
  if outcome.clearStoneSurvey then surveyBlocked("stone",nil) end
  saveBuilding(entry)
  return ok, reason
end

-- A requested plot uses the captured site and the existing planting skill.
-- Its reservation remains separate from the original and expanded fields.
function settlement.requestedFarm(id,anchor)
  local plots=memory.get("farm_plots") or {}
  local plan,retained=nativeRequestedWheatPlan(plots,id,nativeBuildingAnchor(anchor))
  if not plan then return false,"the requested farm site is unavailable" end
  if not retained then
    if settlement.protected(plan,nil,nil,true) then return false,"the requested farm site overlaps an existing building, field or road" end
    if not goTo(anchor.x,anchor.z,2,1200) then return false,"cannot reach the requested farm site" end
    local observed=surveyWheatPlot(plan)
    plots=memory.get("farm_plots") or {}
    local checkpoint,reason=nativeReserveRequestedWheat(plots,plan,observed)
    if not checkpoint then return false,reason end
    memory.set("farm_plots",plots)
    jobs.checkpoint(checkpoint)
  end
  if plan.state=="complete" then return true end
  local centre=nativeWheatPlotCenter(plan)
  if not centre then return false,"cannot inspect the requested field" end
  local centreX,centreZ,fieldY=centre.x,centre.z,centre.y
  -- A reserved plot can resume from the supply shed after interruption.
  -- Observe its remaining work before a tool or material trip leaves it.
  local observed=surveyWheatPlot(plan)
  if not observed then
    if not goTo(centreX+.5,centreZ+.5,2,1200,nil,fieldY) then
      return false,"cannot reach the requested field to check its remaining work"
    end
    observed=surveyWheatPlot(plan)
  end
  local supply=nativeRequestedWheatSupplies(observed)
  if supply.problem~="" then return false,supply.problem end
  if supply.seeds>0 then
    local ready,reason=ensureTool("hoe")
    if not ready then return false,reason end
    local supplied,why=prepareFarmSeeds(supply.seeds)
    if not supplied then return false,why end
  end
  if supply.torch then
    local ready,reason=storage.prepareTorches(1,storage.lightingReserve)
    if not ready then return false,reason end
  end
  if not goTo(centreX+.5,centreZ+.5,2,1200,nil,fieldY) then return false,"cannot return to the requested field" end
  observed=surveyWheatPlot(plan)
  local clearing=nativeRequestedWheatClearing(plan,observed)
  if clearing.problem~="" then return false,clearing.problem end
  for _,cell in ipairs(clearing.cells) do
    if not goTo(cell.x+.5,cell.z+.5,2,600) or not mineAt(cell.x,clearing.fieldY,cell.z,100,cell.crop) then
      return false,"cannot clear vegetation at the requested field"
    end
  end
  local finished,reason=beginFarm(plan)
  if not finished then return false,reason or "cannot finish planting the requested field" end
  observed=surveyWheatPlot(plan)
  plots=memory.get("farm_plots") or {}
  if not nativeCompleteRequestedWheat(plots,plan,observed) then return false,"the requested field is not fully planted and lit" end
  memory.set("farm_plots",plots)
  return true
end

function storage.inboxState()
  local observed,why=storage.loadedDestinations()
  if not observed then return nil,why end
  local known,unknown,connections,reason=0,0,{},nil
  for _,chest in ipairs(nativeDropOffChests(observed,me)) do
    local view,why=inspectBlock(chest.x,chest.y,chest.z)
    if view and view.items then
      local first,why=nativeFirstStockRead(connections,chest.x..","..chest.y..","..chest.z,view.chestPeer)
      if first==nil then return nil,why end
      if first then
        local counts=nativeDropOffContents(view.items)
        known,unknown=known+counts.known,unknown+counts.unknown
      end
      storage.observeCapacity("inbox",chest,view)
    else
      reason=why or "a drop-off chest cannot be opened"
    end
  end
  if known==0 and reason then return nil,reason end
  return {known=known,unknown=unknown}
end

function settlement.setupDropOff()
  local entry=settlement.get().buildings.storage_shed
  if not entry or entry.state~="complete" then return false,"need a completed storage shed for the drop-off chest" end
  local p=entry.plan
  local plan=memory.get("drop_off")
  if not plan then
    plan={x=p.x0+2,x2=p.x0+3,y=p.floorY+1,z=p.z1-1}
    if plan.x2>=p.x1 then return false,"storage shed needs space for a double chest" end
    for x=plan.x,plan.x2 do
      local target=inspectBlock(x,plan.y,plan.z)
      local above=inspectBlock(x,plan.y+1,plan.z)
      if not target or not above or not replaceableSite(target.block) or not replaceableSite(above.block) then
        return false,"drop-off chest site is occupied"
      end
    end
    memory.set("drop_off",plan)
  end
  local missing=0
  for x=plan.x,plan.x2 do
    local seen=inspectBlock(x,plan.y,plan.z)
    if not seen then return false,"cannot inspect the drop-off chest site" end
    if seen.block~="chest" then
      if not replaceableSite(seen.block) then return false,"drop-off chest site has changed" end
      missing=missing+1
    end
  end
  local key="drop-off@"..plan.x..","..plan.y..","..plan.z
  local retained=memory.get("furnish_stock")
  if missing>0 and retained and retained.key~=key and (retained.left or 0)>0 then
    return false,"another building already holds its chest materials"
  end
  local materials={chest=missing}
  local ready,why=storage.fixtures(materials,key)
  if not ready then return false,why end
  if countItem("^chest$")<materials.chest then
    local species=p.planks:gsub("_planks$","")
    local wanted=8*(materials.chest-countItem("^chest$"))
    storage.fetch("wood","^"..species.."_planks$",math.max(0,wanted-countItem("^"..species.."_planks$")))
    if countItem("^"..species.."_planks$")<wanted then
      storage.fetch("wood","^"..species.."_log$",math.ceil((wanted-countItem("^"..species.."_planks$"))/4))
      if not craftUpTo(species.."_planks",wanted) then return false,"need wood for the double drop-off chest" end
    end
    if not craftItem("chest",materials.chest) then return false,"cannot craft the drop-off chests" end
  end
  local supply
  if missing>0 then
    local ordinary=tools.observe() and crafting.plainCount("chest")
    if not ordinary then return false,"cannot confirm ordinary drop-off chests" end
    local reserved=storage.materialReserve("chest")
    local custom=countItem("^chest$")-ordinary
    supply={item="chest",reserved=reserved,held=math.max(reserved,materials.chest-missing-custom)}
  end
  for x=plan.x,plan.x2 do
    local site=Site.new()
    if not site:scan(x-1,plan.y-1,plan.z-2,x+1,plan.y+2,plan.z+1) then return false,"drop-off chest site is unavailable" end
    if site:get(x,plan.y,plan.z)~="chest" then
      if not goTo(x+0.5,plan.z-0.5,0.2,400) or not goTo(x+0.5,plan.z-0.5,0.2,100,plan.y) then
        return false,"cannot reach the front of the drop-off chest"
      end
      local options=supply and storage.materialPlacement(supply)
      if not options then return false,"need an ordinary unreserved drop-off chest" end
      options.crouch,options.belowOnly=false,true
      jobs.intent({kind="place drop-off chest",x=x,y=plan.y,z=plan.z})
      local placed=placeAt(site,x,plan.y,plan.z,"^chest$",options)
      jobs.intent(nil)
      if not placed then return false,"cannot place the double drop-off chest" end
    end
    jobs.checkpoint({phase="building drop-off chest",x=x})
  end
  local first={x=plan.x,y=plan.y,z=plan.z,item="chest",category="inbox"}
  local second={x=plan.x2,y=plan.y,z=plan.z,item="chest"}
  local left=inspectBlock(first.x,first.y,first.z)
  local right=inspectBlock(second.x,second.y,second.z)
  if not nativeJoinedChests(left,right,first,second) then return false,"the two drop-off chests did not join" end
  first.storageId=left.storageId
  entry.furniture=entry.furniture or {}
  for _,piece in ipairs({first,second}) do
    local at
    for i,cell in ipairs(entry.furniture) do
      if cell.x==piece.x and cell.y==piece.y and cell.z==piece.z then at=i;break end
    end
    entry.furniture[at or #entry.furniture+1]=piece
  end
  saveBuilding(entry)
  storage.fixtures({},key)
  local ok,reason=labelStorage(memory.get("house"),first)
  if not ok then return false,reason end
  plan.state="complete"
  memory.set("drop_off",plan)
  return true
end

local function architectural(name)
  return name and (name:match("_planks$") or name:match("_log$") or name:match("_door$") or
    name:match("_stairs$") or name:match("_slab$") or name:match("_fence$") or
    name:find("glass", 1, true) or name:find("bricks", 1, true))
end

function settlement.rememberHome(player)
  if not player then return nil, "need a player beside the house" end
  local px, py, pz = math.floor(player.x), math.floor(player.y), math.floor(player.z)
  local site = Site.new()
  if not site:scan(px - 7, py - 2, pz - 7, px + 8, py + 6, pz + 8) then return nil, "house survey is unavailable" end
  local door, best = nil, math.huge
  for key, name in pairs(site.cells) do
    if name:match("_door$") then
      local x, y, z = key:match("(-?%d+),(-?%d+),(-?%d+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      local distance = (x + 0.5 - player.x)^2 + (z + 0.5 - player.z)^2
      if site:get(x, y - 1, z) ~= name and math.abs(y - py) <= 2 and distance < best and distance <= 64 then
        door, best = {x = x, y = y, z = z}, distance
      end
    end
  end
  if not door then return nil, "could not find a nearby house door" end
  local queue, seen, head = {door}, {}, 1
  local bounds = {x0 = door.x, x1 = door.x, z0 = door.z, z1 = door.z, top = door.y}
  while head <= #queue do
    local cell = queue[head]
    head = head + 1
    local key = cell.x .. "," .. cell.y .. "," .. cell.z
    if not seen[key] and architectural(site:get(cell.x, cell.y, cell.z)) then
      seen[key] = true
      bounds.x0, bounds.x1 = math.min(bounds.x0, cell.x), math.max(bounds.x1, cell.x)
      bounds.z0, bounds.z1 = math.min(bounds.z0, cell.z), math.max(bounds.z1, cell.z)
      bounds.top = math.max(bounds.top, cell.y)
      if cell.x <= px - 7 or cell.x >= px + 8 or cell.z <= pz - 7 or cell.z >= pz + 8 or cell.y >= py + 6 then
        return nil, "house extends beyond the survey; stand nearer its doorway"
      end
      for _, offset in ipairs({{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}}) do
        local nextCell = {x = cell.x + offset[1], y = cell.y + offset[2], z = cell.z + offset[3]}
        if nextCell.y >= door.y then queue[#queue + 1] = nextCell end
      end
    end
    if head % 32 == 0 then coroutine.yield() end
  end
  if bounds.x1 - bounds.x0 < 2 or bounds.z1 - bounds.z0 < 2 then return nil, "door does not identify a complete house footprint" end
  local facing = door.x == bounds.x0 and "west" or door.x == bounds.x1 and "east" or
    door.z == bounds.z0 and "north" or door.z == bounds.z1 and "south"
  if not facing then return nil, "could not identify the outside of the house door" end
  local wood = site:get(door.x, door.y, door.z):gsub("_door$", "")
  local plan = housePlan(bounds.x0, bounds.z0, bounds.x1, bounds.z1, door.y - 1, wood, facing)
  plan.doorX, plan.doorZ, plan.height = door.x, door.z, math.max(1, bounds.top - door.y)
  local entry = buildingEntry("human_home", player.name .. "'s house", plan, "existing")
  entry.observed = true
  local e = entry.entrance
  if not site:solid(e.x, e.y - 1, e.z) or not passableName(site:get(e.x, e.y, e.z) or "air") or
      not passableName(site:get(e.x, e.y + 1, e.z) or "air") then return nil, "house entrance is not supported and clear" end
  if settlement.protected(plan, "human_home") then return nil, "house survey overlaps an already protected site" end
  saveBuilding(entry)
  jobs.checkpoint({phase = "remembering the human house"})
  return entry
end

function settlement.endpoints(value)
  return nativeRoadEndpoints(value or settlement.get(),memory.get("farm"),memory.get("farm_plots"))
end

function settlement.pendingRoad()
  local value=settlement.get()
  return nativePendingRoadDestination(settlement.endpoints(value),value.roads)
end

local function roadProtected(x, z, protection)
  protection = protection or {buildings = settlement.get().buildings, farm = memory.get("farm")}
  local cane=memory.get("sugar_cane_patch")
  return nativeRoadWideningProtected({x0=x,x1=x,z0=z,z1=z},protection.buildings,cane and cane.cells,
    memory.get("farm_plots"),protection.farm)
end

local function saveRoad(road)
  local value = settlement.get()
  value.roads[road.id] = road
  memory.set("settlement", value)
end

function settlement.recessRoads()
  local value=settlement.get()
  if nativeRecessRoads(value.roads,true) then memory.set("settlement",value) end
end

function settlement.needsRecessing()
  return nativeRecessRoads(settlement.get().roads or {})
end

local function recessibleGround(site,x,y,z)
  return nativeRoadRecessibleGround(site.cells,x,y,z)
end

function settlement.planWideRoad(road)
  if road.widthPlan==2 or road.width==2 then return true end
  local original=decodeRoadNodes(road.route,road.block)
  local survey=nativeWideRoadSurveyPlan(road.source,road.target,original,
    road.destination=="farm" and memory.get("farm") or nil)
  if survey.problem~="" then return false,survey.problem end
  local lowFloor,highFloor=survey.lowFloor,survey.highFloor
  local x0,x1,z0,z1=survey.x0,survey.x1,survey.z0,survey.z1
  if not goTo(road.source.x+0.5,road.source.z+0.5,0.2,600) then return false,"cannot reach the road starting point" end
  local site=Site.new()
  if not site:scan(x0,lowFloor-3,z0,x1,highFloor+2,z1) then return false,"cannot survey the wider road" end
  local middle=nativeWideRoadSurveyMidpoint(survey,me)
  if middle and not goTo(middle.x+0.5,middle.z+0.5,0.2,600) then
    return false,"cannot reach the road survey midpoint"
  end
  local value=settlement.get()
  local protection={buildings=value.buildings,farm=memory.get("farm")}
  local observed=nativeWideningObservations(site.cells,value.roads,value.streetlights,road,original)
  local existing=observed.existing
  local mask=1
  repeat
    mask=nativeApplyWideRoadSurveyMask(site.cells,observed,mask)
    if mask then coroutine.yield() end
  until not mask
  for x=x0,x1 do
    local reads=nativeWideRoadSlabReads(survey,site.cells,road,x,observed)
    local nextRead=1
    while nextRead do
      local cane=memory.get("sugar_cane_patch")
      local cell
      cell,nextRead=nativeNextWideRoadSlabRead(reads,nextRead,protection.buildings,cane and cane.cells,
        memory.get("farm_plots"),protection.farm)
      if cell then nativeRecordWideRoadSlab(existing,cell,inspectBlock(cell.x,cell.y,cell.z),road.block,observed) end
    end
    coroutine.yield()
    jobs.checkpoint({phase="checking existing road surfaces",road=road.id})
  end
  local surfaces,bounds={}, {x0,lowFloor,z0,x1,highFloor+2,z1}
  for x=x0,x1 do
    local cane=memory.get("sugar_cane_patch")
    nativeAppendWideRoadSurfaces(surfaces,survey,x,site.cells,road,observed,
      protection.buildings,cane and cane.cells,memory.get("farm_plots"),protection.farm)
    coroutine.yield()
  end
  local search={}
  while nativeStepWideRoadSearch(search,bounds,surfaces,road.source,road.target,survey.targets,original) do
    coroutine.yield()
  end
  if not search.best then
    log("road widening blocked: "..road.id.."; "..search.blocked)
    return false,"no supported two-wide corridor preserves buildings and farmland"
  end
  local applied,why=nativeApplyWideRoad(road,search.best,original,existing)
  if not applied then return false,why end
  saveRoad(road)
  jobs.checkpoint({phase="planning wider road",road=road.id})
  return true
end

local function roadOccupied(value)
  return assert(nativeRoadOccupied(value.roads,settlement.endpoints()))
end
settlement.roadOccupied=roadOccupied
settlement.roadProtected=roadProtected

local function observeRoadPost(pending)
  local seen,why=inspectBlock(pending.x,pending.y,pending.z)
  if not seen then return "wpUnknown",why end
  local carried=tools.observe() and crafting.plainCount(pending.item)
  return nativeRoadPostReceipt(pending,seen,carried)
end

function settlement.recoverRoadPost(record)
  local pending=record.pending
  if not nativeMatchesRoadPostIntent(settlement.get(),pending,(record.plan or {}).road,false) then
    return false,"the pending component no longer matches the recorded road post"
  end
  local receipt,why=observeRoadPost(pending)
  if receipt=="wpUnknown" then return false,why or "the road post placement or its material debit is unconfirmed" end
  jobs.intent(nil)
  return true
end

local function placeRoadPostItem(site,post,index,relocation,item,allowed,failureMessage)
  local base=relocation and post.relocation or post
  local target=nativeRoadPostTarget(base,post.fence,item)
  if not target then return false,"the recorded road-post target is unavailable" end
  local observed=nativeRoadLightComponent(item,site:get(target.x,target.y,target.z))
  if observed=="lightPresent" then return true end
  if observed=="lightObstructed" then return false,failureMessage end
  if relocation then
    local ready,why
    if item=="torch" then ready,why=storage.prepareTorches(1)
    else ready,why=storage.prepareRoadFences(item,1) end
    if not ready then return false,why end
  end
  local function held() return storage.workshopReserve(item) end
  local options,why=ordinaryFixtureOptions(item,held)
  if not options then return false,why end
  local perform=options.perform
  local before
  options.ownsIntent=true
  options.crouch=item~="torch"
  options.verify=function(slot)
    before,why=goalSkills.stationInventory(item,held(),slot)
    return before~=nil,why
  end
  options.perform=function(slot,replaces,x,y,z)
    local pending=nativeRoadPostPlacementIntent(target,index,relocation,item,replaces,before,x,y,z)
    if not pending then return false,"the retained roadside component or its material supply changed" end
    options.pending=true
    jobs.intent(pending)
    local result,failure=perform(slot,replaces,x,y,z)
    local outcome=nativeRoadPostAttempt(result,failure)
    if outcome.inspect then
      local receipt,observed=observeRoadPost(pending)
      outcome=nativeRoadPostAttempt(result,failure,receipt,observed)
    end
    options.pending=not outcome.clearIntent
    if outcome.clearIntent then jobs.intent(nil) end
    return outcome.confirmed,outcome.reason
  end
  local placed,failure=placeFurniture(site,target.x,target.y,target.z,"^"..item.."$",base.y,allowed,options)
  return placed,failure or why or failureMessage
end

local function confirmRoadPost(road,posts,index,base,relocation)
  local column=regionBlocks(base.x,base.y,base.z,base.x,base.y+1,base.z)
  return nativeConfirmRoadPost(road,posts,index,base,column,relocation)
end

function settlement.recoverOldRoadPost(record)
  local pending=record.pending
  if not nativeMatchesRoadPostIntent(settlement.get(),pending,(record.plan or {}).road,true) then
    return false,"the pending cut no longer matches the recorded old road post"
  end
  local seen,why=inspectBlock(pending.x,pending.y,pending.z)
  if not seen then return false,why end
  if nativeOldPostComponent(pending.original,seen.block)=="oldPostUnknown" then
    return false,"cannot confirm the old road-post component"
  end
  jobs.intent(nil)
  return true
end

local function observeRoadPostStock(fence,recovery)
  -- Older saved targets counted all carried items. Do not rebase them from ordinary counts.
  if recovery and not recovery.ordinary then return countItem("^torch$"),countItem("^"..fence.."$") end
  local ok,why=tools.observe()
  if not ok then return nil,nil,why end
  return crafting.plainCount("torch"),crafting.plainCount(fence)
end

local function relocateRoadLights(road)
  local value=settlement.get()
  local occupied=roadOccupied(value)
  for index,p in ipairs(value.streetlights or {}) do
    if occupied[p.x..","..p.z] or p.relocation then
      if not p.relocation then
        local site=Site.new()
        if not site:scan(p.x-3,p.y-3,p.z-3,p.x+3,p.y+2,p.z+3) then return false,"cannot survey a replacement torch post" end
        local planned,reason=nativePlanRoadPostRelocation(site.bounds,site.cells,value.streetlights,index,occupied,roadProtected)
        if not planned then return false,reason end
        memory.set("settlement",value)
        jobs.checkpoint({phase="planning torch post relocation",road=road.id,post=index})
      end
      local next=p.relocation
      local site=Site.new()
      if not site:scan(next.x-2,next.y-1,next.z-2,next.x+2,next.y+2,next.z+2) then return false,"replacement torch site is unavailable" end
      local allowed=function(x,z) return not roadProtected(x,z) and not occupied[x..","..z] end
      local ready,reason=placeRoadPostItem(site,p,index,true,p.fence,allowed,"cannot place the replacement torch post")
      if not ready then return false,reason end
      if not nativeMarkReplacementFence(p,site:get(next.x,next.y,next.z)) then return false,"replacement fence was not confirmed" end
      memory.set("settlement",value)
      jobs.checkpoint({phase="placing replacement torch post",road=road.id,post=index})
      ready,reason=placeRoadPostItem(site,p,index,true,"torch",allowed,"cannot light the replacement torch post")
      if not ready then return false,reason end
      if not confirmRoadPost(road,value.streetlights,index,next,true) then return false,"replacement road lighting was not confirmed" end
      memory.set("settlement",value)
      jobs.checkpoint({phase="recovering old torch post",road=road.id,post=index})
      local oldFence=inspectBlock(p.x,p.y,p.z)
      local oldTorch=inspectBlock(p.x,p.y+1,p.z)
      if not oldFence or not oldTorch then return false,"old torch post is unavailable" end
      if not next.recovery or next.recovery.remainingTorch~=nil then
        local torches,fences,why=observeRoadPostStock(p.fence,next.recovery)
        if torches==nil or fences==nil then return false,why or "cannot inspect the retained road-post supplies" end
        next.recovery=nativePlanRoadPostRecovery(next.recovery,p.fence,oldFence.block,oldTorch.block,torches,fences)
        if not next.recovery then return false,"the old torch post changed during recovery" end
        memory.set("settlement",value)
      end
      if oldFence.block==p.fence then
        local ok,reason=ensureTool("axe")
        if not ok then return false,reason end
      end
      if not goTo(p.x+0.5,p.z+0.5,2.2,400) then return false,"cannot reach the old torch post for recovery" end
      local oldWork=nativeOldRoadPostWork(p,index)
      for _,cut in ipairs(oldWork.cuts) do
        local seen=inspectBlock(cut.x,cut.y,cut.z)
        if not seen then return false,"old torch post is unavailable" end
        local component=nativeOldPostComponent(cut.original,seen.block)
        if component~="oldPostCleared" then
          if component~="oldPostPresent" then return false,"old torch post was changed during relocation" end
          if cut.original==p.fence then
            tools.observe()
            local work=bestTool("axe")
            if not work then return false,"need an axe to recover the old torch post" end
            local slot=work.slot
            if slot>=9 then swapSlots(slot,8); waitTicks(2); slot=8 end
            selectSlot(slot); waitTicks(2)
          end
          jobs.intent(cut)
          local oldSite=Site.new()
          if not oldSite:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+2,p.z+2) then jobs.intent(nil); return false,"cannot survey old torch recovery" end
          local stances,why=nativeOldRoadPostStances(oldSite.cells,p)
          if not stances then jobs.intent(nil); return false,why end
          for _,stance in ipairs(stances) do
            if not roadProtected(stance.x,stance.z) and goTo(stance.x+0.5,stance.z+0.5,0.2,300) and
                mineAt(cut.x,cut.y,cut.z,200,cut.original) then break end
          end
          local after,why=inspectBlock(cut.x,cut.y,cut.z)
          if not after then return false,why end
          jobs.intent(nil)
          if nativeOldPostComponent(cut.original,after.block)~="oldPostCleared" then
            return false,"cannot recover the old torch post"
          end
        end
      end
      collectDrops(oldWork.dropRadius,120,{torch=true,[p.fence]=true},{x=p.x+0.5,z=p.z+0.5})
      local recovery=next.recovery
      local torches,fences,why=observeRoadPostStock(p.fence,recovery)
      if torches==nil or fences==nil then return false,why or "cannot confirm recovered road-post materials" end
      local inspectSource=nativeRetryRoadPostRecovery(recovery,torches,fences,tick)
      if inspectSource~=nil then
        memory.set("settlement",value)
        if not inspectSource then return false,"old torch-post materials still need recovery" end
        -- Revisit the source before treating absent observations as unavailable.
        -- Another player can pick up a drop, or it can despawn while interrupted.
        -- Return control with a retained issue instead of chasing an old carried
        -- total forever; neither inventory nor the conservation checks change.
        if not goTo(p.x+0.5,p.z+0.5,2.2,400) then return false,"cannot inspect the old torch-post recovery site" end
        waitTicks(2)
        if nativeOldRoadPostDropsPresent(p,drops) then return false,"old torch-post drops still need recovery" end
        local base=inspectBlock(p.x,p.y,p.z)
        local top=inspectBlock(p.x,p.y+1,p.z)
        if not base or not top or base.block~="air" or top.block~="air" then return false,"cannot confirm the old torch post is clear" end
        torches,fences,why=observeRoadPostStock(p.fence,recovery)
        if torches==nil or fences==nil then return false,why or "cannot confirm recovered road-post materials" end
      end
      if not confirmRoadPost(road,value.streetlights,index,next,true) then return false,"replacement road lighting changed during recovery" end
      local issue=nativeFinishRoadPostRelocation(p,torches,fences,tick)
      if issue then
        log("road lighting: old post materials remain unconfirmed; torch shortfall="..issue.torchShortfall..
          " fence shortfall="..issue.fenceShortfall)
      end
      memory.set("settlement",value)
      jobs.checkpoint({phase="relocated torch post",road=road.id,post=index})
    end
  end
  return true
end

function settlement.planRoad(destination, repair)
  local value = settlement.get()
  local admission,why=nativeRoadPlanAdmission(value,settlement.endpoints(value),destination,repair)
  if not admission then return nil,why end
  if admission.road then return admission.road end
  local source,target,sourceRoad=admission.source,admission.target,admission.sourceRoad
  if admission.connect then
    source,sourceRoad=settlement.connectedRoadSource(value,destination,source,target)
    if not source then return nil,sourceRoad end
  end
  local id = nativeRequestedRoadId(destination,source,target)
  local window=nativeRoadSurveyWindow(source,target)
  if not window then return nil,"road endpoints exceed the local survey range" end
  if not goTo(source.x + 0.5, source.z + 0.5, 0.2, 600) then return nil, "cannot reach the road starting point" end
  local x0,y0,z0,x1,y1,z1=window.x0,window.y0,window.z0,window.x1,window.y1,window.z1
  local site = Site.new()
  if not site:scan(x0, y0, z0, x1, y1, z1) then return nil, "road terrain is unavailable" end
  local ledger,candidates=nativeRoadSurfaceSurvey(site.cells,value.roads,repair,id)
  if not ledger then return nil,candidates end
  for _,cell in ipairs(candidates) do
    if not roadProtected(cell.x,cell.z) then
      local seen=inspectBlock(cell.x,cell.y,cell.z)
      nativeRefreshRoadSurface(site.cells,ledger,cell,seen)
    end
  end
  local farm = memory.get("farm")
  local label = value.buildings[destination] and value.buildings[destination].purpose or "the wheat farm"
  local soil = 0
  for x = x0, x1 do
    local cane = memory.get("sugar_cane_patch")
    soil = soil + nativeRoadSurveySoilRow(site.cells,window,x,value.buildings,cane and cane.cells,memory.get("farm_plots"),farm)
    coroutine.yield()
  end
  local wood = (memory.get("house") or {}).wood or "oak"
  local inventoryKnown = tools.observe()
  local shovel = bestTool("shovel") ~= nil
  local items = nativeRoadSurveyStockItems(wood,repair,soil,shovel)
  local supplies, carried, reserves = nil, nil, {}
  if #items > 0 then
    supplies = storage.loadedIngredients()
    carried = inventoryKnown and nativeCarriedStock(tools.slotObservations()) or nil
    for _,item in ipairs(items) do reserves[item] = storage.materialReserve(item) end
  end
  local material = nativeRoadSurveyMaterial(wood,repair,soil,shovel,source,target,carried,supplies,reserves)
  local terrain = {}
  for x = x0, x1 do
    local cane = memory.get("sugar_cane_patch")
    nativeAppendRoadSurveyTerrainRow(terrain,site.cells,window,x,source,target,material,ledger,
      value.buildings,cane and cane.cells,memory.get("farm_plots"),farm)
    coroutine.yield()
  end
  local route = planRoute({{x0,y0,z0},{x1,y1,z1}}, terrain,
    {source.x,source.y,source.z}, target.x + 0.5, target.z + 0.5, 0.2, 0)
  local road,blocked=nativeSavedRoadPlan(route and route.steps,source,target,
    {destination=destination,label=label,surface=material.surface,block=material.material,sourceRoad=sourceRoad},
    ledger.existing,site.cells,repair)
  if not road then return nil,blocked end
  saveRoad(road)
  jobs.checkpoint({phase = "planning road", road = id})
  return road
end

-- Keep an intervening block on a planned floor out of both cleanup and the
-- next construction attempt until the cell actually becomes usable again.
local function rememberRoadFloorChange(road,pending,receipt)
  local value=settlement.get()
  if nativeReconcileRoadFloorConflict(road,value.roads,pending,receipt)~="floorConflictRecorded" then
    return false,"the opening no longer matches the recorded road floor"
  end
  memory.set("settlement",value)
  jobs.intent(nil)
  return true,"the road floor changed; preserving the new block"
end

local function observeRoadFloor(edit)
  local seen,why=inspectBlock(edit.x,edit.y,edit.z)
  if not seen then return nil,why end
  local cover=nativeRoadFloorCoverCell(edit)
  local above
  if cover then
    above,why=inspectBlock(cover.x,cover.y,cover.z)
    if not above then return nil,why end
  end
  return nativeObserveRoadFloor(edit,seen,above)
end

local function applyRoadFloorReceipt(road,pending,receipt,readFailure,recovery)
  local decision=nativeRoadFloorDecision(pending,receipt,recovery)
  if decision.action=="floorPreserve" then
    local kept,reason=rememberRoadFloorChange(road,pending,receipt)
    if not kept then return "floorWait",reason end
  elseif decision.clearIntent then
    jobs.intent(nil)
  end
  return decision.action,readFailure or decision.reason
end

local function roadFloorAvailable(road)
  local conflict=road.floorConflict
  if not conflict then return true end
  local receipt,why=observeRoadFloor(conflict)
  if not receipt then return false,why end
  local value=settlement.get()
  local outcome,reason=nativeReconcileRoadFloorConflict(road,value.roads,conflict,receipt,true)
  if outcome~="floorConflictCleared" then return false,reason end
  memory.set("settlement",value)
  return true
end

local function admitRoadRefill(road,cell,pending,recovery)
  local x,y,z=cell.x,cell.y,cell.z
  local site=Site.new()
  if not site:scan(x-1,y-3,z-1,x+1,y+1,z+1) then
    return "floorWait","cannot inspect the opened road floor and its support"
  end
  local decision=nativeRoadRefillAdmission(cell,site.cells,roadProtected(x,z),pending~=nil)
  if decision.action~="floorContinue" then return decision.action,decision.reason end
  local receipt,why=observeRoadFloor(pending)
  if not receipt then return "floorWait",why end
  local action,reason=applyRoadFloorReceipt(road,pending,receipt,why,recovery)
  if action=="floorRefill" then return "floorWait","the road opening changed during the support survey" end
  return action,reason
end

local function resolveRoadRefill(road,pending,recovery)
  local receipt,why=observeRoadFloor(pending)
  if not receipt then return "floorWait",why end
  local action,reason=applyRoadFloorReceipt(road,pending,receipt,why,recovery)
  if action~="floorRefill" then return action,reason end
  action,reason=admitRoadRefill(road,pending,pending,recovery)
  if action~="floorRefill" then return action,reason end
  local opening,supply=nativeRoadFloorRefill(road,pending)
  if not opening then return "floorWait","the recorded ordinary road refill supply is unavailable" end
  jobs.confirmExcavation(opening.x,opening.y,opening.z,opening.replacement,supply,opening.reclaim)
  opening.supply=supply
  return action,nil,opening
end

function settlement.recoverRoadFloor(record)
  local pending=record.pending
  local roads=settlement.get().roads
  local road=roads[(record.plan or {}).road]
  local matches,why=nativeResolveRoadFloorEdit(road,roads,pending)
  if not matches then return false,why end
  local action,reason=resolveRoadRefill(road,pending,true)
  return action=="floorComplete" or action=="floorPreserve" or action=="floorRefill",reason
end

local function recessRoadTile(site,node,road)
  local supply=road.slabSupply
  local plan=nativeRoadRecession(node,site.cells,road.raised)
  if plan.finished then return true end
  if plan.reason then return false,plan.reason end
  local old=plan.raisedMaterial
  if old~="" then
    local ok,reason=ensureTool("axe")
    if not ok then return false,reason end
  end
  if plan.tool~="" then
    local ok,reason=ensureTool(plan.tool)
    if not ok then return false,reason end
  end
  local stances=nativeSideAccessStances(site.cells,node,me,"recessedRoad")
  local function reach(spot)
    return not roadProtected(spot.x,spot.z) and
      goTo(spot.x+0.5,spot.z+0.5,0.2,400) and goTo(spot.x+0.5,spot.z+0.5,0.2,120,spot.y)
  end
  local standing
  for i,spot in ipairs(stances) do if reach(spot) then standing=i;break end end
  if not standing then return false,"cannot reach a safe standing spot beside road "..node.x..","..node.y..","..node.z.."; feet "..me.x..","..me.y..","..me.z end
  local above,why=inspectBlock(node.x,node.y+1,node.z)
  if not above then return false,why end
  local raised=nativeRaisedRoadWork(node,old,above.block)
  if raised.reason~="" then return false,raised.reason end
  if raised.edit then
    local slot=toHotbar("_"..raised.tool.."$")
    if not slot then return false,"need an axe to recover the raised road" end
    selectSlot(slot)
    waitTicks(2)
    local pending=raised.edit
    jobs.intent(pending)
    mineAt(pending.x,pending.y,pending.z,200,pending.original)
    local receipt,why=observeRoadFloor(pending)
    local action,reason=applyRoadFloorReceipt(road,pending,receipt,why)
    if action~="floorComplete" then return false,reason end
  elseif raised.action=="clearRoadSnow" then
    if not mineAt(node.x,node.y+1,node.z,100,"snow") then return false,"cannot clear target road snow" end
  end
  local ground,reason=inspectBlock(node.x,node.y,node.z)
  if not ground then return false,reason end
  local work=nativeRecessedRoadGroundWork(node,ground.block)
  if work.reason~="" then return false,work.reason end
  if work.action~="keepRoadBlock" then
    local options=storage.materialPlacement(supply)
    if not options or not options.verify(options.slot) then return false,"need an ordinary slab to restore the road surface" end
    if work.edit then
      local pending,tool=work.edit,work.tool
      local toolSlot=toHotbar("_"..tool.."$")
      if not toolSlot then return false,"need a usable "..tool.." for the road ground" end
      selectSlot(toolSlot)
      waitTicks(2)
      local function groundHit(hit) return nativeRoadFloorHit(pending,hit) end
      local _,aim=aimBlockFace(node,groundHit)
      if not aim then
        for i,spot in ipairs(stances) do
          if i~=standing and reach(spot) then
            _,aim=aimBlockFace(node,groundHit)
            if aim then break end
          end
        end
      end
      if not aim then return false,"the recorded road floor is hidden from the safe standing spots I reached" end
      if not options.verify(options.slot) then return false,"need an ordinary slab to restore the road surface" end
      jobs.intent(pending)
      mineAt(pending.x,pending.y,pending.z,200,pending.original,nil,aim)
      local opened,why=inspectBlock(pending.x,pending.y,pending.z)
      if not opened then return false,why end
      local receipt=nativeRoadFloorReceipt(pending.original,opened.block)
      local action,reason=applyRoadFloorReceipt(road,pending,receipt)
      if action~="floorRefill" then return false,reason end
    end
    local action,reason=admitRoadRefill(road,node,work.edit,false)
    if action=="floorComplete" then return true end
    if action~="floorRefill" then return false,reason end
    jobs.confirmExcavation(node.x,node.y,node.z,node.block,supply)
    if not refillPits({{x=node.x,y=node.y,z=node.z,replacement=node.block,supply=supply}},site) then return false,"cannot restore the owned road opening" end
    collectDrops(3,120)
  end
  return true
end

local function flattenRoadTile(site,node,road)
  for _,spot in ipairs(nativeSideAccessStances(site.cells,node,me,"dirtPath")) do
    if not roadProtected(spot.x,spot.z) and goTo(spot.x+.5,spot.z+.5,.2,400) then
      for attempt = 1, 3 do
        local ground = inspectBlock(node.x, node.y, node.z)
        local above = inspectBlock(node.x, node.y + 1, node.z)
        if not ground or not above then return false end
        local work=nativeRoadSoilWork(node,ground.block,above.block)
        if work.action=="flattenComplete" then return true end
        local pending=work.edit
        if not pending then return false end
        jobs.intent(pending)
        local cleared=work.action=="flattenSoil" or mineAt(pending.x,pending.y+1,pending.z,60,pending.cover)
        if cleared then useOnTop(pending.x,pending.y,pending.z,"_shovel$",pending.y,pending.material,false,pending.original) end
        local receipt,why=observeRoadFloor(pending)
        local action,reason=applyRoadFloorReceipt(road,pending,receipt,why)
        if action=="floorComplete" then return true end
        if action~="floorContinue" then return false,reason end
        coroutine.yield()
      end
    end
  end
  return false
end

-- Keep equal-height endpoints level instead of following shallow terrain dips.
-- Old lower slabs are recovered and their owned floor cells restored first.
local function restoreRoadFloor(road,cell,spur)
  local ok,why=ensureTool("axe")
  if not ok then return false,why end
  local x,y,z=cell.x,cell.y,cell.z
  local site=Site.new()
  if not site:scan(x-2,y-3,z-2,x+2,y+3,z+2) then return false,"cannot inspect the lower road floor" end
  if not recessibleGround(site,x,y,z) then return false,"the lower road floor needs dry support" end
  local reached
  for _,stand in ipairs(nativeSideAccessStances(site.cells,cell,me,"recessedRoad")) do
    if not roadProtected(stand.x,stand.z) and goTo(stand.x+.5,stand.z+.5,.2,600,stand.y) and
        not bodyOverlaps(me.x,me.y,me.z,x,y,z) then reached=true;break end
  end
  if not reached then return false,"cannot safely stand beside the lower road floor" end
  local supply=road.restorationSupply
  local options=storage.materialPlacement(supply)
  if not options or not options.verify(options.slot) then return false,"need ordinary dirt to restore the lower road floor" end
  local slot=toHotbar("_axe$")
  if not slot then return false,"need an axe to recover the lower road slab" end
  selectSlot(slot);waitTicks(2)
  local seen,why=inspectBlock(x,y,z)
  if not seen then return false,why end
  local pending=nativeLowerRoadCut(cell,seen,spur)
  if not pending then return false,"the lower road slab changed before the cut" end
  local roads=settlement.get().roads
  local matches,reason=nativeResolveRoadFloorEdit(roads[road.id],roads,pending,roadProtected(x,z))
  if not matches then return false,reason end
  jobs.intent(pending)
  mineAt(pending.x,pending.y,pending.z,200,pending.original)
  local action,reason,opening=resolveRoadRefill(road,pending,false)
  if action=="floorComplete" then return true end
  if action~="floorRefill" then return false,reason end
  if not refillPits({opening},site) then
    return false,"cannot restore the owned road floor"
  end
  return true
end

local function restoreRoadCells(road,spur)
  local work=nativeBeginRoadRestoration(road,settlement.get().roads,spur)
  local function finish(cell)
    local progress=nativeRecordRestoredRoadCell(road,cell,spur)
    saveRoad(road)
    jobs.checkpoint(progress)
  end
  for cell in function() return nativeNextRoadRestorationCell(work) end do
    local protected=roadProtected(cell.x,cell.z)
    local seen,why
    if not protected then
      seen,why=inspectBlock(cell.x,cell.y,cell.z)
      if not seen then return false,why end
    end
    local complete,reason=nativeObserveRoadRestoration(work,cell,seen,protected)
    if reason then return false,reason end
    if complete then finish(cell) end
  end
  local materials=nativeRoadRestorationDemand(work)
  if not materials then return true end
  local supply,why=storage.rememberMaterials(road,"restorationSupply",materials.item,saveRoad,true)
  if not supply then return false,why end
  local missing,why=storage.acquireMaterials(supply,materials.count)
  if missing~=0 then return false,why or "need ordinary dirt to restore the lower road floor" end
  for cell in function() return nativeNextRoadRestorationCell(work,true) end do
    local ok,problem=restoreRoadFloor(road,cell,spur)
    if not ok then return false,problem end
    assert(nativeAdvanceRoadRestorationCut(work,cell))
    finish(cell)
  end
  return true
end

local function retireRoadSpur(road)
  if not nativeStageRoadSpur(road) then return true end
  local ok,why=restoreRoadCells(road,true)
  if not ok then return false,why end
  assert(nativeFinishRoadRestorations(road,true))
  saveRoad(road)
  return true
end

function settlement.levelRoad(road)
  local floor=nativeRoadGradeFloor(road)
  if floor==nil then return true end
  local blocked,kept,staged=settlement.prepareGrade(road,floor)
  if blocked then return false,blocked end
  if staged then saveRoad(road) end
  local ok,why=restoreRoadCells(road,false)
  if not ok then return false,why end
  assert(nativeFinishRoadRestorations(road,false,kept,floor))
  saveRoad(road)
  return true
end

-- Complete a persisted full slab between the lower and upper half-height
-- walking surfaces. A confirmed double slab survives retries without spending
-- another item; only the actual top-face survival click performs placement.
local function observeHalfStepReceipt(pending)
  local seen,why=inspectBlock(pending.x,pending.y,pending.z)
  if not seen then return nil,why end
  local carried
  if pending.before~=nil then
    if not tools.observe() then return nil,"cannot inspect the carried road slabs" end
    carried=crafting.plainCount(pending.material)
  end
  local outcome=nativeSettleRoadHalfStep(pending,seen,carried)
  if outcome.receipt then jobs.intent(nil) end
  return outcome.receipt,outcome.reason
end

function settlement.recoverHalfStep(record)
  local pending=record.pending
  local road=settlement.get().roads[(record.plan or {}).road]
  if not nativeResolveRoadHalfStep(road,pending) then
    return false,"the pending slab no longer matches the recorded road half-step"
  end
  local receipt,why=observeHalfStepReceipt(pending)
  return receipt~=nil,why
end

local function completeRoadStep(node,supply)
  local approach=nativeRoadHalfStepApproach(node,me)
  local target=approach.aim
  if approach.distant and not goTo(target.x,target.z,3,1200) then
    return false,"cannot approach the road half-step"
  end
  local seen,reason=inspectBlock(node.x,node.y,node.z)
  if not seen then return false,reason end
  local state=nativeRoadHalfStepState(node.block,seen)
  if state=="halfStepDouble" then return true end
  if state~="halfStepBottom" then return false,"the road step changed" end
  local reached=false
  for _,side in ipairs(approach.sides) do
    if not roadProtected(side.x,side.z) and goTo(side.x+0.5,side.z+0.5,0.2,400) and
        not bodyOverlaps(me.x,me.y,me.z,node.x,node.y,node.z) then reached=true; break end
  end
  if not reached then return false,"cannot stand beside the road half-step" end
  local options=storage.materialPlacement(supply)
  if not options then return false,"need another ordinary slab for the road half-step" end
  local slot=options.slot
  sneak(true)
  coroutine.yield()
  local function aim()
    selectSlot(slot)
    lookAt(target.x,target.y,target.z,PLACE_EYE_HEIGHT)
    return nativeTopUseHit(me.look,node.x,node.y,node.z,node.block)
  end
  if not waitUntil(aim,30) then sneak(false); return false,"cannot reach the top of the road half-step" end
  seen,reason=inspectBlock(node.x,node.y,node.z)
  if not seen then sneak(false); return false,reason end
  state=nativeRoadHalfStepState(node.block,seen)
  if state=="halfStepDouble" then sneak(false);return true end
  if state~="halfStepBottom" then sneak(false);return false,"the road half-step changed before placement" end
  if not options.verify(slot) or not waitUntil(aim,5) then sneak(false);return false,"the ordinary road slab changed before placement" end
  local pending
  local function placeSlab()
    local before,why=goalSkills.stationInventory(node.block,supply.held,slot)
    if before==nil or not waitUntil(aim,5) then return nil,why or "the ordinary road slab changed before placement" end
    pending=nativeRoadHalfStepEdit(node,before)
    jobs.intent(pending)
    return options.perform(slot,pending.material,pending.x,pending.y,pending.z)
  end
  local used,failure=placeSlab()
  if nativeOrdinaryPlacementNeedsSlotRefresh(used,failure) then
    jobs.intent(nil)
    pending=nil
    slot=options.refreshSlot()
    if slot and options.verify(slot) and waitUntil(aim,5) then used,failure=placeSlab() end
  end
  waitTicks(2)
  sneak(false)
  local receipt
  if pending then receipt,reason=observeHalfStepReceipt(pending) end
  local problem=nativeCompleteRoadHalfStep(receipt,reason,failure)
  if problem then return false,problem end
  jobs.checkpoint({phase="finishing road half-steps"})
  return true
end

local function observeRoadSlabHandoff(road,plan,beforeCraft)
  local supply=plan.supply
  local carried=tools.observe() and crafting.plainCount(supply.item)
  local current=settlement.get().roads[road.id]
  return nativeRoadSlabHandoff(plan,current,carried,
    storage.materialReserve(supply.item,supply.spendWorking),beforeCraft),current
end

local function prepareRoadSlabs(road,needed,save)
  local supply,why=storage.rememberMaterials(road,"slabSupply",road.block,save)
  if not supply then return nil,why end
  local plan=nativePrepareRoadSlabSupply(road,supply,needed,storage.acquireMaterials(supply,needed))
  if plan.problem then return nil,plan.problem end
  local handoff,current=observeRoadSlabHandoff(road,plan,true)
  if handoff.problem then return nil,handoff.problem end
  if not handoff.craft then return current end
  local work=plan.work
  local recipe,why=crafting.materialRecipe(work.item,work.timber.planks,work.count)
  local timber=nativeRoadSlabTimberStep(work,recipe,why)
  if timber.problem then return nil,timber.problem end
  findCraftingTable()
  local wood;wood,why=crafting.preparePlanks(current,timber.timber,timber.units,save)
  if not wood then return nil,why end
  handoff,current=observeRoadSlabHandoff(road,plan,true)
  if handoff.problem then return nil,handoff.problem end
  if not handoff.craft then return current end
  local made;made,why=crafting.makeMaterials(recipe,wood,0)
  if not made then return nil,why end
  handoff,current=observeRoadSlabHandoff(road,plan,false)
  if handoff.problem then return nil,handoff.problem end
  return current
end

local function prepareRoad(road,destination,repairNetwork)
  local actions={
    roadPrepFloor=roadFloorAvailable,
    roadPrepRecord=function(current)
      jobs.plan({road=current.id})
      return true
    end,
    roadPrepWiden=settlement.planWideRoad,
    roadPrepLights=relocateRoadLights,
    roadPrepGrade=settlement.levelRoad,
    roadPrepReplan=function(previous)
      local repaired,why=settlement.planRoad(destination,previous)
      if not repaired then return false,why end
      road=repaired
      return true
    end,
    roadPrepWidenRepair=settlement.planWideRoad,
    roadPrepGradeRepair=settlement.levelRoad,
    roadPrepEndpoint=function(current)
      local changed,why=nativeCommitRoadEndpoint(current)
      if changed==nil then return false,why end
      if changed then saveRoad(current) end
      return true
    end,
    roadPrepSteps=function(current)
      local receipt=nativePrepareRoadSteps(current,settlement.get().roads)
      if receipt.save then saveRoad(current) end
      return not receipt.reason,receipt.reason
    end,
  }
  local action,cursor=nativeNextRoadPreparation(nil,road,repairNetwork)
  while action do
    local ok,why=actions[action](road)
    if not ok then return nil,why end
    action,cursor=nativeNextRoadPreparation(cursor,road,repairNetwork)
  end
  return road
end

local function observeRoadPlank(pending)
  local seen,why=inspectBlock(pending.x,pending.y,pending.z)
  local carried=seen and tools.observe() and crafting.plainCount(pending.material)
  local receipt=nativeSettleRoadPlank(pending,seen,carried)
  if receipt.placed or receipt.retry then jobs.intent(nil) end
  return receipt,why
end

function settlement.recoverRoadPlank(record)
  local pending=record.pending
  local road=settlement.get().roads[(record.plan or {}).road]
  if not nativeResolveRoadPlank(road,pending) then
    return false,"the pending plank no longer matches the retained road tile"
  end
  local receipt,why=observeRoadPlank(pending)
  return receipt.placed or receipt.retry,why or receipt.problem
end

local function placeRoadPlankFrom(site,node,road,stand)
  local x,z=stand.x+0.5,stand.z+0.5
  if roadProtected(stand.x,stand.z) or not goTo(x,z,0.2,400) or not goTo(x,z,0.2,100,stand.y) then
    return false
  end
  if not site:scan(table.unpack(site.bounds)) then return false,"road site is unavailable" end
  local function admission()
    return nativeRoadPlankAdmission(road,settlement.get().roads,node,site.cells,
      roadProtected(node.x,node.z) or roadProtected(stand.x,stand.z))
  end
  local problem=admission()
  if problem then return false,problem end
  local slot,why=goalSkills.plainSlot(node.block)
  if not slot then return false,why or "need another ordinary plank for the road tile" end
  local before,pending
  local function held() return storage.materialReserve(node.block) end
  local options=ordinaryPlacementOptions(node.block,held,{slot=slot,verify=function(selected)
    before=goalSkills.stationInventory(node.block,held(),selected)
    local issue=admission()
    return before~=nil and not issue,issue or (before==nil and "need another ordinary plank for the road tile" or nil)
  end})
  local perform=options.perform
  options.perform=function(selected,replaces,px,py,pz)
    pending=nativeStageRoadPlank(road,node,replaces,before)
    jobs.intent(pending)
    return perform(selected,replaces,px,py,pz)
  end
  local _,reason=placeAt(site,node.x,node.y,node.z,"^"..node.block.."$",options)
  if not pending then return false,reason end
  local receipt,observationIssue=observeRoadPlank(pending)
  if receipt.placed then return true end
  if receipt.retry then return false end
  return false,observationIssue or receipt.problem
end

local function layRoadPlanks(site,node,road,_,destination)
  status("building the path to " .. (road.label or destination))
  local attempt=nativeNextRoadPlankApproach(node,site.cells,me)
  while attempt do
    local placed,why=placeRoadPlankFrom(site,node,road,attempt.position)
    if placed or why then return placed,why end
    attempt=nativeNextRoadPlankApproach(node,site.cells,me,attempt)
  end
  return false,"cannot place a road tile"
end

local roadTileActions={
  keepRoadTile=function() return true end,
  recessRoadSlab=recessRoadTile,
  completeRoadFullStep=function(_,node,road)
    return completeRoadStep(node,road.slabSupply)
  end,
  flattenRoadPath=function(site,node,road,_,destination)
    local ok,reason=ensureTool("shovel")
    if not ok then return false,reason end
    status("making the dirt path to " .. (road.label or destination))
    ok,reason=flattenRoadTile(site,node,road)
    if not ok then return false,reason or "cannot flatten a road tile" end
    return true
  end,
  layRoadPlanks=layRoadPlanks,
}

local function observeRoadFooting(target)
  local read=nativeRoadWalkFooting(target,me)
  return blocks.name(0,read.body,0),blocks.name(0,read.level,0),blocks.name(0,read.support,0)
end

local function surveyRoadConstruction(run)
  local road=run.road
  run.nodes=nativeRoadMaterialTiles(roadNodes(road),nativeProtectedRoadSteps(road.id,settlement.get().roads))
  local approach=nativeRoadMaterialApproach(run.nodes,road,me)
  if approach.needed then
    local middle=approach.middle
    if not middle or not goTo(middle.x+0.5,middle.z+0.5,1,1200) then return false,"cannot approach the road step survey" end
  end
  local survey=nativeBeginRoadMaterialScan(run.nodes,road.block)
  while survey.read do
    local read=survey.read
    local seen,why
    if read.detailed then
      seen,why=inspectBlock(read.x,read.y,read.z)
    else
      seen=regionBlocks(read.x,read.y,read.z,read.x,read.y,read.z)
    end
    nativeAdvanceRoadMaterialScan(survey,seen,why)
  end
  run.demand=survey.cursor
  return true
end

local function editRoadConstructionTile(run,step)
  local road,node=run.road,run.nodes[step.tile]
  local cane=memory.get("sugar_cane_patch")
  local read=nativeRoadTileReadPlan(node,settlement.get().buildings,cane and cane.cells,
    memory.get("farm_plots"),memory.get("farm"))
  if read.reason then return false,read.reason end
  local seen,why
  if read.shared then
    seen,why=inspectBlock(node.x,node.y,node.z)
    if not seen then return false,why end
    local shared=nativeRoadMaterialSurvey(nil,node,seen,road.block,true)
    if shared.reason~="" then return false,shared.reason end
  else
    local site=Site.new()
    if not site:scan(table.unpack(read.bounds)) then return false,"road site is unavailable" end
    local work=nativeRoadTileWork(node,site.cells)
    if not work.actions then return false,work.reason end
    for _,action in ipairs(work.actions) do
      local ok,issue=roadTileActions[action](site,node,road,work,run.destination)
      if not ok then return false,issue end
    end
    seen,why=inspectBlock(node.x,node.y,node.z)
    if not seen then return false,why end
  end
  local checkpoint=nativeRoadTileCheckpoint(road,run.nodes,step.tile,seen)
  if not checkpoint then return false,"the road tile changed before its completed surface could be confirmed" end
  saveRoad(road)
  jobs.checkpoint(checkpoint)
  return true
end

local function walkRoadConstructionLane(run,_,cell)
  if not cell then return false,"both road lanes are not continuously walkable" end
  local x,z,surface=cell.x,cell.z,cell.surface
  local seen=surface and inspectBlock(x,surface.y,z)
  local target=nativeRoadWalkTarget(cell,seen)
  if target and goTo(target.x,target.z,target.radius,200,target.y) then
    seen=inspectBlock(x,surface.y,z)
    local body,level,support=observeRoadFooting(target)
    if nativeRoadWalkArrived(cell,seen,me,true,body,level,support,run.verification) then
      jobs.checkpoint({phase="walking both road lanes",road=run.road.id})
      return true
    end
  end
  log("road walk failed at "..x..","..tostring(surface and surface.y)..","..z.." feet="..me.x..","..me.y..","..me.z.." observed="..tostring(seen and seen.block))
  return false,"both road lanes are not continuously walkable"
end

local roadConstructionActions={
  roadPlan=function(run)
    local road,why=settlement.planRoad(run.destination)
    run.road=road
    return road~=nil,why
  end,
  roadPrepare=function(run)
    local road,why=prepareRoad(run.road,run.destination,run.repairNetwork)
    run.road=road
    return road~=nil,why
  end,
  roadSurvey=surveyRoadConstruction,
  roadShovel=function() return ensureTool("shovel") end,
  roadSlabs=function(run,step)
    local road,why=prepareRoadSlabs(run.road,step.slabs,saveRoad)
    run.road=road
    return road~=nil,why
  end,
  roadBeginTiles=function(run)
    nativeBeginRoadBuild(run.road)
    saveRoad(run.road)
    jobs.plan({road=run.road.id})
    return true
  end,
  roadEditTile=editRoadConstructionTile,
  roadStartWalk=function(run,step)
    run.verification=nativeBeginRoadVerification(run.road)
    if not run.verification then return false,"cannot verify the retained road destination" end
    local at=step.target
    return goTo(at.x,at.z,at.radius,600),"cannot verify the road from its starting point"
  end,
  roadWalkLane=walkRoadConstructionLane,
  roadWalkEnd=function(run,step)
    local at=step.target
    local arrived=goTo(at.x,at.z,at.radius,200,at.y) and
      nativeConfirmRoadWalkDestination(run.verification,me,true,observeRoadFooting(at))
    return arrived,"cannot reach the road destination"
  end,
  roadRetireSpur=function(run) return retireRoadSpur(run.road) end,
  roadComplete=function(run)
    if not nativeFinishRoadVerification(run.road,run.verification) then return false,"the road changed before completion" end
    saveRoad(run.road)
    log("road complete: "..run.road.id..", both lanes walked")
    return true
  end,
}

function settlement.buildRoad(destination,repairNetwork)
  local run={destination=destination,repairNetwork=repairNetwork}
  local step,cell
  local ok,why=true
  while true do
    step,cell=nativeNextRoadConstruction(run,step,ok,why)
    if not step.action then return step.done,step.problem end
    ok,why=roadConstructionActions[step.action](run,step,cell)
  end
end

function settlement.pendingLighting()
  return nativePendingLighting(settlement.get().roads)
end

local function approachRoadLight(post)
  local approach=nativeRoadLightApproach(post,me)
  return not approach or goTo(approach.x,approach.z,3,1200,nil,approach.y)
end

function settlement.lightRoad(id)
  local value=settlement.get()
  local road=value.roads[id]
  if not road or road.state~="complete" then return false,"need a completed road before adding lights" end
  jobs.plan({road=id})
  value.streetlights=value.streetlights or {}
  local occupied=roadOccupied(value)
  if not road.lights then
    road.lights={}
    for _,node in ipairs(nativeRoadLightAnchors(roadNodes(road))) do
      local chosen=nativeExistingLightPost(node,value.streetlights)
      local post,fence
      if not chosen then
        if distanceTo(node.x+0.5,node.z+0.5)>20 and not goTo(node.x+0.5,node.z+0.5,3,1200,nil,node.y+1) then
          return false,"cannot reach the road to survey its lighting"
        end
        local site=Site.new()
        if not site:scan(node.x-2,node.y,node.z-2,node.x+2,node.y+3,node.z+2) then return false,"cannot survey road lighting" end
        local reason
        post,reason=nativeSelectRoadLightSite(site.bounds,site.cells,node,occupied,roadProtected)
        if reason then return false,reason end
        if post then fence=(memory.get("house").wood or "oak").."_fence" end
      end
      local ok,reason=nativeBindRoadLight(road.lights,value.streetlights,chosen,post,fence)
      if not ok then return false,reason end
    end
    memory.set("settlement",value)
    jobs.checkpoint({phase="planning road lights",road=id})
  end
  local survey,why=nativeRoadLightSurvey(road.lights,value.streetlights)
  if not survey then return false,why end
  local observed={}
  for i,read in ipairs(survey) do
    if not approachRoadLight(read.base) then return false,"cannot reach the roadside lights to inspect their supplies" end
    local base,lamp=read.base,read.lamp
    local seen=inspectBlock(base.x,base.y,base.z)
    local top=inspectBlock(lamp.x,lamp.y,lamp.z)
    if not seen or not top then return false,"cannot inspect a torch post" end
    observed[i]={seen,top}
  end
  local needs=nativeRoadLightSurveyNeeds(road.lights,value.streetlights,survey,observed)
  if needs.reason~="" then return false,needs.reason end
  for _,fence in ipairs(needs.fences) do
    local ok,reason=storage.prepareRoadFences(fence.item,fence.count)
    if not ok then return false,reason end
  end
  local ok,reason=storage.prepareTorches(needs.torches)
  if not ok then return false,reason end
  for _,k in ipairs(road.lights) do
    local p=value.streetlights[k]
    if not approachRoadLight(p) then return false,"cannot reach the roadside lighting site" end
    local site=Site.new()
    if not site:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+2,p.z+2) then return false,"torch post site is unavailable" end
    local allowed=function(x,z)
      return not roadProtected(x,z) and not occupied[x..","..z] and naturalFloor(site:get(x,p.y-1,z))
    end
    ok,reason=placeRoadPostItem(site,p,k,false,p.fence,allowed,"cannot place a roadside torch post")
    if not ok then return false,reason end
    ok,reason=placeRoadPostItem(site,p,k,false,"torch",allowed,"cannot light a roadside torch post")
    if not ok then return false,reason end
    if not confirmRoadPost(road,value.streetlights,k,p,false) then return false,"road lighting was not confirmed" end
    memory.set("settlement",value)
    jobs.checkpoint({phase="lighting road",road=id,post=k})
  end
  if not nativeFinishRoadLighting(road,value.streetlights) then return false,"road lighting was not confirmed" end
  memory.set("settlement",value)
  return true
end

-- Observe only the remembered planted roots and their two possible upper
-- blocks. Missing observations are blockers, never proof of an empty patch.
function inspectSugarCane(plan)
  local columns={}
  for _,cell in ipairs((plan or {}).cells or {}) do
    local root=inspectBlock(cell.x,cell.y,cell.z)
    if not root then return nil,"cannot inspect the planted cane root" end
    local column={x=cell.x,y=cell.y,z=cell.z,root.block}
    if root.block=="sugar_cane" then
      for height=1,2 do
        local seen=inspectBlock(cell.x,cell.y+height,cell.z)
        if not seen then return nil,"cannot inspect the upper cane" end
        column[height+1]=seen.block
        if seen.block~="sugar_cane" then break end
      end
    end
    columns[#columns+1]=column
  end
  return nativeCaneHarvestSurvey(columns)
end

jobs.registerTransfer("cane_yield",function(receipt,moved)
  local batch=assert(memory.get("sugar_cane_harvest"),"cane delivery has no harvest receipt")
  assert(receipt.item=="sugar_cane" and receipt.direction=="deposit")
  batch.stored=receipt.payload.stored+moved
  memory.set("sugar_cane_harvest",batch)
end)

local function approachCane(cell,requireUpper)
  local site=Site.new()
  if not site:scan(cell.x-2,cell.y-1,cell.z-2,cell.x+2,cell.y+2,cell.z+2) then return false end
  local roots=(memory.get("sugar_cane_patch") or {}).cells or {}
  for _,spot in ipairs(nativeCaneHarvestStands(site.cells,cell,me,roots,farmPlots())) do
    if goTo(spot.x,spot.z,0.2) and eyeDistance(cell.x+0.5,cell.y+1.5,cell.z+0.5)<=REACH and
        (not requireUpper or waitUntil(function() lookAt(cell.x+0.5,cell.y+1.5,cell.z+0.5); return lookingAt(cell.x,cell.y+1,cell.z) end,20)) then return true end
  end
  return false
end

-- Yielding: harvest above each recorded root, collect the actual drops and
-- deliver only that harvest through confirmed, resumable container transfers.
function maintainSugarCane()
  local batch=memory.get("sugar_cane_harvest")
  local patch=memory.get("sugar_cane_patch")
  local first=batch and batch.cells[batch.cursor] or not batch and patch and patch.cells and patch.cells[1]
  if first and distanceTo(first.x+0.5,first.z+0.5)>20 then
    jobs.plan({sugarCane=true})
    if not goTo(first.x+0.5,first.z+0.5,3,1200) then return false,"cannot reach the planted cane to inspect it" end
  end
  if not batch then
    local plan=memory.get("sugar_cane_patch")
    local seen,why=inspectSugarCane(plan)
    if not seen then return false,why end
    if seen.upper==0 then return true end
    local ordinary=tools.observe() and crafting.plainCount("sugar_cane")
    if not ordinary then return false,"cannot confirm ordinary carried cane before harvest" end
    batch={schema=1,cells=seen.cells,missingRoots=#plan.cells-seen.roots,cursor=1,expected=0,stored=0,
      beforeHave=countItem("^sugar_cane$"),ordinaryFloor=ordinary,phase="harvesting"}
    memory.set("sugar_cane_harvest",batch)
  end
  if batch.schema~=1 or type(batch.cells)~="table" then return false,"unsupported cane harvest receipt" end
  jobs.plan({sugarCane=true})
  while batch.cursor<=#batch.cells do
    local cell=batch.cells[batch.cursor]
    local root=inspectBlock(cell.x,cell.y,cell.z)
    if not root then return false,"cannot inspect the recorded cane root" end
    if root.block~="sugar_cane" then return false,"the recorded cane root is missing; preserving the site" end
    if not batch.cut then
      local seen,why=inspectSugarCane({cells={cell}})
      if not seen then return false,why end
      if seen.upper>0 then
        batch.cut={upper=seen.upper,phase="cutting"}
        memory.set("sugar_cane_harvest",batch)
      else
        batch.cursor=batch.cursor+1
        memory.set("sugar_cane_harvest",batch)
      end
    end
    if batch.cut then
      local pendingUpper=inspectBlock(cell.x,cell.y+1,cell.z)
      if not pendingUpper then return false,"cannot inspect the cane harvest checkpoint" end
      if not approachCane(cell,batch.cut.phase=="cutting" and pendingUpper.block=="sugar_cane") then return false,"cannot safely reach the cane harvest" end
      if batch.cut.phase=="cutting" then
        local upper=inspectBlock(cell.x,cell.y+1,cell.z)
        if not upper then return false,"cannot inspect the cane being harvested" end
        if upper.block=="sugar_cane" then
          -- Never clear another crop or the root to get a ray onto this block.
          local untilTick=tick+60
          while tick<untilTick do
            local seen=inspectBlock(cell.x,cell.y+1,cell.z)
            if not seen then return false,"cannot confirm the upper cane" end
            if seen.block~="sugar_cane" then break end
            lookAt(cell.x+0.5,cell.y+1.5,cell.z+0.5)
            if lookingAt(cell.x,cell.y+1,cell.z) then mine() end
            coroutine.yield()
          end
        end
        waitTicks(2)
        local after=inspectSugarCane({cells={cell}})
        if not after or after.roots~=1 or after.upper~=0 then return false,"cannot confirm upper-cane harvest with its root intact" end
        batch.expected=batch.expected+batch.cut.upper
        batch.cut.phase="collecting"
        memory.set("sugar_cane_harvest",batch)
        jobs.checkpoint({phase="collecting harvested sugar cane",expected=batch.expected})
      end
      local balance=storage.caneBalance(batch)
      if not balance then return false,"cannot verify the cane pickup against its harvest receipt" end
      if balance.missing>0 then
        collectDrops(8,400,{sugar_cane=true})
        balance=storage.caneBalance(batch)
        if not balance then return false,"cannot verify the cane pickup against its harvest receipt" end
      end
      if balance.missing>0 then
        local positions={}
        for _,drop in ipairs(drops) do if drop.item=="sugar_cane" then positions[#positions+1]=string.format("%.2f,%.2f,%.2f",drop.x,drop.y,drop.z) end end
        log("cane pickup: missing="..balance.missing.." feet="..me.x..","..me.y..","..me.z.." drops="..table.concat(positions,";"))
        if not batch.pickupFailedAt or batch.pickupFailedAt>tick then batch.pickupFailedAt=tick end
        local missing=balance.missing
        if #positions==0 and tick-batch.pickupFailedAt>=6000 then
          batch.unrecovered=(batch.unrecovered or 0)+missing
          log("cane harvest: "..missing.." missing items remain unaccounted for after five minutes; delivering only actual recovered yield")
        else
          memory.set("sugar_cane_harvest",batch)
          return false,"the harvested cane has not all been picked up"
        end
      end
      batch.cursor=batch.cursor+1
      batch.cut=nil
      batch.pickupFailedAt=nil
      memory.set("sugar_cane_harvest",batch)
      jobs.checkpoint({phase="harvesting sugar cane",nextRoot=batch.cursor})
    end
  end
  batch.phase="storing"
  memory.set("sugar_cane_harvest",batch)
  local settled,why=jobs.resolveTransfer()
  if not settled then return false,why end
  batch=memory.get("sugar_cane_harvest")
  local balance=storage.caneBalance(batch)
  if not balance or balance.missing>0 then return false,"the carried cane disagrees with its harvest receipt" end
  for attempt=1,2 do
    if balance.remaining==0 then break end
    local destinations,reason=storage.destinations("food")
    if not destinations then return false,reason end
    for _,chest in ipairs(destinations) do
      if approachContainer(chest.x,chest.y,chest.z) then
        local _,error=storage.depositCane(chest,balance.remaining)
        if error then return false,error end
        batch=memory.get("sugar_cane_harvest")
        balance=storage.caneBalance(batch)
        if not balance or balance.missing>0 then return false,"the carried cane disagrees with its harvest receipt" end
        if balance.remaining==0 then break end
      end
    end
    if balance.remaining==0 or not (memory.get("storage_capacity_needed") or {}).food then break end
    if attempt==1 then
      local ok,error=storage.expand("food")
      if not ok then return false,error end
    end
  end
  if balance.remaining>0 then return false,"no reachable loaded chest had room for the rest of the cane harvest" end
  local first=batch.cells[1]
  if first and eyeDistance(first.x+0.5,first.y+0.5,first.z+0.5)>20 and not goTo(first.x+0.5,first.z+0.5,3,1200,nil,first.y) then return false,"cannot return to confirm the planted cane roots" end
  local roots,why=inspectSugarCane({cells=batch.cells})
  if not roots or roots.roots==0 then return false,why or "a harvested root is missing" end
  local missing=#batch.cells-roots.roots
  if missing>0 then batch.missingRootsAfter=missing end
  batch.finished=tick
  if (batch.unrecovered or 0)>0 then
    memory.set("sugar_cane_last_loss",{expected=batch.expected,stored=batch.stored,unrecovered=batch.unrecovered,finished=tick})
    memory.set("sugar_cane_unrecovered_total",(memory.get("sugar_cane_unrecovered_total") or 0)+batch.unrecovered)
  end
  memory.set("sugar_cane_last_harvest",batch)
  memory.set("sugar_cane_harvest",nil)
  if (batch.unrecovered or 0)>0 then
    return false,"stored "..batch.stored.." recovered cane; "..batch.unrecovered.." harvested cane remains unaccounted for"
  end
  if missing>0 then
    return false,"stored "..batch.stored.." cane with "..missing.." recorded cane root"..(missing==1 and "" or "s").." missing"
  end
  return true
end

applyWheatPlantSteps=installFarmExpansion(farmSeedStock,farmSeedReserve,prepareFarmSeeds,useOnTop)

-- Yielding: prepare one ordinary table for a new or retained furniture cell.
function crafting.prepareTable(supplies,followingPlan,requestId)
  local spare,why=storage.workshopAvailable("crafting_table")
  if spare==nil then return false,why end
  if spare>0 and not followingPlan then return true end
  if not supplies then
    supplies,why=storage.loadedIngredients()
    if not supplies then return false,why end
  end
  if not tools.observe() then return false,"cannot inspect crafting-table materials" end
  local names,ordinary,available={crafting_table=true},{},{}
  for item in pairs(supplies) do names[item]=true end
  for _,stack in ipairs(inventory) do names[stack.item]=true end
  for item in pairs(names) do
    local carried=crafting.plainCount(item)
    if carried==nil then return false,"cannot verify ordinary crafting-table materials" end
    ordinary[item]=carried+(supplies[item] and supplies[item].count or 0)
    available[item]=math.max(0,ordinary[item]-storage.workshopReserve(item))
  end
  local candidates=crafting.candidates(available)
  local chain,after={},available
  if crafting.plainCount("crafting_table")<=storage.workshopReserve("crafting_table") then
    if #candidates==0 or #candidates>crafting.maxCandidates then
      return false,"cannot identify ordinary recipe candidates for the crafting table"
    end
    local observation,reason=lookupRecipe("crafting_table",candidates)
    if not observation or observation.complete==false or observation.remainders_reported~=true then
      return false,reason or "the crafting table recipe could not be verified"
    end
    local plan=crafting.choose(observation,1,available,"crafting_table",true)
    if plan then chain,after=crafting.chain(plan,available,candidates,"crafting_table") else chain=nil end
    if not chain then return false,"need ordinary unreserved materials for a crafting table" end
  end
  if followingPlan then
    -- The requesting craft retains its held inputs after the table costs.
    local remaining={}
    for item,n in pairs(after) do
      local keep=math.max(storage.reserved(item,requestId),storage.requestedOutstanding(item,true,requestId))
      remaining[item]=math.max(0,(ordinary[item] or 0)+n-(available[item] or 0)-keep)
    end
    remaining.crafting_table=math.max(0,(remaining.crafting_table or 0)-1)
    if not crafting.chain(followingPlan,remaining,crafting.candidates(remaining),followingPlan.item) then
      return false,"the replacement table would consume the original recipe supplies"
    end
  end
  for _,step in ipairs(chain) do
    if step.table or step.gather then return false,"this crafting-table recipe needs another prerequisite" end
  end
  for _,step in ipairs(chain) do
    if not tools.observe() then return false,"cannot confirm the ordinary recipe inputs and outputs" end
    local before=crafting.plainCount(step.item)
    if not before then return false,"cannot observe the ordinary recipe output" end
    local target={ordinary=before+step.batches*step.output_count}
    local made,reason=crafting.make(step.item,target,step,supplies,nil,true,storage.workshopReserve,true)
    if not made then return false,reason end
  end
  return true
end

-- Yielding: restore only the observed workshop table cell.
function crafting.ensureStation(supplies,followingPlan,requestId,missingOnly)
  local registry=memory.get("settlement") or {}
  local workshop=(registry.buildings or {}).workshop
  local cell
  for _,furniture in ipairs(workshop and workshop.furniture or {}) do
    if furniture.item=="crafting_table" then cell=furniture; break end
  end
  if not cell or workshop.observed then return nil end
  local key=cell.x..","..cell.y..","..cell.z
  local function edited()
    local edits=memory.get("building_edits") or {}
    return (edits.cells or {})[key] or ((edits.overflow or {}).workshop or 0)>0
  end
  local seen=inspectBlock(cell.x,cell.y,cell.z)
  if not seen or (seen.block~="air" and seen.block~="snow" and seen.block~="crafting_table") then return nil end
  if missingOnly and seen.block=="crafting_table" then return nil end
  if seen.block~="crafting_table" then
    if edited() or not crafting.prepareTable(supplies,followingPlan,requestId) then return nil end
    local entrance=workshop.entrance
    if entrance and not goTo(entrance.x+0.5,entrance.z+0.5,1.2) then return nil end
    if not goTo(cell.x+0.5,cell.z+0.5,1.8) then return nil end
    local site=Site.new()
    if not site:scan(cell.x-1,cell.y-1,cell.z-1,cell.x+1,cell.y+1,cell.z+1) then return nil end
    local slot=goalSkills.plainSlot("crafting_table")
    if not slot then return nil end
    local function verify(selected)
      local target=inspectBlock(cell.x,cell.y,cell.z)
      if not target or (target.block~="air" and target.block~="snow") then return false end
      local spare=storage.workshopAvailable("crafting_table")
      if not spare or spare<1 or edited() or me.slot~=selected then return false end
      for _,stack in ipairs(inventory) do
        if stack.slot==selected and stack.item=="crafting_table" then
          local meta=tools.carried(stack)
          return meta and meta.custom==false
        end
      end
      return false
    end
    local function held() return storage.workshopReserve("crafting_table") end
    if not placeOrdinaryAt(site,cell.x,cell.y,cell.z,"crafting_table",slot,held,{verify=verify}) then return nil end
    seen=inspectBlock(cell.x,cell.y,cell.z)
    if not seen or seen.block~="crafting_table" then return nil end
  end
  memory.set("crafting_table",{x=cell.x,y=cell.y,z=cell.z})
  jobs.checkpoint({phase="restored workshop crafting table"})
  return cell
end

-- Sustainable wood ----------------------------------------------------
-- Only rooted, natural-looking trees outside protected settlement buffers
-- are cut, and only while the bot carries the saplings to replant them.
-- Each chopped stump is replanted with a matching sapling through a
-- survival placement. A stump that could not be replanted stays owed; one
-- the world now occupies stays blocked until a same-species sapling is
-- observed at a safe replacement cell nearby. Debt is never waived.

forestry.maxRecords, forestry.replaceRadius = 32, 4
forestry.scavengeTicks, forestry.recentTicks = 600, 6000

forestry.sapling=nativeSaplingFor

local function carriedSaplings()
  return nativeCarriedSaplings(inventory)
end

local function protectedCell(x, z)
  return settlement.protected({x0 = x, x1 = x, z0 = z, z1 = z})
end

local function backoff(tries)
  return nativePlantingRetry(tick,tries or 0)
end

function forestry.records()
  return memory.get("planted_trees") or {}
end

-- Remember one stump as planted, owed, blocked or replaced, replacing any
-- older record for the same cell and keeping when it was felled. `extra`
-- adds fields such as the replacement cell `to`, `tries` and `retryAt`.
-- Never evict unpaid debt or this pass's replanting history.
function forestry.remember(cell, species, pass, state, reason, attempts, extra)
  local records = forestry.records()
  local edit=nativeEditPlantingHistory(records,cell,pass,forestry.maxRecords)
  assert(edit.accepted,"replant history is full; settle existing debt before cutting more trees")
  local kept={}
  for _,i in ipairs(edit.keep) do kept[#kept+1]=records[i] end
  local record = {x = cell.x, y = cell.y, z = cell.z, species = species,
    pass = pass, tick = tick, state = state, reason = reason, attempts = attempts, felled = edit.felled}
  for k, v in pairs(extra or {}) do record[k] = v end
  kept[#kept+1]=record
  memory.set("planted_trees",kept)
end

-- Payable saplings by item name. Blocked stumps waiting out a retry delay
-- are excluded; forestry.debt reports them.
function forestry.owed()
  return nativePlantingWork(forestry.records(),tick).saplings
end

-- Unpaid stumps: payable count, waiting count and the first waiting reason.
function forestry.debt()
  local work=nativePlantingWork(forestry.records(),tick)
  return #work.due,work.waiting,work.reason
end

-- Add `n` to this pass's sapling ledger field and its running total.
-- Fields: felled, gathered, planted, replaced.
function forestry.tally(pass, field, n)
  local ledger = memory.get("forestry_ledger") or {}
  pass = tostring(pass)
  local total=ledger.total or {}
  local patch=nativeForestryTally(pass,ledger.pass,ledger[field],total[field],n,tick)
  if not patch then return end
  if patch.restarted then ledger={pass=pass,total=total} end
  ledger.total=total
  ledger[field],total[field],ledger.at=patch.count,patch.total,patch.at
  memory.set("forestry_ledger", ledger)
end

-- Saplings an inspected tree's stump needs: dark oak replants its whole
-- 2x2, other species one corner.
forestry.need=nativePlantingNeed

-- Yielding: verify the log column at (x, y, z) is a rooted natural tree that
-- may be cut. Returns {x, y, z, species, cells, height} or nil and a reason.
function forestry.inspect(x, y, z, pass)
  local site = Site.new()
  if not site:scan(x - 3, y - 3, z - 3, x + 4, y + 12, z + 4) then return nil, "tree survey is unavailable" end
  local observed=nativeInspectRootedTree({x=x,y=y,z=z},site.bounds,site.cells,true)
  local tree=observed.tree
  if not tree then return nil,observed.problem end
  if not nativePlantingHistoryRoom(forestry.records(),tree.cells,pass,forestry.maxRecords) then
    return nil,"settle existing replant debt before cutting more trees"
  end
  for _, c in ipairs(tree.cells) do
    coroutine.yield()
    if protectedCell(c.x, c.z) then return nil, "tree is inside a protected building, road, farm or crop buffer" end
    if nativeSamePassGrowth(forestry.records(),c,tree.y,pass) then
      return nil, "tree grew from a sapling planted on this pass", true
    end
  end
  coroutine.yield()
  return tree
end

local function occupiedByPlayer(cell)
  for _, p in ipairs(players or {}) do
    if math.floor(p.x) == cell.x and math.floor(p.z) == cell.z and math.abs(p.y - cell.y) < 2 then return true end
  end
  return false
end

-- Yielding: plant one sapling at a cell. Returns ok, reason, whether a
-- failure is worth retrying at this cell, and whether a sapling was placed
-- now (false when the matching sapling was already there).
local function plantSapling(cell, species, pass)
  local sapling = forestry.sapling(species)
  if eyeDistance(cell.x + 0.5, cell.y + 0.5, cell.z + 0.5) > 20 and
      not goTo(cell.x + 0.5, cell.z + 0.5, 3, 600) then return false, "cannot reach the stump", true end
  local seen, reason = inspectBlock(cell.x, cell.y, cell.z)
  if not seen then return false, reason, true end
  if seen.block == sapling then return true, nil, false, false end
  if not replaceableSite(seen.block) then return false, "stump is occupied by " .. seen.block, false end
  local soil = inspectBlock(cell.x, cell.y - 1, cell.z)
  if not soil then return false, "cannot inspect the stump soil", true end
  if not nativeTreeRootSoil(soil.block) then return false, "stump soil cannot hold a sapling", false end
  if protectedCell(cell.x, cell.z) then return false, "stump is inside a protected buffer", false end
  if occupiedByPlayer(cell) then return false, "someone is standing on the stump", true end
  if (forestry.availableSaplings(sapling,pass) or 0)==0 then return false, "need an unreserved ordinary " .. sapling, true end
  local site = Site.new()
  if not site:scan(cell.x - 2, cell.y - 2, cell.z - 2, cell.x + 2, cell.y + 2, cell.z + 2) then
    return false, "cannot survey the stump", true
  end
  local placed = false
  for _, spot in ipairs(nativeSideAccessStances(site.cells,cell,me,"sapling")) do
    if goTo(spot.x + 0.5, spot.z + 0.5, 0.2, 300) then
      local options,reason=forestry.plantingOptions(sapling,pass)
      if not options then return false,reason,true end
      jobs.intent({kind = "plant sapling", x = cell.x, y = cell.y, z = cell.z})
      placed = placeAt(site, cell.x, cell.y, cell.z, "^" .. sapling .. "$", options)
      jobs.intent(nil)
      if placed then break end
    end
  end
  local actual = inspectBlock(cell.x, cell.y, cell.z)
  if not placed or not actual or actual.block ~= sapling then return false, "sapling placement was not confirmed", true end
  return true, nil, false, true
end

-- Yielding: replant a chopped tree's stump. Dark oak needs its full 2x2;
-- other species regrow from one corner. Safe stumps without a sapling
-- become owed; stumps the world occupies become blocked.
function forestry.replant(tree, pass)
  local cells = nativeReplantRoots(tree.species,tree.cells)
  local planted, reason = 0, nil
  for _, cell in ipairs(cells) do
    local ok, why, retry, fresh = plantSapling(cell, tree.species, pass)
    if ok then
      planted = planted + 1
      if fresh then forestry.tally(pass, "planted", 1) end
      forestry.remember(cell, tree.species, pass, "planted", nil, nil, {felled = tree.felled or tick})
      jobs.checkpoint({phase = "replanting a tree", x = cell.x, z = cell.z})
    else
      reason = why
      forestry.remember(cell, tree.species, pass, nativeUnsettledPlantingState(retry), why, nil, {felled = tree.felled or tick})
    end
  end
  return planted == #cells, reason
end

-- The tree being felled, persisted as `forestry_cut` before its first log
-- is broken: the inspected root, cells, height, species, pass, carried log
-- and sapling baselines and a phase ("cutting", then "replanting"). A reload
-- or interruption resumes this exact tree before any other is chosen.
function forestry.pendingCut()
  return memory.get("forestry_cut")
end

local function retainTreePickup(cut,reason)
  cut.phase,cut.pickupProblem="collecting",reason
  memory.set("forestry_cut",cut)
  return nativeTreePickupCount(cut.logs,countItem("_log$")),reason,true,false
end

-- Yielding: finish the recorded cut. Chops whatever remains of that trunk
-- and collects its drops, confirms its cells hold no logs, accounts the
-- felling once and replants through forestry.replant, whose failures become
-- debt. An untouched tree that could not be cut drops the receipt. Returns
-- logs gained since the cut began, the blocker or replant shortfall, whether
-- the cut is still pending and whether the tree was felled.
function forestry.finishCut()
  local cut = memory.get("forestry_cut")
  if not cut then return 0, nil, false, false end
  if cut.phase == "cutting" then
    local _,blocker,cleanup=chopTree(cut.x, cut.y, cut.z, cut)
    local observed=not cleanup and treeHarvest.trunkLogs(cut) or nil
    local resolution=nativeForestryCutResolution(cut,observed,blocker,cleanup)
    if resolution.action=="releaseUntouchedTree" then
      memory.set("forestry_cut", nil)
      return 0,resolution.problem,false,false
    end
    if resolution.action=="retainForestryCut" then
      return nativeTreePickupCount(cut.logs,countItem("_log$")),resolution.problem,true,false
    end
    forestry.tally(cut.pass, "felled", 1)
    forestry.tally(cut.pass, "gathered", carriedSaplings() - cut.saplings)
    cut.phase, cut.felled = "replanting", tick
    memory.set("forestry_cut", cut)
  end
  local item=cut.species.."_log"
  local source={x=cut.x+.5,z=cut.z+.5}
  local resumed=cut.phase=="collecting"
  local ok,reason=true,nil
  if resumed then
    if distanceTo(source.x,source.z)>3 and not goTo(source.x,source.z,2.5,600,nil,cut.y) then
      return retainTreePickup(cut,"I couldn't walk back to the fallen tree to collect its remaining logs")
    end
    local released,why=treeHarvest.companionCanopyPickup(cut)
    if not released then return retainTreePickup(cut,why) end
    collectDrops(6,140,{[item]=true},source)
  else
    ok,reason=forestry.replant(cut,cut.pass)
  end
  local carried=tools.observe() and crafting.plainCount(item)
  local pickup=nativeTreePickupState(item,cut,carried)
  if pickup=="treePickupUnknown" then
    local survey=inspectPickupDrops(6,{[item]=true},source)
    pickup=nativeTreePickupState(item,cut,carried,survey and survey.drops,survey and survey.complete)
  end
  if pickup=="treePickupWaiting" then
    return retainTreePickup(cut,"There are still loose logs near the fallen tree")
  elseif resumed and pickup=="treePickupUnknown" then
    return retainTreePickup(cut,"I couldn't check the remaining log pickup near the fallen tree")
  end
  memory.set("forestry_cut", nil)
  return nativeTreePickupCount(cut.logs,countItem("_log$")), (not ok) and reason or nil, false, true
end

-- Yielding: fell an inspected tree only while carrying every sapling its
-- stump needs, then replant it. Returns logs gained, the blocker, whether
-- the blocker is missing sapling supplies, whether the cut is still pending
-- and whether the tree was felled.
function forestry.fell(tree, pass, hand)
  local need, item = forestry.need(tree)
  local supplied=forestry.availableSaplings(item,pass) or 0
  local plan=nativePrepareForestryCut(tree,pass,item,need,supplied,countItem("_log$"),carriedSaplings(),hand)
  local cut=plan.cut
  if not cut then return 0,plan.problem,true,false,false end
  local expected=nativeOpeningTrunkCount(treeHarvest.trunkLogs(cut))
  if not expected then return 0, "the inspected trunk is unavailable or already gone", false, false, false end
  cut.trunkLogs = expected
  if tools.observe() then cut.pickupBefore=crafting.plainCount(tree.species.."_log") end
  memory.set("forestry_cut", cut)
  local gained, reason, pending, felled = forestry.finishCut()
  return gained, reason, false, pending, felled
end

-- Keep the selected tree and refresh it after a trip for its replant supply.
function forestry.supplyTree(tree,pass)
  local count,item=forestry.need(tree)
  local available=forestry.availableSaplings(item,pass)
  if available and available>=count then return tree end
  local from={x=me.x,y=me.y,z=me.z}
  local ok,why=forestry.fetchSaplings(item,count,pass)
  if distanceTo(from.x,from.z)>.35 or math.abs(me.y-from.y)>.2 then
    local returned,reason=goTo(from.x,from.z,.35,900,nil,from.y)
    if not returned then return nil,reason or "cannot return to the selected tree from the sapling chest",true end
  end
  if not ok or why then return nil,why end
  local refreshed,reason=forestry.inspect(tree.x,tree.y,tree.z,pass)
  if not refreshed then return nil,reason end
  if refreshed.species~=tree.species then return nil,"the selected tree changed during the sapling trip" end
  return refreshed
end

-- Yielding: turn this pass's missing saplings back into debt (another chop
-- can break a sapling in its line of sight).
function forestry.audit(pass)
  for _, r in ipairs(forestry.records()) do
    local at = r.state == "replaced" and r.to or r
    if r.pass == pass and (r.state == "planted" or r.state == "replaced") and
        eyeDistance(at.x + 0.5, at.y + 0.5, at.z + 0.5) <= 23 then
      local seen = inspectBlock(at.x, at.y, at.z)
      if seen and seen.block ~= forestry.sapling(r.species) and replaceableSite(seen.block) then
        if r.state == "planted" then forestry.remember(r, r.species, pass, "owed", "sapling disappeared")
        else
          forestry.remember(r, r.species, pass, "blocked", "replacement sapling disappeared", r.attempts,
            {cause = r.reason, to = r.to})
        end
      end
    end
  end
end

-- Yielding: the nearest safe cell within forestry.replaceRadius of a blocked
-- stump, or nil and why. Cells already recorded as stumps or replacements
-- are never reused.
local function replacementSite(r)
  local radius = forestry.replaceRadius
  local site = Site.new()
  if not site:scan(r.x - radius - 1, r.y - 3, r.z - radius - 1, r.x + radius + 1, r.y + 6, r.z + radius + 1) then
    return nil, "cannot survey around the blocked stump"
  end
  local candidates = nativePlantingSites(site.bounds,site.cells,r,radius,forestry.records(),math.floor(me.x),math.floor(me.z))
  for i, c in ipairs(candidates) do
    if not occupiedByPlayer(c) and not protectedCell(c.x,c.z) then return c end
    if i % 4 == 0 then coroutine.yield() end
  end
  return nil, "no safe replacement site within " .. radius .. " blocks"
end

-- Yielding: pay a stump the world now occupies by planting the same species
-- at a safe cell nearby. The chosen cell is persisted before placement, so a
-- resumed attempt inspects it instead of planting elsewhere. The record
-- keeps the original stump and becomes `replaced` only once a sapling is
-- observed at the replacement cell.
local function replaceStump(r, pass, blocked)
  local origin = {x = r.x, y = r.y, z = r.z}
  local tries = (r.tries or 0) + 1
  blocked = blocked or r.cause or r.reason or "stump is unavailable"
  local function wait(reason, to)
    forestry.remember(origin, r.species, r.pass, "blocked", reason, r.attempts,
      {cause = blocked, tries = tries, to = to, retryAt = backoff(tries)})
    return false, reason
  end
  if r.species == "dark_oak" then return wait(blocked .. "; dark oak only regrows from its own 2x2") end
  local to = r.to
  if not to then
    local why
    to, why = replacementSite(r)
    if not to then return wait(blocked .. "; " .. why) end
    forestry.remember(origin, r.species, r.pass, "blocked", blocked, r.attempts, {cause = blocked, tries = r.tries, to = to})
  end
  local ok, why, retry, fresh = plantSapling(to, r.species)
  if not ok then return wait(blocked .. "; replacement at " .. to.x .. " " .. to.y .. " " .. to.z .. ": " .. why, retry and to or nil) end
  if fresh then forestry.tally(pass, "planted", 1) end
  forestry.tally(pass, "replaced", 1)
  forestry.remember(origin, r.species, pass, "replaced", blocked, nil, {cause = blocked, to = to})
  log("replanted blocked stump " .. r.x .. " " .. r.y .. " " .. r.z .. " at " .. to.x .. " " .. to.y .. " " .. to.z)
  jobs.checkpoint({phase = "replacing a blocked stump", x = to.x, z = to.z})
  return true
end

-- Yielding: pay one unpaid stump, at its own cell or through a replacement.
local function payStump(r, pass)
  local why, retry
  if not r.to then
    local cell = {x = r.x, y = r.y, z = r.z}
    local ok, fresh
    ok, why, retry, fresh = plantSapling(cell, r.species)
    if ok then
      if fresh then forestry.tally(pass, "planted", 1) end
      forestry.remember(cell, r.species, pass, "planted")
      jobs.checkpoint({phase = "replanting a tree", x = cell.x, z = cell.z})
      return true
    end
    if retry then
      local attempts = math.min(65535, (r.attempts or 0) + 1)
      forestry.remember(cell, r.species, r.pass, r.state, why, attempts,
        {tries = r.tries, retryAt = backoff(attempts)})
      return false, why
    end
  end
  return replaceStump(r, pass, why)
end

-- Yielding: pay up to `limit` payable stumps with carried saplings. One
-- blocked stump does not stop the others. True when a stump was paid or
-- nothing failed.
function forestry.settle(pass, limit)
  local records = forestry.records()
  local due = {}
  for _, index in ipairs(nativePlantingWork(records,tick).due) do due[#due+1] = records[index] end
  local settled, attempted, reason = 0, 0, nil
  for _, r in ipairs(due) do
    if attempted >= (limit or 4) then break end
    local available=forestry.availableSaplings(forestry.sapling(r.species))
    local attempt=nativePlantingAttempt(available)
    if attempt=="plantingUnavailable" then
      reason="cannot verify ordinary saplings"
    elseif attempt=="plantingReady" then
      attempted = attempted + 1
      local ok, why = payStump(r, pass or r.pass)
      if ok then settled = settled + 1 else reason = why end
      jobs.checkpoint({phase = "settling owed saplings", settled = settled})
    end
  end
  return settled > 0 or reason == nil, reason, settled
end

-- Whether carried saplings fall short of payable debt or of `wanted`
-- ({item = count}).
function forestry.short(wanted)
  return nativeSaplingsShort(forestry.owed(),wanted,inventory)
end

-- Yielding: pick up natural sapling drops near up to three stumps felled
-- in the last forestry.recentTicks within 32 blocks. While saplings are
-- short, waits up to `wait` ticks in total for leaves to decay. Returns how
-- many saplings were gathered.
function forestry.scavenge(pass, wait, wanted)
  local sites=nativeRecentSaplingSites(forestry.records(),me,tick,forestry.recentTicks)
  local receipt=memory.get("forestry_scavenge")
  if not receipt or receipt.pass~=pass then receipt={pass=pass,last=carriedSaplings()}; memory.set("forestry_scavenge",receipt) end
  local gathered, last = 0, receipt.last
  local function recordPickup()
    local now=carriedSaplings()
    if now>last then
      gathered=gathered+now-last
      forestry.tally(pass,"gathered",now-last)
    end
    last=now; receipt.last=now; memory.set("forestry_scavenge",receipt)
  end
  recordPickup()
  local deadline = tick + (wait or 0)
  for _,s in ipairs(sites) do
    if nativeApproachSaplingSite(s,me,(wait or 0)>0,nativeSaplingDropNear(s,drops)~=nil) then
      goTo(s.x + 0.5, s.z + 0.5, 3, 300)
    end
    recordPickup()
    for _ = 1, 8 + math.floor((wait or 0) / 40) do
      local target = nativeSaplingDropNear(s,drops)
      if target then
        goTo(target.x, target.z, 0.75, 100)
        waitTicks(5)
      elseif tick < deadline and forestry.short(wanted) then
        waitTicks(40)
      else
        break
      end
      recordPickup()
      jobs.checkpoint({phase = "gathering saplings", gathered = gathered})
    end
  end
  memory.set("forestry_scavenge",nil)
  return gathered
end

function forestry.prepare(limit,pass)
  limit = limit or 12
  local stock,why=storage.loadedIngredients()
  if not stock then return 0,why end
  local wood=(memory.get("house") or {}).wood
  local recent = {}
  for _, r in ipairs(forestry.records()) do recent[forestry.sapling(r.species)] = true end
  local plan=nativePlantingStock(stock,forestry.owed(),wood and forestry.sapling(wood) or "",recent)
  local carried = 0
  for _,wanted in ipairs(plan) do
    local have=forestry.availableSaplings(wanted.item,pass)
    if have==nil then return carried,"cannot verify ordinary saplings" end
    local target=math.min(wanted.wanted,limit-carried,have+stock[wanted.item].count)
    if have<target then
      local ok,why=forestry.fetchSaplings(wanted.item,target,pass,stock)
      if not ok then return carried,why end
      have=forestry.availableSaplings(wanted.item,pass)
      if have==nil then return carried,"cannot verify withdrawn saplings" end
    end
    carried=carried+have
    if carried >= limit then break end
  end
  return carried
end

-- Managed building upkeep ---------------------------------------------
-- Completed bot buildings are compared with an observed baseline. The first
-- inspection records which blueprint cells, door halves and furniture are
-- actually present and repairs nothing. Later inspections repair only cells
-- that were observed present and are now missing, unless a human edit covers
-- the cell. Native code records human break/place events inside managed
-- footprints under `building_edits`; Lua reads that record and never evicts
-- it. Pre-existing openings, human changes, foreign blocks and the human's
-- house are left alone. Plans and entrances never change. Large unexplained
-- loss, or more human edits than the record can hold, leaves the building
-- awaiting human review while the other managed buildings stay maintained.

local function maintainedIds()
  return nativeMaintainedIds(settlement.get().buildings)
end
local MAX_BASELINE_FURNITURE = 64

local function maintenanceState()
  local state = memory.get("building_maintenance") or {}
  state.inspected, state.pending, state.review = state.inspected or {}, state.pending or {}, state.review or {}
  return state
end

local function maintainedEntry(id, entry)
  return nativeMaintainedBuilding(id,entry,memory.get("house")~=nil)
end

local function cellKey(cell)
  return cell.x .. "," .. cell.y .. "," .. cell.z
end

local planSignature=nativeMaintenanceSignature

-- Human edits recorded natively: cell key -> "building|action|actor index",
-- plus per-building overflow counts. Read-only from Lua except when a
-- building's current state is explicitly accepted.
local function humanEdits()
  local value = memory.get("building_edits") or {}
  return value.cells or {}, value.overflow or {}, value.actors or {}
end

local doorEdited = goalSkills.doorEdited

local function baselineFor(entry)
  local baseline = (memory.get("building_baseline") or {})[entry.id]
  if baseline and baseline.plan == planSignature(entry.plan) then return baseline end
  return nil, baseline ~= nil
end

-- A building's planned furniture and its recorded stations.
local function buildingFurniture(entry)
  local plan = entry.plan
  local furniture, known = {}, {}
  local function add(cell)
    local key = cellKey(cell)
    if not known[key] then furniture[#furniture + 1] = cell; known[key] = true end
  end
  for _, cell in ipairs(entry.furniture or {}) do add(cell) end
  for _, kind in ipairs({"crafting_table", "furnace"}) do
    local cell = memory.get(kind)
    if cell and cell.y == plan.floorY + 1 and inside(plan, cell.x, cell.z) then add({x = cell.x, y = cell.y, z = cell.z, item = kind}) end
  end
  return furniture
end

-- Classify the scanned building against its baseline and human edits.
-- `cells`, `door` and `furniture` are the repairs; the counts describe what
-- is preserved. Without a baseline nothing is repairable and `observed`
-- describes the baseline this observation would record.
local function observeBuilding(entry, site, baseline, edits)
  local furniture=buildingFurniture(entry)
  local report=nativeBuildingAssessment(entry.plan,site.cells,furniture,baseline,edits)
  report.site,report.furniture=site,{}
  for _,index in ipairs(report.fixtureIndices) do report.furniture[#report.furniture+1]=furniture[index] end
  return report
end

-- Merge an observation into the baseline. Cells and furniture confirmed
-- present without a human edit become known; known cells stay known.
local function saveBaseline(entry, report, baseline)
  local all = memory.get("building_baseline") or {}
  all[entry.id]=nativeMergeBuildingBaseline(planSignature(entry.plan),baseline,report,tick,MAX_BASELINE_FURNITURE)
  memory.set("building_baseline", all)
end

-- The reason a building must wait for human review, or nil.
local function reviewReason(entry, report, overflow)
  return nativeBuildingMaintenanceReview(report.total,#report.cells,report.door,overflow[entry.id] or 0)
end

local function setReview(id, reason)
  local state = maintenanceState()
  local previous = state.review[id]
  if reason and (not previous or previous.reason ~= reason) then
    log("maintenance: " .. id .. " needs review: " .. reason)
  elseif not reason and previous then
    log("maintenance: " .. id .. " no longer needs review")
  end
  state.review[id] = reason and {reason = reason, tick = previous and previous.reason == reason and previous.tick or tick} or nil
  memory.set("building_maintenance", state)
end

-- The managed building that needs attention next: one with recorded
-- repairs, else one whose last inspection is overdue. Nil when none.
-- A building awaiting review is only rechecked on the normal interval.
function settlement.maintenanceDue()
  return nativeBuildingMaintenanceDue(maintainedIds(),settlement.get().buildings,
    maintenanceState(),memory.get("house")~=nil,tick)
end

-- Yielding and read-only: scan a building and classify it against its
-- baseline and human edits. Returns the report, or nil and a reason.
function settlement.inspectBuilding(entry)
  local site = Site.new()
  if not scanSite(site, entry.plan) then return nil, "building survey is unavailable" end
  local edits = humanEdits()
  return observeBuilding(entry, site, baselineFor(entry), edits)
end

-- Yielding: record the observed baseline of one managed building without
-- repairing anything. Keeps an existing baseline unless `force`.
function settlement.captureBaseline(id, force)
  local entry = settlement.get().buildings[id]
  if not maintainedEntry(id, entry) then return false, "not a maintained building: " .. tostring(id) end
  local baseline = baselineFor(entry)
  if baseline and not force then return true end
  local site = Site.new()
  if not scanSite(site, entry.plan) then return false, "building survey is unavailable" end
  local edits = humanEdits()
  local report = observeBuilding(entry, site, nil, edits)
  local outsideBaseline=nativeBuildingMaintenanceReview(report.total,0,false,0)
  if outsideBaseline then return false,outsideBaseline end
  saveBaseline(entry, report, nil)
  log("maintenance: recorded the baseline of " .. entry.purpose .. ": " .. report.present .. " of " ..
    report.total .. " blueprint cells present, " .. report.openings .. " openings kept")
  return true
end

-- Yielding: accept a reviewed building as it stands now. Records a fresh
-- baseline, then forgets its human edit records and review blocker.
function settlement.acceptBuildingState(id)
  local ok, reason = settlement.captureBaseline(id, true)
  if not ok then return false, reason end
  local value = memory.get("building_edits")
  if value then
    for key, edit in pairs(value.cells or {}) do
      if edit:match("^([^|]*)") == id then value.cells[key] = nil end
    end
    if value.overflow then value.overflow[id] = nil end
    memory.set("building_edits", value)
  end
  setReview(id, nil)
  local state = maintenanceState()
  state.pending[id] = nil
  memory.set("building_maintenance", state)
  return true
end

-- Non-yielding summary of baselines, review blockers, pending repairs and
-- recorded human edits, per managed building.
function settlement.maintenanceStatus()
  local edits, overflow = humanEdits()
  return nativeBuildingMaintenanceStatus(maintainedIds(),settlement.get().buildings,maintenanceState(),
    memory.get("building_baseline") or {},edits,overflow,memory.get("house")~=nil)
end

-- Yielding and read-only for the world: inspect every managed building
-- without moving, crafting, repairing or recording a baseline. The bounded
-- report is returned and kept in `building_survey` memory.
function settlement.surveyBuildings()
  local buildings = {}
  for _, status in ipairs(settlement.maintenanceStatus()) do
    local entry = settlement.get().buildings[status.id]
    if status.maintained then
      local report, reason = settlement.inspectBuilding(entry)
      if report then
        local _, overflow = humanEdits()
        local facts=nativeBuildingInspectionSummary(report,report.furniture,overflow[entry.id] or 0)
        for field,value in pairs(facts) do status[field]=value end
      else status.error = reason end
    end
    buildings[#buildings + 1] = status
  end
  local survey = {tick = tick, buildings = buildings}
  memory.set("building_survey", survey)
  return survey
end

jobs.register("building_survey", function()
  return settlement.surveyBuildings() ~= nil
end)

local function leaveOtherBuilding(target)
  for id, building in pairs(settlement.get().buildings) do
    local p, e = building.footprint, building.entrance
    if id ~= target.id and p and e and me.x >= p.x0 and me.x < p.x1 + 1 and me.z >= p.z0 and me.z < p.z1 + 1 then
      local ix = e.x < p.x0 and p.x0 + 1 or e.x > p.x1 and p.x1 - 1 or e.x
      local iz = e.z < p.z0 and p.z0 + 1 or e.z > p.z1 and p.z1 - 1 or e.z
      return goTo(ix + 0.5, iz + 0.5, 0.3, 400) and goTo(e.x + 0.5, e.z + 0.5, 0.3, 600)
    end
  end
  return true
end

local function repairMaterials(plan, cells, door, furniture)
  local supplies=nativePlanBuildingRepairSupplies(plan,cells,door,furniture)
  local signs=nativeBuildingRepairLabelShortfall(supplies.need,countItem(supplies.labelPattern))
  if signs>0 then storage.fetch(nil,supplies.labelPattern,signs) end
  local work={}
  local recipe
  for _,action in ipairs(supplies.stock) do
    local supply,why=storage.rememberMaterials(work,action.field,action.item)
    if not supply then return nil,why end
    local receipt=nativeBuildingRepairStockReceipt(action,supplies.planks,supply,
      storage.acquireMaterials(supply,action.count,action.item))
    if receipt.problem then return nil,receipt.problem end
    local quote=receipt.recipe
    if quote then
      recipe,why=crafting.materialRecipe(quote.item,quote.ingredient,quote.count)
      if not recipe then return nil,why end
      findCraftingTable()
    end
  end
  local joinery=nativeBuildingRepairJoinery(supplies,furniture,recipe,
    countItem("^dirt$"),countItem("^chest$"),countItem("^crafting_table$"))
  if joinery.problem then return nil,joinery.problem end
  if joinery.timber then
    local supply,why=crafting.preparePlanks(work,joinery.timber,joinery.count)
    if not supply then return nil,why end
    if recipe then
      local made,why=crafting.makeMaterials(recipe,supply,joinery.keep)
      if not made then return nil,why end
      local owed=work.doorSupply
      local carried=tools.observe() and crafting.plainCount(recipe.item)
      local problem=nativeConfirmBuildingRepairDoor(owed,recipe.item,carried,
        storage.materialReserve(recipe.item,owed.spendWorking))
      if problem then return nil,problem end
    end
  end
  return work
end

local function dropOffCell(cell)
  local plan = memory.get("drop_off")
  return plan and cell.y == plan.y and cell.z == plan.z and (cell.x == plan.x or cell.x == plan.x2)
end

local function needsRepair(report)
  return #report.cells > 0 or report.door or #report.furniture > 0
end

local function recordMaintenanceProgress(id, summary)
  local state = maintenanceState()
  if summary then state.pending[id] = summary
  else state.pending[id], state.inspected[id] = nil, tick end
  memory.set("building_maintenance", state)
end

local function confirmInspection(id, entry, report, baseline)
  saveBaseline(entry, report, baseline)
  if report.foreign > 0 or report.openings > 0 or report.human > 0 or report.unclaimed > 0 then
    log("maintenance: " .. entry.purpose .. " keeps " .. report.foreign .. " player blocks, " .. report.openings ..
      " original openings, " .. report.human .. " human-edited cells and " .. report.unclaimed .. " empty furniture spots")
  end
  recordMaintenanceProgress(id)
  return true
end

local function inspectLoadedIntactBuilding(id, entry)
  local state = maintenanceState()
  if not maintainedEntry(id, entry) or not baselineFor(entry) or state.pending[id] or state.review[id] then return false end
  local report = settlement.inspectBuilding(entry)
  local baseline = baselineFor(entry)
  local _, overflow = humanEdits()
  if not report or not baseline or needsRepair(report) or reviewReason(entry, report, overflow) then return false end
  return confirmInspection(id, entry, report, baseline)
end

-- Yielding: inspect and repair one managed building. A routine intact survey
-- can also finish up to two already-due inspections from the same position.
function settlement.maintain(id)
  local routine = id == nil
  local state = maintenanceState()
  id = id or settlement.maintenanceDue()
  if not id then return true end
  local entry = settlement.get().buildings[id]
  if not maintainedEntry(id, entry) then
    state.pending[id] = nil
    memory.set("building_maintenance", state)
    return true
  end
  jobs.plan({maintenance = id})
  if inspectLoadedIntactBuilding(id, entry) then
    if routine then
      for _ = 1, 2 do
        local nextId = settlement.maintenanceDue()
        if not nextId then break end
        jobs.checkpoint({phase = "checking nearby building", building = nextId})
        if not inspectLoadedIntactBuilding(nextId, settlement.get().buildings[nextId]) then break end
      end
    end
    return true
  end
  local entrance = entry.entrance
  if not leaveOtherBuilding(entry) then return false, "cannot leave the current building" end
  if not inside(entry.plan, math.floor(me.x), math.floor(me.z)) and
      distanceTo(entrance.x + 0.5, entrance.z + 0.5) > 6 and
      not goTo(entrance.x + 0.5, entrance.z + 0.5, 2, 800) then
    return false, "cannot reach " .. entry.purpose
  end
  local baseline, stale = baselineFor(entry)
  if not baseline then
    if stale then log("maintenance: the plan of " .. entry.purpose .. " changed; recording a new baseline") end
    local ok, reason = settlement.captureBaseline(id, true)
    if not ok then
      setReview(id, reason)
      recordMaintenanceProgress(id)
      return true
    end
    recordMaintenanceProgress(id)
    return true
  end
  local report, reason = settlement.inspectBuilding(entry)
  if not report then return false, reason end
  local _, overflow = humanEdits()
  local blocker = reviewReason(entry, report, overflow)
  setReview(id, blocker)
  if blocker then
    recordMaintenanceProgress(id)
    return true
  end
  local plan = entry.plan
  local carriedPlanks = countItem("^" .. plan.planks .. "$")
  local materialCells=nativeBuildingRepairCells(report.cells)
  local materials
  materials, reason = repairMaterials(plan, materialCells, report.door, report.furniture)
  if not materials then return false, reason end
  if #report.cells > 0 or report.door then
    recordMaintenanceProgress(id, {cells = #report.cells, door = report.door, furniture = #report.furniture})
    local ok
    ok, reason = enterBuilding(entry)
    if not ok then return false, reason end
    status("repairing " .. entry.purpose)
    local site = report.site
    if not scanSite(site, plan) then return false, "building survey is unavailable" end
    -- Human edits can arrive while the bot gathers materials and walks in.
    local repair=nativeBuildingRepairTargets(materialCells,site.cells,humanEdits())
    if repair.problem~="" then return false,repair.problem end
    if #repair.cells > 0 and not buildBlueprint(site, repair.cells, houseSpots(site, plan), plan.floorY,materials.shellSupply) then
      return false, "cannot reach the missing building cells"
    end
    if report.door then
      local function eligible() return not doorEdited(plan, humanEdits()) end
      if eligible() then
        local options=storage.materialPlacement(materials.doorSupply)
        if not options then return false,"no ordinary door is available to rehang" end
        local ordinary=options.verify
        options.verify=function(slot) return eligible() and ordinary(slot) end
        if not placeDoor(site,plan,options) and eligible() then return false,"cannot rehang the building door" end
      end
    end
    jobs.checkpoint({phase = "repaired building shell", building = id})
  end
  for _, cell in ipairs(report.furniture) do
    local seen
    seen, reason = inspectBlock(cell.x, cell.y, cell.z)
    if not seen then return false, reason end
    local edits = humanEdits()
    if seen.block ~= cell.item and replaceableSite(seen.block) and not edits[cellKey(cell)] then
      recordMaintenanceProgress(id, {cells = 0, door = false, furniture = #report.furniture})
      local ok, preserved
      if cell.item == "chest" and dropOffCell(cell) then
        ok, reason = settlement.setupDropOff()
      else
        ok, reason = storage.fixtureMaterials(cell, plan, furnishMaterials)
        if ok then ok, reason = enterBuilding(entry) end
        if ok then
          local site = Site.new()
          if not scanSite(site, plan) then
            ok, reason = false, "cannot replace " .. cell.item .. " in " .. entry.purpose
          elseif humanEdits()[cellKey(cell)] then
            preserved = true
          elseif not storage.placeFixture(site, cell,storage.fixtureRepairKey(cell)) then
            ok, reason = false, "cannot replace " .. cell.item .. " in " .. entry.purpose
          end
        end
      end
      if not ok then return false, reason end
      if not preserved then
        seen, reason = inspectBlock(cell.x, cell.y, cell.z)
        if not seen or seen.block ~= cell.item then return false, reason or "replacement furniture was not confirmed" end
        if cell.item == "chest" then
          memory.set("storage_labeled", nil)
          if cell.category then
            cell.storageId=seen.storageId
            saveBuilding(entry)
            local labeled,why=labelStorage({wood=plan.planks:gsub("_planks$","")},cell)
            if not labeled then log("maintenance: chest is usable; its queued label waits: " .. tostring(why)) end
          end
        elseif cell.item == "furnace" then memory.set("furnace", {x = cell.x, y = cell.y, z = cell.z})
        elseif cell.item == "crafting_table" then memory.set("crafting_table", {x = cell.x, y = cell.y, z = cell.z}) end
      end
      jobs.checkpoint({phase = "replaced building furniture", building = id, item = cell.item})
    end
  end
  local spare = countItem("^" .. plan.planks .. "$") - carriedPlanks
  if spare > 0 then storage.put("wood", "^" .. plan.planks .. "$", spare) end
  report, reason = settlement.inspectBuilding(entry)
  if not report then return false, reason end
  if needsRepair(report) then
    recordMaintenanceProgress(id, {cells = #report.cells, door = report.door, furniture = #report.furniture})
    return true
  end
  return confirmInspection(id, entry, report, baseline)
end

goalSkills.geometry=nativeStructureGeometry

function goalSkills.plainSlot(item)
  local view,why=inspectInventory()
  if not view then return nil,why end
  return tools.plainSlot(view,item)
end

-- Persist the job using its original addressed event.
function goalSkills.bindRemoteRequest(batch,save,request,retain)
  local id=nativeBindAcceptedRequest(request,memory.get("request_sequence"),batch.event,me.name,false)
  memory.set("request_sequence",id)
  memory.set("requests",{request})
  batch.request=id
  if retain then batch.keepRequest=true end
  save(batch)
end

local function runRemoteRequest(step,batch,runRequest,loadRequest)
  while true do
    runRequest({id=batch.request})
    local request=assert(loadRequest(batch.request))
    local delay=nativeRemoteRetryWait(step,request,batch.deadline,tick)
    if not delay then
      local receipt=nativeRemoteRequestResult(step,request,nil,false)
      batch.keepRequest=not receipt.ok
      return receipt
    end
    waitTicks(delay)
  end
end

function goalSkills.remoteCraft(step,batch,runRequest,loadRequest,save)
  if not batch.request then
    local request=nativeRemoteCraftRequest(step)
    if not request then
      local receipt=nativeRemoteRequestResult(step,nil,nil,true)
      receipt.reason="the requested item or quantity could not be confirmed"
      return receipt
    end
    goalSkills.bindRemoteRequest(batch,save,request,true)
  end
  return runRemoteRequest(step,batch,runRequest,loadRequest)
end

function goalSkills.requestId(record)
  return nativeBoundJobRequestId(record,record and record.kind=="remote" and memory.get("__remote_batch"))
end

-- Reuse the ordinary mining job with the admitted site or bounded local discovery.
-- Only fresh collected drops verified in storage count toward the receipt.
function goalSkills.remoteMine(step,batch,runRequest,loadRequest,save)
  if not batch.request then
    local target,locationSource,why=goalSkills.remoteMiningTarget(batch.event,step)
    local request=not why and nativeRemoteMiningRequest(step,target~=nil,locationSource)
    if not request then
      local receipt=nativeRemoteRequestResult(step,nil,nil,true)
      receipt.reason=why or "mine takes a mined drop such as raw_iron, coal or diamond"
      return receipt
    end
    request.target=target or {x=me.x,y=me.y,z=me.z}
    goalSkills.bindRemoteRequest(batch,save,request,true)
  end
  return runRemoteRequest(step,batch,runRequest,loadRequest)
end

-- A remote structure uses the accepted geometry at its explicit origin and
-- the shared ordinary-material executor; it never moves to another site.
function goalSkills.remoteStructure(step,batch,runRequest,loadRequest,save)
  if not batch.request then
    local admitted=nativeRemoteStructureRequest(step)
    local request=admitted.request
    if not request then
      local receipt=nativeRemoteRequestResult(step,nil,nil,true)
      receipt.reason=admitted.reason
      return receipt
    end
    local target,reason
    if step.x then target={x=step.x,y=step.y,z=step.z} else target,reason=goalSkills.remoteBuildTarget(batch.event) end
    if not target then
      local receipt=nativeRemoteRequestResult(step,nil,nil,true)
      receipt.reason=reason
      return receipt
    end
    request.target=target
    goalSkills.bindRemoteRequest(batch,save,request,true)
  end
  return runRemoteRequest(step,batch,runRequest,loadRequest)
end
