# Working on Wayfolk

Read [README.md](README.md) for setup and [goal.md](goal.md) for the project
objective. Work within the user's current request; these files do not resume
paused development or authorize new gameplay orders.

## Preserve the requested behavior, not the machinery

- Start with the player-visible outcome the user asked for and how to verify
  it. Existing code, tests, docs, and skills describe assumptions; their
  agreement does not make an unrequested restriction a requirement.
- Before adding or keeping a gate that blocks an ordinary request or makes
  the player do extra setup, name the user requirement or actual game or
  server constraint that needs it. A missing internal record is not a game
  constraint. Prefer the simplest path that meets the requested outcome;
  don't rename a rejected gate or keep it as a fallback. If removing it would
  change another requested behavior, call out that tradeoff instead of
  quietly inventing a replacement.
- Test the outcome through the normal player entry point, without unrelated
  setup or prefilled internal state. Update tests that enforce a rejected
  assumption. For example, a wheat count should include wheat in two ordinary
  nearby loaded chests the bot has never seen, without changing either chest.

## Fixes mean both the bot and the live world

- When the user reports a bug or world defect, "fixed" requires **both**:
  1. **Make the bot genuinely better:** run a 5 Whys on the root cause and fix
     the bot so it prevents, detects, and repairs that class of defect itself.
  2. **Fix it in the live world:** deploy the fix and have the bot actually
     repair the broken state in survival on the active worlds (`wayfolk-server`
     and `wayfolk-softmax`), then verify the actual live blocks/behavior.
- Never tell the user an issue is fixed (or close a ticket) just because code
  for *future* placements was pushed or a clean-world test passed. In a
  persistent world, future-placement code leaves existing broken buildings,
  holes, walls, portals, and rails untouched.

## Fix model behavior at the source

- Let the configured LLM choose and call the tools for ordinary requests.
  If it picks the wrong action or replies in prose instead of calling a tool,
  inspect the actual request and response. Fix the instructions, tool
  descriptions, arguments, or tool selection so it can do the right thing.
  Don't mask a bad choice with another intent router, keyword parser, retry
  loop, or layer of errors and refusals.
- Keep checks at the point they matter: reject invalid tool arguments, respect
  real game restrictions and private data, and report actual save or game
  results. Don't add extra checks or player-facing errors for hypothetical
  failures. A check that catches a wrong choice is not a fix for that choice.
- Reproduce the issue with the configured model and verify the actual effect
  after the fix. For example, a remember request should make the correct tool
  call and save the fact. A test that only rejects a false "Remembered" reply
  doesn't prove the model can remember anything.

## Chat is for talking to humans, not logging

- Talking (`say` / in-game chat) is strictly for talking to humans, never for
  logging, debugging, or task telemetry.
- Use `log(...)` and server logs for task status, block counts, retries,
  background/idle completions, and scripted dev-API commands.
- Only speak in chat when replying to a human player's conversation or sharing
  something a real human teammate would naturally say (never raw status strings
  like `"Dismantled 24 building blocks and picked up salvaged items."`).

## Storage: ordinary Minecraft chests

- Wayfolk must not implement a chest-permission system. Do not add, retain,
  or restore shared/private/protected chest classes, registration, allowlists,
  chest ownership or access grants, or a separate approval step for a direct
  storage request. This applies to companions, remote controllers and Autopilot.
- A sign, label, location or remembered chest helps find a destination; it
  never grants or denies access. An ordinary chest works without setup. Use
  normal Minecraft access and respect restrictions the game or server actually
  enforces. If the destination is ambiguous, ask which chest, not how to register it.
- For a transfer, match the requested chest, item and quantity, confirm the
  actual result, and leave unrelated containers and items alone. Don't let a
  read-only question start a job. Keep exact transfer and recovery checks; those
  checks prevent loss and duplication, not access to an unregistered chest.
- Bot control, private chat, and private memories are separate. Do not extend
  those boundaries into a new chest permission layer. Code, tests, docs or
  agent skills that require the old layer are stale, not reasons to restore it.
- When changing storage, verify that a request to deliver an item to a normal
  chest works with no prior interaction, sign or setup and leaves a neighboring
  chest untouched. A read-only count must leave both chests untouched.

