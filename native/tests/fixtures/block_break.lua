do
  local center=nativeBreakAim(1,64,2,'iron_ore')
  local snow=nativeBreakAim(1,64,2,'snow')
  assert(center.x==1.5 and center.y==64.5 and center.z==2.5)
  assert(snow.y==64.0625 and nativeBreakAim(1,64,2,'snow',64.25).y==64.25)
  assert(nativeClearableCover('spruce_leaves') and not nativeClearableCover('grass_block'))
  assert(not nativeClearableCover(nil))
  local leaf={x=1,y=64,z=1,block='spruce_leaves'}
  local cover=nativeBreakAction(1,64,2,leaf,nil,false,6)
  assert(cover.kind=='swing' and cover.z==1 and not cover.state.aimed and cover.state.misses==0)
  local exact=nativeBreakAction(1,64,2,leaf,{},false,6)
  assert(exact.kind=='wait' and exact.state.misses==7)
  local trunk={x=1,y=64,z=2,block='spruce_log'}
  local hit=nativeBreakAction(1,64,2,trunk,{},false,19)
  assert(hit.kind=='swing' and hit.state.aimed and hit.state.misses==0 and hit.z==2)
  assert(nativeBreakAction(1,64,2,nil,{},true,1).kind=='wait')
  assert(nativeBreakAction(1,64,2,leaf,nil,true,2).kind=='inspect')
  assert(nativeBreakAction(1,64,2,nil,{},false,19).kind=='missed')
end
