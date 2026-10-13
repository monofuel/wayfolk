import std/[monotimes, os, times], decide

start()
proc ask(text: string): string =
  ask(DecisionJob(folk: "Wayfarer", key: "intent",
    instructions: "Decide what the speaker is asking Wayfarer to do.",
    state: "Chat: <monofuel> " & text,
    options: @[("follow", "keep walking after the speaker wherever they go"),
      ("come", "walk over to the speaker once, then wait there"),
      ("stay", "stop and wait where you are"),
      ("idle", "no request, just chatting")]))
  let t0 = getMonoTime()
  while true:
    for d in poll():
      doAssert d.error == "", d.error
      echo (getMonoTime() - t0).inMilliseconds, " ms: ", text, " -> ", d.choice
      return d.choice
    doAssert getMonoTime() - t0 < initDuration(seconds = 60), "no decision"
    sleep(10)

doAssert ask("hey Wayfarer, follow me") == "follow"
doAssert ask("Wayfarer, wait here while I grab some iron") == "stay"
requestQuiescence()
while not quiescent(): sleep(1)
requestStop()
while not stopped(): sleep(1)
shutdown()
echo "ok"
