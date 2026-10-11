-- Skills shared by every policy. They read `me`, `players`, `blocks` and
-- `tick`, call the action functions, and keep no state of their own.

EYE_HEIGHT = 1.62

function distanceTo(x, z)
  local dx, dz = x - me.x, z - me.z
  return math.sqrt(dx * dx + dz * dz)
end

function findPlayer(id)
  for _, p in ipairs(players) do
    if p.id == id then return p end
  end
  return nil
end

function nearestPlayer()
  local best, bestDist = nil, math.huge
  for _, p in ipairs(players) do
    local d = distanceTo(p.x, p.z)
    if d < bestDist then best, bestDist = p, d end
  end
  return best, bestDist
end

function faceTowards(p)
  lookAt(p.x, p.y + EYE_HEIGHT, p.z)
end

-- True when the next block in the facing direction has no ground within two
-- blocks below, so walking on would mean a drop we can't see the bottom of.
function dropAhead()
  local yaw = math.rad(me.yaw)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  return not blocks.solid(dx, -1, dz) and not blocks.solid(dx, -2, dz)
end

-- Walks toward (x, z). Returns true once within stopDist.
function walkTo(x, z, stopDist)
  local dist = distanceTo(x, z)
  if dist <= (stopDist or 1) then return true end
  lookAt(x, me.y + EYE_HEIGHT, z)
  if dropAhead() then return false end
  move(1, 0)
  sprint(dist > 8)
  if me.blocked and me.onGround then jump() end
  return false
end

-- Keeps within dist blocks of a player and faces them. False if they are gone.
function follow(id, dist)
  local p = findPlayer(id)
  if not p then return false end
  walkTo(p.x, p.z, dist or 3)
  faceTowards(p)
  return true
end

function stay()
end

-- Glances somewhere new every few seconds.
function lookAround()
  if tick % 100 == 0 then
    look(me.yaw + math.random(-60, 60), math.random(-10, 10))
  end
end
