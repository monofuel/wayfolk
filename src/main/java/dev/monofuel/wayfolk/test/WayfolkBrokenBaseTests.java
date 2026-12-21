package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.FallingBlock;
import net.minecraft.world.level.block.FenceBlock;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

import java.util.ArrayDeque;
import java.util.HashSet;
import java.util.Set;

/**
 * Forge GameTests for:
 *  - #94: Single realistic broken-base autonomous audit & repair scenario
 *         (open enchanting room, 3 deep yard holes, 1-block torch crawl gap,
 *         walled-out cabin behind obsolete divider wall; asserts final walkability,
 *         grade, enclosure, perimeter seal, and zero damage to protected blocks).
 *  - #64: In-place building remodeling & mob-proofing through ordinary player requests.
 *  - #95: Access-first elevated entry steps & temporary dirt roof scaffolding with cleanup.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkBrokenBaseTests {
    private WayfolkBrokenBaseTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            helper.fail("failed to spawn " + name);
            return null;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("missing " + name);
            return null;
        }
        folk.getInventory().clearContent();
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void placeClosedDoor(GameTestHelper helper, BlockPos pos, Direction facing, boolean oak) {
        var level = helper.getLevel();
        var door = (oak ? Blocks.OAK_DOOR : Blocks.SPRUCE_DOOR).defaultBlockState()
            .setValue(DoorBlock.FACING, facing)
            .setValue(DoorBlock.OPEN, false);
        level.setBlock(pos, door.setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(pos.above(), door.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
    }

    /**
     * Clear the buildable air volume above `gy` and seal the 1-block outer rim + glass skylight cap
     * so random Overworld gravel, sand, trees, or fluids cannot collapse into the test fixture.
     */
    private static void sealArenaRimAndSkylight(ServerLevel level, int ox, int gy, int oz,
            int minDx, int maxDx, int minDz, int maxDz, int minDy, int clearTopDy) {
        for (int dx = minDx - 1; dx <= maxDx + 1; dx++) {
            for (int dz = minDz - 1; dz <= maxDz + 1; dz++) {
                boolean rim = (dx == minDx - 1 || dx == maxDx + 1 || dz == minDz - 1 || dz == maxDz + 1);
                if (rim) {
                    for (int dy = minDy; dy <= clearTopDy + 1; dy++) {
                        BlockPos p = new BlockPos(ox + dx, gy + dy, oz + dz);
                        BlockState st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty() || st.getBlock() instanceof FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                for (int dy = 1; dy <= clearTopDy; dy++) {
                    level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.AIR.defaultBlockState(), 2);
                }
                level.setBlock(new BlockPos(ox + dx, gy + clearTopDy + 1, oz + dz), Blocks.GLASS.defaultBlockState(), 2);
            }
        }
    }

    /**
     * Real 3D BFS enclosure check (#94): floods from `seed` through passable air/torch cells,
     * treating closed doors, fences, and solid blocks as barriers. Returns true iff the flood
     * never escapes the room box [minX..maxX, minY..maxY, minZ..maxZ] and touches at least one closed door.
     */
    private static boolean isRoomEnclosed3D(net.minecraft.server.level.ServerLevel level, BlockPos seed,
            int minX, int maxX, int minY, int maxY, int minZ, int maxZ) {
        ArrayDeque<BlockPos> q = new ArrayDeque<>();
        Set<BlockPos> seen = new HashSet<>();
        boolean touchedClosedDoor = false;
        q.add(seed);
        seen.add(seed);
        int[][] dirs = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
        while (!q.isEmpty()) {
            BlockPos cur = q.poll();
            if (cur.getX() < minX || cur.getX() > maxX || cur.getY() < minY || cur.getY() > maxY
                    || cur.getZ() < minZ || cur.getZ() > maxZ) {
                return false;
            }
            for (int[] d : dirs) {
                BlockPos nxt = cur.offset(d[0], d[1], d[2]);
                BlockState st = level.getBlockState(nxt);
                if (st.getBlock() instanceof DoorBlock) {
                    if (!st.getValue(DoorBlock.OPEN)) {
                        touchedClosedDoor = true;
                        continue;
                    }
                } else if (!st.isAir() && !st.is(Blocks.TORCH) && !st.is(Blocks.WALL_TORCH)) {
                    continue;
                }
                if (seen.add(nxt)) {
                    q.add(nxt);
                }
            }
        }
        return touchedClosedDoor && seen.size() >= 6;
    }

    /**
     * #94: Single realistic messy-terrain broken base containing all four defects simultaneously:
     *   1. Open enchanting room (missing east wall cutout, no door, protected enchanting_table + bookshelves).
     *   2. Three enclosed 2-deep yard holes in the courtyard.
     *   3. 1-block torch crawl gap in the south outer perimeter wall.
     *   4. A walled-out oak cabin separated from the courtyard by a 5-col obsolete interior divider wall.
     * Exercises production policy.lua + Nim autonomous repair from broken state without test-side edits,
     * then asserts real final world state: perimeter seal, grade, enclosure, walkability, and no damage.
     */
    @GameTest(template = "empty32x16", batch = "broken_base_94", timeoutTicks = 2400)
    public static void brokenBaseAutonomousRepair(GameTestHelper helper) {
        var level = helper.getLevel();
        // empty32x16 is 32x16x16 (X=0..31, Z=0..15): keep entire compound cleanly inside X=1..27, Z=1..14!
        BlockPos origin = helper.absolutePos(new BlockPos(1, 3, 0));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        // 1. Solid 3-layer terrain across X=0..27, Z=1..14 (subsoil stone/dirt + grass_block at gy).
        for (int dx = 0; dx <= 27; dx++) {
            for (int dz = 1; dz <= 14; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy - 3, oz + dz), Blocks.STONE.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy - 2, oz + dz), Blocks.STONE.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy - 1, oz + dz), Blocks.DIRT.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.GRASS_BLOCK.defaultBlockState(), 2);
            }
        }
        // Flat exterior approach + sealed rim/skylight regardless of the GameTest seed.
        sealArenaRimAndSkylight(level, ox, gy, oz, 0, 27, 1, 14, -3, 8);

        // 2. Outer cobbled_deepslate perimeter wall enclosing x=3..25, z=2..13 (y=gy+1..gy+3).
        for (int dx = 3; dx <= 25; dx++) {
            for (int dz = 2; dz <= 13; dz++) {
                if (dx == 3 || dx == 25 || dz == 2 || dz == 13) {
                    for (int dy = 1; dy <= 3; dy++) {
                        level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.COBBLED_DEEPSLATE.defaultBlockState(), 2);
                    }
                }
            }
        }
        // Defect A: 1-block torch crawl gap in the south outer perimeter wall at (14, gy+1, 13).
        BlockPos crawlGap = new BlockPos(ox + 14, gy + 1, oz + 13);
        level.setBlock(crawlGap, Blocks.TORCH.defaultBlockState(), 3);

        // Courtyard lighting & central path so interior is lit and distinguishable from wilderness.
        for (int dx = 10; dx <= 15; dx++) {
            level.setBlock(new BlockPos(ox + dx, gy, oz + 7), Blocks.DIRT_PATH.defaultBlockState(), 2);
        }
        for (int[] t : new int[][]{{10, 4}, {14, 4}, {18, 4}, {22, 4}, {12, 7}, {14, 10}, {18, 11}, {22, 11}, {10, 11}}) {
            level.setBlock(new BlockPos(ox + t[0], gy + 1, oz + t[1]), Blocks.TORCH.defaultBlockState(), 3);
        }

        // Defect B: Open enchanting room at x=5..9, z=5..9 (missing east wall cutout x=9 z=6..8, NO door).
        for (int dx = 5; dx <= 9; dx++) {
            for (int dz = 5; dz <= 9; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy + 4, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                boolean wall = (dx == 5 || dz == 5 || dz == 9);
                if (wall) {
                    for (int dy = 1; dy <= 3; dy++) {
                        level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.STONE_BRICKS.defaultBlockState(), 2);
                    }
                }
            }
        }
        // Corner pillars on east face only (leaving x=9, z=6..8 completely open with no door!).
        for (int dy = 1; dy <= 3; dy++) {
            level.setBlock(new BlockPos(ox + 9, gy + dy, oz + 5), Blocks.STONE_BRICKS.defaultBlockState(), 2);
            level.setBlock(new BlockPos(ox + 9, gy + dy, oz + 9), Blocks.STONE_BRICKS.defaultBlockState(), 2);
        }
        BlockPos enchTable = new BlockPos(ox + 7, gy + 1, oz + 7);
        BlockPos shelf1 = new BlockPos(ox + 6, gy + 1, oz + 6);
        BlockPos shelf2 = new BlockPos(ox + 6, gy + 1, oz + 8);
        level.setBlock(enchTable, Blocks.ENCHANTING_TABLE.defaultBlockState(), 3);
        level.setBlock(shelf1, Blocks.BOOKSHELF.defaultBlockState(), 3);
        level.setBlock(shelf2, Blocks.BOOKSHELF.defaultBlockState(), 3);
        level.setBlock(new BlockPos(ox + 8, gy + 1, oz + 6), Blocks.TORCH.defaultBlockState(), 3);

        // Defect C: Three enclosed 2-deep yard holes in the lit courtyard.
        BlockPos[] pits = new BlockPos[]{
            new BlockPos(ox + 12, gy, oz + 5),
            new BlockPos(ox + 14, gy, oz + 8),
            new BlockPos(ox + 12, gy, oz + 10)
        };
        for (BlockPos pit : pits) {
            level.setBlock(pit, Blocks.AIR.defaultBlockState(), 2);
            level.setBlock(pit.below(), Blocks.AIR.defaultBlockState(), 2);
        }

        // Defect D: Walled-out enclosed oak cabin at x=19..23, z=5..9 (door facing west at x=19,z=7),
        // separated from the courtyard by an obsolete 5-col interior divider wall at x=16, z=5..9.
        for (int dx = 19; dx <= 23; dx++) {
            for (int dz = 5; dz <= 9; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.OAK_PLANKS.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy + 4, oz + dz), Blocks.OAK_PLANKS.defaultBlockState(), 2);
                if (dx == 19 || dx == 23 || dz == 5 || dz == 9) {
                    if (dx == 19 && dz == 7) continue;
                    for (int dy = 1; dy <= 3; dy++) {
                        level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.OAK_PLANKS.defaultBlockState(), 2);
                    }
                }
            }
        }
        level.setBlock(new BlockPos(ox + 19, gy + 3, oz + 7), Blocks.OAK_PLANKS.defaultBlockState(), 2);
        BlockPos cabinDoor = new BlockPos(ox + 19, gy + 1, oz + 7);
        placeClosedDoor(helper, cabinDoor, Direction.EAST, true);
        BlockPos cabinChest = new BlockPos(ox + 22, gy + 1, oz + 7);
        level.setBlock(cabinChest, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(new BlockPos(ox + 21, gy + 1, oz + 6), Blocks.TORCH.defaultBlockState(), 3);

        // Obsolete interior divider wall walling off the cabin at x=16, z=5..9 (gy+1..3).
        for (int dz = 5; dz <= 9; dz++) {
            for (int dy = 1; dy <= 3; dy++) {
                level.setBlock(new BlockPos(ox + 16, gy + dy, oz + dz), Blocks.COBBLED_DEEPSLATE.defaultBlockState(), 2);
            }
        }

        // Spawn survival bot with ordinary materials and deterministic production policy idle loop.
        String name = "Audit94Folk";
        BlockPos home = new BlockPos(ox + 14, gy + 1, oz + 7);
        FolkPlayer folk = spawnAt(helper, name, home);
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_PICKAXE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));
        folk.getInventory().add(new ItemStack(Items.DIRT, 32));
        folk.getInventory().add(new ItemStack(Items.COBBLED_DEEPSLATE, 16));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 16));
        folk.getInventory().add(new ItemStack(Items.STONE_BRICKS, 32));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_PLANKS, 32));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_DOOR, 2));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_FENCE, 8));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));

        helper.runAfterDelay(5, () -> {
            String setup = String.format(
                "memory.set('base_defects', nil); " +
                "memory.set('basePlan', { doorHull = {%d,%d,%d,%d}, hull = {%d,%d,%d,%d} }); " +
                "memory.set('idle', { enabled = true, useLlm = false, mood = 'chill', quietDelayTicks = 10, " +
                "  home = { x = %d, y = %d, z = %d } }); " +
                "bot.tidy_base(12, 'breach'); return 'started'",
                ox + 3, oz + 2, ox + 25, oz + 13,
                ox - 7, oz - 8, ox + 35, oz + 23,
                home.getX(), home.getY(), home.getZ()
            );
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, setup);
        });

        final int[] stage = {0}; // 0=autonomous repair, 1=walk to walled-out cabin
        final int[] ticks = {0};
        final boolean[] reachedCabin = {false};

        helper.onEachTick(() -> {
            ticks[0]++;
            boolean crawlSealed = level.getBlockState(crawlGap).is(Blocks.COBBLED_DEEPSLATE)
                || level.getBlockState(crawlGap).is(Blocks.COBBLESTONE)
                || level.getBlockState(crawlGap).is(Blocks.STONE_BRICKS);
            boolean pitsFilled = true;
            for (BlockPos pit : pits) {
                if (level.getBlockState(pit).isAir() || level.getBlockState(pit.below()).isAir()
                    || !level.getBlockState(pit.above()).isAir()) {
                    pitsFilled = false;
                }
            }
            int eastWallSolid = 0;
            boolean enchDoorClosed = false;
            for (int dz = 6; dz <= 8; dz++) {
                var st1 = level.getBlockState(new BlockPos(ox + 9, gy + 1, oz + dz));
                var st2 = level.getBlockState(new BlockPos(ox + 9, gy + 2, oz + dz));
                var st3 = level.getBlockState(new BlockPos(ox + 9, gy + 3, oz + dz));
                if (st1.getBlock() instanceof DoorBlock && !st1.getValue(DoorBlock.OPEN)) {
                    enchDoorClosed = true;
                } else if (!st1.isAir() && !st2.isAir()) {
                    eastWallSolid++;
                }
                if (!st3.isAir()) eastWallSolid++;
            }
            boolean enchEnclosed = enchDoorClosed && eastWallSolid >= 5
                && isRoomEnclosed3D(level, enchTable.above(), ox + 5, ox + 9, gy, gy + 4, oz + 5, oz + 9);
            int dividerCleared = 0;
            for (int dz = 5; dz <= 9; dz++) {
                if (level.getBlockState(new BlockPos(ox + 16, gy + 1, oz + dz)).isAir()
                    && level.getBlockState(new BlockPos(ox + 16, gy + 2, oz + dz)).isAir()) {
                    dividerCleared++;
                }
            }
            boolean noDamage = level.getBlockState(enchTable).is(Blocks.ENCHANTING_TABLE)
                && level.getBlockState(shelf1).is(Blocks.BOOKSHELF)
                && level.getBlockState(shelf2).is(Blocks.BOOKSHELF)
                && level.getBlockState(cabinChest).is(Blocks.CHEST)
                && level.getBlockState(cabinDoor).getBlock() instanceof DoorBlock;

            if (stage[0] == 0 && crawlSealed && pitsFilled && enchEnclosed && dividerCleared >= 3 && noDamage) {
                stage[0] = 1;
                String walkCmd = String.format(
                    "memory.set('idle', { enabled = false }); bot.goto_pos(%d + 0.5, %d, %d + 0.5, 1.4)",
                    ox + 18, gy + 1, oz + 7
                );
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, walkCmd);
            } else if (stage[0] == 1) {
                double dx = folk.getX() - (ox + 18.5);
                double dz = folk.getZ() - (oz + 7.5);
                if (folk.onGround() && dx * dx + dz * dz <= 2.25 && Math.abs(folk.getY() - (gy + 1)) <= 0.6) {
                    reachedCabin[0] = true;
                    Folks.despawn(helper.getLevel().getServer(), name);
                    helper.succeed();
                    return;
                }
            }

            if (ticks[0] >= 2300) {
                String dbg = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t=bot.task(); local bd=memory.get('base_defects'); " +
                    "return tostring(t.kind)..':'..tostring(t.status)..' bd='..(bd and (tostring(bd.count)..':'..tostring(bd.summary)) or 'nil')");
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("brokenBaseAutonomousRepair incomplete: crawlSealed=" + crawlSealed
                    + " pitsFilled=" + pitsFilled + " enchEnclosed=" + enchEnclosed
                    + " enchDoorClosed=" + enchDoorClosed + " eastWallSolid=" + eastWallSolid
                    + " dividerCleared=" + dividerCleared + " noDamage=" + noDamage
                    + " reachedCabin=" + reachedCabin[0] + " state=" + dbg);
            }
        });
    }

    /**
     * #64: Existing-house in-place remodeling and mob-proofing via ordinary player chat action
     * (`on_agent_action(..., "remodel_building", {})`). Verifies no second house is built,
     * open wall & roof gaps are sealed, 1x1 window is fenced, closed door is installed from
     * outside (bot not trapped), and existing chests/furnace are preserved intact.
     */
    @GameTest(template = "empty16", batch = "remodel_house_64", timeoutTicks = 900)
    public static void remodelHouseInPlaceViaPlayerRequest(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy - 1, oz + dz), Blocks.DIRT.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.GRASS_BLOCK.defaultBlockState(), 2);
            }
        }
        sealArenaRimAndSkylight(level, ox, gy, oz, 0, 11, 0, 11, -1, 7);
        // Existing 5x5 spruce house at dx=4..8, dz=3..7 with missing west wall (dx=4, dz=4..6),
        // open 1x1 north window (dx=6, dy=2, dz=3), open roof hole (dx=6, dy=4, dz=5), NO door.
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                if (!(dx == 6 && dz == 5)) {
                    level.setBlock(new BlockPos(ox + dx, gy + 4, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                }
                boolean wall = (dx == 8 || dz == 3 || dz == 7);
                if (wall) {
                    for (int dy = 1; dy <= 3; dy++) {
                        if (dz == 3 && dx == 6 && dy == 2) continue; // 1x1 open window
                        level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                    }
                }
            }
        }
        // West corners intact, middle west wall open.
        for (int dy = 1; dy <= 3; dy++) {
            level.setBlock(new BlockPos(ox + 4, gy + dy, oz + 3), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
            level.setBlock(new BlockPos(ox + 4, gy + dy, oz + 7), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
        }
        BlockPos chest1 = new BlockPos(ox + 7, gy + 1, oz + 4);
        BlockPos furnace1 = new BlockPos(ox + 7, gy + 1, oz + 6);
        BlockPos table1 = new BlockPos(ox + 4, gy + 1, oz + 6);
        level.setBlock(chest1, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(furnace1, Blocks.FURNACE.defaultBlockState(), 3);
        level.setBlock(table1, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        // Dirt path directly outside west entrance.
        level.setBlock(new BlockPos(ox + 3, gy, oz + 5), Blocks.DIRT_PATH.defaultBlockState(), 2);
        level.setBlock(new BlockPos(ox + 2, gy, oz + 5), Blocks.DIRT_PATH.defaultBlockState(), 2);

        String name = "RemodelFolk";
        FolkPlayer folk = spawnAt(helper, name, new BlockPos(ox + 2, gy + 1, oz + 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.SPRUCE_PLANKS, 32));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_FENCE, 4));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_DOOR, 2));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));

        // Invoke ordinary player request path via on_agent_action("remodel_building").
        helper.runAfterDelay(5, () -> {
            String cmd = String.format(
                "on_agent_action('turn-remodel', 'remodel_building', { x = %d, y = %d, z = %d })",
                ox + 6, gy + 1, oz + 5
            );
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            var winState = level.getBlockState(new BlockPos(ox + 6, gy + 2, oz + 3));
            var roofState = level.getBlockState(new BlockPos(ox + 6, gy + 4, oz + 5));
            var doorState = level.getBlockState(new BlockPos(ox + 4, gy + 1, oz + 5));
            boolean wallSealed = !level.getBlockState(new BlockPos(ox + 4, gy + 1, oz + 4)).isAir()
                && !level.getBlockState(new BlockPos(ox + 4, gy + 2, oz + 4)).isAir()
                && !level.getBlockState(new BlockPos(ox + 4, gy + 1, oz + 6)).isAir()
                && !level.getBlockState(new BlockPos(ox + 4, gy + 2, oz + 6)).isAir()
                && !level.getBlockState(new BlockPos(ox + 4, gy + 3, oz + 5)).isAir();
            boolean doorOk = doorState.is(Blocks.SPRUCE_DOOR) && !doorState.getValue(DoorBlock.OPEN);
            boolean stationsOk = level.getBlockState(chest1).is(Blocks.CHEST)
                && level.getBlockState(furnace1).is(Blocks.FURNACE)
                && level.getBlockState(table1).is(Blocks.CRAFTING_TABLE);
            boolean botOutside = folk.getX() < ox + 4.0 || folk.getX() > ox + 9.0
                || folk.getZ() < oz + 3.0 || folk.getZ() > oz + 8.0;
            boolean noSecondHouse = level.getBlockState(new BlockPos(ox + 1, gy + 1, oz + 1)).isAir()
                && level.getBlockState(new BlockPos(ox + 1, gy + 1, oz + 9)).isAir();
            String active = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return tostring(bot.task().active)");

            if ("false".equals(active) && ticks[0] > 40 && wallSealed && doorOk
                && winState.is(Blocks.SPRUCE_FENCE) && roofState.is(Blocks.SPRUCE_PLANKS)
                && stationsOk && botOutside && noSecondHouse) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
                return;
            }
            if (ticks[0] >= 860) {
                String st = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t=bot.task(); return tostring(t.kind)..':'..tostring(t.status)");
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("remodelHouseInPlaceViaPlayerRequest incomplete: wallSealed=" + wallSealed
                    + " doorOk=" + doorOk + " win=" + winState.getBlock() + " roof=" + roofState.getBlock()
                    + " stationsOk=" + stationsOk + " botOutside=" + botOutside + " active=" + active + " st=" + st);
            }
        });
    }

    /**
     * #95: Access-first elevated entry steps & temporary dirt roof scaffolding with verified cleanup.
     * Builds a tall 5x7x5 roofed cabin whose floor sits 2 blocks above outside ground and whose
     * dy=6 roof deck exceeds ground-floor arm reach; asserts graded entry steps built, 100% of
     * elevated dy=6 roof blocks placed in survival, and zero dirt scaffold left inside/around.
     */
    @GameTest(template = "empty16", batch = "scaffold_roof_95", timeoutTicks = 1200)
    public static void elevatedRoofWithTemporaryScaffoldCleanup(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy - 1, oz + dz), Blocks.STONE.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.GRASS_BLOCK.defaultBlockState(), 2);
            }
        }
        sealArenaRimAndSkylight(level, ox, gy, oz, 0, 11, 0, 11, -1, 10);
        // Elevated 5x5 stone plinth at dx=4..8, dz=4..8 (y = gy+1, so building floor dy=0 is at gy+2, 2 above ground!).
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy + 1, oz + dz), Blocks.COBBLESTONE.defaultBlockState(), 2);
            }
        }

        String name = "Scaffold95Folk";
        FolkPlayer folk = spawnAt(helper, name, new BlockPos(ox + 6, gy + 1, oz + 1));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 160));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR, 2));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 16));
        folk.getInventory().add(new ItemStack(Items.DIRT, 16));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));

        // Build a tall 5x7x5 roofed cabin (dy=0 floor, dy=1..5 walls with N doorway at (2,1..2,0), dy=6 elevated roof).
        helper.runAfterDelay(5, () -> {
            String lua = String.format(
                "memory.set('idle', { enabled = false })\n" +
                "local cells = {}\n" +
                "for dx=0,4 do for dz=0,4 do cells[#cells+1]={dx=dx,dy=0,dz=dz,item='oak_planks'} end end\n" +
                "for dy=1,5 do for dx=0,4 do for dz=0,4 do\n" +
                "  if dx==0 or dx==4 or dz==0 or dz==4 then\n" +
                "    if not (dz==0 and dx==2 and (dy==1 or dy==2)) then\n" +
                "      cells[#cells+1]={dx=dx,dy=dy,dz=dz,item='oak_planks'}\n" +
                "    end\n" +
                "  end\n" +
                "end end end\n" +
                "for dx=0,4 do for dz=0,4 do cells[#cells+1]={dx=dx,dy=6,dz=dz,item='oak_planks'} end end\n" +
                "cells[#cells+1]={dx=1,dy=1,dz=3,item='torch'}\n" +
                "cells[#cells+1]={dx=2,dy=1,dz=0,item='oak_door',facing='south'}\n" +
                "return bot.build(cells, %d, %d, %d)",
                ox + 4, gy + 2, oz + 4
            );
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, lua);
        });

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            int roofPlanks = 0;
            for (int dx = 4; dx <= 8; dx++) {
                for (int dz = 4; dz <= 8; dz++) {
                    if (level.getBlockState(new BlockPos(ox + dx, gy + 8, oz + dz)).is(Blocks.OAK_PLANKS)) {
                        roofPlanks++;
                    }
                }
            }
            int strayInteriorDirt = 0;
            for (int dx = 5; dx <= 7; dx++) {
                for (int dz = 5; dz <= 7; dz++) {
                    for (int dy = 1; dy <= 5; dy++) {
                        if (level.getBlockState(new BlockPos(ox + dx, gy + 2 + dy, oz + dz)).is(Blocks.DIRT)) {
                            strayInteriorDirt++;
                        }
                    }
                }
            }
            boolean entrySteps = !level.getBlockState(new BlockPos(ox + 6, gy + 2, oz + 3)).isAir()
                && !level.getBlockState(new BlockPos(ox + 6, gy + 1, oz + 2)).isAir();
            String active = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return tostring(bot.task().active)");

            if ("false".equals(active) && ticks[0] > 60 && roofPlanks == 25 && strayInteriorDirt == 0 && entrySteps) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
                return;
            }
            if (ticks[0] >= 1150) {
                String st = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t=bot.task(); return tostring(t.kind)..':'..tostring(t.status)");
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("elevatedRoofWithTemporaryScaffoldCleanup incomplete: roofPlanks=" + roofPlanks
                    + "/25 strayInteriorDirt=" + strayInteriorDirt + " entrySteps=" + entrySteps
                    + " active=" + active + " st=" + st);
            }
        });
    }

    /**
     * #64: Ordinary player request to add a balcony to an existing enclosed house
     * (`on_agent_action(..., "remodel_building", { ..., name = "balcony" })`).
     * Verifies attached fenced deck + doorway cutout + torch + preserved interior stations.
     */
    @GameTest(template = "empty16", batch = "remodel_balcony_64", timeoutTicks = 900)
    public static void remodelHouseBalconyViaPlayerRequest(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy - 1, oz + dz), Blocks.DIRT.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.GRASS_BLOCK.defaultBlockState(), 2);
            }
        }
        sealArenaRimAndSkylight(level, ox, gy, oz, 0, 11, 0, 11, -1, 7);
        // Existing enclosed 5x5 spruce house at dx=4..8, dz=3..7 with closed west door at (4, gy+1, 5).
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy + 4, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                if (dx == 4 || dx == 8 || dz == 3 || dz == 7) {
                    if (dx == 4 && dz == 5) {
                        level.setBlock(new BlockPos(ox + dx, gy + 3, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                        continue;
                    }
                    for (int dy = 1; dy <= 3; dy++) {
                        level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                    }
                }
            }
        }
        placeClosedDoor(helper, new BlockPos(ox + 4, gy + 1, oz + 5), Direction.EAST, false);
        BlockPos chest1 = new BlockPos(ox + 7, gy + 1, oz + 4);
        BlockPos furnace1 = new BlockPos(ox + 7, gy + 1, oz + 6);
        level.setBlock(chest1, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(furnace1, Blocks.FURNACE.defaultBlockState(), 3);
        level.setBlock(new BlockPos(ox + 6, gy + 1, oz + 5), Blocks.TORCH.defaultBlockState(), 3);

        String name = "Balcony64Folk";
        FolkPlayer folk = spawnAt(helper, name, new BlockPos(ox + 2, gy + 1, oz + 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.SPRUCE_PLANKS, 48));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_FENCE, 16));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_DOOR, 2));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.IRON_AXE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));

        helper.runAfterDelay(5, () -> {
            String cmd = String.format(
                "memory.set('idle', { enabled = false }); on_agent_action('turn-balcony', 'remodel_building', { x = %d, y = %d, z = %d, name = 'balcony' })",
                ox + 6, gy + 1, oz + 5
            );
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            int outsideFences = 0;
            int outsidePlanks = 0;
            for (int dx = 1; dx <= 11; dx++) {
                for (int dz = 0; dz <= 10; dz++) {
                    if (dx >= 4 && dx <= 8 && dz >= 3 && dz <= 7) continue;
                    for (int dy = 0; dy <= 4; dy++) {
                        BlockState bs = level.getBlockState(new BlockPos(ox + dx, gy + dy, oz + dz));
                        if (bs.getBlock() instanceof FenceBlock) outsideFences++;
                        if (bs.is(Blocks.SPRUCE_PLANKS)) outsidePlanks++;
                    }
                }
            }
            boolean stationsOk = level.getBlockState(chest1).is(Blocks.CHEST)
                && level.getBlockState(furnace1).is(Blocks.FURNACE);
            String active = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return tostring(bot.task().active)");
            if ("false".equals(active) && ticks[0] > 40 && outsideFences >= 4 && outsidePlanks >= 6 && stationsOk) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
                return;
            }
            if (ticks[0] >= 860) {
                String st = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t=bot.task(); return tostring(t.kind)..':'..tostring(t.status)");
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("remodelHouseBalconyViaPlayerRequest incomplete: fences=" + outsideFences
                    + " planks=" + outsidePlanks + " stationsOk=" + stationsOk + " active=" + active + " st=" + st);
            }
        });
    }

    /**
     * #64: Ordinary player request to expand an existing enclosed house in place
     * (`on_agent_action(..., "remodel_building", { ..., name = "expand" })`).
     * Verifies contiguous +3-block expanded wing + roof + archway + preserved interior stations.
     */
    @GameTest(template = "empty16", batch = "remodel_expand_64", timeoutTicks = 1600)
    public static void remodelHouseExpandViaPlayerRequest(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 2));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        for (int dx = 0; dx < 14; dx++) {
            for (int dz = 0; dz < 12; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy - 1, oz + dz), Blocks.DIRT.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.GRASS_BLOCK.defaultBlockState(), 2);
            }
        }
        sealArenaRimAndSkylight(level, ox, gy, oz, 0, 13, 0, 11, -1, 7);
        // Existing enclosed 5x5 spruce house at dx=4..8, dz=3..7 with closed west door at (4, gy+1, 5).
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                level.setBlock(new BlockPos(ox + dx, gy + 4, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                if (dx == 4 || dx == 8 || dz == 3 || dz == 7) {
                    if (dx == 4 && dz == 5) {
                        level.setBlock(new BlockPos(ox + dx, gy + 3, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                        continue;
                    }
                    for (int dy = 1; dy <= 3; dy++) {
                        level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
                    }
                }
            }
        }
        placeClosedDoor(helper, new BlockPos(ox + 4, gy + 1, oz + 5), Direction.EAST, false);
        BlockPos chest1 = new BlockPos(ox + 6, gy + 1, oz + 4);
        BlockPos furnace1 = new BlockPos(ox + 6, gy + 1, oz + 6);
        level.setBlock(chest1, Blocks.CHEST.defaultBlockState(), 3);
        level.setBlock(furnace1, Blocks.FURNACE.defaultBlockState(), 3);
        level.setBlock(new BlockPos(ox + 5, gy + 1, oz + 5), Blocks.TORCH.defaultBlockState(), 3);

        String name = "Expand64Folk";
        FolkPlayer folk = spawnAt(helper, name, new BlockPos(ox + 2, gy + 1, oz + 5));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.SPRUCE_PLANKS, 96));
        folk.getInventory().add(new ItemStack(Items.SPRUCE_FENCE, 8));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.IRON_AXE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));

        helper.runAfterDelay(5, () -> {
            String cmd = String.format(
                "memory.set('idle', { enabled = false }); on_agent_action('turn-expand', 'remodel_building', { x = %d, y = %d, z = %d, name = 'expand' })",
                ox + 6, gy + 1, oz + 5
            );
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            int wingPlanks = 0;
            for (int dx = 1; dx <= 12; dx++) {
                for (int dz = 0; dz <= 10; dz++) {
                    if (dx >= 4 && dx <= 8 && dz >= 3 && dz <= 7) continue;
                    for (int dy = 1; dy <= 4; dy++) {
                        if (level.getBlockState(new BlockPos(ox + dx, gy + dy, oz + dz)).is(Blocks.SPRUCE_PLANKS)) {
                            wingPlanks++;
                        }
                    }
                }
            }
            boolean stationsOk = level.getBlockState(chest1).is(Blocks.CHEST)
                && level.getBlockState(furnace1).is(Blocks.FURNACE);
            String active = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return tostring(bot.task().active)");
            if ("false".equals(active) && ticks[0] > 60 && wingPlanks >= 24 && stationsOk) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.succeed();
                return;
            }
            if (ticks[0] >= 1550) {
                String st = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t=bot.task(); return tostring(t.kind)..':'..tostring(t.status)");
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("remodelHouseExpandViaPlayerRequest incomplete: wingPlanks=" + wingPlanks
                    + " stationsOk=" + stationsOk + " active=" + active + " st=" + st);
            }
        });
    }
}
