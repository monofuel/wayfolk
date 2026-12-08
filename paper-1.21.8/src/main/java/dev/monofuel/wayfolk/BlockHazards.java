package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.FallingBlock;
import net.minecraft.world.level.block.state.BlockState;

/** Read adjacent hazards from the host's loaded Minecraft world. */
public final class BlockHazards {
    private BlockHazards() {}

    public static void observe(JsonObject result, Level level, BlockPos pos, BlockState state) {
        boolean fluid = !state.getFluidState().isEmpty();
        boolean stable = true;
        for (Direction direction : Direction.values()) {
            BlockPos at = pos.relative(direction);
            if (!level.hasChunkAt(at)) {
                stable = false;
                continue;
            }
            BlockState neighbor = level.getBlockState(at);
            if (!neighbor.getFluidState().isEmpty()) fluid = true;
            if (!neighbor.isAir() && (!neighbor.isCollisionShapeFullBlock(level, at)
                    || neighbor.getBlock() instanceof FallingBlock || level.getBlockEntity(at) != null)) {
                stable = false;
            }
        }
        result.addProperty("fluidAdjacent", fluid);
        result.addProperty("fallingAbove", level.getBlockState(pos.above()).getBlock() instanceof FallingBlock);
        result.addProperty("neighborsStable", stable);
    }
}
