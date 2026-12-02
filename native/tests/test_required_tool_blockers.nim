## Preserve the actual bounded prerequisite failure through required-tool callers.
## Observations/actions are controlled; this does not prove main terrain availability.
import std/[os,strutils],bridge,policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
policy.start(if paramCount()>0:paramStr(1) else:"");addFolk("Probe",7);policy.tick(w,a)
let result=evalLua("Probe","""
local ready=false
mining.carriedTool=function() return ready end
goalSkills.settleToolPreparation=function() end
tools.fetchHealthy=function() return false,'the shared tool source could not be inspected' end
tools.craftFresh=function(kind,tiers,required)
 assert(kind=='pickaxe' and tiers[1]=='diamond' and required)
 return nil,'the known ingredient return leg is blocked'
end
local ok,why=mining.prepareTool({'diamond_pickaxe','netherite_pickaxe'},true)
assert(not ok and why=='the known ingredient return leg is blocked','required-tool caller replaced the actual recipe blocker: '..tostring(why))
local r={id=38,kind='portal',actor='owner',recipient='owner',target={x=8,y=64,z=0}}
ok,why=goalSkills.portalObsidian(r,14)
assert(not ok and why=='the known ingredient return leg is blocked','portal caller hid the actual prerequisite blocker: '..tostring(why))
ok,why=mining.prepareTool({'diamond_pickaxe'},false)
assert(not ok and why=='the shared tool source could not be inspected','source observation failure was lost')
tools.fetchHealthy=function() return false end
ok,why=mining.prepareTool({'diamond_pickaxe'},false)
assert(not ok and why=='need a healthy diamond pickaxe to mine this ore','missing reason lost its useful fallback')
ready=true
goalSkills.acquireResource=function(request,holder,item,n,_,key)
 assert(request==r and holder==r and item=='obsidian' and n==14 and key=='portalMining')
 return true
end
ok,why=goalSkills.portalObsidian(r,14)
assert(ok and why==nil and r.id==38 and r.kind=='portal' and r.actor=='owner' and r.recipient=='owner','successful same-goal path changed')
return 'PASS required-tool blockers: actual recipe/source failure, fallback, successful same portal goal; controlled actions'
""")
echo result
doAssert result.startsWith("PASS"),result
policy.shutdown()
