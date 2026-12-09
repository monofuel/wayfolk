## Serve bundled voice browser assets and validate authenticated request origins.

import
  std/strutils,
  mummy

const
  IndexHtml = staticRead("../web/index.html")
  AppJs = staticRead("../web/app.js")
  LlmsTxt = staticRead("../web/llms.txt")

proc bearer*(request: Request): string =
  ## Extract a bearer token from the Authorization header.
  for (key, value) in request.headers:
    if key.toLowerAscii == "authorization" and value.startsWith("Bearer "):
      return value[7 .. ^1].strip

proc header(request: Request, name: string): tuple[found: bool, value: string] =
  ## The single value of a request header; repeated headers count as absent.
  for (key, value) in request.headers:
    if key.cmpIgnoreCase(name) == 0:
      if result.found: return (false, "")
      result = (true, value)

proc loopbackHost(host: string): bool =
  ## True for a Host header naming this machine's loopback interface.
  var name = host
  if name.startsWith("["):
    let close = name.find(']')
    if close < 0: return false
    name = name[1 ..< close]
  else:
    let colon = name.rfind(':')
    if colon >= 0: name = name[0 ..< colon]
  name.toLowerAscii in ["127.0.0.1", "localhost", "::1"]

proc originAllowed*(request: Request, origins: openArray[string]): bool =
  ## Browsers attach Origin to every request that can change session state.
  ## Accept only an exact configured origin, or a loopback page served by this
  ## listener when none is configured. Missing, repeated and "null" origins
  ## are refused.
  let origin = request.header("Origin")
  if not origin.found or origin.value == "" or origin.value == "null": return false
  if origins.len > 0: return origin.value in origins
  let host = request.header("Host")
  host.found and host.value.loopbackHost and origin.value == "http://" & host.value

proc respondJson*(request: Request, code: int, body: string) =
  ## Send a session response without allowing the browser to store it.
  var headers: HttpHeaders
  headers["Content-Type"] = "application/json"
  headers["Cache-Control"] = "no-store"
  request.respond(code, headers, body)

proc respondAsset(request: Request, contentType, body: string) =
  ## Serve a bundled browser asset with its original content restrictions.
  var headers: HttpHeaders
  headers["Content-Type"] = contentType
  headers["Cache-Control"] = "no-store"
  headers["X-Content-Type-Options"] = "nosniff"
  headers["Referrer-Policy"] = "no-referrer"
  headers["Content-Security-Policy"] = "default-src 'self'; connect-src 'self'; media-src 'self' blob:; " &
    "style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'"
  request.respond(200, headers, body)

proc respondPublicVoiceAsset*(request: Request): bool =
  ## Handle the public UI assets and health endpoint before session dispatch.
  let path = request.path
  if path == "/" and request.httpMethod == "GET":
    request.respondAsset("text/html; charset=utf-8", IndexHtml)
  elif path == "/app.js" and request.httpMethod == "GET":
    request.respondAsset("text/javascript; charset=utf-8", AppJs)
  elif path == "/llms.txt" and request.httpMethod == "GET":
    request.respondAsset("text/plain; charset=utf-8", LlmsTxt)
  elif path == "/healthz":
    request.respond(200, emptyHttpHeaders(), "ok")
  else:
    return false
  true
