import
  std/[json, os],
  memories

const
  Alice="11111111-1111-1111-1111-111111111111"
  Bob="22222222-2222-2222-2222-222222222222"

let directory=getTempDir()/("wayfolk-memories-" & $getCurrentProcessId())
createDir(directory)

proc run(actor,tool:string,args:JsonNode,privateChannel=false,access=""):JsonNode =
  ## Exercise the persisted store through its public worker entrypoint.
  execute(directory,"Wayfarer",actor,if actor==Alice:"Alice" else:"Bob",privateChannel,access,tool,args,"forget this fact")

proc recall(actor=Alice,privateChannel=false):JsonNode =
  ## Reopen the canonical file for every read, just as a cold worker does.
  run(actor,"recall_memory",%*{"query":""},privateChannel)["facts"]

doAssert recall().len==0
let shared= %*{"key":"building supplies","value":"north chest","scope":"shared"}
try:
  discard run(Alice,"remember_fact",shared)
  doAssert false,"unrequested mutation was allowed"
except ValueError: discard
let saved=run(Alice,"remember_fact",shared,access="remember")
doAssert saved["durable"].getBool
doAssert recall(Bob)[0]["value"].getStr=="north chest"
discard run(Alice,"remember_fact",%*{"key":"visitor_meeting_point","value":"west door","scope":"shared"},access="remember")
doAssert run(Alice,"recall_memory",%*{"query":"visitor meeting point"})["facts"][0]["value"].getStr=="west door"
discard run(Alice,"forget_fact",%*{"key":"visitor_meeting_point","scope":"shared"},access="forget")
doAssert recall()[0]["source"].getStr=="Alice"
try:
  discard execute(directory,"Wayfarer",Alice,"Alice",false,"forget","forget_fact",
    %*{"key":"building supplies","scope":"shared"},"correct building supplies: west chest, not north chest")
  doAssert false,"a misclassified correction deleted the existing memory"
except ValueError: discard
doAssert recall()[0]["value"].getStr=="north chest"
discard run(Alice,"remember_fact",%*{"key":"Building Supplies","value":"west chest","scope":"shared"},access="remember")
doAssert recall().len==1
doAssert recall()[0]["value"].getStr=="west chest"
let privateFact= %*{"key":"secret","value":"hidden diamond chest","scope":"private"}
discard run(Alice,"remember_fact",privateFact,true,"remember")
doAssert recall().len==1
doAssert recall(Bob,true).len==1
doAssert recall(Alice,true).len==2
try:
  discard run(Alice,"remember_fact",shared,true,"remember")
  doAssert false,"private teaching escaped into shared scope"
except ValueError: discard
try:
  discard run(Alice,"forget_fact",%*{"key":"secret","scope":"private"},access="forget")
  doAssert false,"public turn changed private memory"
except ValueError: discard
doAssert not run(Bob,"forget_fact",%*{"key":"Building Supplies","scope":"shared"},access="forget")["deleted"].getBool
doAssert recall().len==1
doAssert run(Alice,"forget_fact",%*{"key":"secret","scope":"private"},true,"forget")["durable"].getBool
doAssert recall(Alice,true).len==1
doAssert run(Alice,"forget_fact",%*{"key":"building supplies","scope":"shared"},access="forget")["deleted"].getBool
doAssert recall().len==0
doAssert not run(Alice,"forget_fact",%*{"key":"building supplies","scope":"shared"},access="forget")["deleted"].getBool
for i in 0..<128:
  discard run(Alice,"remember_fact",%*{"key": "fact " & $i,"value":"retained","scope":"shared"},access="remember")
let full=readFile(directory/"Wayfarer.json")
try:
  discard run(Alice,"remember_fact",shared,access="remember")
  doAssert false,"full store silently evicted a fact"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")==full
writeFile(directory/"Wayfarer.json","broken json")
try:
  discard run(Alice,"remember_fact",shared,access="remember")
  doAssert false,"corrupt memory was overwritten"
except ValueError: discard
doAssert readFile(directory/"Wayfarer.json")=="broken json"
removeFile(directory/"Wayfarer.json")
writeFile(directory/"blocker","not a directory")
try:
  discard execute(directory/"blocker","Wayfarer",Alice,"Alice",false,"remember","remember_fact",shared)
  doAssert false,"failed write was acknowledged"
except OSError: discard
except IOError: discard
removeDir(directory)
