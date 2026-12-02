# Autopilot V1

Autopilot is an optional client mode for Minecraft 1.20.1 / Forge. It controls
your connected character through normal Minecraft actions. A vanilla server
can accept those actions without installing Wayfolk. Server companions retain
their own inventories, ownership, jobs and independent runtime.

## Controls

| Control | Effect |
| --- | --- |
| `/autopilot` or G | Open the non-pausing monitor; you retain control. |
| Let AI play | Submit the typed goal and explicitly hand over control. |
| F8 / Take control | Pause immediately and keep the goal. |
| Movement, camera, attack, use or hotbar input | Take control. |
| Resume task | Recheck the current inventory/world and resume retained work. |
| Cancel task | End the goal; delayed model results cannot revive it. |
| Hold V / Record voice | Record an explicit microphone turn, at most 30 seconds. |

Key mappings are configurable under **Controls → Wayfolk**. The HUD shows who
has control, the current phase and a brief actual status. Opening other screens,
losing window focus, disconnecting, dying or reaching low health pauses control.
Reconnects and later model results never hand control back automatically.

Voice recognition produces a **draft**. Review it and choose Let AI play; it
does not automatically execute recognized speech. Capture is push-to-talk,
mono PCM16 at 16 kHz, using the configured speech service and English ASR.
There is no background listening or automatic TTS playback in V1. Actual
microphone availability/driver conversion varies; typed goals remain available.

## A short demo

1. Join a peaceful Survival world with the client mod. The server may be vanilla.
2. Leave one hotbar slot empty and choose a disposable natural oak tree with
   nearby leaves. Point at its trunk before opening the monitor.
3. Enter “Gather three oak logs and make one crafting table,” then Let AI play.
4. Use F8 during the harvest to take over, then Resume task. Observe the logs
   and finished table in your real inventory.
5. Open Thinking to see the accepted steps and inventory confirmations.
   Add, replace or forget a personal note in Memories.

The local player needs an ordinary reachable route, inventory space and the
necessary recipe unlocks. Gathering uses bare hands through the empty hotbar
slot, so it does not silently wield a named or enchanted personal tool.
Pointing at a trunk and finding nearby leaves is a conservative tree check,
not proof of ownership: choose trees you are allowed to harvest.

## Shared engine and current limits

The same `native/wayfolk.nim`, `native/lua/lib.lua`, navigation, mining and
recipe skills run in a second native instance with its own JNI package and
buffers. `native/autopilot.lua` supplies the player-specific task policy.
The client Java bridge supplies only locally received observations and normal
movement/mining/menu interactions. It does not query a hidden server world,
impersonate a companion or alter inventory directly.

- Gathering is limited to the selected trunk, nearby visible logs/leaves and
  normal reach. It does not scaffold upward, fell an entire forest or replant.
- Walking uses the shared supported-route planner over a loaded volume within
  twelve horizontal blocks and four blocks above/below the player. Unknown
  chunks, fluids, crops, doors and partial collision surfaces are conservative
  obstacles. No teleportation or server-only pathfinder is used.
- Crafting uses synced fixed recipes and Minecraft's recipe book. It can make
  intermediate ingredients from carried stock; 3×3 recipes need a reachable
  crafting table. Missing unlocks or supplies produce a specific blocker.
- Custom ingredients, an occupied crafting grid or an ambiguous menu are
  blocked conservatively. A human takeover leaves grid contents in Minecraft;
  clear/check that grid before resuming an interrupted craft.
- Combat, storage transfers, building, ore mining and expeditions are outside
  V1. Unsupported requests return control without claiming progress.

Task and Thinking reflect the accepted plan, real inventory observations and
blockers. They do not fabricate reasoning text or a percentage. Physical
steps begin only after interpretation. Slow configured reasoning is preserved;
the monitor distinguishes model waiting from execution.

Task checkpoints and personal notes are stored under
`<gameDir>/wayfolk/autopilot/`, separate from companion state, keyed by the
server/local-world identity, dimension and actual local player UUID. A graceful
disconnect flushes the checkpoint; filesystem or abrupt power failures may
prevent the last write. Notes are personal client data, not shared server
knowledge. Keep that directory and model traces out of Git.

## Configuration and development

Autopilot inherits the existing [model configuration](model-routing-and-traces.md).
Set those variables on the **client process**, not just the dedicated server.
No new model, serving profile or provider is introduced. Optional microphone
recognition uses `WAYFOLK_VOICE_BASE_URL` and `WAYFOLK_VOICE_MODEL` from the
[voice configuration](voice.md), without opening a browser listener or pairing.

Build with the normal `nix develop -c ./gradlew build`. Install the JAR with
the client stopped; no dedicated-server update is needed for Autopilot.
The focused native checks are `testAutopilot` and `testAutopilotIsolation`.
The latter loads both real JNI libraries in one JVM and checks that even
same-named actors cannot share buffers or memories.

An opt-in `runClient -PautopilotRehearsal=true` uses the separate
`build/autopilot-client` directory and the `autopilotTest` source set, which is
excluded from release JARs. It connects only to a separately prepared loopback
vanilla fixture on port 25571 (override with `-PautopilotTestPort=...`). Run it
on a private display with null/muted audio, never on a person's desktop. Its
controlled interpretation checks actual survival harvest/craft, retained
stock, manual takeover and reconnect. `-PautopilotTestModel=true` additionally
interprets the combined harvest/craft goal through the configured model. A receipt is
required for the Gradle run to pass; a clean client exit alone is insufficient.
