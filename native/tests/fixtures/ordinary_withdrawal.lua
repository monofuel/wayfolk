do
  local source={
    {item='stick',slot=1,count=64},
    {item='coal',slot=2,count=8,custom=true},
    {item='coal',slot=3,count=2,custom=false},
    {item='coal',slot=5,count=6,custom=false},
  }
  local checked={}
  local function eligible(row)
    checked[#checked+1]=row
    return row.slot~=3
  end
  local plan,keep=nativeObservedOrdinaryWithdrawals(source,'coal',4,3,eligible)
  assert(#checked==3 and checked[1]==source[2] and checked[2]==source[3] and checked[3]==source[4])
  assert(#plan==1 and plan[1].slot==5 and plan[1].count==3 and plan[1].held==3 and keep==0)
  assert(nativeConfirmedWithdrawalSlot(source,'coal',plan[1])==source[4])
  local all=nativeObservedOrdinaryWithdrawals(source,'coal',4,3)
  assert(#all==1 and all[1].slot==5 and all[1].count==4 and all[1].held==1)
  local unknown={item='coal',slot=6,count=7}
  source[5]=unknown
  local issue
  plan,keep,issue=nativeObservedOrdinaryWithdrawals(source,'coal',4,3,eligible)
  assert(not plan and not keep and issue=='supply stack metadata is unavailable')
  assert(not nativeConfirmedWithdrawalSlot(source,'coal',{slot=6,count=1}))
  source[4].count=5
  assert(not nativeConfirmedWithdrawalSlot(source,'coal',{slot=5,count=3,held=3}))
  source[4].count=6
  source[4].custom=true
  assert(not nativeConfirmedWithdrawalSlot(source,'coal',{slot=5,count=3,held=3}))
  assert(nativeMatchesWithdrawalContainer({block='chest',containerSlots=54},{block='chest',containerSlots=54}))
  assert(not nativeMatchesWithdrawalContainer({block='chest',containerSlots=54},{block='chest',containerSlots=27}))
  assert(not nativeMatchesWithdrawalContainer({block='chest',containerSlots=27},{block='barrel',containerSlots=27}))
end

do
  local near={x=3,y=64,z=8,count=6}
  local otherLid={x=4,y=64,z=8,count=6}
  local distant={x=40,y=64,z=8,count=2}
  local unavailable={x=7,y=64,z=8,count=3}
  local anotherItemAtUnavailable={x=7,y=64,z=8,count=5}
  local supplies={
    coal={chests={unavailable,near,otherLid,distant},count=17},
    stick={chests={anotherItemAtUnavailable},count=5},
  }
  local entry=supplies.coal
  local scan,declined={deficit=2,keep=7},{}
  assert(nativeNextOrdinarySource(scan,entry)==unavailable)
  local absent,why=nativePlanOrdinarySource(scan,unavailable,{},'coal')
  assert(not absent and why=='the supply chest is unavailable' and scan.connections==nil)
  nativeRejectOrdinarySource(scan,supplies,unavailable,'path was blocked',declined)
  nativeRejectOrdinarySource(scan,supplies,unavailable,'a later refusal',declined)
  assert(scan.reason=='path was blocked' and declined['7,64,8']==unavailable)
  assert(entry.count==14 and unavailable.count==0 and supplies.stick.count==0 and near.count==6)

  assert(nativeNextOrdinarySource(scan,entry)==near)
  local joined={block='chest',containerSlots=54,chestPeer=otherLid,
    items={{item='coal',slot=3,count=6,custom=false}}}
  assert(#nativePlanOrdinarySource(scan,near,joined,'coal')==0 and scan.keep==1)
  assert(nativeNextOrdinarySource(scan,entry)==otherLid)
  local reverse={block='chest',containerSlots=54,chestPeer=near,items=joined.items}
  assert(#nativePlanOrdinarySource(scan,otherLid,reverse,'coal')==0 and scan.keep==1)
  local split={block='chest',containerSlots=27,items=joined.items}
  local compatible,issue=nativeRecheckOrdinarySource(scan.connections,near,joined,split)
  assert(not compatible and issue=='the supply chest changed')
  local rejoined={block='chest',containerSlots=54,chestPeer=unavailable,items=joined.items}
  compatible,issue=nativeRecheckOrdinarySource(scan.connections,near,joined,rejoined)
  assert(not compatible and issue=='the chest connection changed during the inventory check')
  assert(nativeRecheckOrdinarySource(scan.connections,near,joined,joined))
  local craftConnections={}
  assert(nativeFirstStockRead(craftConnections,'3,64,8',otherLid))
  compatible,issue=nativeRecheckOrdinarySource(craftConnections,near,joined,rejoined)
  assert(not compatible and issue=='the chest connection changed during the inventory check')

  assert(nativeNextOrdinarySource(scan,entry)==distant)
  local fresh={block='chest',containerSlots=27,items={{item='coal',slot=0,count=2,custom=false}}}
  local plan=nativePlanOrdinarySource(scan,distant,fresh,'coal')
  assert(#plan==1 and plan[1].slot==0 and plan[1].count==1 and plan[1].held==1 and scan.keep==0)
  assert(scan.deficit==2)
  scan.deficit=1
  assert(not nativeNextOrdinarySource(scan,entry))

  local completed={deficit=0,keep=0}
  assert(not nativeNextOrdinarySource(completed,entry) and completed.ordinal==nil)
  local reserveOnly={deficit=0,keep=1}
  assert(nativeNextOrdinarySource(reserveOnly,entry)==unavailable)
  assert(#nativePlanOrdinarySource(reserveOnly,unavailable,{items={}},'coal')==0 and reserveOnly.keep==1)
end

do
  local depleted={x=1,y=64,z=8,count=0}
  local blocked={x=2,y=64,z=8,count=2}
  local changed={x=3,y=64,z=8,count=6}
  local joined={x=4,y=64,z=8,count=2}
  local peer={x=5,y=64,z=8,count=2}
  local entry={count=12,chests={depleted,blocked,changed,joined,peer}}
  local supplies={oak_planks=entry}
  local excluded={}
  local scan=nativeStartRecipeSource(4,2,1,excluded)
  assert(scan.deficit==5 and scan.keep==0 and not scan.replan)
  assert(nativeNextOrdinarySource(scan,entry)==blocked)
  nativeRejectOrdinarySource(scan,supplies,blocked,'path blocked',excluded)
  assert(scan.replan and scan.reason=='path blocked' and excluded['2,64,8']==blocked)
  assert(blocked.count==0 and entry.count==10)
  nativeRejectOrdinarySource(scan,supplies,blocked,'container unavailable',excluded)
  assert(scan.reason=='container unavailable' and entry.count==10)

  assert(nativeNextOrdinarySource(scan,entry)==changed)
  local view={items={
    {item='oak_planks',slot=1,count=4,custom=true},
    {item='oak_planks',slot=5,count=3,custom=false},
  }}
  local takes=nativePlanOrdinarySource(scan,changed,view,'oak_planks',nil,entry)
  assert(#takes==1 and takes[1].count==3 and takes[1].slot==5 and not takes[1].held)
  assert(changed.count==3 and entry.count==7 and scan.deficit==5)
  nativeApplyRecipeSourceTransfer(scan,entry,changed,view,2)
  assert(changed.count==1 and entry.count==5 and scan.deficit==3)

  assert(nativeNextOrdinarySource(scan,entry)==joined)
  local combined={chestPeer=peer,items={{item='oak_planks',slot=0,count=3,custom=false}}}
  takes=nativePlanOrdinarySource(scan,joined,combined,'oak_planks',nil,entry)
  assert(#takes==1 and takes[1].count==3 and joined.count==2 and entry.count==5)
  nativeApplyRecipeSourceTransfer(scan,entry,joined,combined,1)
  assert(joined.count==2 and peer.count==2 and entry.count==5 and scan.deficit==2)
  assert(nativeNextOrdinarySource(scan,entry)==peer)
  assert(#nativePlanOrdinarySource(scan,peer,{chestPeer=joined,items=combined.items},'oak_planks',nil,entry)==0)
  assert(not nativeNextOrdinarySource(scan,entry))

  local refreshed={x=7,y=64,z=8,count=4}
  local material={count=4,chests={refreshed}}
  scan=nativeStartRecipeSource(4,0,0,excluded)
  assert(nativeNextOrdinarySource(scan,material)==refreshed)
  local empty={items={}}
  assert(#nativePlanOrdinarySource(scan,refreshed,empty,'oak_planks',nil,material)==0)
  assert(scan.replan and not scan.reason and refreshed.count==0 and material.count==0)
  refreshed.count=4
  material.count=4
  scan=nativeStartRecipeSource(4,0,0)
  assert(#nativePlanOrdinarySource(scan,refreshed,empty,'oak_planks',nil,material)==0 and not scan.replan)
end

do
  local saved={item='oak_slab',held=3,reserved=6}
  local supply=nativeMaterialSupply('oak_slab',4,6,saved,true)
  assert(supply.item=='oak_slab' and supply.held==3 and supply.reserved==6 and supply.spendWorking)
  local legacy=nativeMaterialSupply('oak_slab',4,1,{item='oak_slab',held=1})
  assert(legacy.held==1 and legacy.reserved==1 and legacy.spendWorking==nil)
  local unknown,why=nativeMaterialSupply('oak_slab',nil,6,saved)
  assert(unknown==nil and why=='ordinary building inventory is unavailable')

  local work=nativeMaterialWithdrawal(supply,9,4)
  assert(work.remaining==8 and work.keepStored==3)
  assert(nativeMaterialWithdrawal(supply,9,12).remaining==0)
  assert(nativeMaterialWithdrawal({held=3},9,12).remaining==0)
  assert(not nativeMaterialWithdrawal({held=3},9,4))
  assert(not nativeMaterialWithdrawal(supply,9,2) and not nativeMaterialWithdrawal(supply,9,nil))
  assert(nativeMaterialReservationCurrent(supply,6) and nativeMaterialReservationCurrent(supply,5))
  assert(nativeMaterialReservationCurrent({reserved=6},6))
  assert(not nativeMaterialReservationCurrent(supply,7) and not nativeMaterialReservationCurrent({},0))

  assert(nativeConfirmMaterialWithdrawal(supply,9,4,2,6)==6)
  assert(nativeConfirmMaterialWithdrawal(supply,9,4,2,6)==6)
  assert(nativeConfirmMaterialWithdrawal(supply,9,4,0,6)==6)
  local missing,reason=nativeConfirmMaterialWithdrawal(supply,9,4,2,nil)
  assert(missing==nil and reason=='the retained building supplies changed')
  missing,reason=nativeConfirmMaterialWithdrawal(supply,9,4,5,12)
  assert(missing==nil and reason=='the ordinary withdrawal could not be confirmed')
  assert(supply.held==3 and supply.reserved==6)
end
