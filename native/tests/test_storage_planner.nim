import
  std/[os, strutils],
  bridge, policy, decide

const Actor = "11111111-1111-1111-1111-111111111111"
const Other = "22222222-2222-2222-2222-222222222222"
const FirstChest = "33333333-3333-3333-3333-333333333333"
const SecondChest = "44444444-4444-4444-4444-444444444444"
var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](wb[0].addr)
let actions = cast[Buffer](ab[0].addr)
var tick: int64

proc step() =
  ## Advance the policy and apply queued conversation events.
  inc tick
  world.write(HeaderTick, tick)
  policy.tick(world, actions)

proc lua(code: string): string =
  ## Run a fixture or inspect actual policy memory, rejecting Lua errors.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc utter(text: string, actor = Actor): string =
  ## Send an authenticated private turn through the real policy event handler.
  heardPrivate("Probe", 42, "Alice", text, actor)
  step()
  lua("return requestedPlan or ''")

proc finish(key, details: string) =
  ## Inject a completed model result at the asynchronous policy boundary.
  deliverDecision(Decision(folk: "Probe", key: key, choice: "storage_plan", details: details))
  step()

world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 71.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start(if paramCount() > 0: paramStr(1) else: "")
addFolk("Probe", 7)
step()
discard lua("""
update=function() end
memory.set('storage',{food={{x=4,y=71,z=1,storageId='$1'},{x=40,y=71,z=1,storageId='$2'}},tools={{x=1,y=71,z=1}}})
planStorage=function(key) requestedPlan=key;return true end
say=function(text) said=text end
decide=function() return true end
""" % [FirstChest, SecondChest])
let question = utter("How much wheat do we have?")
doAssert question.startsWith("storage_plan:"), "stock question did not reach the tool-using planner"
finish(question, """{"action":"reply","text":"I counted 38 wheat in the shared chests."}""")
doAssert lua("return said").contains("38 wheat")
doAssert lua("return #(memory.get('requests') or {})") == "0"

const Proposal = """{"action":"propose_food","locations":[{"x":4,"y":71,"z":1,"storageId":"""" & FirstChest &
  """"},{"x":40,"y":71,"z":1,"storageId":"""" & SecondChest & """"}]}"""
proc offer(): string = utter("Can we work on organizing our chests better?")
proc noRequests(message: string) =
  doAssert lua("return #(memory.get('requests') or {})") == "0", message

finish(offer(), Proposal)
discard utter("No.")
discard utter("Go ahead")
noRequests("No did not retire the proposal")
finish(offer(), Proposal)
discard utter("Hello again")
discard utter("Go ahead")
noRequests("intervening chat did not retire the proposal")
finish(offer(), Proposal)
discard utter("Go ahead?")
discard utter("Go ahead")
noRequests("a question was treated as an exact confirmation or left the proposal open")
let superseded = offer()
discard utter("Hello again")
finish(superseded, Proposal)
discard utter("Go ahead")
noRequests("a late result opened a proposal for a superseded turn")
discard lua("memory.set('pending_chats',{})")

# A dropped same-conversation turn still makes the last proposal ambiguous.
finish(offer(), Proposal)
for _ in 0..<8: discard utter("Hello again", Other)
discard utter("Hello again")
discard lua("memory.set('pending_chats',{})")
discard utter("Go ahead")
noRequests("a queue-rejected turn did not retire the proposal")
discard lua("memory.set('pending_chats',{})")

let priorStockQuestion = utter("How much wheat do we have?")
finish(offer(), Proposal)
doAssert lua("return said").contains("go ahead"), "newer proposal was not sent"
finish(priorStockQuestion, """{"action":"reply","text":"I counted 38 wheat in the shared chests."}""")
discard utter("Go ahead")
noRequests("an intervening planner reply did not retire the proposal")
discard lua("memory.set('pending_chats',{})")

let invitation = utter("Can we work on organizing our chests better?")
doAssert invitation != question
finish(invitation, Proposal)
doAssert lua("return said").contains("?")
doAssert lua("return #(memory.get('requests') or {})") == "0"
discard utter("Go ahead", Other)
doAssert lua("return #(memory.get('requests') or {})") == "0", "another player approved the private proposal"
discard utter("Go ahead")
doAssert lua("return #(memory.get('requests') or {})") == "1"
doAssert lua("return memory.get('requests')[1].kind") == "consolidate_food"
doAssert lua("return #memory.get('requests')[1].locations") == "2"
discard utter("Go ahead")
doAssert lua("return #(memory.get('requests') or {})") == "1", "duplicate confirmation queued another job"

let delayed = utter("Consolidate the food stacks")
for _ in 0..<8: discard utter("Hello again")
doAssert lua("return #memory.get('pending_chats')") == "8"
discard utter("Stop")
doAssert lua("return memory.get('mode')") == "stay", "stop waited behind a full conversation queue"
doAssert lua("return #memory.get('pending_chats')") == "7", "stop did not retire the in-flight proposal"
finish(delayed, Proposal.replace("propose_food", "submit_food"))
doAssert lua("return #(memory.get('requests') or {})") == "1", "a late planner result overrode stop"

discard utter("Cancel the food consolidation")
doAssert lua("return memory.get('requests')[1].cancelRequested") == "true"
doAssert lua("return jobs.resumers.request({id=1})") == "true"
doAssert lua("return memory.get('requests')[1].status") == "cancelled", "cancelling before taking food did not close the job"

let command = utter("Could you please consolidate the food stacks?")
doAssert command != delayed
finish(command, Proposal.replace("propose_food", "submit_food"))
doAssert lua("return memory.get('requests')[2].status") == "queued", "an explicit request needed redundant approval"
echo "storage planner: immediate scoped confirmation, decline, stale turns, explicit work and stop passed"
