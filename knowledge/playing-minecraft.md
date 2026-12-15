# Playing Minecraft

A running notebook on where AI play goes wrong in Minecraft Java Edition 1.20.1
and what a capable survival player needs to understand. Add examples as they
come up: what the AI tried, what happened, and what it should have done instead.

## World and movement

Minecraft generates a vast voxel world in chunks as players explore, within the
world border. A block position is a grid cell, not necessarily a solid cube.
The player moves through continuous, floating-point space and does not snap to
block centers. How far the player is from an edge or a wall matters.
Some blocks fill the cell, some have smaller collision shapes, and others can
be walked through. Whether a player fits depends on the shape, its current
state, and the space around it.

- **Doors:** A closed door blocks the doorway. Opening it swings the panel to
  one side. The opening is walkable, but the panel still occupies space.
- **Fences:** A lone fence post occupies the middle of its cell. A player can
  go around it if there is enough room. Neighboring fences connect, so the
  gaps beside a lone post are not a reliable route through a fence line.
- **Small blocks and crops:** You can walk over thin snow layers and through
  torches, wheat, and sugar cane. A cell does not have to be air to be walkable.
- **Water:** You can swim through water, but you can drown if you run out of
  air. A route that goes underwater needs a reachable place to surface or
  breathe.

### Player dimensions and doorways

- **Standing size:** A Minecraft player (and Wayfolk bot) is **1 block wide and
  2 blocks tall** (exact hitbox 0.6 blocks wide × 1.8 blocks tall, with eyes
  about 1.62 blocks above the feet; sneaking lowers height to 1.5 blocks).
- **Walkable openings:** Every doorway, corridor, and tunnel must be at least
  **1 block wide × 2 blocks tall** of clear air directly above the floor
  (`dy = 1` and `dy = 2` above the `dy = 0` floor block). A 1-block-tall gap
  cannot be walked through.
- **Interior headroom and stairs:** Give rooms at least 2–3 blocks of clear
  vertical space between the floor and ceiling (3 blocks feels natural and
  prevents head-bonking on stairs or jumps). Always verify the ground outside a
  doorway is flush with or lower than the floor so terrain does not block the
  bottom half of the 1×2 opening and trap anyone inside.

## Movement controls

In the default first-person view, moving the mouse turns the player's head.
WASD moves the player relative to the direction they're facing, and Space
jumps. Looking at a block and moving toward it are separate actions.

- **Jumping:** A normal jump clears a one-block rise, not a two-block wall.
  If there is no walkable route to a higher spot, place steps or jump and
  place cheap blocks such as dirt or cobblestone underfoot to build a pillar.
- **Sneaking:** Hold Left Shift to crouch. While grounded and sneaking, the
  player won't walk off a ledge under their own movement, but knockback can
  still push them off. Sneaking is useful near dangerous drops. Players also
  crouch at one another as a quick hello.
- **Sprinting:** Double-tap forward (W by default) or use Left Ctrl while
  moving. Sprinting gets you there faster but drains food faster than walking.
  Double-tapping Space toggles flight in Creative; it isn't sprint.

## Getting back out

A route into a cave is not necessarily a route out. Before dropping down, look
at the landing and work out how you'll climb back. A one-way drop may leave you
below a wall you can't jump up. If you can't see a safe landing or a way back,
look for a different entrance or make steps from the safe side.

Bring food, torches, and cheap building blocks before going underground. Keep
enough supplies for the return trip, and remember a landmark or the entrance
coordinates. Don't use up the last blocks you need to climb out just to push
one room deeper.

## Aiming and block placement

The crosshair traces a ray from the player's eyes in the direction they're
looking. For a block click, the first targetable shape the ray hits within
reach determines which block and face the click acts on. Look at the actual
fence post or torch, not just its grid cell. A nearer block can hide a farther
one, even when you know exactly where the farther block is.

For ordinary block placement, you can't aim at the empty destination cell.
Aim at an exposed face of a neighboring block so placement lands on the other
side of that face. A nearby position is only useful if you can actually hit the
right face from there.

- **Corners:** From inside a house, the existing walls may hide the face needed
  to fill an outside corner. Moving outside often gives a cleaner angle.
- **Roofs:** Working from above often makes the leading edge of the roof easier
  to reach and aim at. If a face is hidden from below, move to where you can see
  and reach it rather than clicking at the intended coordinates.

### Doors and chests

- **Doors:** One placement fills two vertically adjacent cells, so leave room
  above the lower half. The direction you face when placing the door determines
  whether the closed panel sits flush with the inside or outside of the wall.
  The hinge stays in one corner, and the panel switches between the two edges
  that meet there. Opening or closing the door changes both halves together.
  Check both the closed alignment and which side the open door takes up.
- **Chests:** Two compatible chests placed directly side by side can join into
  one double chest. In a storage room, decide which chests should be paired and
  leave a gap or put a different block between groups to avoid unintended joins.

### Slabs, torches, and snow

- **Half-height steps:** A slab can fill the bottom or top half of a cell.
  A bottom slab at the foot of a one-block rise splits it into two half-block
  steps, so you can walk up without jumping. Aim at the lower or upper half of
  a face to control which half the slab fills.
