# wayfolk

Minecraft mod that spawns AI-controlled fake players into the world.

## Scope

- The AI controls fake players only. It never controls the human player's
  character.
- Standalone: no dependencies on other mods. Only the mod loader.
- Do not use Mineflayer or any external protocol-level bot client.
- First target is Minecraft 1.20.1 on Forge. Fabric and newer versions come
  after it works there.
- Test in a dedicated modpack on a peaceful world, not in other modpacks.
- Scope: a harness for LLMs to drive player bots in Minecraft. No model
  training, fine-tuning or weight changes; improvement comes from the
  harness (skills, memory, tests, prompts).

## Build

- Use the Nix dev shell (JDK 17): `nix develop -c ./gradlew build`.
- Verify mod loading headlessly with `nix develop -c ./gradlew runGameTestServer`.
  Do not launch the game client.
- Most mod logic belongs in Nim under `native/`; Java stays a thin shim.
- The Nim library must be built with `-d:noSignalHandler`. Library build
  flags live in `native/wayfolk.nims` (not `config.nims`, which would leak
  `--app:lib` into `native/tests/`).
- The Java/Nim buffer layout is defined only in `native/bridge.nim` and
  exported as constants; Java (`Bridge.java`) must read offsets from the
  generated `Wayfolk` class, never hard-code them.
- Default Lua lives in `native/lua/`. The copies in `<gameDir>/wayfolk/lua/`
  are user-editable and never overwritten by the mod.
- Lua C code runs inside the JVM: a Lua error raised from a Nim callback
  `longjmp`s through Nim frames. Only the instruction-budget hook may raise,
  and it holds no Nim-managed values (`stackTrace: off`).
- After cloning: `git submodule update --init` (Lua sources).
- Nim deps come from `nimby.lock` (global storage, workspace `nim.cfg` in the
  parent dir). genny is the sibling `../genny` checkout, not in the lock.
- libcurl is linked with an rpath from the Nix shell (`WAYFOLK_CURL_LIB`);
  a bare `dlopen` of libcurl fails inside the JVM on NixOS.
- The game must run on a JVM from the same nixpkgs pin as this flake, or the
  `.so` fails with a `GLIBC_x.yy not found` error. Launch Prism with
  `nix run ../2026-modding` and keep both `flake.lock` files on the same
  nixpkgs rev.

## Dev mode

Enabled only by env vars on the game process; normal play is unaffected.

- `WAYFOLK_DEV_NATIVE=<path to build/native/libwayfolk.so>` turns on native
  hot reload and the dev API. Launch Prism with
  `WAYFOLK_DEV=1 nix run ../2026-modding` to set it. After
  `nix develop -c ./gradlew buildNative`, the running game swaps in the new
  library within ~2 s (or `/wayfolk reload-native`).
- `WAYFOLK_DEV_API=1` turns on only the dev API.
- Reload rules: every Nim thread must be joined in `shutdown()`, and Java
  must not hold Nim handles across ticks. Everything else is rebuilt from
  Java on reload (`Folks.attach`).

### Dev API (for agents)

JSON over HTTP on `127.0.0.1:${WAYFOLK_DEV_PORT:-25595}`, dev mode only.
Use `scripts/wf`:

- `wf status`: tick, folks and players with positions, bridge timing,
  native generation.
- `wf logs [since]`: wayfolk log lines (chat, Lua logs, LLM errors,
  reloads) with sequence numbers; pass the last `next` to tail.
- `wf cmd "time set day"`: run a server command as op, returns its output.
- `wf chat <player> "follow me"`: inject chat as an online player (folks
  hear it and reply), for testing behavior without a human typing.
- `wf lua <folk> "return me.x"`: evaluate Lua in a folk's sandbox against
  the latest snapshot.
- `wf reload native|lua`: force a reload.

## Working rules

- Avoid making changes without being directed by the user.
- Do not assume design decisions. If something is not written here or in
  `README.md`, ask.
- Keep this file and `README.md` current as decisions are made.
