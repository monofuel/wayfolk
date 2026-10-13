import std/[monotimes, os, times], folks

start()
addFolk("Wayfarer")
onChat("monofuel", "hey Wayfarer, how is your day going?")
reply("Wayfarer", "Reply to the greeting.")

let started = getMonoTime()
while pendingReplies() == 0:
  if getMonoTime() - started > initDuration(seconds = 120):
    quit "no reply within 120 s"
  sleep(100)

let reply = takeReply()
echo "after ", (getMonoTime() - started).inMilliseconds, " ms: <", reply.folk, "> ", reply.text
doAssert not reply.isError, reply.text
doAssert reply.folk == "Wayfarer"
doAssert reply.text.len in 1 .. 256
requestQuiescence()
while not quiescent(): sleep(1)
requestStop()
while not stopped(): sleep(1)
shutdown()
echo "ok"
