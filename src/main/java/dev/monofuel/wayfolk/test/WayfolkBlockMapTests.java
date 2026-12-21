package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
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
 * Forge GameTest for #136: Stacked Y-level ASCII 3D block-cube observation.
 * Verifies:
 *  1. Local 9x5x9 snapshot through Lua `blocks.map(...)` and `Wayfolk.devInspect`.
 *  2. Wider 11x7x11 inclusive-bounds cube routed off-tick through `Queries.region`
 *     with omitted-air cells rendered accurately as `.`, `@` for bot in air,
 *     multi-Y stairs/roof/lava alignment, and safe walk_targets excluding lava.
 *  3. Oversized bounds rejected explicitly without silent cropping.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkBlockMapTests {
    private WayfolkBlockMapTests() {}

    @GameTest(template = "empty16", batch = "block_map_136", timeoutTicks = 160)
    public static void stackedAsciiCubeLocalAndRegion(GameTestHelper helper) {
        var level = helper.getLevel();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        int ox = origin.getX();
        int gy = origin.getY();
        int oz = origin.getZ();

        // Build an 11x7x11 multi-Y test scene: stone floor at gy, open air room,
        // 3-step oak staircase east, elevated spruce roof at gy+4, and lava SE.
        for (int dx = 0; dx <= 10; dx++) {
            for (int dz = 0; dz <= 10; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy, oz + dz), Blocks.STONE.defaultBlockState(), 2);
                for (int dy = 1; dy <= 5; dy++) {
                    level.setBlock(new BlockPos(ox + dx, gy + dy, oz + dz), Blocks.AIR.defaultBlockState(), 2);
                }
            }
        }
        // North stone-brick wall with 1x2 doorway at (ox+5, gy+1..2, oz+2).
        for (int dx = 3; dx <= 7; dx++) {
            for (int dy = 1; dy <= 3; dy++) {
                if (dx == 5 && dy <= 2) continue;
                level.setBlock(new BlockPos(ox + dx, gy + dy, oz + 2), Blocks.STONE_BRICKS.defaultBlockState(), 2);
            }
        }
        // 3-step oak staircase ascending east on gy+1..gy+3.
        level.setBlock(new BlockPos(ox + 7, gy + 1, oz + 5), Blocks.OAK_STAIRS.defaultBlockState(), 2);
        level.setBlock(new BlockPos(ox + 8, gy + 2, oz + 5), Blocks.OAK_STAIRS.defaultBlockState(), 2);
        level.setBlock(new BlockPos(ox + 9, gy + 3, oz + 5), Blocks.OAK_STAIRS.defaultBlockState(), 2);
        // Elevated spruce plank roof canopy at gy+4 (above the 9x5x9 local snapshot height!).
        for (int dx = 4; dx <= 6; dx++) {
            for (int dz = 4; dz <= 6; dz++) {
                level.setBlock(new BlockPos(ox + dx, gy + 4, oz + dz), Blocks.SPRUCE_PLANKS.defaultBlockState(), 2);
            }
        }
        // Lava hazard directly SE of bot at (ox+6, gy+1, oz+6).
        BlockPos lavaPos = new BlockPos(ox + 6, gy + 1, oz + 6);
        level.setBlock(lavaPos, Blocks.LAVA.defaultBlockState(), 2);

        String name = "Map136Folk";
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
        BlockPos botFeet = new BlockPos(ox + 5, gy + 1, oz + 5);
        folk.teleportTo(level, botFeet.getX() + 0.5, botFeet.getY(), botFeet.getZ() + 0.5, 0f, 0f);

        final long[] regionToken = {0L};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            ticks[0]++;
            if (ticks[0] == 5) {
                // 1. Verify Lua/Nim bridge `blocks.map(...)` on local snapshot.
                String luaMap = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "memory.set('idle', { enabled = false }); return blocks.map({ radius = 2, vertical = 1 })");
                if (luaMap == null || !luaMap.contains("Bot=(" + botFeet.getX() + "," + botFeet.getY() + "," + botFeet.getZ() + ") in air")
                        || !luaMap.contains("@") || !luaMap.contains("lava") || !luaMap.contains("stone")) {
                    Folks.despawn(server, name);
                    helper.fail("Lua blocks.map mismatch: " + luaMap);
                    return;
                }

                // 2. Verify oversized request is rejected cleanly (never silently cropped).
                boolean rejected = false;
                try {
                    dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name, "inspect_block_map", "{\"radius\":10}");
                } catch (RuntimeException expected) {
                    rejected = expected.getMessage() != null && expected.getMessage().contains("radius");
                }
                if (!rejected) {
                    Folks.despawn(server, name);
                    helper.fail("Oversized inspect_block_map radius=10 was not rejected");
                    return;
                }

                // 3. Issue wider 11x7x11 inclusive-bounds cube (must use Queries.region off-tick!).
                String wideArgs = String.format(
                    "{\"x1\":%d,\"y1\":%d,\"z1\":%d,\"x2\":%d,\"y2\":%d,\"z2\":%d}",
                    ox, gy, oz, ox + 10, gy + 6, oz + 10
                );
                regionToken[0] = dev.monofuel.wayfolk.nim.Wayfolk.devInspect(name, "inspect_block_map", wideArgs);
            } else if (regionToken[0] != 0L) {
                String res = dev.monofuel.wayfolk.nim.Wayfolk.devInspectResult(regionToken[0]);
                if (res != null && !res.isEmpty()) {
                    JsonObject doc = JsonParser.parseString(res).getAsJsonObject();
                    boolean ok = doc.has("ok") && doc.get("ok").getAsBoolean();
                    String map = doc.has("map") ? doc.get("map").getAsString() : "";
                    boolean hasHeader = map.contains("X=" + ox + ".." + (ox + 10))
                        && map.contains("Y=" + gy + ".." + (gy + 6));
                    boolean hasRoof = map.contains("spruce_planks");
                    boolean hasStairs = map.contains("oak_stairs");
                    boolean hasBricks = map.contains("stone_bricks");
                    boolean hasLava = map.contains("lava");
                    boolean hasBotAir = map.contains("@ bot in air");
                    boolean hasOmittedAirDots = map.contains(".....");
                    boolean lavaInWalk = false;
                    int walkCount = 0;
                    if (doc.has("walk_targets") && doc.get("walk_targets").isJsonArray()) {
                        for (var el : doc.getAsJsonArray("walk_targets")) {
                            walkCount++;
                            var arr = el.getAsJsonArray();
                            if (arr.get(0).getAsInt() == lavaPos.getX()
                                    && arr.get(1).getAsInt() == lavaPos.getY()
                                    && arr.get(2).getAsInt() == lavaPos.getZ()) {
                                lavaInWalk = true;
                            }
                        }
                    }
                    Folks.despawn(server, name);
                    if (ok && hasHeader && hasRoof && hasStairs && hasBricks && hasLava
                            && hasBotAir && hasOmittedAirDots && !lavaInWalk && walkCount >= 4) {
                        helper.succeed();
                    } else {
                        helper.fail("Wide region inspect_block_map failed: ok=" + ok + " header=" + hasHeader
                            + " roof=" + hasRoof + " stairs=" + hasStairs + " bricks=" + hasBricks
                            + " lava=" + hasLava + " botAir=" + hasBotAir + " dots=" + hasOmittedAirDots
                            + " lavaInWalk=" + lavaInWalk + " walkCount=" + walkCount + " res=" + res);
                    }
                    return;
                }
            }
            if (ticks[0] >= 150) {
                Folks.despawn(server, name);
                helper.fail("Timed out waiting for wide inspect_block_map region result");
            }
        });
    }
}