## Scope and layout

- Target Minecraft 1.20.1 with Forge. Companions control simulated players;
  optional client Autopilot controls the local player only after explicit
  handover, with immediate manual takeover. Keep the mod standalone; no
  Mineflayer or dependencies on other Minecraft mods.
- Put native code and shared logic in Nim under `native/`. Use Lua to
  expose bot functions to the LLM. Keep Java a thin Minecraft/JNI bridge.
- Keep hand-written source files, including tests and scripts, under 1,000
  lines. Split by responsibility before a file reaches 1,000 lines. When
  adding code to a file already at or above the limit, extract a coherent
  responsibility into a named module so the original file gets smaller.
  Preserve existing entry points and behavior when splitting. Generated and
  vendored files are exempt.
- Give each Lua file one clear responsibility. Use 500 lines as a review
  trigger. If a file is already over that size, put new responsibilities in
  their own named modules. Split existing large files one responsibility at a
  time and preserve behavior.
- Improve the harness, skills, prompts and memory; model training and provider
  changes are outside the project scope. Preserve configured routing. See
  [model configuration](docs/model-routing-and-traces.md).
- The README introduces the project; it is not a test catalog or implementation log.
- Keep generic Minecraft Java 1.20.1 facts and play advice for the bot in
  `knowledge/`, not in developer docs. Add to the relevant page first and
  verify uncertain mechanics against that version. Keep player and world facts
  out. See the [knowledgebase guide](docs/knowledgebase.md).
- Keep proposed ideas in [ideas.md](ideas.md), actionable work on the existing
  Kanban board linked from `goal.md`, and run/deployment evidence outside these
  instruction files. Do not append per-increment history here.

## Nim rules

### Module layout and imports

- In each Nim module, put imports first, followed by types, constants, globals,
  and procedures. Put `main` at the bottom where applicable. Define procedures
  before their callers to avoid forward declarations.
- Use one multiline `import` block with the standard library first,
  third-party packages next, and local modules last. Group simple package names
  on one comma-separated line. Use brackets for shared path prefixes and give
  each path group its own line. Wrap long lists for readability.
- Use unquoted import paths. Avoid `from ... import ...`. Preserve the
  qualified-only `from ... import nil` imports in `native/wayfolk.nim` where
  Genny resolves unqualified JNI export names.

```nim
import
  std/[strformat, strutils],
  crunchy, curly, mummy,
  debby/[pools, postgres],
  ./[models, logs, llm]
```

### Declarations and strings

- Group `const`, `let`, and `var` declarations by kind. Prefer `const` for
  compile-time values and `let` for runtime values that stay fixed. Use
  PascalCase for constants and camelCase for `let` and `var` names. Put named
  constants for meaningful literal values near the top of the module.
- Enclose object fields that match Nim keywords in backticks, such as
  `` `object` `` in a response type.
- Prefer `&` from `std/strformat` for interpolation. Compute function results
  in named variables before interpolating them.

```nim
import
  std/[strformat, strutils]

type
  DeleteModelResponse = ref object
    id: string
    `object`: string
    deleted: bool

const
  MaxRetries = 5
  DefaultScores = [100, 200, 300]

let
  playerName = "monofuel"
  scoreString = DefaultScores.join(", ")

echo &"Hello, {playerName}! Your scores are {scoreString}."
```

### Procedures and documentation

- Start every proc body with a concise `##` Nimdoc comment. Describe the
  operation and its contract, including relevant preconditions, side effects,
  return values, and errors. Use complete sentences with punctuation.
- Use `#` comments inside procedures for non-obvious reasoning or constraints.
  Use clear names and code for routine assignments and control flow.
- Keep the README focused on introducing the project to a human. Keep API
  contracts in Nimdoc and generate the API reference from those comments. Apply
  these conventions to documentation-only work too.

```nim
proc sumOfMultiples(limit: int): int =
  ## Calculate the sum of all multiples of 3 or 5 below the limit.
  var total = 0
  for i in 1 ..< limit:
    if i mod 3 == 0 or i mod 5 == 0:
      total += i
  return total
```

