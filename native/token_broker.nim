## Automatic Softmax token broker lease client for Wayfolk LLM and Voice workers (#151).
##
## Acquires and refreshes scoped API keys (e.g. `openrouter`) directly in memory via the
## token broker HTTP API (spec 0083 / 0151) using the enrolled client token at
## `~/.config/token-broker/token`. Vended API keys stay strictly in RAM and never touch
## disk, logs, or error messages.
##
## Disabled (no-op) unless `WAYFOLK_TOKEN_BROKER_SCOPE` is set, leaving local vLLM
## servers such as Snowhaven completely unaffected.

import
  std/[json, locks, os, posix, strformat, strutils, sysrand, times],
  crunchy, curly

const
  DefaultBrokerUrl* = "https://cdsrezebj75evx33ppyorn43ia0ayckl.lambda-url.us-east-1.on.aws"
  ProxyInjectedToken = "proxy-injected"
  DefaultEnvVar = "OPENROUTER_API_KEY"
  DefaultReason = "wayfolk minecraft server"
  DefaultRefreshMarginSec = 300'i64
  DefaultMinRetrySec = 15'i64
  DefaultRequestTimeoutSec = 20
  MaxRetry409Sec = 30.0

type
  BrokerLease* = object
    key*: string
    expiresAt*: string
    expiresAtUnix*: int64
    ttlSeconds*: int64
    generation*: int

var
  brokerLock: Lock
  cachedKey: string
  cachedExpiresAt: string
  cachedExpiresAtUnix: int64
  cachedGeneration: int
  lastAttemptUnix: int64
  lastFailedGen: int = -1

initLock(brokerLock)

proc hexLower(bytes: openArray[byte]): string =
  result = newStringOfCap(bytes.len * 2)
  for b in bytes:
    result.add b.toHex(2).toLowerAscii()

proc sha256Hex*(text: string): string =
  ## Lowercase SHA-256 hex digest matching Python hashlib.sha256().hexdigest().
  hexLower(sha256(text))

proc nowUnixSec(): int64 =
  getTime().toUnix()

proc tokenBrokerScope*(): string =
  getEnv("WAYFOLK_TOKEN_BROKER_SCOPE").strip()

proc tokenBrokerEnabled*(): bool =
  ## True when dynamic token broker lease management is enabled via environment.
  tokenBrokerScope().len > 0

proc isUnauthorizedModelError*(msg: string): bool =
  ## True when an upstream LLM or voice HTTP call failed with HTTP 401 Unauthorized.
  let low = msg.toLowerAscii()
  "http 401" in low or "status 401" in low or "401 unauthorized" in low

proc parseIso8601Utc*(text: string): int64 =
  ## Parse an ISO-8601 UTC timestamp like "2026-12-29T18:29:18Z" or "+00:00" to Unix seconds.
  ## Returns 0 if unparseable.
  var clean = text.strip()
  if clean.len < 19:
    return 0
  # Strip fractional seconds if present before Z or offset.
  let dot = clean.find('.')
  if dot >= 19:
    var tail = dot + 1
    while tail < clean.len and clean[tail] in {'0'..'9'}:
      inc tail
    clean = clean[0 ..< dot] & clean[tail .. ^1]
  for pattern in ["yyyy-MM-dd'T'HH:mm:ss'Z'", "yyyy-MM-dd'T'HH:mm:sszzz", "yyyy-MM-dd'T'HH:mm:ss"]:
    try:
      return parse(clean, pattern, utc()).toTime().toUnix()
    except TimeParseError:
      discard
  0

proc brokerUrl(): string =
  let raw = getEnv("WAYFOLK_TOKEN_BROKER_URL", getEnv("TOKEN_BROKER_URL", DefaultBrokerUrl)).strip()
  (if raw.len > 0: raw else: DefaultBrokerUrl).strip(leading = false, chars = {'/'})

