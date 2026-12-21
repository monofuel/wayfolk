package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkPhantomCoverTests {
    private WayfolkPhantomCoverTests() {}

    @GameTest(template = "empty16", batch = "mob_phantom_cover", timeoutTicks = 280)
    public static void phantomOverheadCoverOrDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var phantom = EntityType.PHANTOM.create(level);
        if (phantom == null) {
            helper.fail("could not spawn phantom");
            return;
        }

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        WayfolkMobTacticsTests.flatFloor(helper, origin, 14, 14);
        for (int dx = 2; dx <= 5; dx++) {
            for (int dz = 5; dz <= 8; dz++) {
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
            }
        }
        for (int dy = 0; dy <= 2; dy++) {
            level.setBlock(origin.offset(2, dy, 5), Blocks.OAK_LOG.defaultBlockState(), 3);
            level.setBlock(origin.offset(5, dy, 8), Blocks.OAK_LOG.defaultBlockState(), 3);
        }
        String name = "PhantomFolk";
        var folk = WayfolkMobTacticsTests.spawnAt(helper, name, origin.offset(9, 0, 7));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));

        var previousDifficulty = server.getWorldData().getDifficulty();
        long previousTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(15000L);
        level.updateSkyBrightness();
        phantom.setPersistenceRequired();
        // Keep the flying threat present even if a random swoop gives the bot a clean hit.
        phantom.setInvulnerable(true);
        phantom.moveTo(origin.getX() + 9.5, origin.getY() + 6.5, origin.getZ() + 7.5, 0f, 0f);
        phantom.setTarget(folk);
        level.addFreshEntity(phantom);
        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()"));

        final boolean[] reachedPorch = {false};
        helper.onEachTick(() -> {
            BlockPos feet = folk.blockPosition();
            int dx = feet.getX() - origin.getX();
            int dz = feet.getZ() - origin.getZ();
            if (folk.isAlive() && phantom.isAlive() && feet.getY() == origin.getY()
                    && dx >= 2 && dx <= 5 && dz >= 5 && dz <= 8
                    && level.getBlockState(feet.above(3)).is(Blocks.OAK_PLANKS)) {
                reachedPorch[0] = true;
            }
        });
        helper.runAfterDelay(210, () -> {
            boolean alive = folk.isAlive();
            boolean phantomAlive = phantom.isAlive();
            Folks.despawn(server, name);
            phantom.discard();
            server.setDifficulty(previousDifficulty, true);
            level.setDayTime(previousTime);
            level.updateSkyBrightness();
            if (!alive || !reachedPorch[0] || !phantomAlive) {
                helper.fail("phantom cover failed: alive=" + alive
                    + " reachedPorch=" + reachedPorch[0] + " phantomAlive=" + phantomAlive);
                return;
            }
            helper.succeed();
        });
    }
}
