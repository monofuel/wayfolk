import
  std/[json, monotimes, os, strutils, times],
  folks, chattools

proc answer(message, hint: string, includeStatus=false, requireObservation=false): string =
  ## Exercise the real chat worker through Azem with a specific human message.
  folks.onChat("monofuel",message)
  folks.reply("Wayfarer",hint,message,includeStatus,requireObservation)
  let started=getMonoTime()
  while getMonoTime()-started<initDuration(seconds=60):
    for request in chattools.poll():
      chattools.respond(request,if request.name=="inspect_farm":
          %*{"ok":true,"complete":true,"planted_wheat":8,"mature_wheat":0,"observed_at_tick":100}
        else: %*{"ok":false,"complete":false,"error":"fixture observation is unavailable"})
    if folks.pendingReplies()>0:
      let response=folks.takeReply()
      doAssert not response.isError,response.text
      doAssert response.folk=="Wayfarer"
      doAssert response.text.len in 1..256
      echo (getMonoTime()-started).inMilliseconds," ms: <monofuel> ",message,"\n<Wayfarer> ",response.text
      return response.text
    sleep(10)
  raise newException(ValueError,"chat reply timed out")

folks.start()
folks.addFolk("Wayfarer")
folks.setStatus("Wayfarer","checking torch fuel and post placement")
for _ in 0..4:
  folks.say("Wayfarer","I can't finish this chore: cannot aim at mature wheat")
  discard folks.takeReply()

var recentQuestion=0
for i,message in ["I am a dwarf, diggy diggy hole","diggy diggy hole!",
    "hello world! how's your day going?","Peaceful mode is so relaxing.",
    "hunting for sugar cane","no I mean I'm hunting for sugar cane, not asking you to"]:
  let response=answer(message,"Respond naturally to the conversation. Join a joke or playful chant. " &
    "Do not give a task update, make a new plan, or invent work you are doing.")
  let plain=response.toLowerAscii
  doAssert not plain.startsWith("checking "),response
  for ungrounded in ["found some near the pond","mining's been productive","post placement spots","farm bounds","i've been digging",
      "i'll grab","keep an eye out","base is tidy","sun's up","checked storage","tended the field"]:
    doAssert ungrounded notin plain,response
  if '?' in response:
    doAssert recentQuestion==0 or i+1-recentQuestion>=4,"too many follow-up questions"
    recentQuestion=i+1

let music=answer("do you like low roar","Chat about music as a fellow player.")
for disclaimer in ["don't have ears","as an ai","cannot listen","no personal preferences"]:
  doAssert disclaimer notin music.toLowerAscii,music

let response=answer("how is the wheat farm doing?","Use inspect_farm before answering.",false,true)
let plain=response.toLowerAscii
doAssert "eight" in plain or "8" in plain or "matur" in plain or "grow" in plain,response
doAssert "harvested" notin plain and "ready to harvest" notin plain,response

folks.requestQuiescence()
while not folks.quiescent(): sleep(1)
folks.requestStop()
while not folks.stopped(): sleep(1)
folks.shutdown()
echo "ok"
