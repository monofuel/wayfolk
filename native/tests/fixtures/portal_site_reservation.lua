local p={x=1,y=64,z=0}
local footprint=nativePortalFootprint(p)
local area={}
for x=footprint.x0,footprint.x1 do
  for z=footprint.z0,footprint.z1 do
    area[x..','..p.y..','..z]='cobblestone'
  end
end
local target={x=p.x+1.5,y=p.y+1,z=p.z+.5}
local receipt={obsidian={needed=14,fetched=3,used=0,baseline=2}}
local request={id=81,target=target,exact=true,materials=receipt,recipient='original owner'}
local buildings={}
assert(nativeBeginPortalSite(request).ground.x==p.x+1)
assert(not nativeReservePortalSite(request,buildings,p,area) and not request.portal and not buildings.portal_81)
request.exact=false
assert(not nativeReservePortalSite(request,buildings,p,nil) and not request.portal)
buildings.portal_81={portalRequest=80}
assert(not nativeReservePortalSite(request,buildings,p,area) and buildings.portal_81.portalRequest==80)
buildings.portal_81=nil
assert(nativeReservePortalSite(request,buildings,p,area))
local entry,frame=buildings.portal_81,request.portal
assert(entry.id=='portal_81' and entry.portalRequest==81 and entry.state=='planned'
  and entry.entrance.x==frame.x+1 and entry.entrance.y==frame.y and entry.entrance.z==frame.z-2
  and entry.footprint.x1==frame.footprint.x1 and #frame.cells==14)
assert(request.materials==receipt and request.target==target and request.recipient=='original owner')
frame.cells[1].placed=true
assert(not nativeBeginPortalSite(request) and nativeReservePortalSite(request,buildings,p,nil)
  and request.portal==frame and frame.cells[1].placed and buildings.portal_81==entry)
local interrupted={id=81,target=target,exact=false}
entry.savedExtension='keep this row'
assert(nativeReservePortalSite(interrupted,buildings,p,area) and interrupted.buildingId=='portal_81'
  and buildings.portal_81==entry and entry.savedExtension=='keep this row')
request.kind='portal'
assert(not nativeCompletePortalSite(request,buildings) and entry.state=='planned')
frame.framed,frame.lit=true,true
entry.portalRequest=80
assert(not nativeCompletePortalSite(request,buildings) and entry.state=='planned')
entry.portalRequest=81
entry.footprint.z1=entry.footprint.z1+1
assert(not nativeCompletePortalSite(request,buildings) and entry.state=='planned')
entry.footprint.z1=entry.footprint.z1-1
assert(nativeCompletePortalSite(request,buildings) and entry.state=='complete')
assert(nativeCompletePortalSite(request,buildings) and buildings.portal_81==entry
  and entry.savedExtension=='keep this row' and request.materials==receipt)
return 'passed'