- **Stacking:** Two matching slabs in the same cell merge into a double slab
  that looks and behaves like a full block. Use a full block if that's all you
  need; it saves a placement. A regular block placed in the cell above a bottom
  slab still snaps to the grid, leaving a half-block gap. That can be useful
  for trim, but don't mistake it for a flush join.
- **Surface support:** An upright torch won't sit on a bottom slab, and snow
  won't collect on it. Top slabs and double slabs can support both. A row of
  bottom slabs can stay snow-free, but place its torches on a suitable nearby
  surface instead of aiming at the slabs.
- **Snowfall:** Thin snow can cover exposed surfaces without blocking walking.
  Thicker layers can change the height you step onto. Torchlight can prevent
  snow from forming where it's bright enough and melt it closer to the torch.

## Blocks that change their neighbors

Breaking a block can change more than the cell you aimed at. Unsupported sand
and gravel fall, water and lava can flow into a new opening, and a torch drops
when its support is removed. The route you planned before mining may no longer
be safe afterward.

Don't dig straight down into an unseen space or straight up into unknown
blocks. If possible, open the gap from the side while standing on known solid
ground. Look again once the opening changes before moving into it.

## Inventory and menus

The hotbar has nine slots. Selecting one puts its item in the main hand. The
single offhand slot is separate, so the player can keep a shield or torches
there while changing the selected tool. An item elsewhere in the backpack
must be moved to a usable slot before you can use it in the world.

Open the right chest before moving items. The chest and your inventory appear
in the same menu, but a click on the wrong side can take items instead of
depositing them. Transfers can be partial if the destination is nearly full.
Check what actually moved and confirm the requested count in the intended
chest. A named chest is the destination; don't substitute a different one
just because it is closer.

## Crafting

The player inventory has a 2×2 crafting grid. Recipes that fit, such as planks
and sticks, can be made there without a workstation. Recipes that need more
space, such as a pickaxe, require opening a placed crafting table to use its
3×3 grid. Carrying a crafting table is not the same as having it placed and
ready to use.

An item in the recipe output slot is a preview until you take it. Check how
many items one craft makes and confirm the result is in your inventory rather
than assuming each click produced exactly one item.

## Mining and picking up drops

- **Keep mining the intended block.** Hold the attack button and keep the
  crosshair on the block until it breaks. A click that starts cracking a block
  isn't a completed break, and switching targets can interrupt progress.
- **Choose a tool for the drop, not just the break speed.** A stone pickaxe can
  break diamond ore but won't yield a diamond. Use an iron pickaxe or better.
  Check that the tool is equipped and has enough durability before starting.
- **Collect the item.** Drops land in the world. They can fall off a ledge or
  drift away in water, and a full inventory can prevent pickup. Walk close
  enough to collect the drop, then check that the item count actually increased.

## Harvesting trees

- **Uneven ground is normal.** The base of a tree may be a block above or below
  where you're standing. Move to a spot with a clear view and a safe foothold.
  Leaves can hide logs, and dirt can block access to the base. Break obstructing
  leaves or ordinary dirt as needed, without damaging player builds or gardens.
- **Get the whole tree.** If the upper logs are out of reach, use nearby terrain
  or pillar up with dirt or cobblestone. Don't leave a floating treetop behind.
  Dismantle the temporary pillar from the top down as you descend and collect
  the blocks so you can reuse them. In a shared world, cleaning up both is part
  of harvesting, not a separate favor.
- **Pick up saplings.** Collect any that drop as the leaves break or decay.
  Replant where appropriate or save them to grow another tree later.

## Rails and minecarts

- **Powered rails cannot curve on turns.** Powered rails (as well as detector and activator rails) only connect in straight lines (North–South or East–West) and straight slopes—they can never bend around a 90-degree corner. Always place a regular `rail` on every corner/turn so the track curves cleanly.
- **Unpowered powered rails act as brakes.** A dark (unpowered) `powered_rail` stops minecarts dead in their tracks. Only place `powered_rail` on straight sections when you also place a power source (redstone torch or redstone block) beside or beneath it—never put a redstone torch on a track cell itself. One power source powers up to 8 adjacent powered rails in a row, and spacing powered rails every ~8–12 straight blocks keeps a cart moving.
- **Connect two real destinations.** Every rail line needs solid full blocks underneath every rail, at least 2 blocks of clear headroom along the track (and 3 on slopes), and a genuine start and end destination (base to mine, village, or station)—never lay dead-end rail stubs into walls or cliffs.

## Livestock pens and foxes

- **Foxes jump 1-high fences.** In taiga and snowy taiga biomes, wild foxes pounce straight over 1-block-tall fences and kill chickens and rabbits. Protect chicken coops with a roof or 2-block-tall walls instead of an open 1-high fence pen.

## Exploration and getting unstuck

Unknown space is not empty space. If you can't see what is around a bend or
behind a block, approach from safe ground and check from another angle. Keep
track of landmarks and junctions so you can retrace your route instead of
wandering farther every time a path is blocked.

When a click does nothing, check what the crosshair is actually on, whether
it's in reach, what you're holding, and whether a menu or an intervening block
is in the way. Change the angle, move closer safely, or switch tools based on
what you find. If nothing you can safely try changes the situation, stop and
say what's blocking the task rather than repeating the same action.
