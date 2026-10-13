## Owns the buffers shared with Java and runs the folk policies each tick.

import bridge, policy

var world, actions: Buffer

proc bindBuffers*(worldBuf: pointer, worldBufLen: int, actionBuf: pointer, actionBufLen: int) =
  if worldBuf == nil or actionBuf == nil:
    raise newException(ValueError, "bindBuffers needs direct buffers")
  if worldBufLen < WorldBufferSize or actionBufLen < ActionBufferSize:
    raise newException(ValueError, "buffers smaller than the layout")
  world = cast[Buffer](worldBuf)
  actions = cast[Buffer](actionBuf)

proc tick*() =
  if world != nil:
    policy.tick(world, actions)

proc reset*() =
  world = nil
  actions = nil
