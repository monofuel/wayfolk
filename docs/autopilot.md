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
| Free cursor | Use the live controls and monitor while the AI drives. |
| Resume task | Recheck the current inventory/world and resume retained work. |
| Cancel task | End the goal; delayed model results cannot revive it. |
| Hold V / Record voice | Record an explicit microphone turn, at most 30 seconds. |

Key mappings are configurable under **Controls → Wayfolk**. The upper-left
panel shows who has control and what Autopilot is doing. The panel and monitor
leave the hotbar visible. The monitor does not
pause work, and cursor movement does not cancel it. Opening unrelated screens,
disconnecting, dying or reaching low health pauses control.
Reconnects and later model results never hand control back automatically.

Voice recognition produces a **draft**. Review it and choose Let AI play; it
does not automatically execute recognized speech. Capture is push-to-talk,
mono PCM16 at 16 kHz, using the configured speech service and English ASR.
There is no background listening or automatic TTS playback in V1. Actual
microphone availability/driver conversion varies; typed goals remain available.

## A short demo

1. Join a peaceful Survival world with the client mod. The server may be vanilla.
2. Start where natural resources and safe routes are available. You need not
   aim at a tree or walk to it first.
3. Enter “Make one crafting bench,” then Let AI play. The AI finds a tree,
   walks to it and obtains the wood needed by the actual crafting recipe.
4. Use F8 during the harvest to take over, then Resume task. Observe the logs
   and finished table in your real inventory.
5. Open Activity to see recent actions, confirmed crafting and the accepted steps.
   Add, replace or forget a personal note in Memories.

The local player needs an ordinary reachable route and inventory space.
Gathering uses an ordinary axe when available or a
safe ordinary/empty hotbar slot for bare-hand harvesting. Custom equipment is
not spent. Soil, vertical trunk and nearby foliage checks conservatively
distinguish trees from buildings; harvest only where you have permission.

## Shared engine and current limits

The same `native/wayfolk.nim`, `native/lua/lib.lua`, navigation, mining and
recipe skills run in a second native instance with its own JNI package and
buffers. `native/autopilot.lua` supplies the player-specific task policy.
The client Java bridge supplies only locally received observations and normal
movement/mining/menu interactions. It does not query a hidden server world,
impersonate a companion or alter inventory directly.

- Gathering looks for nearby natural trees and verifies a standing spot before
  cutting. Autopilot and companions share recognition of single trunks and
  complete 2×2 trunks, ray targeting and crown clearance.
  If the ray first hits another log in the selected trunk, that log is a valid
  cut. Autopilot can use up to four ordinary dirt blocks in a temporary pillar
  to reach a crown. If it needs more dirt, it can dig a safe nearby patch and
  return to the selected tree. It removes its placed blocks and collects the drops. It
  confirms the whole selected trunk and its pickups before completing it. This
  can yield extra logs beyond the requested minimum. Takeover or disconnect
  retains the unfinished cut, dirt pickup and pillar record. Cancel leaves you in control,
  with any remaining pillar cleanup saved for the next handover. Companion
  forestry replants with matching saplings.
- “Harvest dirt” digs exposed dirt or grass using ordinary hands or a shovel,
  then confirms fresh pickups. It preserves existing plain/custom stock,
  crops, protected areas and the ground supporting its walked routes. A
  changed approach chooses another safe patch before committing a cut.
- Walking uses the shared supported-route planner over a loaded volume within
  twelve horizontal blocks and four blocks above/below the player. Grounded
  endpoints leave room for support/headroom, so longer vertical trips use
  actual walked legs of at most three blocks. Unknown
  Harmless non-colliding grass, ferns, flowers and thin snow retain their
  passability in the client adapter. Unknown chunks, fluids, crops, harmful
  plants, doors and partial collision surfaces are conservative
  obstacles. No teleportation or server-only pathfinder is used.
- Crafting uses synced fixed recipes and ordinary, slot-specific menu clicks.
  It can make intermediate ingredients, gather wood and discover mining
  resources, prepare tools and place needed workstations. It uses ordinary
  ingredients while leaving matching named/custom stacks alone.
- Acquired or supplied raw metals can be smelted in a furnace placed for the goal, using
  observed recipes and fuel values. Exact input/output receipts survive a
  supported reconnect; furnace transfers are checked against a fresh server
  menu, including fuel immediately consumed by a burning furnace.
- Geometric structures use the requested material and dimensions. Supported
  shapes are stepped pyramids, platforms and walls, bounded to nine blocks
  across and five high. An unspecified pyramid defaults to a 5×5 base and
  three layers (35 blocks); this default is shown before construction.
  The builder finds an empty supported footprint, preserves existing blocks,
  walks/climbs normally and checks every placement and material decrement.
- Mining uses visible resources, correct healthy ordinary tools, safe
  standing cells and the shared sight/hazard checks. It counts confirmed
  fresh pickups and tool use; loose existing resources cannot prove mining.
  When no safe source is visible, it explores supported passages and can open
  descending access through observed natural soil/stone. Each cut needs dry,
  stable, unprotected surroundings, a suitable ordinary tool and actual
  block/tool/pickup observations. Known return-route supports are preserved.
  Buried ore coordinates never choose a search destination.
- Resource discovery stays within 96 horizontal/vertical blocks of the fixed
  goal origin, with six reached areas per work segment and 24 retained areas
  per resource search. Actual walks connect its return graph; visiting two
  branches does not imply a walking shortcut between them. A spent work
  segment returns along those routes to its starting point and retains the
  same goal and search history for later work. Restoring the same execution
  does not renew its allowance. Once a resource
  site is reached, extraction keeps the existing 40-horizontal/24-vertical
  site domain. Exhausting a search retains the original goal with a concrete
  blocker; it does not establish that the whole world lacks the resource.
- An occupied crafting grid or an ambiguous menu is blocked conservatively.
  A human takeover leaves grid contents in Minecraft;
  clear/check that grid before resuming an interrupted craft.
- Combat, general chest transfers and unbounded expeditions remain incomplete.
  A missing action leaves the original goal retained without substituting
  another chore or claiming completion.

For example, **“Make an iron pickaxe”** retains that output while preparing
sticks, a table, a furnace and ingots when needed. **“Make a pyramid of
cobblestone”** means actual placed blocks. **“Mine some diamonds”** requests
eight fresh diamonds by default, not an unrelated crafted item or old stock.
Explicit quantities are retained across takeover and reconnect. Accessible
materials and safe routes still determine whether the goal can finish.

Task shows what Autopilot is doing now. Activity lists the latest actions and
blockers for the current goal, with crafted quantities confirmed by Minecraft.
The short activity history is kept in memory for the current connection. The
accepted plan and completed steps remain available after reconnect.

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
stock, manual takeover and reconnect. `-PautopilotCorrections=true` checks a
bench goal from empty ordinary supplies with the camera facing away from the
tree, and the free-cursor monitor at the reported window size.
`-PautopilotGoals=true` checks furnace/tool, geometric building and fresh
mining outcomes; `-PautopilotTestModel=true` uses the configured model for
the actual goals instead of controlled interpretation. A receipt is
required for the Gradle run to pass; a clean client exit alone is insufficient.
`-PautopilotAcquisition=true` checks ordinary resource progression from an
empty ordinary inventory, with a distant tree and a separately prepared cave
and buried-ore fixture. The executor receives no fixture resource coordinates;
it must discover, reach, mine and process materials through the client bridge.
