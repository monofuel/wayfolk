## Owns the buffers shared with Java and runs the folk policies each tick.

import bridge, policy

var world, actions: Buffer

proc bindBuffers*(worldBuf: pointer, worldBufLen: int, actionBuf: pointer, actionBufLen: int) =
  ## Bind validated Java direct buffers for the lifetime of the attached runtime.
  if worldBuf == nil or actionBuf == nil:
    raise newException(ValueError, "bindBuffers needs direct buffers")
  if worldBufLen < WorldBufferSize or actionBufLen < ActionBufferSize:
    raise newException(ValueError, "buffers smaller than the layout")
  world = cast[Buffer](worldBuf)
  actions = cast[Buffer](actionBuf)

proc tick*() =
  ## Use the current snapshot and writable action buffer once each game tick.
  if world != nil:
    policy.tick(world, actions)

proc reset*() =
  ## Release borrowed buffer references before the host discards them.
  world = nil
  actions = nil