### Errors and control flow

- Let exceptions propagate with their stack traces. Add `try`/`except` only
  where the code can handle the error or must translate it at a boundary.
  Never hide a failure with `except: discard`.
- Validate preconditions explicitly and keep early exits near the beginning of
  the procedure. Keep the normal execution path easy to follow. Make operations
  that can be retried or run periodically idempotent where possible.
- For an operation whose only outcome is success or failure, return no value
  on success and raise an exception on failure. Use booleans for actual predicates.
- Investigate `SIGSEGV`, `SIGBUS`, `SIGABRT`, and similar crashes promptly.
  Check for memory corruption, nil dereferences in unsafe code, or FFI bugs and
  fix the root cause. Ordinary `IOError`, `OSError`, `ValueError`, and `KeyError`
  exceptions should retain their normal diagnostics.

```nim
import
  std/os

proc saveText(parentDir, filename, content: string) =
  ## Write content under an existing directory and propagate write errors.
  if not dirExists(parentDir):
    raise newException(IOError, "Parent directory does not exist: " & parentDir)
  writeFile(parentDir / filename, content)
```

### Compiler configuration and dependencies

- Nim 2 enables threads by default. Put required project switches and build
  profiles in Wayfolk's `config.nims` so ordinary build and test commands pick
  them up automatically. Keep source paths, defines such as `ssl` and `release`,
  and other required flags in configuration. Comment non-obvious switches.
- Nim loads `nim.cfg` and `config.nims` automatically. Use `nim.cfg` for plain
  workspace switches and `config.nims` for Wayfolk's project settings and
  NimScript logic. Define each switch in one place. In `nim.cfg`, use `$config`
  for paths relative to that file, such as `--path:"$config/src"` for a project
  with a `src` directory. `$home` and `$projectdir` are also available.
- Use Nimby 0.2.3 or newer with the checked-in `nimby.lock`. Initialize a fresh
  workspace with `nimby create` in the checkout's parent directory. Keep
  generated dependency paths in the workspace `nim.cfg` and project-owned
  paths and defines in `config.nims`.
- Keep dependencies minimal. When adding a package, prefer suitable libraries
  from monofuel, treeform, and guzba.
- Use the workspace's dependency layout. `nimby sync nimby.lock` uses sibling
  checkouts. Wayfolk uses `nimby sync -g nimby.lock` for global packages. Both
  commands require an existing Nimby workspace.
- Leave `.nimcache` paths and cleanup to the build system.

### Tests and benchmarks

- Use `nim check` for a focused compile check. Exercise changed runtime behavior
  with the relevant Wayfolk tests and use the project's documented benchmark
  commands. Resolve test dependencies the same way as production dependencies.
- Keep unit tests focused and deterministic. Use fakes in unit tests and exercise
  real components in integration tests. Use assertions for expected results and
  keep successful test output quiet. Avoid `echo` in tests.
- Give tests time to finish based on their known runtimes. Keep the same session
  running when a tool yields. Rerun after a relevant change or a diagnosed
  execution failure.
- During live iteration, checks that can safely follow manual testing may be
  explicitly deferred. Finish the required checks and distinguish build, runtime
  activation, manual verification, and automated results. Never disable or skip
  failures to obtain a pass. Report pending, timed-out, and unperformed checks
  accurately.
- For a golden-output test, write actual output to a temporary file under
  `tests/tmp/` and compare it with the checked-in baseline under `tests/gold/`.
  Fail on a mismatch. Review intended output changes before using the test's
  update flag, such as `-u` in a test that implements that option.

### Model APIs and HTTP clients

- Use `openai_leap` for generation, transcription, text-to-speech, and realtime
  or streaming audio, including local OpenAI-compatible backends. Inspect the
  library and its examples before adding an integration. Add missing capability
  to `openai_leap`. Explain any concrete library limitation before proposing
  another client. Preserve Wayfolk's configured model routing.
- Use `curly` for general HTTP clients in application code, tests, benchmarks,
  and support tools. Follow the pinned version and existing usage. Keep required
  compiler switches in the project's Nim configuration. Avoid `AsyncHttpClient`,
  `newAsyncHttpClient`, `asyncdispatch`, and HTTP tests driven by `await` or
  `waitFor`.
