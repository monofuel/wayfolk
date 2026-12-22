# Wayfolk

Minecraft companions that turn conversation into work you can see in the world.
Ask your bot to gather wood, make tools or help maintain a shared base, then
watch it walk, craft and build using real Minecraft supplies. Talk in chat or
through a paired browser microphone, and teach it places and facts to remember
for your next visit.

Wayfolk is an experimental **Minecraft 1.20.1 / Forge** mod. Each companion is a
persistent simulated player with its own inventory, equipment, memories and
work. Companions play independently. Optional **Autopilot** lets you explicitly
hand your own character to the AI and take control back at any time.

[Remote bots](docs/remote-bots.md) let an off-server controller direct a
dedicated companion while Minecraft runs its movement and skills locally.

Survival bots follow the [Minecraft Survival Rulebook](docs/survival-rulebook.md)
(P0–P3 priority interrupt stack) enforced by native reflexes.

## Autopilot

Install Wayfolk on your **Forge client** and use `/autopilot` or **G** to open
the monitor. Enter a goal and choose **Let AI play**. The cursor stays free for
the live controls and monitor. **F8** or **Take control** returns control;
**Resume task** continues after
checking the current world and inventory. These keys are configurable in
Minecraft's Controls menu. Opening the monitor alone never starts the AI.

Autopilot finds reachable nearby natural trees itself and obtains missing wood
for crafting. Try **“Make one crafting bench”** without aiming at a tree.
It uses real recipes and ordinary supplies, retaining the goal across takeover
and reconnect. Start in a
peaceful survival test world. Activity shows recent actions, confirmed crafts
and the goal plan. Memories stores editable personal notes for that world.
Hold **V** to dictate a goal, then review the transcript before handing over.

Autopilot uses normal client movement, survival mining and crafting-menu
packets. **The server does not need Wayfolk installed.** The companion feature
still requires the mod on its server and continues to work independently.
Both modes share the tool-calling agent, navigation, mining and recipe
skills, with separate runtime state. Model services must be configured on the
client process too; defaults use `local`.

Goals can also include crafting an iron pickaxe, building a small geometric
structure such as a cobblestone pyramid, or finding and mining diamonds. The AI
keeps the requested outcome while preparing materials, tools and workstations;
missing safe access or resources leaves that same goal blocked with a reason.
Discovery and excavation are bounded; combat and general chest transfers remain incomplete. See
[Autopilot controls, demo and limits](docs/autopilot.md).

## Life with a companion

- **Your own bot.** Authenticated multiplayer players receive a persistent
  companion. Reconnecting keeps its identity and belongings. Owners can allow
  other players to give it tasks.
- **Useful base work.** Supported jobs include wood gathering and replanting,
  wheat farming, crafting, smelting supplied metals, categorized storage,
  houses, workshops and connecting roads.
  Crafting can discover and mine missing supported ingredients on bounded safe
  routes, including diamonds or raw metal, and smelt metal in the workshop.
  It keeps the requested finished item and returns with acquired materials
  before crafting. Tools and workshop access still need usable shared supplies.
- **Conversation with memory.** Ask about shared supplies or current work,
  teach a meeting place, or choose a new name for your bot. Private messages
  and privately taught facts stay private to their player.
- **Work that survives interruptions.** Jobs retain progress and materials
  through supported reloads and restarts. Missing supplies or unreachable
  destinations can leave work blocked until the obstacle is resolved.
- **Chat or voice.** Browser voice enters the same request path as in-game
  chat, with pairing tied to your authenticated Minecraft account.

For example, tell your companion:

> Come here and wait.
>
> How much wheat do we have in nearby chests?
>
> Make one chest and put it in the Drop Off chest.
>
> Remember that the meeting point is the west workshop door.

Requests need the appropriate supplies, tools and a reachable destination.
Mining, livestock handling and expeditions are still developing: exploration
is bounded, and isolated diamond or portal tests do not establish dependable
end-to-end progression in every world. Start with a dedicated peaceful test
world while learning what the companion can do.

A mining goal without a stated place starts a bounded search from the bot's
observed location; it does not require you to point at ore or find a mine first.
Explicitly named sites, coordinates and “here” retain their own site bounds.
The bot needs safe routes, suitable tools and a reachable destination, and keeps
the original goal if those prerequisites or the finite search are blocked.

For Nether travel, **“Build and light a portal”** constructs only;
**“Visit the Nether and return”** requests a short round trip. The companion
checks a recorded shared portal or prepares one from real supplies, verifies
supported exit ground and returns to its departure. Missing safe access keeps
the return obligation open. This is experimental portal travel, not a general
Nether expedition or a guarantee of survival in hostile terrain.

## Try it

Wayfolk runs on Forge without requiring other Minecraft mods. Conversation
and natural-language goals require configured model services. Models are not bundled
with the mod. The current build environment targets Linux x86-64.

1. Build the mod as described below.
2. With Minecraft or your dedicated server stopped, copy the built Wayfolk JAR
   from `build/libs/` into its `mods/` directory. Use Minecraft 1.20.1 with
   Forge 47.4.26 and Java 17.
3. Configure the model service on the game/server process. The repository's
   defaults point at the author's private infrastructure. See
   [model configuration](docs/model-routing-and-traces.md) for the shared
   conversation and planning model, and
   [Softmax token broker automation](docs/softmax-token-broker.md) for
   automatic in-process OpenRouter lease rotation on Softmax servers.
4. Start the world and talk to your companion. `/tell <bot name> ...` keeps a
   conversation private. On an authenticated multiplayer server, joining
   creates your owned bot automatically.

Voice is optional. Follow [browser voice and ownership](docs/voice.md) to
configure speech services, open the voice page and pair it with an in-game
command. Ordinary text chat works without browser pairing.

## Build from source

You need Nix with flakes enabled, Nim 2.2.4 or newer, and Nimby 0.2.3 or newer.
The Nix development shell supplies Java 17 and libcurl; Nim and Nimby must
already be on your PATH.

From this checkout, initialize Lua and place genny's `java-jni` branch in the
sibling `../genny/` directory. Reuse that checkout if it is already present:

```sh
git submodule update --init
git clone --branch java-jni https://github.com/monofuel/genny.git ../genny
```

For a fresh workspace, create the Nimby workspace in the parent directory.
Skip this step if that directory is already a Nimby workspace:

```sh
(cd .. && nimby create)
```

Then install the locked dependencies and build:

```sh
nimby sync -g nimby.lock
nix develop -c ./gradlew build
```

The JAR is written to `build/libs/`. Install it with Minecraft stopped. Keep
Java tied to this project's Nix pin when running the native library; the
workspace's dedicated Prism setup is available through `nix run ../2026-modding`.

## Development

The mod uses Nim for native logic, a Java bridge to Minecraft, and Lua for
companion skills and behavior. Headless verification is available without
launching a game client:

```sh
nix develop -c ./gradlew check
nix develop -c ./gradlew runGameTestServer
```

See [AGENTS.md](AGENTS.md) for development constraints and
[the MCP workflow](docs/dev-mcp.md) for inspecting an existing development
server and safely reloading changes. The [source delivery guide](docs/development-workflow.md)
explains the canonical master/Gitea workflow and recovery of historical work.

## License

Wayfolk is licensed under the [MIT License](LICENSE).

Third-party components retain their own [licenses and notices](THIRD_PARTY_NOTICES.md).
