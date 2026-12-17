package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.animal.Chicken;
import net.minecraft.world.entity.animal.Cow;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.AABB;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTests verifying survival fenced pasture construction (#28)
 * and survival livestock feeding/breeding from ordinary chests (#22).
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkLivestockTests {
    private WayfolkLivestockTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        server.getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false, server);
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

    private static void flatFloor(GameTestHelper helper, BlockPos origin, int width, int depth) {
        var level = helper.getLevel();
        for (int dx = -3; dx <= width + 2; dx++) {
            for (int dz = -3; dz <= depth + 2; dz++) {
                boolean rim = (dx == -3 || dx == width + 2 || dz == -3 || dz == depth + 2);
                if (rim) {
                    for (int dy = -1; dy <= 6; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 6; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Solid ceiling cap at dy=6 blocks any underground aquifers, gravel, or falling dripstone.
                level.setBlock(origin.offset(dx, 6, dz), Blocks.STONE.defaultBlockState(), 3);
            }
        }
    }

    @GameTest(template = "empty16", batch = "livestock_pasture", timeoutTicks = 660)
    public static void buildPastureInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 13, 13);
        BlockPos site = origin.offset(2, 0, 2);
        String name = "PastureFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 1));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 24));
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('pasture', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build pasture failed: " + res);
            }
        });

        helper.runAfterDelay(600, () -> {
            int fences = 0;
            int gates = 0;
            for (int dx = 0; dx < 9; dx++) {
                for (int dz = 0; dz < 9; dz++) {
                    var state = helper.getLevel().getBlockState(site.offset(dx, 0, dz));
                    if (state.is(Blocks.OAK_FENCE)) fences++;
                    if (state.is(Blocks.OAK_FENCE_GATE)) gates++;
                }
            }
            Folks.despawn(helper.getLevel().getServer(), name);
            if (fences < 28 || gates < 1) {
                helper.fail("pasture incomplete: fences=" + fences + " gates=" + gates);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "livestock_breed", timeoutTicks = 400)
    public static void breedLivestockInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        BlockPos chestPos = origin.offset(5, 0, 8);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.WHEAT, 8));
            c.setItem(1, new ItemStack(Items.WHEAT_SEEDS, 8));
            c.setChanged();
        }
        // Fence in a compact 6x6 pen containing 2 adult cows, 2 adult chickens, and the feed chest.
        for (int dx = 4; dx <= 9; dx++) {
            for (int dz = 4; dz <= 9; dz++) {
                if (dx == 4 || dx == 9 || dz == 4 || dz == 9) {
                    helper.getLevel().setBlock(origin.offset(dx, 0, dz), Blocks.OAK_FENCE.defaultBlockState(), 3);
                }
            }
        }
        Cow cow1 = EntityType.COW.create(helper.getLevel());
        Cow cow2 = EntityType.COW.create(helper.getLevel());
        Chicken chick1 = EntityType.CHICKEN.create(helper.getLevel());
        Chicken chick2 = EntityType.CHICKEN.create(helper.getLevel());
        cow1.moveTo(origin.getX() + 6.5, origin.getY(), origin.getZ() + 6.5);
        cow2.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 6.5);
        chick1.moveTo(origin.getX() + 6.5, origin.getY(), origin.getZ() + 7.5);
        chick2.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.5);
        helper.getLevel().addFreshEntity(cow1);
        helper.getLevel().addFreshEntity(cow2);
        helper.getLevel().addFreshEntity(chick1);
        helper.getLevel().addFreshEntity(chick2);

        String name = "RancherFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 5));
        if (folk == null) return;
        // Put feed directly in chest; bot withdraws and breeds cows + chickens.
        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.breed_animals('', %d, %d, %d)".formatted(
                chestPos.getX(), chestPos.getY(), chestPos.getZ()));
            if (!"true".equals(res)) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.breed_animals failed: " + res);
            }
        });

        helper.runAfterDelay(320, () -> {
            AABB box = new AABB(origin.offset(-2, -1, -2), origin.offset(14, 5, 14));
            var cows = helper.getLevel().getEntitiesOfClass(Cow.class, box);
            var chicks = helper.getLevel().getEntitiesOfClass(Chicken.class, box);
            long bredAnimals = cows.stream().filter(c -> c.isBaby() || c.isInLove()).count()
                + chicks.stream().filter(c -> c.isBaby() || c.isInLove()).count();
            int wheatLeft = 0;
            if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
                for (int i = 0; i < c.getContainerSize(); i++) {
                    if (c.getItem(i).is(Items.WHEAT)) wheatLeft += c.getItem(i).getCount();
                }
            }
            for (ItemStack s : folk.getInventory().items) {
                if (s.is(Items.WHEAT)) wheatLeft += s.getCount();
            }
            Folks.despawn(helper.getLevel().getServer(), name);
            if (bredAnimals < 1 && cows.size() <= 2 && chicks.size() <= 2) {
                helper.fail("expected cows/chickens bred or in love: cows=" + cows.size()
                    + " chicks=" + chicks.size() + " bred=" + bredAnimals + " wheatLeft=" + wheatLeft);
                return;
            }
            if (wheatLeft >= 8) {
                helper.fail("expected real wheat to be consumed during breeding, wheatLeft=" + wheatLeft);
                return;
            }
            helper.succeed();
        });
    }
}
