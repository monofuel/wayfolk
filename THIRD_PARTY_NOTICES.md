# Third-party licenses

Wayfolk's own code is MIT-licensed. Third-party code retains its original
copyright and license; the root `LICENSE` does not replace those notices.

## Included source and build tools

- **Lua 5.3** is a submodule from [lua/lua](https://github.com/lua/lua), pinned
  by Git. Its MIT copyright/permission notice remains in `lua.h` and is also
  included in [the packaged notices](src/main/resources/META-INF/licenses/lua.txt).
- **Gradle Wrapper** (`gradlew`, `gradlew.bat`, `gradle/wrapper/gradle-wrapper.jar`)
  uses the [Apache License 2.0](licenses/gradle/LICENSE). The upstream
  [Gradle notice](licenses/gradle/NOTICE) is retained. The committed wrapper
  JAR matches Gradle's published 8.1/8.1.1 checksum; its configured distribution
  is Gradle 8.8. The full Gradle distribution is downloaded, not committed.

## Native dependencies

The dependency sources are resolved separately through `nimby.lock` and the
sibling genny checkout. Their MIT license texts are retained under
[`src/main/resources/META-INF/licenses/`](src/main/resources/META-INF/licenses/)
so normal resource packaging includes them in the mod JAR:

| Component | Source |
| --- | --- |
| Nim runtime / standard library | [nim-lang/Nim](https://github.com/nim-lang/Nim) |
| genny | [treeform/genny](https://github.com/treeform/genny) |
| openai_leap | [monofuel/openai_leap](https://github.com/monofuel/openai_leap) |
| curly | [guzba/curly](https://github.com/guzba/curly) |
| libcurl Nim bindings | [Araq/libcurl](https://github.com/Araq/libcurl) |
| zippy | [guzba/zippy](https://github.com/guzba/zippy) |
| webby | [treeform/webby](https://github.com/treeform/webby) |
| crunchy | [guzba/crunchy](https://github.com/guzba/crunchy) |
| nimsimd | [guzba/nimsimd](https://github.com/guzba/nimsimd) |
| jsony | [treeform/jsony](https://github.com/treeform/jsony) |
| ws | [treeform/ws](https://github.com/treeform/ws) |
| MCPort (development builds) | [monofuel/MCPort](https://github.com/monofuel/MCPort) |
| mummy | [guzba/mummy](https://github.com/guzba/mummy) |

The native library links to the system's libcurl. Libcurl and its system
libraries retain their own licenses; this repository does not bundle those
system library files.

## Minecraft and Forge

Minecraft and Forge are external prerequisites and retain their own licenses.
This repository does not distribute Minecraft game JARs, extracted game assets,
world saves or model weights. Test `.nbt` files are generated empty structure
arenas; tests construct their scenes at runtime.
