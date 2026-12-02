## Pure layout over the existing building doorway contract; no world edits.
import bridge,policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);policy.tick(w,a)
let result=evalLua("Probe","""
inspectBlock=function() error('pure layout must not inspect hidden terrain') end
regionBlocks=inspectBlock;minecraftPath=inspectBlock;use=inspectBlock;craft=inspectBlock
local function entry(id,side,width)
 local p=housePlan(0,0,width,4,63,'oak',side)
 local dx=p.doorX==p.x0 and -1 or p.doorX==p.x1 and 1 or 0
 local dz=p.doorZ==p.z0 and -1 or p.doorZ==p.z1 and 1 or 0
 return {id=id,plan=p,footprint={x0=p.x0,x1=p.x1,z0=p.z0,z1=p.z1},entrance={x=p.doorX+dx,y=64,z=p.doorZ+dz}}
end
for _,id in ipairs({'workshop','bulk_store','home','requested'}) do for _,side in ipairs({'west','east','north','south'}) do
 local e=entry(id,side,4);if id=='requested' then e.requestedKind='house' end
 local cells,why=goalSkills.newFurniture(e);assert(cells,why)
 local door=goalSkills.insideDoor(e);local occupied,counts={},{}
 for _,c in ipairs(cells) do
  assert(c.x>0 and c.x<4 and c.z>0 and c.z<4 and c.y==64)
  assert(c.x~=door.x or c.z~=door.z,'furniture blocks the actual inward walking step')
  local key=c.x..','..c.z;assert(not occupied[key],'duplicate planned furniture cell');occupied[key]=true
  counts[c.item]=(counts[c.item] or 0)+1
 end
 assert(e.furniture==nil,'pure creation mutated an existing layout')
 if id=='workshop' then
  assert(#cells==5 and counts.furnace==1 and counts.chest==2 and counts.crafting_table==1 and counts.torch==1)
  for _,c in ipairs(cells) do if c.item=='furnace' then
   if side=='north' then assert(c.x==2 and c.z==3) else assert(c.x==2 and c.z==1,'unchanged valid default moved') end
  end end
 end
end end
local small=entry('workshop','west',2)
local cells,why=goalSkills.newFurniture(small)
assert(not cells and why:find('no furniture space',1,true) and small.furniture==nil,'undersized room invented extra space or persisted a partial layout')
return true
""")
doAssert result=="true",result
policy.shutdown()
echo "PASS fresh furniture layouts: four room kinds/all four entrances, unchanged valid defaults/counts, no blocked door/duplicate/hidden query or partial cramped plan"
