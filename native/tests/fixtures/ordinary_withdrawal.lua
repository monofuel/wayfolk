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
