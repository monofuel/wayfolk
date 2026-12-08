-- Wayfolk reflexive Lua policy (~165 lines).
-- All heavy survival mechanics live in Nim (`bot.*`).
-- Edit this file live while Minecraft runs; it hot-reloads in under a second.

local ACTIONS = {
  harvest_trees = "Chop nearby natural trees (never player buildings), pick up logs/saplings, replant if carrying saplings, and drop logs in an ordinary nearby chest if one exists (no chest registration or permissions needed). Optional: count, name (log species), destination (chest label).",
  build_building = "Construct a survival building using real materials (pulling from ordinary chests, crafting, or harvesting trees if short). Set building to house, crafting_building, or storage_building. Optional x, y, z.",
  craft_item = "Craft requested Minecraft items (pulling ingredients from ordinary nearby chests and crafting planks/sticks/crafting table as needed, then bringing it to the player). Set items to [{item, count}].",
  smelt_item = "Smelt items in a nearby furnace (e.g. charcoal, iron_ingot, glass, cooked_beef), pulling materials/fuel from ordinary chests or harvesting trees for charcoal. Set items to [{item, count}] or name + count.",
  follow = "Follow the requesting player continuously until asked to stop.",
  come = "Walk over to the requesting player once and wait.",
  stay = "Stop the current task and wait where you are.",
  choose_name = "Pick a new Minecraft name for yourself (supply the new name in name).",
  set_name = "Change your Minecraft name to the exact name requested (supply it in name).",
  run_lua = "Run a short Lua snippet against the bot.* API for custom reflexive behavior or quick world actions. Put Lua in code.",
  set_lua_policy = "Replace this bot's reflexive policy.lua with new Lua defining update() and callbacks using bot.*. Put Lua in code."
}

local pending = memory.get("pending_chats") or {}
local survivalTick = -999
local lastSpeaker = nil
local actionInFlight = false
local deferredDone = nil

local function savePending()
  memory.set("pending_chats", pending)
end

local function speakTaskUpdate(message)
  if not message or message == "" then return end
  if lastSpeaker and lastSpeaker.name and lastSpeaker.name ~= "" then
    local name = me.displayName or me.name
    local hint = string.format(
      "You are %s chatting casually with %s in Minecraft. Rephrase the task update below as one short, natural, friendly sentence from a teammate (no raw item underscores or coordinates unless helpful).",
      name, lastSpeaker.name
    )
    reply(hint, "Task update to share with " .. lastSpeaker.name .. ": " .. message, true, false)
  else
    say(message)
  end
end

local function findPlayer(name)
  for _, p in ipairs(players or {}) do
    if p.name == name then return p end
  end
  return nil
end

function on_chat(senderId, sender, text, key, recipient, actor)
  local auth = ownership.authority()
  if auth == "none" then
    say("I'm assigned to " .. tostring(ownership.owner() or "someone else") .. " right now.")
    return
  end
  lastSpeaker = { id = senderId, name = sender, recipient = recipient or "", actor = actor or "" }
  local intentKey = "intent:" .. key
  local agentKey = "agent:" .. key
  local p = findPlayer(sender)
  local observed = p and { x = p.x, y = p.y, z = p.z } or nil
  pending[#pending + 1] = {
    key = intentKey,
    messageKey = key,
    senderId = senderId,
    sender = sender,
    text = text,
    recipient = recipient or "",
    actor = actor or "",
    observed = observed,
    at = tick
  }
  while #pending > 8 do table.remove(pending, 1) end
  savePending()

  local task = bot.task()
  local jobs = bot.jobs() or {}
  local jobSummary = ""
  if #jobs > 0 then
    local parts = {}
    for _, j in ipairs(jobs) do
      parts[#parts + 1] = string.format("%s (%d/%d collected at %d,%d,%d)",
        j.output or j.kind, j.collected or 0, j.loaded or 0, j.x or 0, j.y or 0, j.z or 0)
    end
    jobSummary = " Active background jobs: " .. table.concat(parts, "; ") .. "."
  end
  local hint = string.format(
    "You are %s talking to player %s. Your position is (%.1f, %.1f, %.1f). Current task: %s (%s).%s " ..
    "Ordinary Minecraft chests work without permissions. When you start a task, tell %s you are starting on it—do not say it is already finished.",
    me.displayName or me.name, sender, me.x or 0, me.y or 0, me.z or 0,
    task.kind or "none", task.status or "idle", jobSummary, sender
  )
  if not agentTurn(agentKey, intentKey, hint, ACTIONS) then
    reply(hint, text, true, false)
  end
