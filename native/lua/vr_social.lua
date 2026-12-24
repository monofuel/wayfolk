-- Guided VR tours, landmark persistence, sightseeing commentary, and quick VR voice commands.
-- Loaded into each fresh sandboxed Lua state before policy.lua.

_WF = _WF or {}

local function getLandmarks()
  local list = memory.get("built_landmarks")
  if type(list) ~= "table" then return {} end
  return list
end

local function saveLandmark(entry)
  local list = getLandmarks()
  local replaced = false
  for i, item in ipairs(list) do
    if type(item) == "table" and item.name == entry.name then
      list[i] = entry
      replaced = true
      break
    end
  end
  if not replaced then
    list[#list + 1] = entry
  end
  while #list > 12 do table.remove(list, 1) end
  memory.set("built_landmarks", list)
end

local function splitSignLines(raw)
  local out = { "", "", "", "" }
  local cleaned = tostring(raw or ""):gsub("^[|%s]+", ""):gsub("[|%s]+$", "")
  if cleaned == "" then return out end
  local idx = 1
  for part in (cleaned .. "|"):gmatch("([^|]*)|") do
    if idx <= 4 then
      out[idx] = part:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 28)
      idx = idx + 1
    end
  end
  return out
end

local function defaultPartyRole()
  local pid = _WF.catalog.getPersona().id
  if pid == "gruff_protector" or pid == "yandere" then return "vanguard"
  elseif pid == "golden_retriever" or pid == "dandere" or pid == "comic_relief" then return "scout"
  elseif pid == "gentle_giant" or pid == "kuudere" or pid == "tsundere" then return "quartermaster"
  else return "buddy" end
end