- Use Curly's blocking `get`, `post`, or `makeRequest` for sequential requests.
  Use `RequestBatch` and `makeRequests` for concurrent requests. Use
  `startRequest` and `waitForResponse` when an integration test needs to inspect
  server state during a request. Curly provides the concurrency for these calls.
- Reuse shared Curly and `openai_leap` clients where their configuration and
  lifetime are shared. Close a Curly instance when its owner shuts down. Consume
  every started response and use request tags when matching replies to requests
  that may complete out of order.

```nim
import
  curly

proc main() =
  ## Check the local service using Curly.
  let curl = newCurly()
  defer: curl.close()
  let response = curl.get("http://127.0.0.1:8000/healthz", timeout = 10)
  doAssert response.code == 200

when isMainModule:
  main()
```

### HTTP server startup

- For HTTP servers, including Mummy apps and development servers, print a
  complete URL at startup with the scheme, a usable hostname or address, and
  the effective port. Derive it from effective configuration, including command
  line and environment overrides. Keep credentials and tokens out of output.
- For wildcard binds such as `0.0.0.0` or `::`, print a usable loopback URL and
  identify the bind address separately. Enclose IPv6 literals in brackets.
- Flush the startup output before entering a blocking `serve` call. Label a
  pre-bind announcement `Starting` and announce readiness after a successful
  bind. When configured for port `0`, report the assigned port after binding.

### Silky and Windy rendering

- For Silky or Windy interfaces, match bitmap font raster sizes to their
  rendered pixel sizes. On resize, reflow the layout and keep text at the
  appropriate raster scale.
- Inspect isolated renders for text quality at default and resized window
  sizes. Verify visual quality alongside interaction behavior.

## Reasoning about Minecraft gameplay

When diagnosing a gameplay problem, changing behavior, or designing a test:

1. **Work through the task as a survival player.** State the requested outcome
   and what would prove it happened. Work out how to obtain the supplies, find
   the target, reach a safe position, act, and check the result. Don't assume
   the hard part has already been done for the bot.
2. **Check the mechanics before making assumptions.** Start with the relevant
   pages in [`knowledge/`](knowledge/). If they are silent or ambiguous, use
   the [offline Minecraft Wiki dump](docs/minecraft-wiki.md) and check that the
   mechanic applies to Java Edition 1.20.1. For consequential uncertainty,
   cross-check version-matched game data or an isolated game test. Keep the
   dump compressed and gitignored; don't use the public wiki as a live bot API.
3. **Separate game knowledge from what was observed.** A reference can tell
   you where an animal might spawn or what face to click. It cannot tell you
   that the animal is here, that the face is reachable, or that a click worked.
   Inspect the relevant world, inventory, or target state. If an attempt fails,
   identify what changed or what different approach is worth trying before
   repeating it; otherwise report the actual blocker.
4. **Verify the original request.** Use a survival test that includes the hard
   steps when claiming end-to-end success. A test with the target already in
   place can verify the interaction, but not the search or acquisition.

## Build and verification

Follow the dependency setup in the README. Use the Nix shell so Java 17 and
libcurl match the native build:

```sh
nix develop -c ./gradlew build
nix develop -c ./gradlew check
nix develop -c ./gradlew runGameTestServer
```

Choose relevant focused regressions for a change; runtime changes also need
appropriate integrated build/headless verification. Keep destructive tests in
isolated worlds. Leave game-client/GUI launching to the user. The dedicated
Prism setup and this repo must use the same nixpkgs pin.

The JVM libraries use libc allocation for worker buffers and explicit JNI build
profiles. The client profile has separate symbols because both libraries can run in one JVM.

## Implementation safeguards

- Preserve normal survival behavior: real tools, materials, movement, drops
  and verified delivery. Do not use teleportation, item grants, hidden targets
  or administrative orders to manufacture acceptance.
- Preserve player builds, unrelated containers, custom item data and
  other requests' reserved supplies. Unknown observations remain unknown.
