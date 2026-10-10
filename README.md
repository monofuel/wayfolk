# wayfolk

A Minecraft mod that adds AI-controlled fake players to the world.

## Status

Forge MDK scaffold. Java loads a Nim library (`native/`) through genny's JNI
backend and logs a hello world from Nim on load.

## Build

Requires `nim` on PATH and a sibling `../genny` checkout on the `java-jni`
branch.

```
nix develop -c ./gradlew build
```

The jar lands in `build/libs/`. Copy it into the `wayfolk` Prism instance's
`minecraft/mods/` to play-test.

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
