package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;

@GameTestHolder(Wayfolk.MODID)
public final class WayfolkDemoTests {
    private WayfolkDemoTests() {}

    @GameTest(template = "empty16", timeoutTicks = 120)
    public static void folkSpawnsAndWalks(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = 0; dx < 12; dx++) {
            for (int dz = 0; dz < 6; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.STONE.defaultBlockState(), 3);
            }
        }
        String name = "SmokeFolk";
        Folks.despawn(helper.getLevel().getServer(), name);
        if (!Folks.spawn(helper.getLevel().getServer(), name)) {
            helper.fail("failed to spawn test folk");
            return;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("spawned folk missing");
            return;
        }
        folk.teleportTo(helper.getLevel(), origin.getX() + 0.5, origin.getY(), origin.getZ() + 0.5, 0f, 0f);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,
            "function update() look(-90, 0); move(1, 0) end");
        if (!err.isEmpty()) {
            Folks.despawn(helper.getLevel().getServer(), name);
            helper.fail("setPolicy failed: " + err);
            return;
        }
        helper.runAfterDelay(40, () -> {
            double moved = folk.getX() - (origin.getX() + 0.5);
            Folks.despawn(helper.getLevel().getServer(), name);
            if (moved < 2.0) {
                helper.fail("folk did not walk forward: dx=" + moved);
                return;
            }
            helper.succeed();
        });
    }
}
