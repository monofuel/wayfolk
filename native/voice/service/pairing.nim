## Pairing codes and bearer tokens for browser voice sessions.

import
  std/[base64, strutils, sysrand],
  crunchy

const
  CodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  CodeLength* = 8

proc randomBytes(count: int): seq[byte] =
  ## Get random bytes from the operating system.
  result = newSeq[byte](count)
  if not urandom(result): raise newException(OSError, "secure random source unavailable")

proc hex(bytes: openArray[byte]): string =
  ## Use lowercase hexadecimal for identifiers and digests.
  for b in bytes: result.add b.toHex(2).toLowerAscii

proc newSessionId*(): string =
  ## Create the session's 128-bit public identifier.
  hex(randomBytes(16))

proc newToken*(): string =
  ## Create a 256-bit bearer token for URLs and headers.
  encode(randomBytes(32), safe = true).strip(chars = {'='})

proc newCode*(): string =
  ## Create an eight-character pairing code without ambiguous characters.
  for b in randomBytes(CodeLength): result.add CodeAlphabet[b.int mod CodeAlphabet.len]

proc displayCode*(code: string): string =
  ## Show the code in two groups for typing it into Minecraft.
  code[0 ..< 4] & "-" & code[4 .. ^1]

proc normalizeCode*(code: string): string =
  ## Accept letters in either case, with or without the display separator.
  for c in code.toUpperAscii:
    if c != '-' and c != ' ': result.add c

proc tokenHash*(token: string): string =
  ## Store only a SHA-256 digest of a browser's bearer token.
  hex(sha256(token))
