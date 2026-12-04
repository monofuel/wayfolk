import
  std/[json, options, strutils],
  jsony,
  bridge, lua_bundle, policy

block startupHashes:
  let old = fromJson("""{"lib.lua":"old","skills.lua":42,"extra":{"owner":"server"}}""", DefaultLuaHashes)
  doAssert old.files[lfLib] == some("old") and old.files[lfSkills].isNone
  var current = old
  current.files[lfBuild] = some("new")
  let saved = parseJson(toJson(current))
  doAssert saved == %*{"lib.lua":"old","skills.lua":42,"build.lua":"new","extra":{"owner":"server"}}

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64
let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

const
  Library = staticRead("../lua/lib.lua")
  Skills = staticRead("../lua/skills.lua")
  Build = staticRead("../lua/build.lua")

proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)

proc bundle(code: string): string =
  ## Assemble the original library with the candidate policy for staged reload.
  $(%*{"lib.lua": Library, "skills.lua": Skills, "build.lua": Build, "policy.lua": code})

proc activate(code: string) =
  ## Stage the candidate only after checkpoint readiness and commit the swap.
  prepareLua(bundle(code))
  while not stageLua(): discard
  requestCheckpoint()
  step()
  doAssert checkpointsReady()
  commitLua()

world.write(HeaderFolkCount, 2'i32)
for i in 0 .. 1:
  world.write(folkSlot(i) + FolkEntityId, (7 + i).int32)
  world.write(folkSlot(i) + FolkPosY, 64.0)
  world.write(folkSlot(i) + FolkOnGround, 1'u8)

for invalid in [
    """{"lib.lua":"","skills.lua":"","build.lua":""}""",
    """{"lib.lua":"","skills.lua":"","build.lua":"","policy.lua":null}""",
    """{"lib.lua":"","skills.lua":"","build.lua":"","policy.lua":"","extra.lua":""}"""]:
  var refused = false
  try: prepareLua(invalid)
  except ValueError: refused = true
  doAssert refused

for cycle in 0 ..< 1000:
  policy.start("")
  addFolk("A", 7)
  addFolk("B", 8)
  activate("counter=0; function update() counter=counter+1 end")
  step()
  let before = evalLua("A", "counter")
  prepareLua(bundle("if me.name=='B' then error('B rejected') end; function update() end"))
  var rejected = false
  try:
    while not stageLua(): discard
  except ValueError:
    rejected = true
  doAssert rejected
  doAssert evalLua("A", "counter") == before
  step()
  doAssert parseInt(evalLua("A", "counter")) == parseInt(before) + 1
  doAssert evalLua("A", "setmetatable({}, {__tostring=function() error('fixture') end})").startsWith("error:")
  doAssert evalLua("A", "local t={}; t.self=t; memory.set('cycle',t)").startsWith("error:")
  activate("""
jobs.register('house', function(payload, progress)
  local n = progress.n or 0
  while n < 100 do
    n = n + 1
    jobs.checkpoint({phase='working', n=n})
    coroutine.yield()
  end
end)
function update()
  if not tasks.current() then jobs.start('house') end
  tasks.step()
end
""")
  step()
  requestCheckpoint()
  step()
  doAssert checkpointsReady()
  doAssert evalLua("A", "memory.get('__job').progress.n") == "2"
  let checkpoint = exportState()
  policy.shutdown()
  importState(checkpoint)
  while not restoreStep(): discard
  step()
  doAssert evalLua("A", "memory.get('__job').progress.n") == "3"
  policy.shutdown()
