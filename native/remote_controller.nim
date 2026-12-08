## Thin off-server CLI controller using the unified RemoteBots HTTP API.
## Every action and Lua policy matches local server companions 1-to-1.

import
  std/[json, os, strutils],
  curly

const Usage = """
wayfolk-remote state
wayfolk-remote chests [item]
wayfolk-remote action '{"action":"harvest_trees","count":8}'
wayfolk-remote build house|crafting_building|storage_building
wayfolk-remote harvest [count]
wayfolk-remote lua "return bot.task().status"
wayfolk-remote policy PATH.lua
"""

proc request(methodName, path: string, body = ""): string =
  ## Send an authenticated loopback HTTP request to RemoteBots.
  let
    baseUrl = getEnv("WAYFOLK_REMOTE_URL", "http://127.0.0.1:8787").strip(leading = false, chars = {'/'})
    bot = getEnv("WAYFOLK_REMOTE_BOT")
    token = getEnv("WAYFOLK_REMOTE_TOKEN")
  if bot == "" or token == "":
    raise newException(ValueError, "Set WAYFOLK_REMOTE_BOT and WAYFOLK_REMOTE_TOKEN.")
  let curl = newCurly()
  defer: curl.close()
  var headers: HttpHeaders
  headers["Authorization"] = "Bearer " & token
  headers["Content-Type"] = "application/json"
  let url = baseUrl & "/v1/bots/" & bot & "/" & path
  let resp = curl.makeRequest(methodName, url, headers, body, timeout = 15)
  if resp.code notin 200..299:
    raise newException(IOError, "HTTP " & $resp.code & ": " & resp.body)
  resp.body

proc main() =
  ## Dispatch CLI subcommands to the unified remote bot HTTP endpoints.
  let args = commandLineParams()
  if args.len == 0:
    echo Usage
    quit 1
  case args[0]
  of "state":
    echo request("GET", "state")
  of "chests":
    let q = if args.len >= 2: "chests?item=" & args[1] else: "chests"
    echo request("GET", q)
  of "action":
    if args.len < 2: quit "Provide a JSON action payload."
    echo request("POST", "action", args[1])
  of "harvest":
    let count = if args.len >= 2: parseInt(args[1]) else: 8
    echo request("POST", "action", $(%*{"action": "harvest_trees", "count": count}))
  of "build":
    let kind = if args.len >= 2: args[1] else: "house"
    echo request("POST", "action", $(%*{"action": "build", "building": kind}))
  of "lua":
    if args.len < 2: quit "Provide Lua code."
    echo request("POST", "lua", $(%*{"code": args[1], "replace": false}))
  of "policy":
    if args.len < 2: quit "Provide path to a policy.lua file."
    echo request("POST", "lua", $(%*{"code": readFile(args[1]), "replace": true}))
  else:
    echo Usage
    quit 1

when isMainModule:
  main()
