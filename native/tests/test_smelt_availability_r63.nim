## Actual registered homestead job offers work from observed usable supply.
## Controlled observations/decision capture; no provider or main-world call.
import std/[os, osproc, strutils], bridge, policy

if paramCount()>0 and paramStr(1)=="all":
  for name in ["loaded-unlabeled", "loaded-query-unavailable", "custom-only", "reserved-carried",
      "carried-plus-shared", "metadata-unknown", "observed-empty", "empty-registry", "furnace-input", "custom-carried", "ingredient-reserve"]:
    let code=execCmd(quoteShell(getAppFilename())&" "&quoteShell(name))
    if code!=0: quit(code)
  quit(0)

var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
step()
discard lua("""
memory.set('job','homestead');memory.set('house',{wood='oak'})
memory.set('storage',{metals={{x=4,y=64,z=0},{x=100,y=64,z=0}}})
memory.set('furnace',{x=2,y=64,z=0});memory.set('drop_off',{state='complete'})
memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
memory.set('requests',{{id=99,kind='craft',status='parked',recipient='other-owner',outputs={{item='chest',count=1,delivered=0}}}})
carried={};nearRows={{slot=0,item='raw_iron',count=8,custom=false}};furnaceRows={}
inspectInventory=function() return {ok=true,items=carried} end
inspectBlock=function(x)
 if x==100 then return nil,'remote source unobserved' end
 return {block=x==2 and 'furnace' or 'chest',containerSlots=x==2 and 3 or 27,items=x==2 and furnaceRows or nearRows}
end
setupStorage=function() return true end
storage.loadedIngredients=function()
 local entries={{x=4,y=64,z=0,items={oak_log=64,oak_planks=32,torch=32,coal=8,wheat_seeds=8}}}
 for _,s in ipairs(nearRows) do if s.custom==false then entries[1].items[s.item]=s.count end end
 return nativeIngredientCensus(entries,me)
end
tools.upkeepNeeds=function() return {},'working supply fixture' end
bestTool=function() return {item='iron_axe'} end
storage.inboxState=function() return nil end
settlement.get=function() return {buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}} end
settlement.summary=function() return 'completed fixture buildings' end
interactBlock=function() error('planning must not mutate supplies') end
say=function() error('background availability must not send player chatter') end
smeltSuppliedMetals=function() return true,nil,1 end
update=function() inventory=carried;tasks.step() end
""")
let scenario=if paramCount()>0:paramStr(1) else:"loaded-unlabeled"
case scenario
of "loaded-query-unavailable": discard lua("storage.loadedIngredients=function() return nil,'loaded stock unavailable' end")
of "custom-only": discard lua("nearRows[1].custom=true;memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "reserved-carried": discard lua("nearRows={};memory.set('storage',{metals={{x=4,y=64,z=0}}});carried={{slot=0,item='raw_iron',count=4,custom=false}};memory.set('requests',{{id=99,kind='mine_ore',status='blocked',retryAt=100000,recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={}}})")
of "carried-plus-shared": discard lua("carried={{slot=0,item='raw_iron',count=4,custom=false}};memory.set('requests',{{id=99,kind='mine_ore',status='blocked',retryAt=100000,recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={}}})")
of "metadata-unknown": discard lua("nearRows[1].custom=nil;memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "observed-empty": discard lua("nearRows={};memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "empty-registry": discard lua("nearRows={};memory.set('storage',{});memory.set('shared_storage',nil)")
of "furnace-input": discard lua("nearRows={};furnaceRows={{slot=0,item='raw_iron',count=2,custom=false}}")
of "custom-carried": discard lua("nearRows={};carried={{slot=0,item='raw_iron',count=4,custom=true}};memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "ingredient-reserve": discard lua("nearRows={};carried={{slot=0,item='raw_iron',count=4,custom=false}};memory.set('storage',{metals={{x=4,y=64,z=0}}});memory.set('requests',{{id=99,kind='craft',status='blocked',retryAt=100000,recipient='other-owner',count=1,outputs={{item='chest',count=1,delivered=0,ingredientReserve={raw_iron=4}}}}})")
of "loaded-unlabeled": discard lua("memory.set('storage',{metals={{x=100,y=64,z=0}}})")
else: quit("unknown case "&scenario)
const receiptProjection="local r=memory.get('requests')[1];local o=(r.outputs or {})[1] or {};return tostring(r.id)..'/'..tostring(r.kind)..'/'..tostring(r.status)..'/'..tostring(r.recipient)..'/'..tostring(r.count)..'/'..tostring((r.yield or {}).raw_iron)..'/'..tostring((r.stored or {}).raw_iron)..'/'..tostring(o.item)..'/'..tostring(o.count)..'/'..tostring(o.delivered)..'/'..tostring((o.ingredientReserve or {}).raw_iron)"
discard lua("inventory=carried")
let beforeRequest=lua(receiptProjection)
discard lua("jobs.start('homestead')")
for _ in 0..<40:
  step()
  if lua("memory.get('homestead_plan')~=nil")=="true":break
let actual=lua("local p=memory.get('homestead_plan');return p and p.choice or memory.get('homestead_status')")
echo scenario," normal homestead menu: ",actual
let expected=scenario in ["loaded-unlabeled","carried-plus-shared","furnace-input"]
doAssert (actual=="smelt_metals")==expected,"usable-supply menu mismatch: "&actual
doAssert lua(receiptProjection)==beforeRequest,"planner changed another request: "&lua(receiptProjection)
doAssert lua("memory.get('__transfer')==nil and memory.get('metal_batch')==nil")=="true","planning created custody"
if scenario=="loaded-query-unavailable":
  doAssert actual=="loaded stock unavailable","a failed loaded census became absence"
policy.shutdown()
