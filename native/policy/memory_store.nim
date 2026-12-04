## Save and restore dynamically named Lua memory under the existing file format.

import
  std/[json, os, strutils],
  jsony

type
  MemoryWrite* = object
    path: string
    document: JsonNode

  MemoryFile* = object
    document*: JsonNode
    fromBackup*: bool
    invalidRecords*: seq[string]

  MemoryWriteWire = object
    path, contents: string

const MaxMemoryBytes* = 65_536

proc memoryPath(directory, name: string): string =
  ## Resolve an existing folk name to its local memory path.
  if name.len notin 1..64 or not name.allCharsInSet({'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}):
    raise newException(ValueError, "invalid folk name for persistent memory")
  directory.parentDir / "memory" / (name & ".json")

proc memoryDocument*(text: string): JsonNode =
  ## Require a JSON object at the boundary of Lua's open-ended memory table.
  result = fromJson(text, JsonNode)
  if result.kind != JObject:
    raise newException(ValueError, "persistent memory must be an object")

proc readFolkMemory*(directory, name: string): MemoryFile =
  ## Read the current memory or recover its last valid predecessor.
  result.document = newJObject()
  let path = memoryPath(directory, name)
  for candidate in [path, path & ".previous"]:
    if not fileExists(candidate): continue
    try:
      if getFileSize(candidate) > MaxMemoryBytes:
        raise newException(ValueError, "persistent memory exceeds 64 KiB limit")
      result.document = memoryDocument(readFile(candidate))
      result.fromBackup = candidate != path
      return
    except CatchableError as error:
      result.invalidRecords.add error.msg

proc memoryWrite*(directory, name: string, document: JsonNode): MemoryWrite =
  ## Copy the current document so later changes do not affect an enqueued write.
  MemoryWrite(path: memoryPath(directory, name), document: document.copy())

proc memoryWriteWire*(write: MemoryWrite): string =
  ## Encode the existing request format accepted by the host file writer.
  toJson(MemoryWriteWire(path: write.path, contents: $write.document))

proc parseHook*(input: string, offset: var int, write: var MemoryWrite) =
  ## Restore the existing v2 checkpoint's serialized write envelope.
  var view: string
  input.parseHook(offset, view)
  let decoded = fromJson(view, MemoryWriteWire)
  write = MemoryWrite(path: decoded.path, document: memoryDocument(decoded.contents))

proc dumpHook*(text: var string, write: MemoryWrite) =
  ## Use the existing v2 write representation when exporting a checkpoint.
  text.dumpHook(memoryWriteWire(write))