proc brokerTokenFile(): string =
  let explicit = getEnv("WAYFOLK_TOKEN_BROKER_TOKEN_FILE").strip()
  if explicit.len > 0:
    return explicit
  getHomeDir() / ".config" / "token-broker" / "token"

proc brokerSessionDir(): string =
  let explicit = getEnv("WAYFOLK_TOKEN_BROKER_SESSION_DIR").strip()
  if explicit.len > 0:
    return explicit
  getHomeDir() / ".config" / "token-broker" / "sessions"

proc brokerEnvVar(): string =
  let v = getEnv("WAYFOLK_TOKEN_BROKER_ENV_VAR", DefaultEnvVar).strip()
  if v.len > 0: v else: DefaultEnvVar

proc brokerReason(): string =
  let r = getEnv("WAYFOLK_TOKEN_BROKER_REASON", DefaultReason).strip()
  if r.len > 0: r else: DefaultReason

proc refreshMarginSec(): int64 =
  try:
    max(0'i64, parseBiggestInt(getEnv("WAYFOLK_TOKEN_BROKER_REFRESH_MARGIN_SECONDS", $DefaultRefreshMarginSec).strip()))
  except ValueError:
    DefaultRefreshMarginSec

proc minRetrySec(): int64 =
  try:
    max(0'i64, parseBiggestInt(getEnv("WAYFOLK_TOKEN_BROKER_MIN_RETRY_SECONDS", $DefaultMinRetrySec).strip()))
  except ValueError:
    DefaultMinRetrySec

proc sessionLabel(): string =
  for envName in ["TOKEN_BROKER_SESSION_ID", "CODEX_THREAD_ID", "CODEX_SESSION_ID", "CLAUDE_CODE_SESSION_ID"]:
    let v = getEnv(envName).strip()
    if v.len > 0:
      return v
  "default"

proc loadOrCreateSessionCapability*(): string =
  ## Persist or read the private 256-bit session capability matching token_broker_client.py.
  let dir = brokerSessionDir()
  createDir(dir)
  discard chmod(dir.cstring, 0o700)
  let path = dir / sha256Hex(sessionLabel())
  if fileExists(path):
    let existing = readFile(path).strip()
    if existing.len > 0:
      return existing
  var buf = newSeq[byte](32)
  if not urandom(buf):
    raise newException(OSError, "secure random source unavailable for token broker session capability")
  let cap = hexLower(buf)
  let tmp = path & ".tmp." & $getCurrentProcessId()
  writeFile(tmp, cap & "\n")
  discard chmod(tmp.cstring, 0o600)
  moveFile(tmp, path)
  discard chmod(path.cstring, 0o600)
  cap

proc sessionIdForCapability*(capability: string): string =
  ## Match token_broker_client.py's `s2-` + first 60 hex chars of sha256(capability).
  "s2-" & sha256Hex(capability)[0 ..< 60]

proc readBrokerClientToken(): string =
  let fromEnv = getEnv("TOKEN_BROKER_TOKEN").strip()
  if fromEnv.len > 0:
    return fromEnv
  let path = brokerTokenFile()
  if fileExists(path):
    let text = readFile(path).strip()
    if text.len > 0:
      return text
  raise newException(IOError,
    "missing token broker client token; enroll via token_broker_client.py and save to " & path)

proc writeLeaseMetadata(scope, expiresAt, trigger: string, expiresAtUnix, ttlSec: int64, gen: int) =
  ## Write non-secret lease metadata for observability (never writes any API key or token).
  let statePath = getEnv("WAYFOLK_TOKEN_BROKER_STATE_FILE").strip()
  if statePath.len == 0:
    return
  try:
    createDir(statePath.parentDir())
    let doc = %*{
      "scope": scope,
      "expires_at": expiresAt,
      "expires_at_unix": expiresAtUnix,
      "ttl_seconds": ttlSec,
      "fetched_at": now().utc().format("yyyy-MM-dd'T'HH:mm:ss'Z'"),
      "fetched_at_unix": nowUnixSec(),
      "trigger": trigger,
      "generation": gen
    }
    let tmp = statePath & ".tmp"
    writeFile(tmp, doc.pretty() & "\n")
    moveFile(tmp, statePath)
  except CatchableError:
    discard

proc hasRetryAfterHeader(headers: HttpHeaders): bool =
  for entry in headers:
    if entry[0].toLowerAscii() == "retry-after" and entry[1].strip().len > 0:
      return true
  false

proc fetchBrokerLease*(trigger = "startup"): BrokerLease =
  ## Request a scoped credential directly from the Softmax token broker over HTTPS.
  let
    scope = tokenBrokerScope()
    envVar = brokerEnvVar()
    url = brokerUrl() & "/request"
    clientToken = readBrokerClientToken()
    capability = loadOrCreateSessionCapability()
    sid = sessionIdForCapability(capability)
    payload = $(%*{
      "scope": scope,
      "reason": brokerReason(),
      "session_id": sid,
      "resources": newJArray()
    })
  var headers: HttpHeaders
  headers["Content-Type"] = "application/json"
  headers["X-Token-Broker-Session"] = capability
  if clientToken != ProxyInjectedToken:
    headers["Authorization"] = "Bearer " & clientToken

  let curl = newCurly()
  defer: curl.close()
  let started = epochTime()
  var delaySec = 1.0
  var resp: curly.Response
  while true:
    resp = curl.post(url, headers, payload, timeout = DefaultRequestTimeoutSec)
    if resp.code == 409 and hasRetryAfterHeader(resp.headers) and
        (epochTime() - started + delaySec) <= MaxRetry409Sec:
      sleep(int(delaySec * 1000.0))
      delaySec = min(delaySec * 2.0, 8.0)
      continue
    break

  if resp.code != 200:
    # Never echo authorization headers or secrets; include only HTTP status and non-secret error detail.
    let detail = resp.body.strip()
    let shortDetail = if detail.len > 240: detail[0 ..< 240] else: detail
    raise newException(IOError, fmt"token broker returned HTTP {resp.code} for scope {scope}: {shortDetail}")

  let doc = parseJson(resp.body)
  let status = doc{"status"}.getStr()
  if status != "approved":
    raise newException(IOError, fmt"token broker scope {scope} returned status '{status}' (expected 'approved')")
  let envNode = doc{"env"}
  if envNode == nil or envNode.kind != JObject or not envNode.hasKey(envVar):
    raise newException(IOError, fmt"token broker response for scope {scope} omitted expected env var {envVar}")
  let secretVal = envNode[envVar].getStr().strip()
  if secretVal.len == 0:
    raise newException(IOError, fmt"token broker response for scope {scope} returned an empty {envVar}")

  let nowSec = nowUnixSec()
  let expiresAtStr = doc{"expires_at"}.getStr()
  let parsedExp = parseIso8601Utc(expiresAtStr)
  let ttlSec = doc{"ttl_seconds"}.getBiggestInt(doc{"expires_in_seconds"}.getBiggestInt(0))
  var expUnix: int64 = 0
  if parsedExp > 0 and ttlSec > 0:
    expUnix = min(parsedExp, nowSec + ttlSec)
  elif parsedExp > 0:
    expUnix = parsedExp
  elif ttlSec > 0:
    expUnix = nowSec + ttlSec
  else:
    # Conservative fallback if broker omits both expiry fields: refresh hourly.
    expUnix = nowSec + 3600

  let effectiveTtl = max(0'i64, expUnix - nowSec)
  result = BrokerLease(
    key: secretVal,
    expiresAt: expiresAtStr,
    expiresAtUnix: expUnix,
    ttlSeconds: effectiveTtl,
    generation: 0
  )

proc currentBrokerApiKey*(fallback: string): tuple[key: string, generation: int] {.gcsafe.} =
  ## Return the active in-memory broker API key, proactively refreshing before `expires_at`.
  ## When the broker is not enabled, returns `(fallback, 0)` with zero overhead.
  if not tokenBrokerEnabled():
    return (fallback, 0)
  let
    nowSec = nowUnixSec()
    margin = refreshMarginSec()
  {.cast(gcsafe).}:
    withLock brokerLock:
      if cachedKey.len > 0 and nowSec + margin < cachedExpiresAtUnix:
        return (cachedKey, cachedGeneration)
      let trigger = if cachedKey.len == 0: "startup" else: "expiry"
      if cachedKey.len > 0 and nowSec < cachedExpiresAtUnix and (nowSec - lastAttemptUnix) < minRetrySec():
        return (cachedKey, cachedGeneration)
      lastAttemptUnix = nowSec
      try:
        let lease = fetchBrokerLease(trigger)
        inc cachedGeneration
        cachedKey = lease.key
        cachedExpiresAt = lease.expiresAt
        cachedExpiresAtUnix = lease.expiresAtUnix
        lastFailedGen = -1
        writeLeaseMetadata(tokenBrokerScope(), lease.expiresAt, trigger, lease.expiresAtUnix, lease.ttlSeconds, cachedGeneration)
        stderr.writeLine(fmt"Wayfolk token broker: acquired {tokenBrokerScope()} lease (gen={cachedGeneration}, expires_at={lease.expiresAt}, ttl={lease.ttlSeconds}s, trigger={trigger})")
        return (cachedKey, cachedGeneration)
      except CatchableError as err:
        stderr.writeLine("Wayfolk token broker refresh failed (" & trigger & "): " & err.msg)
        if cachedKey.len > 0 and nowSec < cachedExpiresAtUnix:
          return (cachedKey, cachedGeneration)
        if fallback.len > 0 and fallback != "none" and fallback != "unused":
          return (fallback, cachedGeneration)
        raise

proc refreshBrokerApiKeyOnUnauthorized*(failedGen: int): tuple[refreshed: bool, key: string, generation: int] {.gcsafe.} =
  ## Reactively refresh the broker lease after an upstream HTTP 401.
  ## Deduplicates concurrent worker refreshes and enforces a bounded minimum retry interval.
  if not tokenBrokerEnabled():
    return (false, "", failedGen)
  let nowSec = nowUnixSec()
  {.cast(gcsafe).}:
    withLock brokerLock:
      if cachedKey.len > 0 and cachedGeneration > failedGen:
        return (true, cachedKey, cachedGeneration)
      if failedGen == lastFailedGen and (nowSec - lastAttemptUnix) < minRetrySec():
        return (false, cachedKey, cachedGeneration)
      lastAttemptUnix = nowSec
      lastFailedGen = failedGen
      try:
        let lease = fetchBrokerLease("http401")
        inc cachedGeneration
        cachedKey = lease.key
        cachedExpiresAt = lease.expiresAt
        cachedExpiresAtUnix = lease.expiresAtUnix
        writeLeaseMetadata(tokenBrokerScope(), lease.expiresAt, "http401", lease.expiresAtUnix, lease.ttlSeconds, cachedGeneration)
        stderr.writeLine(fmt"Wayfolk token broker: rotated {tokenBrokerScope()} lease after HTTP 401 (gen={cachedGeneration}, expires_at={lease.expiresAt}, ttl={lease.ttlSeconds}s)")
        return (true, cachedKey, cachedGeneration)
      except CatchableError as err:
        stderr.writeLine("Wayfolk token broker 401 refresh failed: " & err.msg)
        return (false, cachedKey, cachedGeneration)

proc resetTokenBrokerForTest*() {.gcsafe.} =
  ## Reset cached broker lease state between unit tests.
  {.cast(gcsafe).}:
    withLock brokerLock:
      cachedKey = ""
      cachedExpiresAt = ""
      cachedExpiresAtUnix = 0
      cachedGeneration = 0
      lastAttemptUnix = 0
      lastFailedGen = -1
