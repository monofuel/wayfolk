# wayfolk

A Minecraft mod that adds AI-controlled fake players to the world.

## Status

A fake player, `Wayfarer`, joins when a world starts and answers chat using an
LLM (Nemotron 3.5 Lightning on Azem by default). Its behavior is a Lua policy:
ask it to follow you, come over or wait, and it works out what you meant with
the local LLM and does it.

Policies live in `<gameDir>/wayfolk/lua/` (`skills.lua`, `policy.lua`) and
reload as soon as you save them. The mod logic is a Nim
library (`native/`) loaded through genny's JNI backend.

Commands (op): `/wayfolk spawn <name>`, `/wayfolk despawn <name>`,
`/wayfolk list`, `/wayfolk stats`.

LLM config via env vars on the game process: `WAYFOLK_LLM_BASE_URL`,
`WAYFOLK_LLM_MODEL`, `WAYFOLK_LLM_API_KEY`, `WAYFOLK_LLM_REASONING`,
`WAYFOLK_DECIDE_MODEL`, `WAYFOLK_DECIDE_REASONING`
(Responses API reasoning effort, default `none`).

## Build

Requires `git submodule update --init`, `nim` on PATH, a sibling `../genny` checkout on the `java-jni`
branch, and a Nimby workspace in the parent directory:

```
cd .. && nimby create && cd wayfolk && nimby sync -g nimby.lock
```

```
nix develop -c ./gradlew build
```

The jar lands in `build/libs/`. Copy it into the `wayfolk` Prism instance's
`minecraft/mods/` to play-test. Launch Prism with `nix run ../2026-modding`
and set the instance's Java to the path it prints; the game's JVM has to come
from the same nixpkgs pin as this flake.

Nim chat test against the LLM (no Minecraft):

```
nix develop -c nim r native/tests/test_chat.nim
```

Dev loop (hot reload): launch Prism with `WAYFOLK_DEV=1 nix run ../2026-modding`,
then edit Nim and run `nix develop -c ./gradlew buildNative`; the running game
reloads the library. Lua edits in `<gameDir>/wayfolk/lua/` reload on save.
Coding agents can drive the game through the dev API (`scripts/wf`, see
`AGENTS.md`).

Headless load check (boots a GameTest server, then exits):

```
nix develop -c ./gradlew runGameTestServer
```

## Targets

| | |
|---|---|
| Minecraft | 1.20.1 (first target; more versions later) |
| Loader | Forge first; Fabric planned |
| Dependencies | None. Runs standalone on top of the loader. |

## Testing

Developed and played in its own test modpack on a peaceful world, with no other
mods installed.
