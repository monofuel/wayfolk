-- Thin Client Autopilot policy (~110 lines) sharing the exact same Nim `bot.*` engine.
-- Instant manual takeover (F8) pauses/stops the active Nim task immediately.

local active = false
local goalTurn = nil

local function current() return memory.get("autopilot") end
local function save(r) memory.set("autopilot", r) end

local function phase(r, state, detail)
  r.phase = state
  r.detail = detail
  save(r)
end

local PILOT_ACTIONS = {
  harvest_trees = "Harvest natural trees nearby. Set count to log count (default 4) and optional name to log species.",
  build_building = "Build a survival structure (house, crafting_building, or storage_building).",
  craft_item = "Craft the requested item(s) listed in items.",
  walk = "Walk to the pointed block."
}

local function submitGoal(r)
  local context = "Carried items: "
  for _, s in ipairs(inventory or {}) do
    context = context .. s.count .. " " .. s.item .. "; "
  end
  r.key = "agent:pilot:" .. r.id
  phase(r, "planning", "Interpreting your goal...")
  if type(decide) == "function" then
    if decide(r.key) then goalTurn = r.key end
  elseif pilotGoal(r.key, r.goal, context, PILOT_ACTIONS) then
    goalTurn = r.key
  else
    phase(r, "blocked", "Model queue could not accept this goal.")
  end
end

function autopilotControl(command, payload)
  if command == "remember" then
    local notes = memory.get("autopilot_notes") or {}
    if #payload == 0 or #payload > 300 or #notes >= 20 then
      return "Use up to 20 notes of 300 characters each."
    end
    notes[#notes + 1] = payload
    memory.set("autopilot_notes", notes)
    return "ok"
  elseif command == "forget" then
    local notes = memory.get("autopilot_notes") or {}
    local n = tonumber(payload)
    if n and n >= 1 and n <= #notes and n == math.floor(n) then
      table.remove(notes, n)
      memory.set("autopilot_notes", notes)
    end
    return "ok"
  elseif command == "edit" then
    local index, text = payload:match("^(%d+)\n(.+)$")
    local notes = memory.get("autopilot_notes") or {}
    index = tonumber(index)
    if not index or not notes[index] or #text > 300 then
      return "Select a note and enter up to 300 characters."
    end
    notes[index] = text
    memory.set("autopilot_notes", notes)
    return "ok"
  elseif command == "goal" then
    bot.stop()
    active = true
    local seq = (memory.get("autopilot_sequence") or 0) + 1
    memory.set("autopilot_sequence", seq)
    local r = {
      id = seq,
      goal = payload,
      phase = "planning",
      detail = "Starting goal...",
      pointed = me.look and { x = me.look.x, y = me.look.y, z = me.look.z, block = me.look.block } or nil
    }
    save(r)
    submitGoal(r)
    return "ok"
  elseif command == "pause" then
    active = false
    bot.stop()
    local r = current()
    if r and r.phase ~= "cancelled" and r.phase ~= "done" then
      phase(r, "paused", payload ~= "" and payload or "Paused.")
    end
    return "ok"
  elseif command == "cancel" then
    active = false
    goalTurn = nil
    bot.stop()
    local r = current()
    if r then phase(r, "cancelled", "Task cancelled.") end
    return "ok"
  elseif command == "resume" then
    local r = current()
    if not r or r.phase == "cancelled" or r.phase == "done" then
      return "No paused task to resume."
    end
    active = true
    submitGoal(r)
    return "ok"
  end
  return "Unknown command: " .. tostring(command)
end

function on_goal(key, choice, args)
  local r = current()
  if not active or not r or r.phase == "paused" or r.phase == "cancelled" then return end
  if goalTurn and key ~= goalTurn then return end
  goalTurn = nil
  args = args or {}
  if choice == "harvest_trees" or choice == "gather_wood" then
    bot.harvest_trees(args.count or 4, args.name or "", "")
    phase(r, "running", "Harvesting trees...")
  elseif choice == "build_building" or choice == "build_structure" then
    bot.build(args.building or args.name or "house")
    phase(r, "running", "Building...")
  elseif choice == "craft_item" or choice == "craft_items" then
    local item = (args.items and args.items[1] and args.items[1].item) or args.name or "crafting_table"
    local count = (args.items and args.items[1] and args.items[1].count) or args.count or 1
    bot.craft(item, count)
    phase(r, "running", "Crafting " .. item .. "...")
  elseif choice == "walk" and r.pointed then
    bot.goto_pos(r.pointed.x + 0.5, r.pointed.y + 1, r.pointed.z + 0.5, 1.5)
    phase(r, "running", "Walking...")
  else
    phase(r, "blocked", "Could not interpret that goal.")
  end
end

on_decision = on_goal

function on_task_done(kind, ok, message)
  local r = current()
  if not r or r.phase == "paused" or r.phase == "cancelled" then return end
  active = false
  phase(r, ok and "done" or "blocked", message or (ok and "Done." or "Blocked."))
end

function update()
  if not active then
    move(0, 0)
  end
end
