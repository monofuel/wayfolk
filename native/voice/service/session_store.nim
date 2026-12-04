## Persist paired browser sessions across a server restart.

import
  std/[options, os, posix],
  jsony

type
  SavedVoiceSession* = object
    id*, tokenHash*, playerUuid*, playerName*, bot*, botName*: string
    pairedAt*, expiresAt*: int64

  VoiceStore = object
    schema: int
    sessions: Option[seq[SavedVoiceSession]]

const StoreLimit = 1_048_576

proc storeDocument*(sessions: seq[SavedVoiceSession]): string =
  ## Encode the existing versioned store without browser tokens or pairing codes.
  toJson(VoiceStore(schema: 1, sessions: some(sessions)))

proc readVoiceStore*(directory: string): seq[SavedVoiceSession] =
  ## Restore the existing format, failing before installing unreadable sessions.
  let path = directory / "sessions.json"
  if directory == "" or not fileExists(path): return
  if getFileSize(path) > StoreLimit:
    raise newException(ValueError, "voice session store exceeds its size limit")
  let store = fromJson(readFile(path), VoiceStore)
  if store.schema != 1 or store.sessions.isNone:
    raise newException(ValueError, "voice session store is unreadable")
  store.sessions.get()

proc syncDirectory(path: string) =
  ## Make a completed session-store rename durable.
  let handle = posix.open(path.cstring, O_RDONLY)
  if handle < 0: raiseOSError(osLastError())
  defer: discard posix.close(handle)
  if fsync(handle) != 0: raiseOSError(osLastError())

proc writeVoiceStore*(directory, contents: string) =
  ## Atomically replace the store and synchronize the file and directory.
  createDir(directory)
  let path = directory / "sessions.json"
  var file = open(path & ".tmp", fmWrite)
  try:
    file.write(contents)
    file.flushFile()
    if fsync(file.getFileHandle()) != 0: raiseOSError(osLastError())
  finally:
    file.close()
  moveFile(path & ".tmp", path)
  syncDirectory(directory)
