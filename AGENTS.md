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

- In each Nim module, put imports first, followed by types, constants, globals,
  and procedures. Put `main` last where applicable. Define procedures before
  their callers to avoid forward declarations.
- Use one multiline `import` block ordered standard library, third-party
  packages, then local modules. Use brackets for shared prefixes such as
  `std/[os, strutils]`, and group simple package names on one line. Avoid quoted
  paths and `from` imports. Keep the qualified-only `from ... import nil`
  imports in `native/wayfolk.nim` where Genny resolves unqualified JNI names.
- Group `const`, `let`, and `var` declarations by kind. Prefer `const` when
  possible and `let` for immutable runtime values. Use PascalCase for constants
  and camelCase for variables. Name meaningful literal values as constants and
  wrap object fields that are Nim keywords in backticks. Prefer `&` over `fmt`
  for interpolation and compute nontrivial expressions before interpolating them.
- Put a concise `##` Nimdoc comment inside each proc body. Describe its contract,
  including relevant requirements and side effects. Use `#` comments for
  non-obvious reasoning and write comments in complete sentences.
- Let exceptions propagate unless the current layer can handle them or must
  translate them at a boundary. Preserve diagnostics and avoid boolean flags
  that only indicate success or failure. Check preconditions early, make
  repeatable operations idempotent, and diagnose native crashes at the source.
- Keep project settings and build profiles in `config.nims`, including flags
  needed by ordinary builds and tests. Use Nimby with `nimby.lock` for
  dependencies and keep generated dependency paths in the Nimby workspace.
  Let the build system manage Nim caches.
- Use `openai_leap` for model and speech APIs. Use `curly` for new general HTTP
  client code and HTTP tests. Reuse a client with a defined owner and lifetime,
  and use Curly's request APIs for concurrent HTTP work.
- Use `nim check` for focused compile checks where appropriate. Verify runtime
  changes with the relevant tests under [Build and verification](#build-and-verification).

See the [Racha Nim rules](https://gitea.solution-nine.monofuel.dev/Monolab/Racha/src/branch/master/context/nim_rules.md)
and [Nim style guide](https://gitea.solution-nine.monofuel.dev/Monolab/racha_notes/src/branch/master/Programming/Nim/style.md).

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

**Ready for live testing means the live server is running the update.** When
the user asks for an update they can test on the live server, build and verify
the intended change, then deploy it. Use the documented hot-reload workflow
when it can activate the whole update. If the update needs a restart, stop the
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
