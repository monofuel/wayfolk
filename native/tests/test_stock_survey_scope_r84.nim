## The ordinary planner reads current loaded inventories without taking an action.

import
  std/strutils,
  bridge, policy

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  tick: int64

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

proc advance() =
  ## Run the actual Lua policy with the fixture's current snapshot.
  inc tick
  world.write(HeaderTick, tick)
  policy.tick(world, actions)

proc eval(folk, code: string): string =
  ## Keep accidental native or Lua errors visible.
  result = policy.evalLua(folk, code)
  doAssert not result.startsWith("error:"), result

world.write(HeaderFolkCount, 2'i32)
for idx in 0..1:
  world.write(folkSlot(idx) + FolkEntityId, (idx + 7).int32)
  world.write(folkSlot(idx) + FolkPosY, 64.0)
  world.write(folkSlot(idx) + FolkOnGround, 1'u8)

policy.start("")
for idx, folk in ["Probe", "Other"]:
  policy.addFolk(folk, (idx + 7).int32)
advance()
while policy.pendingQueries() > 0: discard policy.takeQuery()

for folk in ["Probe", "Other"]:
  discard eval(folk, """
    tasks.cancel()
    update=function() tasks.step() end
    approachContainer=function() error('a loaded stock census tried to walk') end
    memory.set('requests',{{id=77,kind='mine_ore',status='parked',recipient='owner',yield={raw_iron=4}}})
    function readStock()
      task('loaded stock',function()
        local stock,why=storage.loadedIngredients()
        local logs=stock and stock.oak_log
        local sources={}
        for _,c in ipairs(logs and logs.chests or {}) do sources[#sources+1]=c.x..':'..c.count end
        memory.set('seen_stock',logs and logs.count..'|'..table.concat(sources,',') or why)
      end)
    end
    """)
  discard eval(folk, "readStock()")
advance()
var answered = 0
while policy.pendingQueries() > 0:
  let call = policy.takeQuery()
  doAssert call.kind == "craftIngredients", call.kind
  let reply = if call.folk == "Probe":
    """{"ok":true,"chests":[{"x":2,"y":64,"z":0,"items":{"oak_log":32}},{"x":38,"y":64,"z":0,"items":{"oak_log":32}}]}"""
  else:
    """{"ok":true,"chests":[{"x":4,"y":64,"z":0,"items":{"oak_log":3}}]}"""
  policy.queryResult(call.id, call.folk, reply)
  inc answered
doAssert answered == 2
advance()
doAssert eval("Probe", "memory.get('seen_stock')") == "64|2:32,38:32"
doAssert eval("Other", "memory.get('seen_stock')") == "3|4:3"

for reply, expected in [
  ("""{"ok":false,"error":"the loaded census is unavailable"}""", "the loaded census is unavailable"),
  ("""{"ok":true,"chests":[{"x":2,"y":64,"z":0,"items":{"oak_log":31}},{"x":38,"y":64,"z":0,"items":{"oak_log":32}},{"x":55,"y":64,"z":0,"items":{"oak_log":1}}]}""",
    "64|2:31,38:32,55:1")
].items:
  discard eval("Probe", "readStock()")
  advance()
  doAssert policy.pendingQueries() == 1
  let call = policy.takeQuery()
  doAssert call.kind == "craftIngredients" and call.folk == "Probe"
  policy.queryResult(call.id, call.folk, reply)
  advance()
  doAssert eval("Probe", "memory.get('seen_stock')") == expected

doAssert eval("Probe", """
  local pair={}
  local a,b={x=2,y=64,z=0},{x=3,y=64,z=0}
  assert(storage.firstStockRead(pair,'2,64,0',{chestPeer=b})==true)
  assert(storage.firstStockRead(pair,'3,64,0',{chestPeer=a})==false)
  local result,reason=storage.firstStockRead(pair,'3,64,0',{})
  local r=memory.get('requests')[1]
  return result==nil and reason=='the chest connection changed during the inventory check'
    and r.id==77 and r.status=='parked' and r.yield.raw_iron==4 and r.recipient=='owner'
    and memory.get('__transfer')==nil
  """) == "true"

policy.shutdown()
