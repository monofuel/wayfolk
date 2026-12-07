do
  local frame={x=8,y=64,z=2,axis='x',lit=true}
  local feet={x=8.5,y=64,z=2.5}
  assert(nativeValidPortalContact(frame,'minecraft:overworld',100,99))
  assert(not nativeValidPortalContact(frame,'minecraft:overworld',100,100))
  assert(nativeValidPortalContact(frame,'minecraft:overworld',100.5,100))
  assert(not nativeValidPortalContact({x=8.0,y=64,z=2,axis='x'},'minecraft:overworld',100,99))
  assert(not nativeValidPortalContact({x=30000001,y=64,z=2,axis='x'},'minecraft:overworld',100,99))
  assert(not nativeValidPortalContact({x=8.5,y=64,z=2,axis='x'},'minecraft:overworld',100,99))
  assert(nativeObservedPortalContact(frame,feet,'nether_portal'))
  assert(not nativeObservedPortalContact(frame,feet,'air'))
  assert(not nativePortalContactShifted(feet,{x=8.6,y=64,z=2.5}))
  assert(nativePortalContactShifted(feet,{x=8.5,y=64.25,z=2.5}))
  assert(nativePortalDimensionRead('minecraft:the_nether','minecraft:overworld','minecraft:the_nether')=='portalDestination')
  assert(nativePortalDimensionRead('minecraft:the_end','minecraft:overworld','minecraft:the_nether')=='unexpectedDimension')
  assert(nativeReusablePortalEntry({kind='portal',status='done',portal=frame},feet))
  assert(not nativeReusablePortalEntry({kind='portal',status='working',portal=frame},feet))
  local distant={kind='portal',status='done',portal={x=155,y=64,z=7,lit=true}}
  assert(not nativeReusablePortalEntry(distant,feet))
  assert(nativeReusablePortalEntry(distant,feet,{exact=true,target={x=155,y=64,z=7}}))
  assert(nativeReusablePortalEntry(distant,feet,{exact=true,target={x=156.5,y=65,z=7.5}}))
  assert(not nativeReusablePortalEntry(distant,feet,{exact=true,target={x=155,y=64,z=8}}))
  assert(not nativeReusablePortalEntry({kind='portal',status='done',portal=frame},feet,{exact=true}))
end