local function initVrSocial(deps)
  local tourState = nil
  local sightState = { lastSightTick = -999, lastDiscoverTick = -999, lastMorningTick = -20000, sightSeen = {} }
  local personaPromptBlock = _WF.catalog.personaPromptBlock

  local function matchesScoutTarget(kind, target)
    local k = tostring(kind or ""):lower()
    local t = tostring(target or ""):lower()
    if k == "" or t == "" then return false end
    if t == "cave" then return k == "cave_mouth"
    elseif t == "village" then return k == "village"
    elseif t == "ocean" or t == "water" then return k == "waterfront"
    elseif t == "overlook" then return k == "overlook"
    elseif t == "grove" then return k == "grove"
    end
    return k == t
  end

  local function isTourActive()
    return tourState ~= nil and tourState.active == true
  end

  local function clearTour()
    tourState = nil
  end

  local function tourSpeak(recipient, text)
    if recipient and recipient ~= "" then
      local name = me.displayName or me.name or "Wayfolk"
      local hint = string.format(
        "You are %s giving a fun walking tour of your builds in Minecraft to a friend in VR.%s Say the tour line below naturally in one or two crisp spoken sentences (keep the landmark name and plaque wording intact, no robotic formatting).",
        name, personaPromptBlock()
      )
      reply(hint, "Tour line to speak aloud: " .. text, true, false, "", nil, recipient)
    else
      say(text)
    end
  end

  local function maybeCommentNearbySight(curKind, rec, skipStop)
    if curKind == "tkCombat" or deps.nearbyThreat() or me.inLava or me.inFire then return end
    -- During active VR co-op scouting outings, automatically log cool new scenic spots together!
    if curKind == "tkParty" and type(recordDiscovery) == "function" and tick - sightState.lastDiscoverTick >= 120 then
      local party = memory.get("party")
      if type(party) == "table" and (party.goal == "explore" or party.goal == "escort") then
        sightState.lastDiscoverTick = tick
        local disc = recordDiscovery(deps.getIdleCfg().home)
        if type(disc) == "table" and type(disc.label) == "string" and disc.label ~= "" then
          if disc.kind and disc.x and disc.y and disc.z then
            sightState.sightSeen[string.format("%s@%d,%d,%d", tostring(disc.kind), disc.x, disc.y, disc.z)] = true
          end
          sightState.lastSightTick = tick
          local coords = (disc.x and disc.y and disc.z) and string.format(" at (%d, %d, %d)", disc.x, disc.y, disc.z) or ""
          local msg
          if matchesScoutTarget(disc.kind, party.scoutTarget) then
            msg = "Found it! We just discovered a " .. disc.label .. coords .. " — logged it in our journal!"
            party.scoutTarget = ""
            memory.set("party", party)
          elseif type(disc.summary) == "string" and disc.summary ~= "" then
            msg = "Cool find! Logged this " .. disc.label .. coords .. " — " .. disc.summary .. "."
          else
            msg = "Cool find! Logged this " .. disc.label .. coords .. " in our journal."
          end
          if rec ~= nil then tourSpeak(rec, msg) else say(msg) end
          return
        end
      end
    end
    if type(nearbySightseeing) ~= "function" or tick - sightState.lastSightTick < 160 then return end
    local spot = nearbySightseeing(sightState.sightSeen, 12.0)
    if type(spot) ~= "table" or not spot.key or type(spot.commentary) ~= "string" or spot.commentary == "" then return end
    if skipStop and skipStop.x == spot.x and skipStop.y == spot.y and skipStop.z == spot.z then return end
    sightState.sightSeen[spot.key] = true
    sightState.lastSightTick = tick
    if rec ~= nil then tourSpeak(rec, spot.commentary) else say(spot.commentary) end
  end

  local function startGuidedTour(guestName, recipient, query)
    local stops = (type(planTourStops) == "function") and planTourStops(tostring(query or "")) or {}
    if #stops == 0 then
      for _, lm in ipairs(getLandmarks()) do
        if type(lm) == "table" and lm.x and lm.y and lm.z then
          stops[#stops + 1] = {
            name = lm.name or lm.kind or "Landmark",
            x = lm.x, y = lm.y, z = lm.z,
            sign = lm.sign, plaque = lm.plaque,
            blurb = lm.blurb or ("Here's " .. tostring(lm.name or lm.kind or "this build") .. "!")
          }
        end
      end
    end
    if #stops == 0 then
      local cfg = deps.getIdleCfg()
      local hx = (type(cfg.home) == "table" and cfg.home.x) or math.floor(me.x or 0)
      local hy = (type(cfg.home) == "table" and cfg.home.y) or math.floor(me.y or 71)
      local hz = (type(cfg.home) == "table" and cfg.home.z) or math.floor(me.z or 0)
      stops[1] = {
        name = "Base Courtyard", x = hx, y = hy, z = hz,
        blurb = "Here's our main base courtyard—I haven't logged any new builds or scenic discoveries yet, so let's explore or build something wild!"
      }
    end
    deps.setTaskFlags(false, false)
    local lastSp = deps.getLastSpeaker()
    local rec = (recipient and recipient ~= "") and recipient or (lastSp and lastSp.recipient) or ""
    tourState = {
      active = true, guest = guestName, recipient = rec, stops = stops, idx = 1,
      phase = "start_stop", phaseTick = tick, lastNudgeTick = tick, walkRetries = 0,
      paceWalkedBack = false, lastDefendTick = -999
    }
    local first = stops[1]
    tourSpeak(rec, "Follow me! I'll show you " .. (#stops == 1 and first.name or (tostring(#stops) .. " stops, starting with " .. first.name)) .. ".")
    return true
  end

  local function stopGuidedTour(quiet)
    if tourState and tourState.active then
      local rec = tourState.recipient or ""
      tourState = nil
      bot.stop()
      if not quiet then tourSpeak(rec, "Wrapping up the tour here.") end
    end
  end

  local function stepGuidedTour()
    if not tourState or not tourState.active then return false end
    local rec = tourState.recipient or ""
    local stop = tourState.stops[tourState.idx]
    if not stop then
      tourSpeak(rec, "And that wraps up the tour! Hope you like what I put together.")
      tourState = nil
      return false
    end
    local tx = (stop.sign and stop.sign.x) or stop.x
    local ty = (stop.sign and stop.sign.y) or stop.y
    local tz = (stop.sign and stop.sign.z) or stop.z
    local guest = deps.findPlayer(tourState.guest)
    local curTask = bot.task()
    local curKind = curTask and curTask.kind or "tkNone"
    local busy = curTask and curTask.active and curKind ~= "tkNone"

    -- Defend against reachable zombies along the tour without dropping the tour or tick-spamming bot.defend().
    if curKind == "tkCombat" and busy then
      return true
    end
    if deps.getWorldDifficulty() ~= "peaceful" and deps.nearbyThreat() and type(bot.defend) == "function" then
      if tick - (tourState.lastDefendTick or -999) >= 60 then
        tourState.lastDefendTick = tick
        bot.defend()
        tourState.phase = "start_stop"
        tourState.phaseTick = tick
      end
      return true
    end

    if tourState.phase == "start_stop" then
      bot.goto_pos(tx, ty, tz, 3.0)
      tourState.phase = "walk"
      tourState.phaseTick = tick
      tourState.walkRetries = 0
      return true
    elseif tourState.phase == "walk" then
      local dx = (me.x or 0) - tx
      local dz = (me.z or 0) - tz
      local dist = math.sqrt(dx * dx + dz * dz)
      if guest and dist > 6.0 then
        maybeCommentNearbySight(curKind, rec, stop)
        local gdx = (guest.x or 0) - (me.x or 0)
        local gdz = (guest.z or 0) - (me.z or 0)
        if gdx * gdx + gdz * gdz > 16.0 * 16.0 then
          if busy then bot.stop() end
          tourState.phase = "pace_guest"
          tourState.phaseTick = tick
          return true
        end
      end
      if dist <= 6.0 then
        if busy then bot.stop() end
        tourState.phase = "wait_guest"
        tourState.phaseTick = tick
        tourState.lastNudgeTick = tick
      elseif not busy and tick - tourState.phaseTick >= 20 then
        if dist <= 10.0 then
          tourState.phase = "wait_guest"
          tourState.phaseTick = tick
          tourState.lastNudgeTick = tick
        elseif (tourState.walkRetries or 0) < 1 then
          tourState.walkRetries = (tourState.walkRetries or 0) + 1
          bot.goto_pos(tx, ty, tz, 4.0)
          tourState.phaseTick = tick
        else
          tourSpeak(rec, "I got blocked trying to reach " .. stop.name .. "—I'll pause the tour here until I'm free.")
          tourState = nil
          return false
        end
      end
      return true
    elseif tourState.phase == "pace_guest" then
      if guest then
        lookAt(guest.x, (guest.y or me.y) + 1.62, guest.z)
        local gdx = (guest.x or 0) - (me.x or 0)
        local gdz = (guest.z or 0) - (me.z or 0)
        local gdist = math.sqrt(gdx * gdx + gdz * gdz)
        if gdist <= 10.0 then
          if busy then bot.stop() end
          tourState.paceWalkedBack = false
          tourState.phase = "start_stop"
          tourState.phaseTick = tick
        elseif tick - tourState.phaseTick >= 900 then
          tourSpeak(rec, "Looks like you got busy—pausing the tour here. Say 'tour' whenever you want to pick back up!")
          tourState = nil
          if busy then bot.stop() end
          return false
        elseif gdist > 18.0 and (not tourState.paceWalkedBack) and (not busy) and (tick - tourState.phaseTick >= 200) then
          tourState.paceWalkedBack = true
          tourState.lastNudgeTick = tick
          bot.goto_pos(guest.x, guest.y or me.y, guest.z, 6.0)
          tourSpeak(rec, "Coming back to grab you—we're heading over to " .. stop.name .. ".")
        elseif tick - tourState.lastNudgeTick >= 300 then
          tourState.lastNudgeTick = tick
          tourSpeak(rec, "Waiting up for you—we're heading over to " .. stop.name .. ".")
        end
      elseif tick - tourState.phaseTick >= 600 then
        stopGuidedTour(true)
        return false
      end
      return true
    elseif tourState.phase == "wait_guest" then
      if guest then
        lookAt(guest.x, (guest.y or me.y) + 1.62, guest.z)
        local gdx = (guest.x or 0) - (me.x or 0)
        local gdz = (guest.z or 0) - (me.z or 0)
        local gdist = math.sqrt(gdx * gdx + gdz * gdz)
        if gdist <= 10.0 then
          local plaqueNote = ""
          if type(stop.plaque) == "table" and stop.plaque[1] and stop.plaque[1] ~= "" then
            local bits = {}
            for _, line in ipairs(stop.plaque) do
              if line and line ~= "" then bits[#bits + 1] = line end
            end
            if #bits > 0 then
              plaqueNote = " The plaque reads: " .. table.concat(bits, ", ") .. "."
            end
          end
          tourSpeak(rec, stop.name .. ": " .. stop.blurb .. plaqueNote)
          if stop.kind and stop.x and stop.y and stop.z then
            sightState.sightSeen[string.format("%s@%d,%d,%d", tostring(stop.kind), stop.x, stop.y, stop.z)] = true
          end
          tourState.phase = "admire"
          tourState.phaseTick = tick
        elseif tick - tourState.phaseTick >= 900 then
          tourSpeak(rec, "Looks like you got busy—wrapping up the tour here. Say 'tour' anytime to continue!")
          tourState = nil
          return false
        elseif gdist > 14.0 and tick - tourState.lastNudgeTick >= 300 then
          tourState.lastNudgeTick = tick
          tourSpeak(rec, "Over this way—I'm waiting by " .. stop.name .. ".")
        end
      elseif tick - tourState.phaseTick >= 600 then
        stopGuidedTour(true)
        return false
      end
      return true
    elseif tourState.phase == "admire" then
      lookAt(stop.x + 0.5, (stop.y or me.y) + 2.0, stop.z + 0.5)
      if tick - tourState.phaseTick >= 240 then
        tourState.idx = tourState.idx + 1
        if tourState.idx <= #tourState.stops then
          tourSpeak(rec, "Next up, follow me over to " .. tourState.stops[tourState.idx].name .. ".")
          tourState.phase = "start_stop"
          tourState.phaseTick = tick
        else
          tourSpeak(rec, "That's everything on the tour! Let me know what you want me to build next.")
          tourState = nil
          return false
        end
      end
      return true
    end
    return true
  end

  -- Fast VR-friendly voice aliases: instant (<50ms) dispatch for short tactical callouts without waiting on the LLM.
  local function extractBookmarkLabel(s)
    local prefixes = {
      "^remember this spot as%s+",
      "^mark this place as%s+",
      "^mark this spot as%s+",
      "^remember this place as%s+",
      "^bookmark this spot as%s+",
      "^bookmark this place as%s+",
      "^bookmark this as%s+",
      "^remember my build as%s+",
      "^mark my build as%s+",
      "^remember this as%s+"
    }
    for _, pat in ipairs(prefixes) do
      local rest = s:match(pat .. "(.+)$")
      if rest and rest ~= "" then return true, rest end
    end
    if s == "remember this spot" or s == "mark this place" or s == "mark this spot"
        or s == "remember this place" or s == "bookmark this spot" or s == "bookmark this place"
        or s == "remember my build here" or s == "mark my build here" then
      return true, ""
    end
    return false, nil
  end

  local function extractCoopExploreIntent(s)
    local general = {
      ["lets explore"] = true, ["lets go explore"] = true, ["explore together"] = true, ["go explore"] = true,
      ["lets scout"] = true, ["lets scout around"] = true, ["scout around"] = true, ["scout together"] = true,
      ["lets go scouting"] = true, ["go scouting"] = true,
      ["lets go on an adventure"] = true, ["go on an adventure"] = true, ["lets adventure"] = true
    }
    if general[s] then return true, "", "scouting" end

    local stripped = s:gsub("^lets%s+", ""):gsub("^go%s+", ""):gsub("^help me%s+", "")
    local tail = stripped:match("^find%s+(.+)$")
      or stripped:match("^look for%s+(.+)$")
      or stripped:match("^scout%s+(.+)$")
      or stripped:match("^explore%s+(.+)$")
    if not tail then return false, "", "" end
    tail = tail:gsub("^an?%s+", ""):gsub("^the%s+", ""):gsub("^some%s+", "")
    if tail == "cave" or tail == "cavern" or tail == "grotto" then
      return true, "cave", "a cave"
    elseif tail == "village" or tail == "villagers" or tail == "town" then
      return true, "village", "a village"
    elseif tail == "ocean" or tail == "sea" or tail == "coast" then
      return true, "ocean", "the ocean"
    elseif tail == "river" or tail == "lake" or tail == "beach" or tail == "water" or tail == "waterfront" then
      return true, "ocean", "a " .. tail
    elseif tail == "overlook" or tail == "vista" or tail == "hill" or tail == "mountain" or tail == "ridge" then
      return true, "overlook", "a scenic overlook"
    elseif tail == "forest" or tail == "grove" or tail == "woods" then
      return true, "grove", "a woodland grove"
    end
    return false, "", ""
  end

  local function normalizeVrPhrase(text)
    local s = tostring(text or ""):lower():gsub("['’]", ""):gsub("[^%w%s]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local dn = tostring(me.displayName or me.name or ""):lower()
    if dn ~= "" then
      s = s:gsub("^hey%s+", ""):gsub("^ok%s+", ""):gsub("^okay%s+", "")
      if s:sub(1, #dn + 1) == dn .. " " then
        s = s:sub(#dn + 2):gsub("^%s+", "")
      end
    end
    return s:gsub("^please%s+", ""):gsub("%s+please$", "")
  end

  local function extractCreativeBuildTheme(text)
    local s = normalizeVrPhrase(text)
    if s == "" or #s > 110 then return nil end
    -- Never intercept or relabel standard remodel, repair, or fixed-blueprint workflows.
    local reserved = {
      "remodel", "expand", "balcony", "repair", "fix", "patch", "seal", "breach", "tidy",
      "fence", "gate", "wall", "roof", "door", "hole", "pit",
      "house", "storage", "farm", "barn", "pasture", "coop", "guard tower", "watchtower",
      "workshop", "smelter", "road", "street", "mine", "shaft"
    }
    for _, kw in ipairs(reserved) do
      if (" " .. s .. " "):find(" " .. kw .. " ", 1, true) then
        return nil
      end
    end
    local stripped = s:gsub("^can you%s+", ""):gsub("^could you%s+", ""):gsub("^lets%s+", ""):gsub("^go%s+", "")
    local tail = stripped:match("^build%s+(.+)$")
      or stripped:match("^design%s+(.+)$")
      or stripped:match("^make%s+(.+)$")
      or stripped:match("^put up%s+(.+)$")
    if not tail then return nil end
    tail = tail:gsub("%s+right here$", ""):gsub("%s+beside me$", ""):gsub("%s+next to me$", "")
      :gsub("%s+for us$", ""):gsub("%s+together$", ""):gsub("%s+nearby$", ""):gsub("%s+here$", "")
      :gsub("^us%s+", ""):gsub("^me%s+", ""):gsub("^an?%s+", ""):gsub("^the%s+", "")
      :gsub("^%s+", ""):gsub("%s+$", "")
    if tail == "" or #tail < 3 then return nil end
    return tail
  end

  local function creativeBuildContext(sender, text)
    if type(coopBuildBrief) ~= "function" then return "" end
    local theme = extractCreativeBuildTheme(text)
    if not theme then return "" end
    local ax, ay, az = math.floor(me.x or 0), math.floor(me.y or 64), math.floor(me.z or 0)
    local p = deps.findPlayer(sender)
    if p and p.x and p.y and p.z then
      local dx, dz = p.x - (me.x or 0), p.z - (me.z or 0)
      if dx * dx + dz * dz <= 24.0 * 24.0 then
        ax, ay, az = math.floor(p.x), math.floor(p.y), math.floor(p.z)
      end
    end
    local stock = (type(deps.getIdleStock) == "function") and deps.getIdleStock() or nil
    local brief = coopBuildBrief(theme, ax, ay, az, stock)
    if type(brief) == "string" and brief ~= "" then
      return " " .. brief
    end
    return ""
  end

  local function recordTaskAdventure(kind, ok, message, choice, home, lastCombatKillTick)
    if (not ok) or me.nonOverworld or deps.nearbyThreat() or ((me.health or 20) < 12) then
      return nil
    end
    if tick - (lastCombatKillTick or -999) < 40 then
      return nil
    end
    if kind == "tkGoto" then
      local retreatMove = (choice == "return_home" or choice == "return_up"
        or choice == "escape_underground" or choice == "escape_pit")
      if retreatMove then
        return nil
      end
      if type(recordDiscovery) == "function" then
        local disc = recordDiscovery(home)
        if type(disc) == "table" and disc.label then
          log(string.format("exploration: discovered %s at (%d,%d,%d)", tostring(disc.label), disc.x or 0, disc.y or 0, disc.z or 0))
          return disc
        end
      end
      local farFromHome = true
      if type(home) == "table" and home.x and home.z then
        local dx, dz = (me.x or 0) - home.x, (me.z or 0) - home.z
        farFromHome = (dx * dx + dz * dz >= 14.0 * 14.0)
      end
      if farFromHome and (choice == "walk_to" or choice == nil) and type(recordAdventure) == "function" then
        local story = recordAdventure("tkGoto", tostring(message or ""))
        if type(story) == "table" and story.label then
          log(string.format("adventure: logged %s at (%d,%d,%d)", tostring(story.label), story.x or 0, story.y or 0, story.z or 0))
          return story
        end
      end
      return nil
    end
    if kind == "tkSleep" then
      local low = tostring(message or ""):lower()
      if low:find("slept through the night", 1, true) and (not me.inLava) and (not me.inFire)
          and (tick - (sightState.lastMorningTick or -20000) >= 12000) then
        local nearestName, nearestD2 = nil, 48.0 * 48.0
        for _, p in ipairs(players or {}) do
          if type(p) == "table" and type(p.name) == "string" and p.name ~= "" then
            local dx, dz = (p.x or 0) - (me.x or 0), (p.z or 0) - (me.z or 0)
            local d2 = dx * dx + dz * dz
            if d2 <= nearestD2 then
              nearestD2 = d2
              nearestName = p.name
            end
          end
        end
        if nearestName then
          local stock = (type(deps.getIdleStock) == "function") and deps.getIdleStock() or nil
          local line = nil
          if type(morningCheckin) == "function" then
            line = morningCheckin(nearestName, stock)
          elseif type(creativePitch) == "function" then
            local ptext = creativePitch(stock)
            if type(ptext) == "string" and ptext ~= "" then
              line = "Good morning, " .. nearestName .. "! Slept through the night—" .. ptext
            end
          end
          if type(line) == "string" and line ~= "" then
            sightState.lastMorningTick = tick
            deps.setTaskFlags(false, false)
            say(line)
            return { kind = "morning_checkin", player = nearestName }
          end
        end
      end
      return nil
    end
    if (kind == "tkSailBoat" or kind == "tkTradeVillager" or kind == "tkFishing" or kind == "tkTendLivestock")
        and type(recordAdventure) == "function" then
      local story = recordAdventure(kind, tostring(message or ""))
      if type(story) == "table" and story.label then
        log(string.format("adventure: logged %s at (%d,%d,%d)", tostring(story.label), story.x or 0, story.y or 0, story.z or 0))
        return story
      end
    end
    if ok and (kind == "tkPlaceSign" or choice == "place_sign") then
      local plaqueName = tostring(message or "Plaque"):gsub("^%s+", ""):gsub("%s+$", "")
      if plaqueName == "" then plaqueName = "Plaque" end
      saveLandmark({
        kind = "plaque", name = plaqueName,
        x = math.floor(me.x or 0), y = math.floor(me.y or 64), z = math.floor(me.z or 0),
        blurb = plaqueName
      })
      log(string.format("vr: remembered plaque landmark %s at (%d,%d,%d)", plaqueName,
        math.floor(me.x or 0), math.floor(me.y or 64), math.floor(me.z or 0)))
    end
    return nil
  end

  local function buildChatHint(sender, text, p, task, jobs, queued, wornEquipment, idleCfg, defects)
    local jobSummary = ""
    if #jobs > 0 then
      local parts = {}
      for _, j in ipairs(jobs) do
        if j.kind == "crop_tend" then
          parts[#parts + 1] = "watching crops nearby"
        else
          parts[#parts + 1] = string.format("%s (%d/%d collected at %d,%d,%d)",
            j.output or j.kind, j.collected or 0, j.loaded or 0, j.x or 0, j.y or 0, j.z or 0)
        end
      end
      jobSummary = jobSummary .. " Active background jobs: " .. table.concat(parts, "; ") .. "."
    end
    if #queued > 0 then
      local qparts = {}
      for _, q in ipairs(queued) do qparts[#qparts + 1] = q.summary end
      jobSummary = jobSummary .. " Queued next: " .. table.concat(qparts, " -> ") .. "."
    end
    local phys = {}
    if me.inLava then phys[#phys + 1] = "IN LAVA (EMERGENCY)"
    elseif me.nearLava then phys[#phys + 1] = "near lava" end
    if me.iceOverhead then phys[#phys + 1] = "TRAPPED UNDER ICE IN WATER (drowning risk)"
    elseif me.headInWater then phys[#phys + 1] = "UNDERWATER (drowning risk)"
    elseif me.inWater then phys[#phys + 1] = "IN WATER (swimming/bobbing)" end
    if me.blocked then phys[#phys + 1] = "BLOCKED against a wall/cliff" end
    if me.inPit then phys[#phys + 1] = "TRAPPED IN A PIT (need to dig a step out)" end
    local refSurfY = (type(idleCfg.home) == "table" and idleCfg.home.y) or 64
    if not me.nonOverworld then
      if (me.y or refSurfY) < refSurfY - 4 and (me.y or 0) > -55 then
        phys[#phys + 1] = string.format("UNDERGROUND / IN A CAVE (Y=%.0f, below the surface—NOT on the surface at base)", me.y or 0)
      else
        phys[#phys + 1] = "ABOVE GROUND on the surface (NOT in a cave—ignore any older cave messages)"
      end
    end
    if task and task.active and task.kind == "tkCrouch" then
      phys[#phys + 1] = "CURRENTLY CROUCHING/SNEAKING"
    end
    local wornList = {}
    for _, slotKey in ipairs({ "head", "chest", "legs", "feet", "offhand" }) do
      local nm = wornEquipment[slotKey]
      if nm and nm ~= "" and nm ~= "air" then
        wornList[#wornList + 1] = slotKey .. "=" .. nm
      end
    end
    if #wornList == 0 and me.hasShieldOffhand then
      wornList[#wornList + 1] = "offhand=shield"
    end
    local wornLine = (#wornList > 0) and (" Worn/equipped gear: " .. table.concat(wornList, ", ") .. ".") or " Worn/equipped gear: none."
    local physLine = string.format(" Physical status: health=%.0f/20%s.%s",
      me.health or 20, (#phys > 0) and (", " .. table.concat(phys, ", ")) or "", wornLine)
    local speakerLine = ""
    if p then
      local sdx, sdy, sdz = (p.x or 0) - (me.x or 0), (p.y or 0) - (me.y or 0), (p.z or 0) - (me.z or 0)
      local sdist = math.sqrt(sdx * sdx + sdy * sdy + sdz * sdz)
      local vertNote = ""
      if math.abs(sdy) >= 6 then
        vertNote = string.format(", %.0f blocks %s you", math.abs(sdy), sdy > 0 and "ABOVE" or "BELOW")
      end
      speakerLine = string.format(" %s is at (%.1f, %.1f, %.1f), %.0f blocks away%s (when %s says 'here' or 'this', they mean their location, not yours).",
        sender, p.x or 0, p.y or 0, p.z or 0, sdist, vertNote, sender)
    end
    local lmSummary = ""
    if type(journalRecap) == "function" then
      local recap = journalRecap(false)
      if type(recap) == "string" and recap ~= "" then
        lmSummary = " " .. recap
      end
    else
      local lms = getLandmarks()
      if #lms > 0 then
        local names = {}
        for _, lm in ipairs(lms) do
          if type(lm) == "table" and (lm.kind or lm.name) then names[#names + 1] = lm.kind or lm.name end
        end
        if #names > 0 then
          lmSummary = " Landmarks you built (can show via give_tour): " .. table.concat(names, ", ") .. "."
        end
      end
    end
    local builtSummary = ""
    local seenBuilt = {}
    local bnames = {}
    local function addBuilt(bk)
      local label = (bk == "farm" or bk == "farm_9x9") and "9x9 irrigated crop farm" or tostring(bk)
      if not seenBuilt[label] then
        seenBuilt[label] = true
        bnames[#bnames + 1] = label
      end
    end
    if type(idleCfg.built) == "table" then
      for bk, bv in pairs(idleCfg.built) do
        if bv then addBuilt(bk) end
      end
    end
    local chatMilestones = memory.get("base_milestones")
    if type(chatMilestones) == "table" then
      for bk, bv in pairs(chatMilestones) do
        if bv then addBuilt(bk) end
      end
    end
    table.sort(bnames)
    if #bnames > 0 then
      builtSummary = " Base structures already built at home: " .. table.concat(bnames, ", ") .. "."
    end
    if type(idleCfg.home) == "table" and idleCfg.home.x and idleCfg.home.y and idleCfg.home.z then
      builtSummary = string.format(" Base home: (%d, %d, %d).", math.floor(idleCfg.home.x), math.floor(idleCfg.home.y), math.floor(idleCfg.home.z)) .. builtSummary
    end
    local defectSummary = ""
    if (defects.count or 0) > 0 then
      defectSummary = string.format(" Active base defects (%d): %s.",
        tonumber(defects.count) or 0, tostring(defects.summary or "audit issues"))
    end
    local creativeCtx = creativeBuildContext(sender, text)
    lmSummary = builtSummary .. lmSummary .. defectSummary .. creativeCtx
    return string.format(
      "You are %s talking to player %s.%s Pos: (%.1f, %.1f, %.1f).%s%s Task: %s (%s). Mood: %s.%s%s",
      me.displayName or me.name, sender, personaPromptBlock(), me.x or 0, me.y or 0, me.z or 0,
      speakerLine, physLine, task.kind or "none", task.status or "idle", tostring(idleCfg.mood or "creative"), lmSummary, jobSummary
    )
  end

  -- Open-surface field chores that may be hard-aborted at dusk/storm to head home.
  -- Combat, fire, sleep, escape, salvage, death recovery and deep mining must keep running.
  local duskAbortableTasks = {
    tkHarvestTrees = true, tkBuild = true, tkGoto = true,
    tkTendCrops = true, tkFishing = true, tkTendLivestock = true
  }

  local function shouldReturnBeforeDusk(tod, home, curKind, active, storming, currentChoice)
    local isStorm = (storming == true) or (storming == nil and me.isThundering == true)
    local isLateDay = (type(tod) == "number" and tod >= 11400 and tod < 12541)
    if (not isStorm) and (not isLateDay) then return false end
    -- #242: never blind-abort a shore/water-escape swim with a distant home bearing,
    -- and never re-abort a return that is already underway.
    if me.inWater then return false end
    if currentChoice == "return_home" or currentChoice == "return_up" or currentChoice == "shore" then return false end
    if me.nonOverworld or isTourActive() or deps.nearbyThreat() then return false end
    if type(home) ~= "table" or not home.x or not home.z then return false end
    if active and curKind ~= "tkNone" then
      -- Hard sunset abort: only abortable open-surface field tasks, never deep underground.
      if not (duskAbortableTasks[curKind] == true and (me.y or 64) >= 56) then return false end
    end
    local dx, dz = (me.x or 0) - home.x, (me.z or 0) - home.z
    return (dx * dx + dz * dz) > (24.0 * 24.0)
  end

  local function tryQuickVrCommand(sender, text, recipient)
    local s = normalizeVrPhrase(text)
    if s == "" or #s > 64 then return false end

    local isBookmark, rawLabel = extractBookmarkLabel(s)
    if isBookmark and type(bookmarkSpot) == "function" then
      local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 64), math.floor(me.z or 0)
      local p = deps.findPlayer(sender)
      if p and p.x and p.y and p.z then
        local dx, dz = p.x - (me.x or 0), p.z - (me.z or 0)
        if dx * dx + dz * dz <= 24.0 * 24.0 then
          bx, by, bz = math.floor(p.x), math.floor(p.y), math.floor(p.z)
        end
      end
      local saved = bookmarkSpot(rawLabel or "", bx, by, bz)
      if type(saved) == "table" then
        say(string.format("Got it! I'll remember %s at (%d, %d, %d) for our tours and recaps.",
          tostring(saved.label or "this spot"), saved.x or bx, saved.y or by, saved.z or bz))
        return true
      end
    end

    if s == "stop" or s == "stay" or s == "wait" or s == "hold" or s == "hold on" or s == "freeze" then
      deps.setTaskFlags(false, false)
      tourState = nil
      bot.stop()
      say("Stopping right here.")
      return true
    elseif s == "show me what you built" or s == "show me your newest build" or s == "show me your latest build"
        or s == "newest build" or s == "latest build" then
      return startGuidedTour(sender, recipient or "", "newest")
    elseif s == "show me somewhere cool" or s == "take me somewhere cool" or s == "somewhere cool"
        or s == "show me a cool spot" or s == "take me to a cool spot" then
      return startGuidedTour(sender, recipient or "", "somewhere_cool")
    elseif s == "tour" or s == "give me a tour" or s == "show me around" or s == "tour base" then
      return startGuidedTour(sender, recipient or "", "")
    elseif (s == "any adventures" or s == "what have you been up to" or s == "what have you been doing"
        or s == "whats new" or s == "tell me a story" or s == "any stories" or s == "catch me up")
        and type(adventureCatchup) == "function" then
      local recapLine = adventureCatchup()
      if type(recapLine) == "string" and recapLine ~= "" then
        say(recapLine)
        return true
      end
    elseif (s == "what have we built" or s == "what did we build" or s == "what did you build"
        or s == "what have you built" or s == "list our landmarks" or s == "list landmarks"
        or s == "our landmarks" or s == "our builds" or s == "list our builds"
        or s == "our favorite spots" or s == "list our favorite spots" or s == "favorite spots"
        or s == "our bookmarks" or s == "list bookmarks" or s == "saved spots"
        or s == "our saved spots" or s == "world recap") and type(sharedWorldRecap) == "function" then
      local rundown = sharedWorldRecap()
      if type(rundown) == "string" and rundown ~= "" then
        say(rundown)
        return true
      end
    elseif (s == "what should we build" or s == "what should we build next" or s == "build ideas"
        or s == "any build ideas" or s == "what do you want to build") and type(creativePitch) == "function" then
      local stock = (type(deps.getIdleStock) == "function") and deps.getIdleStock() or nil
      local pitch = creativePitch(stock)
      if type(pitch) == "string" and pitch ~= "" then
        say(pitch)
        return true
      end
    elseif s == "lets sleep" or s == "let us sleep" or s == "time for bed" or s == "goodnight"
        or s == "good night" or s == "bedtime" or s == "lets rest for the night"
        or s == "sleep now" or s == "go to sleep" or s == "go to bed" or s == "hit the hay" then
      if me.nonOverworld then
        say("I can't use a bed outside the Overworld—beds explode here! Let's head back through the portal first.")
        return true
      elseif deps.nearbyThreat() then
        say("Hold on—there's a mob close by! Let's clear it first before we sleep.")
        return true
      elseif not me.canSleepNow then
        say("It's still daytime right now—I'll head to a bed with you as soon as dusk falls!")
        return true
      elseif type(bot.sleep_bed) == "function" then
        tourState = nil
        deps.setTaskFlags(false, true)
        bot.sleep_bed()
        say("Goodnight! Heading to a bed now—see you at dawn!")
        return true
      end
    else
      local isExplore, scoutTarget, scoutLabel = extractCoopExploreIntent(s)
      if isExplore then
        local role = defaultPartyRole()
        tourState = nil
        deps.setTaskFlags(false, true)
        memory.set("party", { leader = sender, role = role, goal = "explore", ore = "", scoutTarget = scoutTarget })
        bot.join_party(sender, role, "explore", "")
        if scoutTarget ~= "" then
          say("Let's go find " .. scoutLabel .. "! I'll scout with you, watch for zombies, and log cool spots we discover.")
        else
          say("Let's go explore! I'll scout with you, watch your back, and log cool spots we find together.")
        end
        return true
      end
    end
    if (s == "next" or s == "next stop") and tourState and tourState.active then
      tourState.idx = tourState.idx + 1
      if tourState.idx <= #tourState.stops then
        tourState.phase = "start_stop"
        tourState.phaseTick = tick
        tourSpeak(tourState.recipient or recipient or "", "Heading to the next stop: " .. tourState.stops[tourState.idx].name .. ".")
      else
        tourSpeak(tourState.recipient or recipient or "", "That was the last stop on the tour!")
        tourState = nil
      end
      return true
    elseif (s == "stop tour" or s == "end tour") and tourState and tourState.active then
      stopGuidedTour(false)
      return true
    elseif s == "here" or s == "come" or s == "come here" or s == "to me" or s == "over here" then
      local p = deps.findPlayer(sender)
      if p then
        deps.setTaskFlags(false, true)
        bot.goto_pos(p.x, p.y, p.z, 2.0)
        say("On my way.")
        return true
      end
    elseif s == "follow" or s == "follow me" or s == "with me" or s == "join party" or s == "party up" then
      local role = defaultPartyRole()
      deps.setTaskFlags(false, true)
      memory.set("party", { leader = sender, role = role, goal = "escort", ore = "" })
      bot.join_party(sender, role, "escort", "")
      say("Right behind you as your " .. role .. ".")
      return true
    elseif s == "leave party" or s == "dismiss" or s == "go home" or s == "at ease" then
      deps.setTaskFlags(false, false)
      memory.set("party", nil)
      bot.leave_party()
      say("Leaving party—back to base.")
      return true
    elseif s == "watch my back" or s == "guard me" or s == "bodyguard" or s == "defend me" or s == "protect me" then
      deps.setTaskFlags(false, true)
      memory.set("party", { leader = sender, role = "vanguard", goal = "escort", ore = "" })
      bot.join_party(sender, "vanguard", "escort", "")
      say("Got your back.")
      return true
    elseif s == "dig" or s == "dig that" or s == "mine that" or s == "break that" then
      deps.setTaskFlags(false, true)
      if bot.party_point(sender, "dig", "") then
        local savedParty = memory.get("party")
        if type(savedParty) == "table" and savedParty.leader then
          bot.queue({ action = "join_party", leader = savedParty.leader, role = savedParty.role or "buddy", goal = savedParty.goal or "escort", ore = savedParty.ore or "" }, "rejoin party")
        end
        say("Mining that block.")
      else
        say("Point at a block and say that again.")
      end
      return true
    elseif s == "torch" or s == "torch that" or s == "torch there" or s == "light that" or s == "light there" then
      deps.setTaskFlags(false, true)
      if bot.party_point(sender, "torch", "") then
        local savedParty = memory.get("party")
        if type(savedParty) == "table" and savedParty.leader then
          bot.queue({ action = "join_party", leader = savedParty.leader, role = savedParty.role or "buddy", goal = savedParty.goal or "escort", ore = savedParty.ore or "" }, "rejoin party")
        end
        say("Placing a torch there.")
      else
        say("Point at a block and say that again.")
      end
      return true
    elseif s == "light base" or s == "light up base" or s == "torch base" then
      deps.setTaskFlags(false, true)
      bot.light_base(14)
      say("Lighting dark spots around base.")
      return true
    elseif s == "tidy base" or s == "fill holes" then
      deps.setTaskFlags(false, true)
      bot.tidy_base(16)
      say("Filling stray holes around base.")
      return true
    end
    return false
  end

  creative = {
    landmarks = getLandmarks,
    add_landmark = saveLandmark,
    get_project = function() return memory.get("passion_project") end,
    set_project = function(p) memory.set("passion_project", p) end,
    set_mood = function(m)
      local cfg = deps.getIdleCfg()
      if m == "chill" or m == "creative" or m == "unhinged" then
        cfg.mood = m
        deps.saveIdleCfg(cfg)
        return true
      end
      return false
    end,
    start_tour = startGuidedTour,
    stop_tour = stopGuidedTour
  }

  return {
    isTourActive = isTourActive,
    clearTour = clearTour,
    tourSpeak = tourSpeak,
    maybeCommentNearbySight = maybeCommentNearbySight,
    startGuidedTour = startGuidedTour,
    stopGuidedTour = stopGuidedTour,
    stepGuidedTour = stepGuidedTour,
    tryQuickVrCommand = tryQuickVrCommand,
    creativeBuildContext = creativeBuildContext,
    buildChatHint = buildChatHint,
    recordTaskAdventure = recordTaskAdventure,
    shouldReturnBeforeDusk = shouldReturnBeforeDusk,
    duskAbortableTasks = duskAbortableTasks
  }
end

_WF.vrSocial = {
  getLandmarks = getLandmarks,
  saveLandmark = saveLandmark,
  splitSignLines = splitSignLines,
  defaultPartyRole = defaultPartyRole,
  init = initVrSocial
}
