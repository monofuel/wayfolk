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

## Working rules

- Avoid making changes without being directed by the user.
- Do not assume design decisions. If something is not written here or in
  `README.md`, ask.
- Keep this file and `README.md` current as decisions are made.
