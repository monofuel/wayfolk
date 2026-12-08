do
  local ordinary={item='flint_and_steel',slot=4,damage=3,maxDamage=64,custom=false}
  local named={item='flint_and_steel',slot=2,damage=0,maxDamage=64,custom=true}
  local worn={item='flint_and_steel',slot=3,damage=63,maxDamage=64,custom=false}
  local ignition=nativePortalIgnitionSlot({ordinary,named,worn},4)
  assert(ignition.ignitionSlot==4 and ignition.toolDamage==3 and ignition.toolMaxDamage==64)
  assert(nativePortalIgnitionSlot({ordinary,named,worn},2)==nil)
  assert(not nativePortalIgnitionTool(worn) and not nativePortalIgnitionTool(named))
  local plan={x=1,y=64,z=1,cells={}}
  local work=nativePortalConstruction(plan)
  local seen={}
  for x=1,4 do for y=64,68 do
    if x==1 or x==4 or y==64 or y==68 then
      table.insert(plan.cells,{x=x,y=y,z=1,placed=true})
      seen[x..','..y..',1']='obsidian'
    end
  end end
  assert(#work.frame==14 and work.bounds.x1==4 and work.bounds.y1==68 and work.bounds.z1==1)
  assert(work.ignition.x==2 and work.ignition.y==64 and work.ignition.z==1)
  local step=nativePortalFrameStep(plan,{x=4,y=68,z=1})
  assert(step.lift==3 and #step.approaches==2 and step.approaches[1].x==4.5)
  assert(step.approaches[1].y==64 and step.approaches[1].z==-.5 and step.approaches[2].z==3.5)
  assert(nativePortalFrameCellIssue(false,'air')==nil and nativePortalFrameCellIssue(false,'water')~=nil)
  local check=nativeCheckPortalConstruction(plan,seen)
  assert(not check.lit and check.issue=='')
  plan.cells[1].placed=false
  assert(nativeCheckPortalConstruction(plan,seen).issue:find('frame changed'))
  plan.cells[1].placed=true
  seen['1,64,1']='gold_block'
  assert(nativeCheckPortalConstruction(plan,seen).issue:find('frame changed'))
  seen['1,64,1']='obsidian'
  seen['2,65,1']='water'
  assert(nativeCheckPortalConstruction(plan,seen).issue:find('opening changed'))
  for x=2,3 do for y=65,67 do seen[x..','..y..',1']='nether_portal' end end
  assert(nativeCheckPortalConstruction(plan,seen).lit)
  local discovered=nativeExactObservedPortal({x=1.5,y=64,z=1.3},seen)
  assert(discovered and discovered.axis=='x' and discovered.x==2 and discovered.y==65)
  assert(not nativeExactObservedPortal({x=1,y=64,z=2},seen))
  local rotated={}
  for z=-4,-1 do for y=64,68 do
    rotated['9,'..y..','..z]=(z==-4 or z==-1 or y==64 or y==68) and 'obsidian' or 'nether_portal'
  end end
  local target={x=9,y=64,z=-3.2}
  local scan=nativePortalDiscoveryBounds(target)
  assert(scan.z0==-7 and scan.y0==60 and scan.x1==12)
  local east=nativeExactObservedPortal(target,rotated)
  assert(east and east.axis=='z' and east.z==-3 and east.y==65)
  rotated['9,64,-3']=nil
  assert(not nativeExactObservedPortal(target,rotated))
  assert(nativeInsidePortal({x=9,y=70,z=3,axis='z'},9,72,4))
  assert(not nativeInsidePortal({x=9,y=70,z=3,axis='z'},10,72,3))
  local aperture={x=2,y=65,z=1,axis='x'}
  local bounds=nativePortalApproach(aperture,{x=2.5,y=64,z=0.5})
  assert(bounds.x0==-1 and bounds.x1==6 and bounds.z1==4)
  assert(nativePortalApproach(aperture,{x=2.5,y=64,z=-6.5})==nil)
  seen['2,64,0']='stone'
  local legs=nativePortalPathLegs(aperture,{
    {x=2.5,y=65,z=0.5},{x=2.5,y=65,z=1.5},{x=2.5,y=67,z=1.5},{x=10.5,y=65,z=1.5}
  },seen)
  assert(legs[1].kind=='walk' and legs[2].kind=='contact')
  assert(legs[3].kind=='blocked' and legs[3].issue:find('upper edge'))
  assert(legs[4].kind=='blocked' and legs[4].issue:find('leaves the observed approach'))
  local motion=nativePortalContactMotion(legs[2],{x=2.5,y=64.5,z=1.35,onGround=true})
  assert(motion.dx==0 and motion.dy==1 and motion.dz==0 and motion.speed>0 and motion.jump)
  assert(nativePortalMotionSupported('obsidian','nether_portal','nether_portal'))
  assert(not nativePortalMotionSupported('stone','nether_portal','nether_portal'))
  assert(not nativePortalMotionSupported('obsidian','nether_portal','air'))
  local over,nether='minecraft:overworld','minecraft:the_nether'
  assert(nativePortalTripAdvance('',over).stage=='prepare')
  assert(nativePortalTripAdvance('',nether).issue~='')
  assert(nativePortalTripAdvance('prepare',over).stage=='outbound')
  assert(nativePortalTripAdvance('outbound',over).issue~='')
  assert(nativePortalTripAdvance('outbound',nether).entered)
  assert(nativePortalTripAdvance('arrival',nether).remaining==320)
  assert(nativePortalTripAdvance('cooldown',nether,3).issue~='')
  local slice=nativePortalOutsideWait(nether,true,3)
  assert(slice.ticks==3 and slice.remaining==0)
  assert(nativePortalOutsideWait(nether,false,3).issue~='')
  assert(nativePortalOutsideWait(over,true,3).issue~='')
  assert(nativePortalTripAdvance('cooldown',nether,slice.remaining).stage=='return')
  assert(nativePortalTripAdvance('return',nether).issue~='')
  assert(nativePortalTripAdvance('return',over).stage=='home')
  assert(not nativePortalReached({x=0,y=65,z=0,onGround=true},plan,.35,.3))
  assert(nativePortalReached({x=1.1,y=64,z=1,onGround=true},plan,.35,.3))
  assert(not nativePortalReached({x=1,y=64,z=1,onGround=false},plan,.35,.3))
  assert(nativePortalTripAdvance('home',over).returned)
  assert(table.concat(nativePortalTripWork('prepare',over,false).actions,',')=='prepareFrame,advance')
  assert(table.concat(nativePortalTripWork('outbound',over,false).actions,',')=='approachEntry,crossOutbound,advance')
  assert(table.concat(nativePortalTripWork('outbound',nether,false).actions,',')=='crossOutbound,advance')
  assert(table.concat(nativePortalTripWork('arrival',nether,false).actions,',')==
    'observeArrival,exitArrival,beginOutsideWait,waitOutside,advance')
  assert(table.concat(nativePortalTripWork('cooldown',nether,true).actions,',')=='exitArrival,waitOutside,advance')
  assert(nativePortalTripWork('cooldown',over,true).issue~='')
  assert(table.concat(nativePortalTripWork('home',over,true).actions,',')=='exitReturn,reachDeparture,confirmDeparture')
  assert(nativePortalReturnStep('nether_portal')=='leaveReturnPortal')
  assert(nativePortalReturnStep('air')=='continueHome' and nativePortalReturnStep(nil)=='returnPositionUnknown')
  assert(#nativePortalTripWork('complete',over,true).actions==0)
  assert(not nativePortalTripPending({{}, {trip={stage='prepare'}}, {trip={stage='complete',entered=true,returned=true}}}))
  assert(nativePortalTripPending({{}, {trip={stage='cooldown',entered=true}}}))
end
