package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.state.BlockState;

/** Observe the actual vanilla/Forge plant support without editing or loading terrain. */
final class CropObservations {
    static void addCaneSupport(JsonObject result, ServerLevel level, BlockPos pos, BlockState current) {
        if (!current.canBeReplaced() || !level.hasChunksAt(pos.offset(-1, -1, -1), pos.offset(1, 0, 1))) return;
        boolean root = !level.getBlockState(pos.below()).is(Blocks.SUGAR_CANE)
            && Blocks.SUGAR_CANE.defaultBlockState().canSurvive(level, pos);
        result.addProperty("caneRootSupported", root);
    }
}