end

function on_agent_action(turnKey, choice, args)
  args = args or {}
  local speakerName = lastSpeaker and lastSpeaker.name or ""
  if choice == "harvest_trees" then
    local count = args.count or (args.items and args.items[1] and args.items[1].count) or 8
    local species = (args.items and args.items[1] and args.items[1].item) or args.name or ""
    if species == "logs" or species == "wood" or species == "tree" or species == "trees" then
      species = ""
    end
    local chest = args.destination or ""
    bot.harvest_trees(count, species, chest)
    actionInFlight = true
    deferredDone = nil
    say("Heading out now to chop about " .. tostring(count) .. " logs.")
  elseif choice == "build_building" then
    local kind = args.building or args.name or "house"
    if args.x and args.y and args.z then
      bot.build(kind, args.x, args.y, args.z)
    else
      bot.build(kind)
    end
    actionInFlight = true
    deferredDone = nil
    say("Starting on the " .. kind:gsub("_", " ") .. " now.")
  elseif choice == "craft_item" then
    local entry = args.items and args.items[1]
    local item = (entry and entry.item) or args.name or ""
    local count = (entry and entry.count) or args.count or 1
    if item == "" then
      say("Which item do you want me to craft?")
    else
      bot.craft(item, count, speakerName)
      actionInFlight = true
      deferredDone = nil
      say("On it, going to craft " .. tostring(count) .. " " .. item:gsub("_", " ") .. " and bring it over.")
    end
  elseif choice == "smelt_item" then
    local entry = args.items and args.items[1]
    local item = (entry and entry.item) or args.name or "charcoal"
    local count = (entry and entry.count) or args.count or 8
    bot.smelt(item, count)
    actionInFlight = true
    deferredDone = nil
    say("On it, heading over to smelt " .. tostring(count) .. " " .. item:gsub("_", " ") .. ".")
  elseif choice == "follow" then
    local target = (args.name and args.name ~= "" and args.name) or speakerName
    if target ~= "" then
      bot.follow(target)
      say("Following you, " .. target .. ".")
    else
      say("I don't see who to follow.")
    end
  elseif choice == "come" then
    local target = (args.name and args.name ~= "" and args.name) or speakerName
    local p = findPlayer(target)
    if p then
      bot.goto_pos(p.x, p.y, p.z, 2.0)
      say("On my way.")
    else
      say("I can't see you nearby right now.")
    end
  elseif choice == "stay" then
    bot.stop()
    say("Okay, stopping here.")
  elseif choice == "choose_name" or choice == "set_name" then
    local newName = args.name or ""
    if newName ~= "" then
      query.chooseName(newName)
      say("I'll go by " .. newName .. " now.")
    else
      say("What name should I use?")
    end
  else
    say("I'm not sure how to do " .. tostring(choice) .. " yet.")
  end
end

function on_agent_reply(turnKey, replyObj)
  local intentKey = turnKey:gsub("^agent:", "intent:")
  for i = #pending, 1, -1 do
    if pending[i].key == intentKey then table.remove(pending, i) end
  end
  savePending()
  local earlyDone = deferredDone
  actionInFlight = false
  deferredDone = nil
  if earlyDone and earlyDone ~= "" then
    -- Task finished or hit a missing-material check before the start reply returned;
    -- share the real result naturally instead of a stale "on it" message.
    speakTaskUpdate(earlyDone)
  elseif replyObj and replyObj.text and replyObj.text ~= "" then
    say(replyObj.text)
  end
end

function on_task_done(kind, ok, message)
  if not message or message == "" then return end
  if actionInFlight then
    deferredDone = message
  else
    speakTaskUpdate(message)
  end
end

function on_damage(amount)
  -- Simple 20 Hz reflex: hop and back away slightly when hurt.
  if me.onGround then jump() end
  move(-0.8, 0)
end

function update()
  -- Periodic survival observation for health/food awareness.
  if tick - survivalTick >= 40 then
    survivalTick = tick
    query.survival()
  end
end