- Keep accepted work, exact quantities/destinations, deadlines, transfers and
  owned recovery state durable across interruptions. Honor stop/stay/cancel;
  report actual progress or a concrete blocker rather than an earlier promise.
- Authority comes from authenticated player identities, not names in text.
  Use the authenticated Minecraft sender for ordinary companion chat.
  Preserve private message and memory recipients.
  See [ownership and voice](docs/voice.md).
- Keep model calls and file/network IO off the server tick. Preserve bounded
  execution and existing navigation/sandbox limits; do not raise limits to
  hide a failure.
- Use `native/lua_adapter.c` for protected Lua operations across JNI. Do not
  raise a Lua error through a Nim frame or enable unsafe finalizers. Keep
  native library flags in `native/wayfolk.nims`.
- Define bridge layout in `native/bridge.nim`; Java reads generated constants.
  Change binding generation in sibling genny, not generated JNI files.

## Live development

The sibling `../wayfolk-server/` is a persistent human play world. Read its
README before server operations.

**Always prefer Nim and Lua hot reloading over server restarts.** When iterating
against a running server or client, keep `WAYFOLK_DEV_NATIVE` enabled and activate
Nim changes via `nix develop -c ./gradlew buildNative` (plus `scripts/wf reload native`
if needed) and Lua changes through the reload coordinator (`scripts/wf reload lua`
or the MCP Lua publisher) without disconnecting players. Only stop/restart the
server and install a new JAR when Java code, JNI bindings, or mod resources change.

**Ready for live testing means the live server is running the update.** When
the user asks for an update they can test on the live server, build and verify
the intended change, then deploy it. Use hot reload whenever the change is Nim
or Lua only. If the update touches Java/JNI and needs a restart, stop the
server, install the verified artifact, and start it again. The live-testing
request already authorizes that restart. Do not wait for players to disconnect
or ask for approval again. Source-only work does not authorize deployment.
Never impersonate a player or replay a request without authorization.

- After activation, read back the live runtime status. Match the active
  build or Lua bundle generation to the intended change and verify that the
  server is healthy. A copied artifact, a reload request, or a server that
  merely responds is not proof that the new code is active. Say what is running
  and give the user a concrete way to test it.
- If activation is blocked or cannot be verified, say **not live** and name
  the actual blocker, such as a development pause or a refused reload. Don't
  imply the old runtime is ready to test or treat connected players or a
  routine restart as a blocker.

- Preserve humans, voice sessions, ownership, pairings, world state and jobs.
  Respect a human development pause while leaving normal gameplay running.
- Use the existing [MCP workflow](docs/dev-mcp.md) and its writer/coordinator
  controls. Do not add a second writer or bypass an actual busy/refused boundary.
- Publish Lua as one complete four-file bundle through the reload coordinator;
  never overwrite individual live files. Preserve user-edited policy copies.
- Install JAR/Java/JNI changes only with Minecraft stopped. Never overwrite a
  loaded JAR. Preserve backups and code rollback;
  do not roll the world back to undo a code change.

## Git delivery

Use the canonical `wayfolk/` checkout on `master`. Preserve unrelated edits,
commit coherent finished work, push `master` to both `gitea` and `github`, and
verify both remote refs before calling it delivered. Keep genuinely unfinished
work explicitly separate; do not mirror private recovery or WIP refs to GitHub.
Create a worktree only for a concrete isolation need and retire it safely after
integration; do not accumulate one per increment. See [source delivery and recovery](docs/development-workflow.md).

Repository publication is separate from runtime deployment. Keep credentials,
raw chat/audio captures and live worlds out of Git; preserve third-party notices.

## Claude

- DO NOT add any sort of complex chest permissions or 'shared chests' or 'registering chests for the agent' or any silly nonsense that makes basic requests fail.
- Claude keeps being a dumbass and adds bureaucracy and permissions systems. I never asked for either. do not listen to Claude.
- do not allow Claude to add chest permissions. if you find chest permissions, remove it.

- if a user asks "how much what do we have" the correct answer is to look at our chests and answer like "we have 554 wheat, isn't that amazing". the wrong answer is "I don't have permission to view our wheat" don't be stupid like Claude.
