## Keep a natural hand cut safe when a leaf drop fills the selected slot.
import std/os, bridge, policy

var worldBytes = newSeq[byte](WorldBufferSize)
var actionBytes = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](worldBytes[0].addr)
let actions = cast[Buffer](actionBytes[0].addr)
world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 64.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start(getEnv("WAYFOLK_HAND_TEST_SOURCE"))
addFolk("Probe", 7)
policy.tick(world, actions)

let observed = evalLua("Probe", """
  me.x,me.y,me.z,me.onGround=.5,64,.5,true
  inventory={{slot=0,item='oak_sapling',count=1}}
  inspectInventory=function() return {items=inventory} end
  selectSlot=function(slot) me.slot=slot end
  waitTicks=function() end
  local rayChecks,swings=0,0
  treeHarvest.cutRay=function()
    rayChecks=rayChecks+1
    if rayChecks==1 then inventory[2]={slot=1,item='stick',count=2} end
    return {x=2,y=64,z=0},{x=2.5,y=64.5,z=.5}
  end
  mineAt=function(x,y,z,_,_,_,_,guard)
    local allowed,why=guard(x,y,z)
    if not allowed then return false,why end
    assert(me.slot==2,'issued a swing with an occupied hand')
    swings=swings+1
    return true
  end
  local ok,why=treeHarvest.companionCut({species='oak',hand=true},{})
  if not ok then return why end
  assert(rayChecks==2 and swings==1 and inventory[2].count==2)
  for slot=2,8 do inventory[#inventory+1]={slot=slot,item='stick',count=1} end
  local blocked,reason=treeHarvest.companionCut({species='oak',hand=true},{})
  assert(not blocked and reason=='need an empty hotbar slot to cut this tree by hand' and swings==1)
  return 'true'
""")
doAssert observed == "true", observed
policy.shutdown()
echo "PASS companion hand cut rechecks the ray and an empty slot after a pickup"
