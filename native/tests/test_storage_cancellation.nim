## Run the accepted cancellation and exact-return ledger on isolated chest views.
import std/[os, strutils, tempfiles], bridge, policy

const Player = "22222222-2222-2222-2222-222222222222"
const SourceChest = "33333333-3333-3333-3333-333333333333"
const MergeChest = "44444444-4444-4444-4444-444444444444"
let root = createTempDir("wayfolk-storage-cancel-", "")
var worldBytes = newSeq[byte](WorldBufferSize)
var actionBytes = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](worldBytes[0].addr)
let actions = cast[Buffer](actionBytes[0].addr)
var tick: int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc tick
  world.write(HeaderTick, tick)
  policy.tick(world, actions)
proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result
proc verify(code, detail: string) =
  ## Assert the Lua custody predicate and include its actual value on failure.
  let actual = lua("return " & code)
  doAssert actual == "true", detail & ": " & actual

world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 64.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start(root / "lua")
addFolk("Probe", 7)
step()
discard lua("""
function setLoan(actor,status,blocked,pending)
  tasks.cancel();memory.set('__job',nil)
  local source={x=0,y=64,z=0,storageId='$1'};local target={x=14,y=64,z=0,storageId='$2'}
  local b={item='bread',source=source,target=target,sourceSlot=2,targetSlot=8,
    sourceBlock='chest',targetBlock='chest',sourceCount=12,targetCount=52,maxCount=64,
    count=12,stage=pending and 'planned' or 'carried',sequence=2}
  memory.set('requests',{{id=1,actor=actor,recipient=actor,sender='Bob',kind='consolidate_food',
    status=status,parkedFrom=status=='parked' and 'blocked' or nil,locations={source,target},
    consolidation={schema=1,sequence=2,moved=4,transfers=1,freedSlots=0,returned=0,batch=b}}})
  local receipt=pending and {schema=1,handler='food_consolidation',target=source,item='bread',direction='withdraw',count=12,
    slot=2,beforeHave=0,payload={id=1,sequence=2,leg='take',exactStack={block='chest',storageId='$1',count=12,maxCount=64}}} or nil
  memory.set('__transfer',receipt)
  carried=12;sourceItems=blocked and {{slot=2,item='carrot',count=6,maxCount=64,custom=false,food=true}} or {}
  attempts=0;phase='';resumedMerge=false
end
lookAround=function() end
say=function() end
notifyRequester=function() end
approachContainer=function(x)
  if allowMergeApproach and x==14 then
    phase='merge approach';coroutine.yield();resumedMerge=true
  end
  assert(x==0,'cancelled work may not approach the merge target')
  phase='approach'; if holdApproach then coroutine.yield() end
  return true
end
inspectInventory=function()
  return {items=carried>0 and {{item='bread',slot=7,count=carried,custom=false}} or {}}
end
local realCount=countItem
countItem=function(pattern,...) if ('bread'):match(pattern) then return carried end;return realCount(pattern,...) end
inspectBlock=function(x)
  assert(x==0,'cancelled work may not inspect the merge target')
  return {block='chest',storageId='$1',containerSlots=27,exactStackTransfer=true,containerProtected=false,items=sourceItems}
end
interactBlock=function(action,x,y,z,args)
  assert(action=='transfer' and x==0 and y==64 and z==0 and args.direction=='deposit' and args.slot==2 and args.fromSlot==7)
  assert(args.requirePlain and args.item=='bread' and args.count==12 and args.exactStack.restore and args.exactStack.count==0 and args.exactStack.storageId=='$1')
  assert(carried==12 and #sourceItems==0,'return failed exact inventory/source guard')
  carried=0;attempts=attempts+1;sourceItems={{slot=2,item='bread',count=12,maxCount=64,custom=false,food=true}}
  return {moved=12}
end
""" % [SourceChest, MergeChest])
let actor = "'" & Player & "'"
verify("""
  (function()
    local owner={actor='$1',recipient='$1',sender='Bob'}
    local other={actor='$2',recipient='$2',sender='Bob'}
    local public={actor='$1',sender='Bob'}
    local proposals={owner,other,public}
    local requests={
      {id=1,actor=owner.actor,recipient=owner.recipient,kind='consolidate_food',status='working',
        consolidation={batch={}}},
      {id=2,actor=other.actor,recipient=other.recipient,kind='consolidate_food',status='working'},
      {id=3,actor=owner.actor,recipient=owner.recipient,kind='consolidate_food',status='queued',other='keep'}
    }
    local plan=nativeInterruptFood(proposals,requests,owner,true,1,tick)
    return #plan.discardProposals==1 and plan.discardProposals[1]==1 and plan.stopActive
      and #plan.requests==2 and plan.requests[1].index==1 and plan.requests[1].status=='queued'
      and plan.requests[1].finishedAt==nil and plan.requests[2].index==3
      and plan.requests[2].status=='cancelled' and plan.requests[2].finishedAt==tick
      and #proposals==2 and proposals[1]==other and proposals[2]==public
      and requests[1].status=='queued' and requests[1].cancelRequested and requests[1].consolidation.batch
      and requests[2].status=='working' and requests[2].cancelRequested==nil
      and requests[3].status=='cancelled' and requests[3].finishedAt==tick and requests[3].other=='keep'
      and nativeSameScope({sender='Legacy'},{sender='Legacy'}) and not nativeSameScope(public,owner)
  end)()
""" % [Player, SourceChest], "food controls must preserve the other speaker and public conversation")
proc selectAction(choice: string) =
  ## Dispatch through the same handler as a model-selected action.
  discard lua("on_chat(42,'Bob','Fixture request','fixture'," & actor & "," & actor & "); " &
    "local c=memory.get('pending_chats'); on_agent_action(c[#c].key,'" & choice & "',{}); " &
    "on_agent_reply((c[#c].key:gsub('^intent:','agent:')),{text='Fixture result'})")
