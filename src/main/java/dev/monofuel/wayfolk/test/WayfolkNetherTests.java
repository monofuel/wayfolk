package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.concurrent.atomic.AtomicBoolean;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FallingBlock;
import net.minecraft.world.level.block.NetherPortalBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTest verifying real Nether portal dimension transition and safe return.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkNetherTests {
    private WayfolkNetherTests() {}

    @GameTest(template = "empty16", timeoutTicks = 1200, batch = "nether")
    public static void visitNetherPortalAndReturn(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = -3; dx <= 12; dx++) {
            for (int dz = -3; dz <= 12; dz++) {
                boolean rim = (dx == -3 || dx == 12 || dz == -3 || dz == 12);
                if (rim) {
                    for (int dy = -1; dy <= 7; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = helper.getLevel().getBlockState(p);
                        if (!st.getFluidState().isEmpty() || st.getBlock() instanceof FallingBlock) {
                            helper.getLevel().setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                for (int dy = 0; dy < 7; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                helper.getLevel().setBlock(origin.offset(dx, 7, dz), Blocks.GLASS.defaultBlockState(), 3);
            }
        }
        // Construct a real 4x5 lit Nether portal along X at z = origin.z + 5.
        BlockPos base = origin.offset(3, 0, 5);
        for (int dx = 0; dx < 4; dx++) {
            helper.getLevel().setBlock(base.offset(dx, 0, 0), Blocks.OBSIDIAN.defaultBlockState(), 3);
            helper.getLevel().setBlock(base.offset(dx, 4, 0), Blocks.OBSIDIAN.defaultBlockState(), 3);
        }
        for (int dy = 1; dy <= 3; dy++) {
            helper.getLevel().setBlock(base.offset(0, dy, 0), Blocks.OBSIDIAN.defaultBlockState(), 3);
            helper.getLevel().setBlock(base.offset(3, dy, 0), Blocks.OBSIDIAN.defaultBlockState(), 3);
            helper.getLevel().setBlock(base.offset(1, dy, 0),
                Blocks.NETHER_PORTAL.defaultBlockState().setValue(NetherPortalBlock.AXIS, Direction.Axis.X), 3);
            helper.getLevel().setBlock(base.offset(2, dy, 0),
                Blocks.NETHER_PORTAL.defaultBlockState().setValue(NetherPortalBlock.AXIS, Direction.Axis.X), 3);
        }

        String name = "NetherFolk";
        var server = helper.getLevel().getServer();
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
        folk.getInventory().clearContent();
        folk.setItemSlot(net.minecraft.world.entity.EquipmentSlot.FEET,
            new net.minecraft.world.item.ItemStack(net.minecraft.world.item.Items.GOLDEN_BOOTS));
        folk.teleportTo(helper.getLevel(), origin.getX() + 4.5, origin.getY(), origin.getZ() + 2.5, 0f, 0f);

        AtomicBoolean sawNether = new AtomicBoolean(false);
        AtomicBoolean stabilizedNetherLanding = new AtomicBoolean(false);
        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.visit_nether()");
            if (!"true".equals(res)) {
                Folks.despawn(server, name);
                helper.fail("bot.visit_nether failed: " + res);
            }
        });

        helper.onEachTick(() -> {
            FolkPlayer cur = Folks.get(name);
            if (cur == null) return;
            if (cur.serverLevel().dimension().equals(Level.NETHER)) {
                sawNether.set(true);
                if (stabilizedNetherLanding.compareAndSet(false, true)) {
                    // Normalize random Nether arrival terrain right around the generated portal
                    // (strictly preserving obsidian/portal blocks) so random lava cliffs or enclosed
                    // netherrack walls cannot flake the round-trip traversal.
                    var nether = cur.serverLevel();
                    BlockPos arrival = cur.blockPosition();
                    for (int dx = -4; dx <= 4; dx++) {
                        for (int dz = -4; dz <= 4; dz++) {
                            BlockPos floor = arrival.offset(dx, -1, dz);
                            var floorSt = nether.getBlockState(floor);
                            if (!floorSt.is(Blocks.OBSIDIAN) && !floorSt.is(Blocks.NETHER_PORTAL)
                                    && (floorSt.isAir() || !floorSt.getFluidState().isEmpty()
                                        || floorSt.getBlock() instanceof FallingBlock
                                        || floorSt.is(Blocks.MAGMA_BLOCK) || floorSt.is(Blocks.FIRE))) {
                                nether.setBlock(floor, Blocks.NETHERRACK.defaultBlockState(), 3);
                            }
                            for (int dy = 0; dy <= 3; dy++) {
                                BlockPos cell = arrival.offset(dx, dy, dz);
                                var st = nether.getBlockState(cell);
                                if (!st.isAir() && !st.is(Blocks.OBSIDIAN) && !st.is(Blocks.NETHER_PORTAL)) {
                                    nether.setBlock(cell, Blocks.AIR.defaultBlockState(), 3);
                                }
                            }
                        }
                    }
                }
            }
            if (sawNether.get() && cur.serverLevel().dimension().equals(Level.OVERWORLD)) {
                String tKind = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t=bot.task(); return t.kind");
                if ("tkNone".equals(tKind)) {
                    Folks.despawn(server, name);
                    helper.succeed();
                }
            }
        });

        helper.runAfterDelay(880, () -> {
            FolkPlayer cur = Folks.get(name);
            String diag = cur == null ? "folk=null" : String.format(
                "sawNether=%s dim=%s pos=(%.1f,%.1f,%.1f) task=%s",
                sawNether.get(), cur.serverLevel().dimension().location(),
                cur.getX(), cur.getY(), cur.getZ(),
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "local t=bot.task(); return t.kind..':'..t.status..':'..tostring(t.active)..':'..t.message"));
            Folks.despawn(server, name);
            helper.fail("Nether round-trip did not finish: " + diag);
        });
    }
}
