local nextStep=nativeNextPortalRunStep
local r={id=9,kind='portal',status='working',actor='owner',recipient='recipient',exact=true,
  target={x=8.5,y=64,z=12.5}}
assert(nextStep(r,r,0,true,'world is unavailable').problem=='world is unavailable')
assert(nextStep(r,r,0,true,nil,nil,{dimension='minecraft:the_nether'}).problem
  =='portal construction needs the known Overworld worksite')
local step=nextStep(r,r,0,true,nil,nil,{dimension='minecraft:overworld'})
assert(step.action=='resolveTransfer')
assert(nextStep(r,r,step.ordinal,false,'pending transfer').problem=='pending transfer')
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='reserve')
assert(nextStep(r,r,step.ordinal,true).problem=='the retained portal site is unavailable')
r.buildingId='portal_9'
r.portal={x=8,y=63,z=12}
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='supply')
local failed=nextStep(r,r,step.ordinal,false,'need obsidian','actual prerequisite')
assert(failed.problem=='need obsidian' and failed.notice=='actual prerequisite')
local changed={id=9,kind='portal',status='working',actor='owner',recipient='someone else',target=r.target,
  exact=true,buildingId=r.buildingId,portal=r.portal}
assert(nextStep(r,changed,step.ordinal,true).problem=='the portal construction has no matching accepted request')
changed.recipient=r.recipient
changed.portal={x=9,y=63,z=12}
assert(nextStep(r,changed,step.ordinal,true).problem=='the accepted portal frame changed during construction')
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='frame')
r.portal.framed=true
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='light')
assert(nextStep(r,r,step.ordinal,true).problem)
r.portal.lit=true
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='approach' and step.approach.x==9.5 and step.approach.z==10.5)
assert(nextStep(r,r,step.ordinal,false).problem=='the lit portal still needs a verified safe approach')
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='verify')
assert(nextStep(r,r,step.ordinal,false,'the confirmed portal frame changed').problem
  =='the confirmed portal frame changed')
step=nextStep(r,r,step.ordinal,true)
assert(step.action=='register')
assert(nextStep(r,r,step.ordinal,true).done)
return 'passed'
