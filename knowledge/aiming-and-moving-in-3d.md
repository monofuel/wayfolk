# Aiming and moving in 3D

Practical Java Edition 1.20.1 guidance. See [Playing Minecraft](playing-minecraft.md)
for basic movement and block placement.

## Crosshair, raycast, and block faces

Think of the crosshair as a ray starting at your **eyes**, not your feet. The
first targetable surface within reach stops it. You can point through an empty
cell, but there is no face there to click. A nearby block can intercept the ray
even when the intended target is behind it. A block's targetable outline is not
the same as its collision shape: a torch can be clicked even though you can walk
through it.[1]

Keep the **destination cell**, the **block you hit**, and the **face you hit**
separate. To place an ordinary building block in air, hit an existing face that
borders that air cell. Clicking the top of a floor block places above it;
clicking its side places beside it. The same block with a different face can
produce the wrong result.[2]

## Where to stand when a face is blocked

Choose a reachable foothold that gives your eyes a clear line to the desired
face. Being near a block or able to walk to it does not mean you can hit that
face from where you are. Try a different point on the exposed surface, move
sideways around the obstruction, or approach from a safe higher or lower spot.
Don't walk into the drop just to get a better angle.

For example, a stone lip can hide the center of an ore block while leaving the
bottom exposed. Look at the exposed part and check the actual hit. If it still
says stone, adjust your position; don't start mining the stone just because the
ore is the intended target.

## Build a bridge by sneaking backward

1. Stand on the last block, face back toward the existing bridge, and hold
   **Sneak** (default Left Shift). While grounded, back toward the gap until you
   overhang the edge enough to see the side below you. Sneaking stops ordinary
   walking from carrying you off the drop.[3][4]
2. Look down at the last block's **side facing the gap**. If the crosshair hits
   the top, adjust until it hits the side. Place one block against that face.
3. Confirm the new block is in the gap at the same height as the bridge. Stay
   sneaking as you back onto it and repeat. Sneaking does not protect you from
   knockback or from losing the block under your feet.[3]

## Check the hit before clicking

When you can read the crosshair hit, check both the block and the face before
using the item. Afterward, check the world for the result rather than assuming
that a click, swing, or changed hotbar count means the block is in the right
place. If the hit stays wrong, change your aim or footing before trying again.
If there is no safe position that exposes the face, report that blocker.

## Sources

[1] https://minecraft.wiki/w/Hitbox — Minecraft Wiki — Hitbox
[2] https://mappings.dev/1.20.1/net/minecraft/world/item/context/BlockPlaceContext.html — Mappings.dev — Java 1.20.1 BlockPlaceContext
[3] https://minecraft.wiki/w/Sneaking — Minecraft Wiki — Sneaking
[4] https://minecraft.wiki/w/Tutorial:Bridging — Minecraft Wiki — Tutorial: Bridging
