## Typed companion replies retained in the existing checkpoint format.

import
  std/options,
  jsony,
  wire_fields

type
  AgentReply* = object
    action*, text*: Option[string]

  SavedAgentReply* = distinct Option[AgentReply]

proc agentReply*(text: string): SavedAgentReply =
  ## Construct the reply delivered to the companion's original conversation.
  SavedAgentReply(some(AgentReply(action: some("reply"), text: some(text))))

proc replyValue*(reply: SavedAgentReply): Option[AgentReply] =
  ## Read the optional reply after decoding its checkpoint representation.
  Option[AgentReply](reply)

proc replyText*(reply: SavedAgentReply): string =
  ## Read the player-facing text from a queued agent reply, if it supplied one.
  reply.replyValue().get(AgentReply()).text.get("")

proc readAgentReply*(encoded: string): SavedAgentReply =
  ## Older retired planner events may carry no reply object.
  if encoded.len > 0 and encoded[0] == '{':
    result = SavedAgentReply(some(fromJson(encoded, AgentReply)))

proc replyWire*(reply: SavedAgentReply): string =
  ## Encode the legacy inner JSON object or empty string.
  let value = reply.replyValue()
  if value.isSome:
    result.dumpPresent(value.get())

proc parseHook*(input: string, offset: var int, reply: var SavedAgentReply) =
  ## Read pending conversation replies from existing chat checkpoints.
  var encoded: string
  input.parseHook(offset, encoded)
  reply = readAgentReply(encoded)

proc dumpHook*(output: var string, reply: SavedAgentReply) =
  ## Preserve the checkpoint string while keeping the runtime object typed.
  output.dumpHook(reply.replyWire())
