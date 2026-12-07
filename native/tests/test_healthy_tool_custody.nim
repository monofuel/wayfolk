## An already healthy tool needs no replacement. Its unrelated personal copy
## must not be moved merely because working-tool readiness was checked.
import std/strutils,bridge,policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)
proc lua(s:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", s)
  doAssert not result.startsWith("error:"), result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("""
say=function() end;survival.poll=function() end;survival.guard=function() end
meta={{slot=0,item='wooden_pickaxe',count=1,custom=false,damage=0,maxDamage=59},
 {slot=1,item='iron_pickaxe',count=1,custom=true,damage=0,maxDamage=250}}
local function refresh() inventory={};for _,s in ipairs(meta) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end end
inspectInventory=function() return {items=meta} end
memory.set('storage',{tools={{x=2,y=64,z=0}}})
approachContainer=function() return true end
moves=0
interactBlock=function(op,_,_,_,args)
 assert(op=='transfer' and args.direction=='deposit' and args.item=='iron_pickaxe' and args.fromSlot==1)
 moves=moves+1;meta[2].count=0;refresh();return {moved=1}
end
jobs.register('healthy_fixture',function() assert(ensureTool('pickaxe'));memory.set('ready',true);return true end)
update=function() refresh();tasks.step() end
jobs.start('healthy_fixture')
""")
for _ in 0..<20:step()
echo lua("return 'ready='..tostring(memory.get('ready'))..',personal='..meta[2].count..',transfers='..moves")
doAssert lua("memory.get('ready') and meta[1].count==1 and meta[2].count==1 and moves==0")=="true","healthy readiness moved unrelated custom tool"
echo "PASS healthy working-tool readiness preserves personal tool; controlled exact-slot transfer contrast"
policy.shutdown()
