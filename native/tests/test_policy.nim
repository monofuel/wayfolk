import std/[math, os, strutils], bridge, policy
from decide import Decision

var
  worldBuf = newSeq[byte](WorldBufferSize)
  actionBuf = newSeq[byte](ActionBufferSize)
  serverTick = 0'i64
let
  world = cast[Buffer](worldBuf[0].addr)
  actions = cast[Buffer](actionBuf[0].addr)
  dir = getTempDir() / "wayfolk_test_policy"

proc gridCell(dx, dy, dz: int): int =
  folkSlot(0) + FolkGrid +
    ((dx + GridWidth div 2) + (dz + GridDepth div 2) * GridWidth +
    (dy + 2) * GridWidth * GridDepth) * 4

proc setup(speakerX, speakerZ: float64, blocked = false) =
  world.write(HeaderFolkCount, 1'i32)
  world.write(HeaderPlayerCount, 1'i32)
  let f = folkSlot(0)
  world.write(f + FolkEntityId, 7'i32)
  world.write(f + FolkPosY, 64.0)
  world.write(f + FolkYaw, 12'f32)
  world.write(f + FolkOnGround, 1'u8)
  world.write(f + FolkHorizontalCollision, uint8(blocked))
  for dx in -4 .. 4:
    for dz in -4 .. 4:
      for dy in -2 .. -1:
        world.write(gridCell(dx, dy, dz), 1'i32)
  let p = playerSlot(0)
  world.write(p + PlayerEntityId, 42'i32)
  world.write(p + PlayerPosX, speakerX)
  world.write(p + PlayerPosY, 64.0)
  world.write(p + PlayerPosZ, speakerZ)

proc step(n = 1) =
  for _ in 0 ..< n:
    inc serverTick
    world.write(HeaderTick, serverTick)
    policy.tick(world, actions)

proc action[T](offset: int): T =
  actions.read[:T](actionSlot(0) + offset)

proc drainLogs(): string =
  while pendingLogs() > 0:
    result.add takeLog() & "\n"

proc writePolicy(code: string) =
  # Make sure the mtime moves even on coarse filesystems.
  sleep(1100)
  writeFile(dir / "policy.lua", code)
  step(20)

removeDir(dir)
policy.start(dir)
doAssert fileExists(dir / "skills.lua") and fileExists(dir / "policy.lua")
addFolk("Wayfarer", 7)
playerJoined(42, "monofuel")

# Nobody has spoken: no movement, facing unchanged.
setup(10, 0)
step()
doAssert action[float32](ActionForward) == 0
doAssert action[float32](ActionYaw) == 12

# "follow me" -> the policy asks for a decision; feed it the answer.
heard(42, "monofuel", "follow me")
step()
deliverDecision(Decision(folk: "Wayfarer", key: "intent", choice: "follow"))
step()
doAssert action[float32](ActionForward) == 1
doAssert action[uint8](ActionSprint) == 1
doAssert abs(action[float32](ActionYaw) - -90) < 0.01

# Close enough: stop, keep facing (+z is yaw 0).
setup(0, 2)
step()
doAssert action[float32](ActionForward) == 0
doAssert abs(action[float32](ActionYaw)) < 0.01

# Blocked under sprint distance: walk and jump.
setup(0, 5, blocked = true)
step()
doAssert action[float32](ActionForward) == 1
doAssert action[uint8](ActionJump) == 1
doAssert action[uint8](ActionSprint) == 0

# "stay": face them but don't walk, even when far.
heard(42, "monofuel", "wait here")
step()
deliverDecision(Decision(folk: "Wayfarer", key: "intent", choice: "stay"))
setup(10, 0)
step()
doAssert action[float32](ActionForward) == 0
doAssert abs(action[float32](ActionYaw) - -90) < 0.01

# A cliff ahead: no ground in the next column, so don't walk off it.
heard(42, "monofuel", "follow me")
step()
deliverDecision(Decision(folk: "Wayfarer", key: "intent", choice: "follow"))
setup(0, 10)
for dy in -2 .. -1:
  world.write(gridCell(0, dy, 1), 0'i32)
world.write(folkSlot(0) + FolkYaw, 0'f32)
step()
doAssert action[float32](ActionForward) == 0
discard drainLogs()

# The sandbox hides the host.
writePolicy("""
function update()
  if os or io or load or require or dofile or package or debug then move(1, 0) end
end
""")
setup(10, 0)
step()
doAssert action[float32](ActionForward) == 0
doAssert "reloaded" in drainLogs()

# blocks.at matches the grid layout in bridge.nim.
writePolicy("function update() if blocks.at(1, -1, 0) == 5 and blocks.at(5, 0, 0) == nil then move(1, 0) end end")
setup(10, 0)
world.write(gridCell(1, -1, 0), 5'i32)
step()
doAssert action[float32](ActionForward) == 1
discard drainLogs()

# A runaway loop is cut off, the folk idles, and the error is logged once.
writePolicy("function update() move(1, 0) while true do end end")
step(3)
doAssert action[float32](ActionForward) == 0
let runaway = drainLogs()
doAssert runaway.count("instruction budget") == 1, runaway

# A syntax error on reload keeps the previous policy running.
writePolicy("function update() move(1, 0) end")
discard drainLogs()
writePolicy("function update( this is not lua")
doAssert "policy.lua" in drainLogs()
step()
doAssert action[float32](ActionForward) == 1

# evalLua runs snippets against the latest snapshot; reloadLua reports errors.
setup(10, 0)
step()
doAssert evalLua("Wayfarer", "me.y") == "64.0", evalLua("Wayfarer", "me.y")
doAssert evalLua("Wayfarer", "local a = 2; return a * 21") == "42"
doAssert evalLua("Wayfarer", "while true do end").startsWith("error:")
doAssert evalLua("Nobody", "1").startsWith("error: no folk")
doAssert "policy.lua" in reloadLua()
writeFile(dir / "policy.lua", "function update() end")
doAssert reloadLua() == ""

policy.shutdown()
removeDir(dir)
echo "ok"
