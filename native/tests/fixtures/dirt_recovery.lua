do
  local cut={x=-1,y=63,z=3,block='dirt',attempted=false}
  local feet={x=-.5,y=64,z=3.5,onGround=true}
  assert(nativeDirtUnderfoot(cut,feet))
  assert(nativeDirtReturnSupport(-1,63,3,feet))
  assert(not nativeDirtReturnSupport(-1,62,3,feet))
  assert(not nativeDirtUnderfoot(cut,{x=.5,y=64,z=3.5}))
  assert(nativeDirtStanceReached({x=-1,y=64,z=3},feet))
  assert(not nativeDirtStanceReached({x=-1,y=64,z=3},{x=-.5,y=64.3,z=3.5,onGround=true}))
  assert(nativeDirtCutRead(cut,{block='air'},false)=='dirtCutBlocked')
  cut.attempted=true
  assert(nativeDirtCutRead(cut,{block='air'},true)=='dirtPickupPending')
  assert(nativeTemporaryBlockMatches('dirt','grass_block',false))
  assert(not nativeTemporaryBlockMatches('dirt','grass_block',true))
  assert(not nativeTemporaryBlockMatches('dirt','stone',false))
  local bounds={-2,62,-2,2,68,2}
  local target={x=0,y=64,z=0}
  local actor={x=2.5,y=64,z=.5}
  local cells={['0,64,0']='dirt',['2,63,0']='stone',['1,64,0']='stone',
    ['1,65,0']='stone',['1,66,0']='stone',['1,67,0']='stone',['1,63,1']='stone'}
  local openings=nativeTemporaryRecoveryStances(bounds,cells,target,actor,1.62,4.5)
  assert(#openings==1 and openings[1].x==1 and openings[1].y==64 and openings[1].z==1)
  local soil={block='dirt',fluidAdjacent=false,fallingAbove=false,neighborsStable=true,requiresTool=false}
  assert(nativeDirtCutRead(cut,soil,false)=='dirtReadyToBreak')
  assert(nativeDirtCutRead(cut,soil,true)=='dirtCutBlocked')
  soil.fluidAdjacent=true
  assert(nativeDirtCutRead(cut,soil,false)=='dirtCutBlocked')
  assert(nativeDirtPickupConfirmed(2,3) and not nativeDirtPickupConfirmed(2,4))
end
