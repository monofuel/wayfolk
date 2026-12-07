import std/[json, math, os, strutils], bridge, policy
import fixture_action

var
  worldBuf = newSeq[byte](WorldBufferSize)
  actionBuf = newSeq[byte](ActionBufferSize)
  serverTick = 0'i64
let
  world = cast[Buffer](worldBuf[0].addr)
  actions = cast[Buffer](actionBuf[0].addr)
  root = getTempDir() / "wayfolk_policy_regression"
  dir = root / "lua"

proc gridCell(dx, dy, dz: int): int =
  ## Locate a cell by its offset from the actor's feet in the bridge buffer.
  folkSlot(0) + FolkGrid +
    ((dx + GridWidth div 2) + (dz + GridDepth div 2) * GridWidth +
    (dy + 2) * GridWidth * GridDepth) * 4

proc setup(speakerX, speakerZ: float64, blocked = false) =
  ## Seed the fake actor and player snapshots consumed by the policy tick.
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
  ## Advance one deterministic tick using the fixture's current world snapshot.
  for _ in 0 ..< n:
    inc serverTick
    world.write(HeaderTick, serverTick)
    policy.tick(world, actions)

proc action[T](offset: int): T =
  ## Read one emitted action field from the fixture actor's shared buffer.
  actions.read[:T](actionSlot(0) + offset)

proc drainLogs(): string =
  ## Consume policy logs for exact fixture assertions.
  while pendingLogs() > 0:
    result.add takeLog() & "\n"

proc writePolicy(code: string) =
  ## Build the fixture's complete persisted Lua bundle before requesting reload.
  writeFile(dir / "policy.lua", code)
  var bundle = newJObject()
  for name in ["lib.lua", "skills.lua", "build.lua", "policy.lua"]:
    bundle[name] = %readFile(dir / name)
  try:
    prepareLua($bundle)
    while not stageLua(): discard
    requestCheckpoint()
    doAssert checkpointsReady()
    commitLua()
    log("reloaded")
  except CatchableError as e:
    log(e.msg)
    cancelLua()
    resumeReload()
  step(20)

proc flushWrites() =
  ## Apply queued native writes to the fixture directory before reading saved state.
  while pendingWrites() > 0:
    let write = parseJson(takeWrite())
    createDir(write["path"].getStr().parentDir)
    writeFile(write["path"].getStr(), write["contents"].getStr())

