## Synthetic checkpoint displacement through the registered accepted-request
## executor. Real policy/receipt/mining-swing code, synthetic world and input
## observer; not a physical defensive-movement or human acceptance claim.
import std/[strutils,os], bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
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
for kind in ["checkpointFloor","betweenTicksFloor","checkpointSafe","ordinary","checkpointRecover","recoveryPathBlocked",
    "readTransient","readApproachTransient","readPersistent","otherOre","toolUnknown",
    "dropMetadataMissing","dropApproachMissing","dropMetadataMalformed","dropBlockMissing","dropEmptyKnown"]:
  policy.start("")
  addFolk("Probe",7)
  step()
  let oldPolicy=getEnv("WAYFOLK_CHECKPOINT_POLICY_FILE")
  if oldPolicy.len>0:doAssert policy.setPolicy("Probe",readFile(oldPolicy))==""
  discard lua("""
  tasks.cancel()
  caseKind='%CASE%'
  update=function() end
  say=function() end
  notifyRequester=function() end
  world={['2,64,0']=caseKind=='otherOre' and 'copper_ore' or 'iron_ore'}
  oreReads,readFailures=0,0
  function cellAt(x,y,z)
   if (caseKind:match('^read') or caseKind:match('^drop') or caseKind=='otherOre' or caseKind=='toolUnknown') and
      (x<0 or x>4 or z< -2 or z>2 or y>=67) then return 'bedrock' end
   if y<64 then return 'stone' end
   return world[x..','..y..','..z] or 'air'
  end
  regionBlocks=function(x0,y0,z0,x1,y1,z1)
   local out={}
   for x=x0,x1 do
    for y=y0,y1 do for z=z0,z1 do
     local name=cellAt(x,y,z)
     if name~='air' then out[#out+1]={x=x,y=y,z=z,block=name} end
    end end
    coroutine.yield()
   end
   return out
  end
  inspectBlock=function(x,y,z)
   local name=cellAt(x,y,z)
   if name=='iron_ore' or name=='copper_ore' then
    oreReads=oreReads+1
    if (caseKind=='readTransient' and oreReads==1) or (caseKind=='readApproachTransient' and oreReads==2) or caseKind=='readPersistent' then
     readFailures=readFailures+1;return nil,'fixture block observation unavailable'
    end
    local observed={block=name,ore=true,oreKinds={caseKind=='otherOre' and 'copper' or 'iron'},
     oreDrops={caseKind=='otherOre' and 'raw_copper' or 'raw_iron'},oreItem=name,
     harvestTools=caseKind=='toolUnknown' and {} or {'stone_pickaxe'},fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
    if caseKind=='dropMetadataMissing' or caseKind=='dropBlockMissing' or (caseKind=='dropApproachMissing' and oreReads==2) then observed.oreDrops=nil end
    if caseKind=='dropMetadataMalformed' then observed.oreDrops=17 end
    if caseKind=='dropEmptyKnown' then observed.oreDrops={} end
    return observed
   end
   return {block=name}
  end
  survival.refresh=function() return {dimension='minecraft:overworld'} end
  survival.guard=function() end
  tools.observe=function() return true end
  tools.carried=function(s)
    return {item=s.item,count=s.count,custom=s.custom==true,damage=0,maxDamage=s.item=='stone_pickaxe' and 131 or 0}
  end
  mining.hold=function() return true,0 end
  pos={x=.5,y=64,z=.5}
  inv={{slot=0,item='stone_pickaxe',count=1},{slot=1,item='raw_iron',count=2},
   {slot=2,item='raw_iron',count=2,custom=true}}
  local function move(x,y,z)
   pos={x=x,y=y,z=z};me.x,me.y,me.z=x,y,z;me.onGround=true
  end
  goTo=function(x,z,d,timeout,groundY,targetY)
   if caseKind=='recoveryPathBlocked' and displaced then move(.5,64,1.5);return false end
   move(x,targetY or pos.y,z);return true
  end
  blocks.name=function(dx,dy,dz) return cellAt(math.floor(me.x)+dx,math.floor(me.y)+dy,math.floor(me.z)+dz) end
  lookAt=function() end
  lookingAt=function(x,y,z) return cellAt(x,y,z)=='iron_ore' end
  selectSlot=function() end
  swings,floorSwings,displaced,stored=0,0,false,0
  breakAttempts=0
  local breakBlock=mining.breakBlock
  mining.breakBlock=function(...)
   breakAttempts=breakAttempts+1
   return breakBlock(...)
  end
  mine=function()
   swings=swings+1
   if math.floor(me.x)==2 and math.floor(me.z)==0 and me.y>64 then floorSwings=floorSwings+1 end
   if caseKind=='betweenTicksFloor' then moveNext=true;return end
   world['2,64,0']='air'
  end
  local checkpoint=jobs.checkpoint
  jobs.checkpoint=function(progress)
   checkpoint(progress)
   if progress.phase=='mining exposed ore' and
       (caseKind=='checkpointFloor' or (not displaced and (caseKind=='checkpointSafe' or caseKind=='checkpointRecover' or caseKind=='recoveryPathBlocked'))) then
    displaced=true
    -- Controlled equivalent of a checkpoint returning after defensive movement.
    -- The target is now the support beneath grounded feet, still within reach.
    if caseKind=='checkpointSafe' then move(.5,64,1.5) else move(2.5,65,.5) end
   end
  end
  mining.collect=function()
   inv[2].count=inv[2].count+1
   return true
  end
  jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot)
   assert(handler=='mining_delivery' and direction=='deposit' and fromSlot==1)
   inv[2].count=inv[2].count-count;stored=stored+count
   jobs.transfers[handler]({handler=handler,direction=direction,item=item,target=target,payload=payload},count)
   return count
  end
  storage.loadedDestinations=function() return {{x=0,y=64,z=0}} end
  memory.set('requests',{
   {id=71,kind='mine_ore',status='working',item=caseKind=='dropBlockMissing' and 'iron_ore' or 'raw_iron',family='iron',unit=caseKind=='dropBlockMissing' and 'blocks' or 'items',count=1,
    target={x=.5,y=64,z=.5},sender='Alice',actor='11111111-1111-1111-1111-111111111111',
    recipient='11111111-1111-1111-1111-111111111111',source={kind='chat',key='checkpoint71',text='Mine one iron at this mine.'}},
   {id=72,kind='craft_items',status='blocked',outputs={{item='iron_pickaxe',count=1}},
    sender='Bob',actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
    error='other receipt waits',retryAt=1000000}})
  update=function()
   inventory=inv;drops={}
   if moveNext then moveNext=false;displaced=true;move(2.5,65,.5) end
   me.x,me.y,me.z=pos.x,pos.y,pos.z;me.onGround=true;me.slot=0
   tasks.step()
  end
  jobs.start('request',{id=71})
  """.replace("%CASE%",kind))
  for _ in 0..1600:
    step()
    if lua("memory.get('requests')[1].status")!="working":break
  echo lua("local r=memory.get('requests')[1];return 'checkpoint floor contrast: case='..caseKind..'; displaced='..tostring(displaced)..'; swings='..swings..'; floorSwings='..floorSwings..'; block='..cellAt(2,64,0)..'; status='..r.status..'; mined='..tostring(r.minedBlocks or 0)..'; stored='..stored..'; reason='..tostring(r.error)")
  doAssert lua("return floorSwings==0")=="true","a resumed mining swing targeted the actor's new floor"
  if kind in ["readTransient","readApproachTransient"]:
    doAssert lua("return oreReads>=2 and readFailures==1 and swings==1 and cellAt(2,64,0)=='air'")=="true",
      "one unavailable ore observation stranded an accepted request before a valid recheck"
    doAssert lua("return memory.get('requests')[1].lastOreObservation.rechecks==1")=="true","observation recovery exceeded one recheck"
  if kind in ["readPersistent","otherOre","toolUnknown","dropMetadataMissing","dropApproachMissing","dropMetadataMalformed","dropBlockMissing","dropEmptyKnown"]:
    doAssert lua("return breakAttempts==0 and swings==0 and cellAt(2,64,0)==(caseKind=='otherOre' and 'copper_ore' or 'iron_ore')")=="true","uncertain or unrelated ore was mined"
    if kind=="readPersistent":
      doAssert lua("local r=memory.get('requests')[1];local o=r.lastOreObservation;return oreReads==2 and readFailures==2 and o.unavailable_reads==1 and o.rechecks==1 and r.error=='ore observations are unavailable'")=="true","unavailable reads were mistaken for absent ore or retried tightly"
    elif kind in ["otherOre","dropEmptyKnown"]:
      doAssert lua("local o=memory.get('requests')[1].lastOreObservation;return o.matching_blocks_observed==0 and o.other_blocks_observed==1 and o.unavailable_reads==0 and o.all_ore==1")=="true","other ore count was represented as matching inventory"
    elif kind=="toolUnknown":
      doAssert lua("local r=memory.get('requests')[1];return r.lastOreObservation.tool_unconfirmed==1 and r.error=='no suitable mining tool was confirmed'")=="true","unconfirmed tool metadata was silently treated as no ore"
    else:
      doAssert lua("local r=memory.get('requests')[1];local o=r.lastOreObservation;return r.error=='ore drop observations are incomplete' and o.metadata_missing==1 and o.other_blocks_observed==0")=="true","missing drop identities were presented as observed nonmatching ore"
  else:
    doAssert lua("return breakAttempts>=1 and breakAttempts<=3")=="true","the original three-position budget changed"
  if kind=="recoveryPathBlocked":
    doAssert lua("return displaced and swings==0 and cellAt(2,64,0)=='iron_ore' and math.floor(me.x)~=2 and memory.get('requests')[1].error==\"I couldn't regain a safe mining position\"")=="true",
      "failed reposition reported an obsolete support state"
  elif kind in ["readPersistent","otherOre","toolUnknown","dropMetadataMissing","dropApproachMissing","dropMetadataMalformed","dropBlockMissing","dropEmptyKnown"]:
    discard
  elif kind in ["checkpointFloor","betweenTicksFloor"]:
    doAssert lua("return displaced and cellAt(2,64,0)=='iron_ore' and (caseKind=='betweenTicksFloor' and swings>=1 and swings<=3 or caseKind=='checkpointFloor' and swings==0)")=="true",
      "floor refusal did not preserve the actual prior valid swing count"
  else:
    doAssert lua("return swings==1 and cellAt(2,64,0)=='air'")=="true","safe ordinary/checkpoint mining was refused"
    if kind=="checkpointRecover":
      doAssert lua("return breakAttempts>=2")=="true","recovery did not use a subsequent known mining position"
  doAssert lua("""
  local r,b=table.unpack(memory.get('requests'))
  local blocked=caseKind=='checkpointFloor' or caseKind=='betweenTicksFloor' or caseKind=='recoveryPathBlocked' or
   caseKind=='readPersistent' or caseKind=='otherOre' or caseKind=='toolUnknown' or caseKind:match('^drop')
  local actual=blocked and 0 or 1
  return ((blocked and r.status=='blocked' and r.retryAt>tick) or (not blocked and r.status=='done')) and
   r.active==nil and (r.minedBlocks or 0)==actual and ((r.yield or {}).raw_iron or 0)==actual and
   ((r.stored or {}).raw_iron or 0)==actual and stored==actual and
   r.count==1 and r.item==(caseKind=='dropBlockMissing' and 'iron_ore' or 'raw_iron') and
   r.unit==(caseKind=='dropBlockMissing' and 'blocks' or 'items') and r.target.x==.5 and r.target.y==64 and r.source.key=='checkpoint71' and
   r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and
   inv[2].count==2 and inv[3].count==2 and inv[3].custom and
   b.status=='blocked' and b.retryAt==1000000 and b.error=='other receipt waits' and
   memory.get('__transfer')==nil
  """)=="true","checkpoint refusal lost request, private route, original stock or another receipt"
  policy.shutdown()
  echo "PASS registered mining request retains floor/private custody after checkpoint displacement (synthetic only)."
