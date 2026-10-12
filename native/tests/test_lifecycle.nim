import
  folks, decide

for _ in 0 ..< 100:
  folks.start()
  decide.start()
  folks.addFolk("Wayfarer")
  folks.say("Wayfarer", "ready")
  doAssert folks.pendingReplies() == 1
  folks.shutdown()
  decide.shutdown()
  folks.shutdown()
  decide.shutdown()
  doAssert folks.pendingReplies() == 0
  doAssert decide.poll().len == 0
