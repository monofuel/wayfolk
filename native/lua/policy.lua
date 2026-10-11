-- Default folk policy: work out what the last speaker wants, then do it.
-- Edit this file while the game runs; it reloads within a second.

local INTENTS = {
  follow = "keep walking after the speaker wherever they go",
  come = "walk over to the speaker once, then wait there",
  stay = "stop and wait where you are",
  idle = "no request, just chatting",
}

local mode = "idle"
local speaker = nil
local spokeAt = -math.huge

function on_chat(senderId, senderName, text)
  speaker = senderId
  spokeAt = tick
  decide("intent", "Decide what the speaker is asking " .. me.name .. " to do.",
    INTENTS, "Chat: <" .. senderName .. "> " .. text)
end

function on_decision(key, choice)
  if key == "intent" and choice ~= "idle" then
    mode = choice
    log("intent: " .. choice)
  end
end

function update()
  local p = speaker and findPlayer(speaker)
  if mode == "follow" and p then
    follow(p.id, 3)
  elseif mode == "come" and p then
    if walkTo(p.x, p.z, 3) then mode = "idle" end
    faceTowards(p)
  elseif mode == "stay" then
    if p then faceTowards(p) end
  elseif p and tick - spokeAt < 20 * 60 then
    faceTowards(p)
  else
    lookAround()
  end
end
