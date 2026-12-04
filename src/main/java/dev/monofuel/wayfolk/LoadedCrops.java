package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;

/** Reports actual crops in a bounded read of already-loaded chunks. */
final class LoadedCrops {
    private static final int PAGE_SIDE = 16;

    private LoadedCrops() {}

    static JsonObject wheat(ServerLevel level, int x0, int x1, int y, int z0, int z1) {
        if (x0 > x1 || z0 > z1 || (long) x1 - x0 >= PAGE_SIDE || (long) z1 - z0 >= PAGE_SIDE
                || x0 < -30000000 || x1 > 30000000 || z0 < -30000000 || z1 > 30000000
                || y < level.getMinBuildHeight() || y >= level.getMaxBuildHeight()) {
            throw new IllegalArgumentException("invalid wheat plot observation bounds");
        }
        var cells = new JsonArray();
        var position = new BlockPos.MutableBlockPos();
        for (int x = x0; x <= x1; x++) {
            for (int z = z0; z <= z1; z++) {
                position.set(x, y, z);
                if (!level.hasChunkAt(position)) {
                    throw new IllegalArgumentException("part of the wheat plot is in an unloaded chunk");
                }
                var state = level.getBlockState(position);
                var cell = new JsonObject();
                cell.addProperty("block", state.isAir() ? "air" : BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath());
                if (state.is(Blocks.WHEAT) && state.getBlock() instanceof CropBlock crop) {
                    cell.addProperty("age", crop.getAge(state));
                    cell.addProperty("maxAge", crop.getMaxAge());
                }
                cells.add(cell);
            }
        }
        var reply = new JsonObject();
        reply.addProperty("ok", true);
        reply.add("cells", cells);
        return reply;
    }
}
