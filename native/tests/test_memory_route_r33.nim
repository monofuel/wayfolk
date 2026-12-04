## A memory command gets a memory tool in the same agent turn as other chat.
import
  std/strutils,
  bridge, policy, decide

var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks: int64

proc step() =
  ## Advance the production chat ingress and dispatcher.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)

proc lua(code: string): string =
  ## Inspect the fixture and fail explicitly on Lua errors.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc hear(message, access: string) =
  ## Verify the tool scope assigned to a normal chat without starting inference.
  let before = parseInt(lua("turns or 0"))
  heard(42, "Alice", message, "11111111-1111-1111-1111-111111111111")
  step()
  doAssert parseInt(lua("turns")) == before + 1
  doAssert lua("lastAccess") == access, message
  let key = lua("lastAgentKey")
  doAssert key.startsWith("agent:"), key
  deliverDecision(Decision(folk: "Probe", key: key,
    details: """{"action":"reply","text":"Fixture reply."}"""))
  step()
  doAssert lua("#(memory.get('requests') or {})") == "0"
  doAssert lua("#memory.get('pending_chats')") == "0"

w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0)+FolkEntityId, 7'i32)
w.write(folkSlot(0)+FolkPosY, 64.0)
w.write(folkSlot(0)+FolkOnGround, 1'u8)
policy.start("")
addFolk("Probe", 7)
step()
discard lua("""
update=function() end
decide=function() error('legacy classifier must not run') end
reply=function() error('agent turn must not open a separate reply') end
agentTurn=function(key, original, hint, actions, access)
  lastAgentKey, lastAccess=key,access
  turns=(turns or 0)+1
  return true
end
""")

for command in ["[Isolated mining rehearsal] Remember that this is our mine entrance.",
    "Please note that the north workshop holds spare tools.",
    "Save the fact that our workshop is at 12 64 10."]:
  hear(command, "remember")
hear("Forget the old workshop location.", "forget")

for ordinary in ["Do you remember that we discussed the mine?", "I remember that old workshop.",
    "Don't remember that detail.", "She said remember that location.",
    "What does 'remember that' mean?", "The sign says \"remember that the mine is dangerous\"."]:
  hear(ordinary, "")
policy.shutdown()
