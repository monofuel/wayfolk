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
  local soil={block='dirt',fluidAdjacent=false,fallingAbove=false,neighborsStable=true,requiresTool=false}
  assert(nativeDirtCutRead(cut,soil,false)=='dirtReadyToBreak')
  assert(nativeDirtCutRead(cut,soil,true)=='dirtCutBlocked')
  soil.fluidAdjacent=true
  assert(nativeDirtCutRead(cut,soil,false)=='dirtCutBlocked')
  assert(nativeDirtPickupConfirmed(2,3) and not nativeDirtPickupConfirmed(2,4))
end
