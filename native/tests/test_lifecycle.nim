import
  std/os,
  folks, decide

for _ in 0 ..< 1000:
  folks.start()
  decide.start()
  folks.addFolk("Wayfarer")
  folks.say("Wayfarer", "ready")
  doAssert folks.pendingReplies() == 1
  folks.requestQuiescence()
  decide.requestQuiescence()
  doAssert folks.quiescent() and decide.quiescent()
  folks.requestStop()
  decide.requestStop()
  while not folks.stopped() or not decide.stopped(): sleep(1)
  folks.shutdown()
  decide.shutdown()
  folks.shutdown()
  decide.shutdown()
  doAssert folks.pendingReplies() == 0
  doAssert decide.poll().len == 0
