## Real Lua transfer/capacity paths; controlled containers, no model/world edit.
import std/[os,strutils], bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderTick,1'i64)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"))
addFolk("Probe",7)
policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
let setup="""
tasks.cancel();update=function() end
memory.set('job',nil);memory.set('__job',nil);memory.set('__transfer',nil)
memory.set('storage_capacity_needed',{});memory.set('storage_capacity_sources',{})
memory.set('storage_expansion',nil);memory.set('storage_expansion_unresolved',nil)
memory.set('storage_expansion_blocked',nil)
memory.set('settlement',{schema=1,buildings={home={footprint={x0=0,x1=5,z0=0,z1=5}},remote={footprint={x0=40,x1=45,z0=0,z1=5}}},roads={}})
A={x=1,y=64,z=1};B={x=3,y=64,z=1};C={x=41,y=64,z=1}
loaded={A,B}
storage.capacityObserved=nil
inventory={{item='wheat',count=8,slot=0},{item='diamond',count=2,slot=1,customName='kept'}}
carried=8;stored=0;capacityB=20;visits={};inspections=0;unavailable=false
inspectInventory=function()
 return {items={{item='wheat',count=carried,slot=0,custom=false},{item='diamond',count=2,slot=1,custom=true}}}
end
storage.loadedDestinations=function()
 local result={}
 for _,chest in ipairs(loaded) do
  result[#result+1]={x=chest.x,y=chest.y,z=chest.z,labels={'Food & Seeds'}}
 end
 return result
end
countItem=function(pattern) if ('wheat'):match(pattern) then return carried end; return 0 end
approachContainer=function(x) visits[#visits+1]=x; return true end
jobs.checkpoint=function() end
full=function()
 local items={}
 for i=1,27 do items[i]={item='wheat',count=64,slot=i-1,maxCount=64,custom=false} end
 return {block='chest',containerSlots=27,items=items}
end
spare=function()
 local items=stored>0 and {{item='wheat',count=stored,slot=0,maxCount=64,custom=false}} or {}
 return {block='chest',containerSlots=27,items=items}
end
inspectBlock=function(x) inspections=inspections+1;inspectedX=x;if unavailable then return nil,'unobserved' end;return x==B.x and (capacityB>0 and spare() or full()) or full() end
interactBlock=function(kind,x,y,z,args)
 assert(kind=='transfer' and args.direction=='deposit' and args.item=='wheat')
 local moved=x==B.x and math.min(args.count,carried,capacityB) or 0
 carried=carried-moved;stored=stored+moved;capacityB=capacityB-moved;inventory[1].count=carried
 return {moved=moved}
end
storage.expand=function() error('unexpected capacity construction') end
jobs.registerTransfer('capacity_fixture',function(receipt,moved) local r=memory.get('fixture_receipt');r.stored=r.stored+moved;memory.set('fixture_receipt',r) end)
memory.set('fixture_receipt',{id=77,owner='owner-a',count=8,stored=0})
memory.set('other_receipt',{id=78,owner='owner-b',count=3,status='parked'})
"""
proc scenario(name,prepare,run,check:string) =
  ## Exercise storage fallback and inspect the capacity marker left by that case.
  discard lua(setup&prepare)
  let result=lua(run&";return (memory.get('storage_capacity_needed') or {}).food==true")
  echo "capacity case ",name,": pending=",result
  discard lua(check)
  doAssert lua("return inventory[2].count==2 and inventory[2].customName=='kept' and memory.get('other_receipt').id==78 and memory.get('other_receipt').status=='parked' and memory.get('__transfer')==nil")=="true",name&": isolation/custody changed"
  echo "PASS ",name
scenario("unhoused sentinel is not proven locality",
  "memory.set('settlement',{schema=1,buildings={},roads={}});B={x=41,y=64,z=1};loaded={A,B}",
  "assert(storage.put('food','^wheat$',8))",
  "assert(carried==0 and stored==8 and storage.pendingCategory()=='food','unknown-location sentinel hid full source pressure')")
if paramCount()>0 and paramStr(1)=="--unknown-only":
  policy.shutdown()
  quit(0)
scenario("same-home fallback","","assert(storage.put('food','^wheat$',8))",
  "assert(carried==0 and stored==8 and #visits==1 and visits[1]==3,'a known full chest delayed the spare');assert(not storage.pendingCategory(),'successful local fallback retained urgent capacity work')")
scenario("owned-receipt fallback and unknown remote",
  "loaded={A,B,C};local read=inspectBlock;inspectBlock=function(x,...) if x==C.x then return nil,'unobserved' end;return read(x,...) end",
  "assert(jobs.transfer('capacity_fixture',A,'wheat','deposit',8)==0);assert(jobs.transfer('capacity_fixture',B,'wheat','deposit',8)==8)",
  "assert(memory.get('fixture_receipt').stored==8 and carried+stored==8);assert(not storage.pendingCategory(),'unknown remote masked known local room')")
scenario("different-building fallback retains source pressure",
  "memory.set('settlement',{schema=1,buildings={home={footprint={x0=0,x1=1,z0=0,z1=2}},remote={footprint={x0=3,x1=5,z0=0,z1=2}}},roads={}})",
  "assert(storage.put('food','^wheat$',8))",
  "assert(carried==0 and stored==8);assert(storage.pendingCategory()=='food' and memory.get('storage_capacity_sources').food.x==1,'distant spare hid full source group')")
scenario("genuine full local group remains pending","capacityB=0",
  "storage.transfer(A,'wheat','deposit',8);storage.transfer(B,'wheat','deposit',8)",
  "assert(carried==8 and stored==0 and storage.pendingCategory()=='food')")
scenario("partial deposit fills fallback","capacityB=3",
  "assert(jobs.transfer('capacity_fixture',A,'wheat','deposit',8)==0);assert(jobs.transfer('capacity_fixture',B,'wheat','deposit',8)==3)",
  "assert(carried==5 and stored==3 and memory.get('fixture_receipt').stored==3 and storage.pendingCategory()=='food')")
scenario("incomplete observation retains known pressure","storage.observeCapacity('food',A,full());unavailable=true",
  "assert(storage.put('food','^wheat$',8))",
  "assert(carried==0 and stored==8 and storage.pendingCategory()=='food')")
scenario("known-full other building remains pending",
  "loaded={A,B,C};storage.observeCapacity('food',C,full())",
  "assert(storage.put('food','^wheat$',8))",
  "assert(carried==0 and stored==8 and storage.pendingCategory()=='food' and memory.get('storage_capacity_sources').food.x==41)")
scenario("ordinary success only inspects the reached destination","loaded={B}",
  "assert(storage.put('food','^wheat$',8))",
  "assert(carried==0 and stored==8 and inspections==1 and inspectedX==B.x and not storage.pendingCategory())")
policy.shutdown()
echo "All9 storage fallback/capacity/custody controls passed; no physical travel claim."
