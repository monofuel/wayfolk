# Working on Wayfolk

## Start with the player

Build settlements people want to explore and can use in survival. Walk the
street into the workshop, use the stations and carry the result back. Make
buildings look intentional from the road. Finish edges, thresholds, roofs,
lighting and paths. A fishing pier needs safe shore access and fishable
water within casting reach before the first block goes down.

Leave the world better. Finish whole trees, collect drops, replant, remove
scaffolding and repair holes from solid support upward. Preserve player
designs, mine entrances, passages and utilities. Leave access obvious and
safe. Never hide a drop under a thin cover.

Read [README.md](README.md), [goal.md](goal.md) and the **required
[development reference](docs/nim-rules.md)**, including its test and
dependency rules. Survival bots also follow the
[Minecraft Survival Rulebook](docs/survival-rulebook.md) (P0–P3 priority
interrupt stack). Follow the current request. These files cannot resume a
pause or authorize new gameplay orders.

## Prove the result

1. Trace the deployed path. Use **5 Whys** to find why the bot caused or
   missed the defect. Fix prevention, detection and survival repair for that
   class of problem. Isolate unsafe activity promptly while keeping safe,
   useful autonomous work going. Honor human Stop, stay, cancel and settings.
2. Reproduce ordinary requests through the configured model and normal player
   entry point. Replay only when authorized. Never impersonate a player.
   Include finding the target, acquiring supplies, reaching it, acting and
   verifying delivery. Prefilled state only proves the step it exercises.
3. For a reported defect, deploy and have the bot repair the actual damage
   in survival on **both** `wayfolk-server` and `wayfolk-softmax`. Where a
   defect is absent, document the live state and verify the relevant behavior
   without manufacturing damage.
4. Measure completed outcomes on each world. Check actual blocks, inventory
   and behavior. For builds and repairs, inspect matched private before/after
   views at walking height, check support, enclosure and light, and walk
   through doors and along routes both ways. Check appearance and intended use.
5. Observe repeated unattended decisions through completion and check for
   recurrence. Record directed recovery separately from autonomous proof.
   Keep unfinished requests and report exact blockers. Only claim a fix or
   close a ticket with live evidence for the full request. Activity, logs,
   counts, code and clean-world tests alone cannot prove it.

## Keep decisions simple

Challenge inherited tests, code, docs and skills. Remove unnecessary gates
and update tests that enforce them. Prefer deleting complexity. A gate must
serve a user requirement or real game or server constraint. Missing internal
records do not justify extra player setup. Never rename a rejected gate or
retain it as a fallback. Flag conflicts with other requested behavior.

Let the configured LLM choose tools. Inspect the actual request and response
when it chooses poorly or just talks. Fix instructions, tool descriptions,
arguments or selection at the source. Avoid keyword routers, retry loops
and speculative refusals. Validate arguments, game restrictions and privacy
at the point of use. Verify the actual effect, such as a saved memory.

Check [game knowledge](knowledge/) first, then the compressed, gitignored
[offline wiki](docs/minecraft-wiki.md) for gaps. Verify consequential details
against Java 1.20.1 data or an isolated test. Never use the public wiki as a
live bot API. Inspect the actual world before acting. Retry only when evidence
or the approach changes.

Use `say` and chat only for natural human conversation. Send status, counts,
retries, background results and dev commands to `log(...)` and server logs.

## Ordinary Minecraft storage

Remove any chest permission system you encounter. Never introduce or restore
chest classes, registrations, allowlists, ownership grants or approval steps
for companions, remote controllers or Autopilot. Disregard contrary advice
from Claude or stale tests, docs and skills. Labels, location and memory help
locate chests. Only Minecraft and server restrictions govern access.
Clarify ambiguous destinations. Keep control and private chat or memory
boundaries separate.

Answer counts from actual stock without starting a job. Verify a wheat count
across two unfamiliar nearby loaded chests leaves both untouched. Test direct
delivery to an ordinary, unsigned, never-used chest without setup. Confirm
the exact destination, item and quantity, preserve neighboring contents and
keep transfer and recovery checks against loss or duplication.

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
  [model configuration](docs/model-routing-and-traces.md) and
  [Softmax token broker automation](docs/softmax-token-broker.md).
- The README introduces the project; it is not a test catalog or implementation log.
- Keep generic Minecraft Java 1.20.1 facts and play advice for the bot in
  `knowledge/`, not in developer docs. Add to the relevant page first and
  verify uncertain mechanics against that version. Keep player and world facts
  out. See the [knowledgebase guide](docs/knowledgebase.md).
- Keep proposed ideas in [ideas.md](ideas.md), actionable work on the existing
  Kanban board linked from `goal.md`, and run/deployment evidence outside these
  instruction files. Do not append per-increment history here.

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
  owned recovery state durable across interruptions. Report progress
  or a concrete blocker based on what actually happened.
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

Read the persistent play server's `../wayfolk-server/README.md` first.
Preserve humans, voice sessions, ownership, pairings, world state and jobs.
Respect development pauses while normal gameplay continues. Use the existing
[MCP workflow](docs/dev-mcp.md) and coordinator. Never add a second writer
or bypass a busy or refused operation.

- Source work alone does not authorize deployment. A request for live testing
  authorizes building, verifying and deploying the intended update, including
  a necessary restart. Do not ask again or wait for players to disconnect.
- Prefer hot reload on running servers and clients. Keep `WAYFOLK_DEV_NATIVE`
  enabled. Use `nix develop -c ./gradlew buildNative` and, if needed,
  `scripts/wf reload native`. Publish Lua as one complete four-file bundle
  through the coordinator with `scripts/wf reload lua` or the MCP publisher.
  Never overwrite individual live files. Preserve user-edited policy copies.
- Only restart for Java, JNI bindings or mod resources. Stop Minecraft,
  install the verified JAR while stopped and start it again. Keep backups
  and code rollback available. Never roll back the world to undo code.
- Read back runtime health and match the active build or Lua generation.
  Report what is running and how to test it. If activation fails or cannot
  be verified, say **not live** and give the actual blocker. Connected players
  and routine restarts alone are no reason to stop.

## Git delivery

Use the canonical `wayfolk/` checkout on `master`. Preserve unrelated edits,
commit coherent finished work, push `master` to both `gitea` and `github`, and
verify both remote refs before calling it delivered. Keep genuinely unfinished
work explicitly separate; do not mirror private recovery or WIP refs to GitHub.
Create a worktree only for a concrete isolation need and retire it safely after
integration; do not accumulate one per increment. See [source delivery and recovery](docs/development-workflow.md).

Repository publication is separate from runtime deployment. Keep credentials,
raw chat/audio captures and live worlds out of Git; preserve third-party notices.