discard lua("setLoan(" & actor & ",'blocked',false,false);local r=memory.get('requests');r[1].retryAt=tick+600;memory.set('requests',r)")
step()
verify("carried==12 and attempts==0", "the blocked request ran before cancellation")
selectAction("cancel_food_consolidation")
for _ in 1..80:
  step()
  if lua("return carried") == "0": break
verify("carried==0 and attempts==1 and sourceItems[1].count==12", "cancellation did not return the loan to its exact source slot")
verify("(function() local r=memory.get('requests')[1];local s=r.consolidation;return r.status=='cancelled' and r.actor==" & actor & " and s.moved==4 and s.returned==12 and s.last.leg=='return' and not s.batch end)()", "return discarded the cancellation or progress")
echo "cancellation: exact source returned 12, prior four moved items retained"

# A changed exact source must keep a parked loan reserved without a fallback.
discard lua("setLoan(" & actor & ",'parked',true,false)")
for _ in 1..80:
  step()
  if lua("return memory.get('requests')[1].error~=nil") == "true": break
verify("(function() local r=memory.get('requests')[1];return r.status=='parked' and r.retryAt>tick and r.error:find('remain in custody',1,true)~=nil and r.consolidation.batch.stage=='carried' end)()", "failed return lost its parked custody or cooldown")
verify("carried==12 and attempts==0 and storage.reserved('bread')==12 and sourceItems[1].item=='carrot'", "failed return mutated the changed source or released its reservation")
discard lua("sourceItems={}")
inc tick, 600
for _ in 1..80:
  step()
  if lua("return carried") == "0": break
verify("carried==0 and attempts==1 and sourceItems[1].count==12", "parked return did not retry after the source became safe")
echo "blocked exact source: 12 stayed reserved and were returned after the original slot cleared"

# A merge coroutine already on its way to the destination must not advance.
discard lua("setLoan(" & actor & ",'working',false,false);allowMergeApproach=true")
for _ in 1..80:
  step()
  if lua("return phase") == "merge approach": break
verify("phase=='merge approach'", "active consolidation did not reach the in-flight merge seam")
selectAction("cancel_food_consolidation")
for _ in 1..80:
  step()
  if lua("return carried") == "0": break
verify("not resumedMerge and carried==0 and attempts==1 and sourceItems[1].count==12", "cancelled consolidation did not switch from merge to exact return")
echo "in-flight merge: stopped before merge, then returned exactly to the source"

# Existing parked receipt: reconcile a pending withdrawal before returning it.
discard lua("setLoan(" & actor & ",'parked',false,true);holdApproach=true")
step()
verify("phase=='approach' and carried==12 and memory.get('__transfer')==nil", "pending withdrawal was not settled before the return")
selectAction("stay")
for _ in 1..8: step()
verify("memory.get('mode')=='stay' and attempts==0 and storage.reserved('bread')==12", "player Stop did not immediately pause the independent return")
echo "owner Stop: pending withdrawal reconciled, 12 remain reserved and no return committed"

policy.shutdown()
removeDir(root)
