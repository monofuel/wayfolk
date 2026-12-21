package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTest for #128: Scenic Discovery Journal, Chat Recap & Guided VR Co-Op Tour.
 * Verifies in real Minecraft survival:
 *  1. Real scenic waterfront blocks are detected via `recordDiscovery`, persisted to
 *     `world_discoveries`, and surfaced alongside completed `built_landmarks` in `journalRecap(false)`
 *     without leaking raw private player-authored labels.
 *  2. Starting a guided tour (`start_tour` / `give_tour`) navigates cleanly to a recorded landmark
 *     without home-leash yanking and without damaging an adjacent protected player house/chest.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkExplorationTourTests {
    private WayfolkExplorationTourTests() {}

    @GameTest(template = "empty16", batch = "explore_tour_128", timeoutTicks = 260)
    public static void discoveryJournalAndGuidedTour(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        // Build a 15x15 ground clearing with a real scenic waterfront (sand shore + open water)
        // on the west side, an open walkway east, and a protected player house/chest off to the south.
        for (int dx = 0; dx <= 14; dx++) {
            for (int dz = 0; dz <= 14; dz++) {
                boolean isWater = dx <= 3 && dz >= 2 && dz <= 7;
                boolean isShore = dx >= 4 && dx <= 6 && dz >= 2 && dz <= 7;
                var floor = isWater ? Blocks.WATER : (isShore ? Blocks.SAND : Blocks.GRASS_BLOCK);
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), floor.defaultBlockState(), 2);
                if (isWater) {
                    level.setBlock(new BlockPos(ox + dx, gy - 1, oz + dz), Blocks.SAND.defaultBlockState(), 2);
                }
                for (int dy = 1; dy <= 4; dy++) {
                    level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.AIR.defaultBlockState(), 2);
                }
            }
        }

        // Protected player structure (oak planks + chest) along the south edge (must remain untouched).
        BlockPos playerChest = new BlockPos(ox + 8, gy + 1, oz + 11);
        BlockPos playerWall = new BlockPos(ox + 8, gy + 1, oz + 12);
        level.setBlock(playerChest, Blocks.CHEST.defaultBlockState(), 2);
        level.setBlock(playerWall, Blocks.OAK_PLANKS.defaultBlockState(), 2);

        // Simple gazebo marker at east target (ox+12, gy+1, oz+5).
        BlockPos tourTarget = new BlockPos(ox + 12, gy + 1, oz + 5);
        level.setBlock(new BlockPos(ox + 13, gy + 1, oz + 5), Blocks.STONE_BRICKS.defaultBlockState(), 2);
        level.setBlock(new BlockPos(ox + 13, gy + 2, oz + 5), Blocks.TORCH.defaultBlockState(), 2);

        String name = "Tour128Folk";
        var server = level.getServer();
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            helper.fail("failed to spawn " + name);
            return;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("missing " + name);
            return;
        }
        // Start bot on the sandy shore beside the water so local 9x5x9 perception sees the waterfront.
        BlockPos startPos = new BlockPos(ox + 5, gy + 1, oz + 5);
        folk.teleportTo(level, startPos.getX() + 0.5, startPos.getY(), startPos.getZ() + 0.5, 0f, 0f);

        final int[] ticks = {0};
        final boolean[] tourStarted = {false};

        helper.onEachTick(() -> {
            ticks[0]++;
            if (ticks[0] == 6) {
                // Record a distant home (>25 blocks away) + a recorded landmark with a private raw `name`
                // to verify (a) discovery detection & persistence, (b) privacy in journalRecap, and
                // (c) tour navigation without home-leash yanking!
                String setupLua = String.format(
                    "memory.set('idle', { enabled = false, home = { x = %d, y = %d, z = %d }, lastRun = {}, failedUntil = {} }); " +
                    "memory.set('built_landmarks', { { name = 'Private Player Label', kind = 'ascii:lakeside_gazebo', x = %d, y = %d, z = %d } }); " +
                    "local d = recordDiscovery(); " +
                    "local recap = journalRecap(false); " +
                    "local stops = planTourStops('gazebo'); " +
                    "return (d and d.kind or 'nil') .. '||' .. tostring(recap) .. '||' .. tostring(#stops) .. '||' .. tostring(stops[1] and stops[1].name or 'none')",
                    ox - 40, gy + 1, oz - 40,
                    tourTarget.getX(), tourTarget.getY(), tourTarget.getZ());
                String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, setupLua);
                if (res == null || !res.startsWith("waterfront||")) {
                    helper.fail("expected waterfront discovery from real Minecraft blocks, got: " + res);
                    return;
                }
                if (!res.contains("lakeside gazebo") || !res.contains("scenic waterfront")) {
                    helper.fail("journalRecap must surface both recorded build and waterfront discovery: " + res);
                    return;
                }
                if (res.contains("Private Player Label")) {
                    helper.fail("journalRecap/planTourStops leaked raw private player label: " + res);
                    return;
                }
                if (!res.endsWith("||1||lakeside gazebo")) {
                    helper.fail("targeted planTourStops('gazebo') should select lakeside gazebo: " + res);
                    return;
                }

                // Start the guided tour to the lakeside gazebo!
                String started = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "return tostring(creative.start_tour('GuestPlayer', '', 'gazebo'))");
                if (!"true".equals(started)) {
                    helper.fail("start_tour failed: " + started);
                    return;
                }
                tourStarted[0] = true;
            }

            if (tourStarted[0] && ticks[0] >= 12) {
                double dist = Math.hypot(folk.getX() - (tourTarget.getX() + 0.5), folk.getZ() - (tourTarget.getZ() + 0.5));
                if (dist <= 4.5) {
                    // Verify protected player chest & wall were completely preserved.
                    if (!level.getBlockState(playerChest).is(Blocks.CHEST)
                            || !level.getBlockState(playerWall).is(Blocks.OAK_PLANKS)) {
                        helper.fail("guided tour damaged adjacent player structure/chest");
                        return;
                    }
                    // Verify world_discoveries persisted in memory.
                    String persisted = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                        "local ws = memory.get('world_discoveries') or {}; return tostring(#ws)");
                    if (!"1".equals(persisted)) {
                        helper.fail("expected 1 persisted world_discoveries entry, got: " + persisted);
                        return;
                    }
                    Folks.despawn(server, name);
                    helper.succeed();
                }
            }
        });
    }
}