removeDir(root)
policy.start(dir)
setNames(0, "minecraft:air\nminecraft:stone")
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
deliverFixtureAction(FixtureAction(folk: "Wayfarer", key: "intent", choice: "follow"))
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
world.write(gridCell(0, 0, 1), 1'i32)
step()
doAssert action[float32](ActionForward) == 1
doAssert action[uint8](ActionJump) == 1
doAssert action[uint8](ActionSprint) == 0
world.write(gridCell(0, 0, 1), 0'i32)

# "stay": face them but don't walk, even when far.
heard(42, "monofuel", "wait here")
step()
deliverFixtureAction(FixtureAction(folk: "Wayfarer", key: "intent", choice: "stay"))
setup(10, 0)
step()
doAssert action[float32](ActionForward) == 0
doAssert abs(action[float32](ActionYaw) - -90) < 0.01

# A cliff ahead: no ground in the next column, so don't walk off it.
heard(42, "monofuel", "follow me")
step()
deliverFixtureAction(FixtureAction(folk: "Wayfarer", key: "intent", choice: "follow"))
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
doAssert evalLua("Wayfarer", "mineAt(math.floor(me.x), math.floor(me.y), math.floor(me.z), 20, 'snow')") == "true"
doAssert evalLua("Wayfarer", "while true do end").startsWith("error:")
doAssert evalLua("Nobody", "1").startsWith("error: no folk")
doAssert "coordinator" in reloadLua()
writeFile(dir / "policy.lua", "function update() end")
writePolicy("function update() end")

# A long task keeps a fresh budget every tick instead of running it down.
doAssert setPolicy("Wayfarer", """
started = false
function update()
  if not started then
    started = true
    task("long", function()
      for i = 1, 40 do
        for j = 1, 20000 do end
        coroutine.yield()
      end
      finished = true
    end)
  end
  tasks.step()
end
""") == ""
discard drainLogs()
step(45)
doAssert evalLua("Wayfarer", "tostring(finished)") == "true", drainLogs()

# Names, look target, inventory and drops reach Lua.
setNames(0, "minecraft:air\nminecraft:stone\nminecraft:oak_log\nminecraft:chest")
setNames(1, "minecraft:air\nminecraft:oak_log\nminecraft:stick")
setup(10, 0)
let f = folkSlot(0)
world.write(f + FolkLookHit, 1'u8)
world.write(f + FolkLookX, 3'i32)
world.write(f + FolkLookY, 65'i32)
world.write(f + FolkLookZ, -2'i32)
world.write(f + FolkLookBlock, 2'i32)
world.write(f + FolkInventory + 0 * 8, 1'i32)
world.write(f + FolkInventory + 0 * 8 + 4, 3'i32)
world.write(f + FolkInventory + 5 * 8, 2'i32)
world.write(f + FolkInventory + 5 * 8 + 4, 1'i32)
world.write(f + FolkDropCount, 1'i32)
world.write(f + FolkDrops + DropItem, 1'i32)
world.write(f + FolkDrops + DropCount, 2'i32)
step()
doAssert evalLua("Wayfarer", "me.look.block .. me.look.x") == "oak_log3"
doAssert evalLua("Wayfarer", "countItem('_log$')") == "3"
doAssert evalLua("Wayfarer", "inventory[2].slot .. inventory[2].item") == "5stick"
doAssert evalLua("Wayfarer", "drops[1].item .. drops[1].count") == "oak_log2"
doAssert evalLua("Wayfarer", "blockName(3) .. itemId('stick')") == "chest2"

# Hands: mine, select a slot, deposit by item name.
doAssert setPolicy("Wayfarer", "function update() mine() selectSlot(3) deposit('oak_log') end") == ""
step()
doAssert action[uint8](ActionMine) == 1
doAssert action[int8](ActionSelectSlot) == 3
doAssert action[uint8](ActionDeposit) == 1
doAssert action[int32](ActionDepositItem) == 1
doAssert setPolicy("Wayfarer", "function update() end") == ""
step()
doAssert action[uint8](ActionMine) == 0 and action[int8](ActionSelectSlot) == -1

# World queries: queued for Java, answered through on_query.
doAssert setPolicy("Wayfarer", "function update() end function on_query(id, r) memory.set('found', #r) end") == ""
let qid = evalLua("Wayfarer", "query.findBlocks('*_log', 99)")
doAssert pendingQueries() == 1
let q = takeQuery()
doAssert $q.id == qid and q.name == "*_log" and q.radius == 99 and q.folk == "Wayfarer"
queryResult(q.id, "Wayfarer", "1,64,2;3,65,4")
step()
doAssert evalLua("Wayfarer", "memory.get('found')") == "2"

# Memory persists to disk and survives a restart of the folk.
discard evalLua("Wayfarer", "memory.set('chest', {x = 1, y = 64, z = -3})")
policy.shutdown()
flushWrites()
doAssert fileExists(dir.parentDir / "memory" / "Wayfarer.json")
policy.start(dir)
addFolk("Wayfarer", 7)
step()
doAssert evalLua("Wayfarer", "memory.get('chest').z") == "-3"

# Restarting never overwrites an edited Lua file.
writeFile(dir / "policy.lua", "-- mine\nfunction update() end")
policy.start(dir)
doAssert readFile(dir / "policy.lua").startsWith("-- mine")

policy.shutdown()
removeDir(root)
echo "ok"
