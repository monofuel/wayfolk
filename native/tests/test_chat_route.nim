import
  std/[monotimes, os, times],
  decide

proc classify(message: string): string =
  ## Route real player messages through the production decision worker on Azem.
  ask(DecisionJob(folk: "Wayfarer",key: "chat_route:fixture",
    instructions: "Classify a human message in Minecraft. Chat includes jokes, discoveries and descriptions of the human's own activity. " &
      "Status asks about the bot's work, shared supplies, growing crops or factual Minecraft knowledge such as recipes, ore levels or update history. Task explicitly asks the bot to perform a physical action in the game. " &
      "A report of what the human is doing never asks the bot to do it.",
    state: "The bot is Wayfarer, currently tending the shared base.\n<monofuel> " & message,
    options: @[("chat","ordinary conversation, jokes, discoveries or reports of the human's activity"),
      ("status","a question about the bot's work, shared base or factual Minecraft knowledge"),
      ("task","an explicit request for the bot to perform a physical action in the game")]))
  let deadline=getMonoTime()+initDuration(seconds=60)
  while getMonoTime()<deadline:
    for response in poll():
      doAssert response.error=="",response.error
      return response.choice
    sleep(10)
  raise newException(ValueError,"chat route timed out")

start()
for message in ["hunting for sugar cane","no I'm hunting for sugar cane, not asking you to",
    "diggy diggy hole!",
    "oh wow I found an underground chasm, I think it goes down to negative y levels",
    "I love your wheat farm!","please be chit chatty"]:
  doAssert classify(message)=="chat",message
for message in ["what are you doing right now?","is the wheat farm growing?",
    "when did they add polar bears to minecraft","what Y level is best for iron ore?","how much wheat is in our shared storage?",
    "What ingredients do I need to craft one iron pickaxe?"]:
  doAssert classify(message)=="status",message
for message in ["please find some sugar cane","hey Wayfarer follow me","stop what you're doing and wait here",
    "hey can you please make more torches, I ran out"]:
  doAssert classify(message)=="task",message
requestQuiescence()
while not quiescent(): sleep(1)
requestStop()
while not stopped(): sleep(1)
shutdown()
