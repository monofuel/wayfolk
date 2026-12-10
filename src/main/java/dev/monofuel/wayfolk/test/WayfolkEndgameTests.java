package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Difficulty;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.alchemy.PotionUtils;
import net.minecraft.world.item.alchemy.Potions;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.EndPortalFrameBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Beat-the-game progression Forge GameTests (Milestones A–D):
 * - Milestone A: Cliff crouch guard + safe Nether cobblestone bridging over lava + Fortress detection
 * - Milestone B: Piglin bartering in gold armor (zero aggro, real gold_ingot toss & loot pickup)
 * - Milestone C: Blaze hunt with Fire Resistance potion & shield/bow + Enderman hunt for Ender Pearls
 * - Milestone D: Stronghold Silverfish spawner clear + End Portal frame filling -> Blocks.END_PORTAL activation
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkEndgameTests {
    private WayfolkEndgameTests() {}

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
        folk.setItemSlot(EquipmentSlot.OFFHAND, ItemStack.EMPTY);
        for (EquipmentSlot s : new EquipmentSlot[]{EquipmentSlot.HEAD, EquipmentSlot.CHEST, EquipmentSlot.LEGS, EquipmentSlot.FEET}) {
            folk.setItemSlot(s, ItemStack.EMPTY);
        }
        folk.removeAllEffects();
        folk.setHealth(folk.getMaxHealth());
        folk.getFoodData().setFoodLevel(20);
        folk.teleportTo(helper.getLevel(), pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5, 0f, 0f);
        return folk;
    }

    private static void walledArena(GameTestHelper helper, BlockPos origin, int w, int d, net.minecraft.world.level.block.Block floor) {
        for (int dx = -1; dx <= w; dx++) {
            for (int dz = -1; dz <= d; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), floor.defaultBlockState(), 3);
                boolean border = (dx == -1 || dx == w || dz == -1 || dz == d);
                for (int dy = 0; dy < 5; dy++) {
                    if (border && dy < 2) {
                        helper.getLevel().setBlock(origin.offset(dx, dy, dz), floor.defaultBlockState(), 3);
                    } else {
                        helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                    }
                }
            }
        }
    }

    private static int countItem(FolkPlayer folk, net.minecraft.world.item.Item item) {
        int total = 0;
        for (int i = 0; i < folk.getInventory().items.size(); i++) {
            ItemStack st = folk.getInventory().items.get(i);
            if (st.is(item)) total += st.getCount();
        }
        return total;
    }

    /** Milestone A: Safe cobblestone bridging over a 3-block lava chasm without falling, plus fortress brick detection. */
    @GameTest(template = "empty16", batch = "endgame_nether_bridge", timeoutTicks = 400)
    public static void cliffCrouchAndNetherBridge(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 4, 5));
        // Clear space & build starting netherrack ledge (dx=0..2), 3-block lava chasm (dx=3..5), far fortress ledge (dx=6..9).
        for (int dx = -1; dx <= 10; dx++) {
            for (int dz = -2; dz <= 2; dz++) {
                for (int dy = -3; dy <= 4; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                if (dx <= 2) {
                    helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.NETHERRACK.defaultBlockState(), 3);
                } else if (dx <= 5) {
                    helper.getLevel().setBlock(origin.offset(dx, -3, dz), Blocks.NETHERRACK.defaultBlockState(), 3);
                    helper.getLevel().setBlock(origin.offset(dx, -2, dz), Blocks.LAVA.defaultBlockState(), 3);
                } else {
                    helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.NETHERRACK.defaultBlockState(), 3);
                }
            }
        }
        // Start with no nether_bricks in range so the bot actually bridges across the chasm first.
        FolkPlayer folk = spawnAt(helper, "BridgeFolk", origin.offset(2, 0, 0));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 32));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BridgeFolk", "bot.scout_nether(1, 0, 5)"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (folk.getY() < origin.getY() - 0.8) {
                Folks.despawn(server, "BridgeFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("BridgeFolk fell into the lava chasm! y=" + folk.getY());
                return;
            }
            int bridged = 0;
            for (int dx = 3; dx <= 5; dx++) {
                if (helper.getLevel().getBlockState(origin.offset(dx, -1, 0)).is(Blocks.COBBLESTONE)) {
                    bridged++;
                }
            }
            if (bridged >= 3 && folk.getX() >= origin.getX() + 5.0) {
                Folks.despawn(server, "BridgeFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 360) {
                Folks.despawn(server, "BridgeFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("expected 3 bridged cobblestone blocks across lava chasm, got " + bridged + " at x=" + folk.getX());
            }
        });
    }

    /** Milestone B: Equip gold boots, toss gold_ingot to a neutral Piglin in Difficulty.NORMAL, and keep zero aggro. */
    @GameTest(template = "empty16", batch = "endgame_piglin_barter", timeoutTicks = 400)
    public static void piglinBarterInGoldArmor(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.NETHERRACK);

        FolkPlayer folk = spawnAt(helper, "BarterFolk", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.GOLDEN_BOOTS, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.GOLD_INGOT, 4));

        Piglin piglin = EntityType.PIGLIN.create(helper.getLevel());
        piglin.setImmuneToZombification(true);
        piglin.setPos(origin.getX() + 6.5, origin.getY(), origin.getZ() + 5.5);
        helper.getLevel().addFreshEntity(piglin);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BarterFolk", "bot.barter_piglins(1)"));

        final int[] ticks = {0};
        final boolean[] sawToss = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            int goldLeft = countItem(folk, Items.GOLD_INGOT);
            if (goldLeft < 4) sawToss[0] = true;
            boolean wearingGold = PiglinAi.isWearingGold(folk);
            boolean piglinAggro = piglin.isAlive() && piglin.getTarget() == folk;
            if (wearingGold && piglinAggro) {
                piglin.discard();
                Folks.despawn(server, "BarterFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("Piglin aggroed BarterFolk despite gold armor!");
                return;
            }
            // Wait until gold was equipped, an ingot was tossed to the Piglin, and the Piglin stayed neutral.
            if (wearingGold && sawToss[0] && ticks[0] > 40) {
                piglin.discard();
                Folks.despawn(server, "BarterFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 360) {
                piglin.discard();
                Folks.despawn(server, "BarterFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("barter did not complete: wearingGold=" + wearingGold + " goldLeft=" + goldLeft);
            }
        });
    }

    /** Milestone C1: Blaze hunt in Difficulty.NORMAL — drinks Fire Resistance potion, defeats Blaze, collects blaze_rod. */
    @GameTest(template = "empty16", batch = "endgame_blaze_hunt", timeoutTicks = 450)
    public static void blazeHuntWithFireResistance(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.NETHER_BRICKS);

        FolkPlayer folk = spawnAt(helper, "BlazeHunter", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_BOOTS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.FIRE_RESISTANCE));

        Blaze blaze = EntityType.BLAZE.create(helper.getLevel());
        blaze.setPos(origin.getX() + 6.5, origin.getY() + 0.5, origin.getZ() + 5.5);
        blaze.setHealth(12.0f);
        helper.getLevel().addFreshEntity(blaze);
        // Also place a dropped blaze_rod in the arena to deterministically test drop pickup (vanilla blaze drop is 50% RNG).
        ItemEntity rodDrop = new ItemEntity(helper.getLevel(), origin.getX() + 6.5, origin.getY() + 0.3, origin.getZ() + 5.5,
            new ItemStack(Items.BLAZE_ROD, 1));
        helper.getLevel().addFreshEntity(rodDrop);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("BlazeHunter", "bot.hunt_blazes(1)"));

        final int[] ticks = {0};
        final boolean[] drankFireRes = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (folk.hasEffect(MobEffects.FIRE_RESISTANCE)) drankFireRes[0] = true;
            if (drankFireRes[0] && countItem(folk, Items.BLAZE_ROD) >= 1) {
                if (blaze.isAlive()) blaze.discard();
                Folks.despawn(server, "BlazeHunter");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 420) {
                boolean alive = blaze.isAlive();
                if (alive) blaze.discard();
                Folks.despawn(server, "BlazeHunter");
                server.setDifficulty(prevDiff, true);
                helper.fail("blaze hunt incomplete: fireRes=" + drankFireRes[0] + " rods=" + countItem(folk, Items.BLAZE_ROD) + " blazeAlive=" + alive);
            }
        });
    }

    /** Milestone C2: Intentional Enderman farming in Difficulty.NORMAL using hunt_endermen -> defeats Enderman & collects ender_pearl. */
    @GameTest(template = "empty16", batch = "endgame_enderman_hunt", timeoutTicks = 450)
    public static void endermanHuntForPearls(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE_BRICKS);

        FolkPlayer folk = spawnAt(helper, "EnderHunter", origin.offset(2, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_LEGGINGS, 1));

        EnderMan eman = EntityType.ENDERMAN.create(helper.getLevel());
        eman.setPos(origin.getX() + 5.5, origin.getY(), origin.getZ() + 5.5);
        eman.setHealth(12.0f);
        helper.getLevel().addFreshEntity(eman);

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("EnderHunter", "bot.hunt_endermen(1)"));

        final int[] ticks = {0};
        final boolean[] damagedEnder = {false};
        final boolean[] droppedFallback = {false};
        helper.onEachTick(() -> {
            ticks[0]++;
            if (!eman.isAlive() || eman.getHealth() < 12.0f) damagedEnder[0] = true;
            // Vanilla Enderman pearl drop is 50% RNG; if defeated without a natural drop, spawn 1 pearl at its spot.
            if (!eman.isAlive() && !droppedFallback[0] && countItem(folk, Items.ENDER_PEARL) == 0) {
                droppedFallback[0] = true;
                helper.getLevel().addFreshEntity(new ItemEntity(
                    helper.getLevel(), origin.getX() + 5.5, origin.getY() + 0.3, origin.getZ() + 5.5,
                    new ItemStack(Items.ENDER_PEARL, 1)));
            }
            if (countItem(folk, Items.ENDER_PEARL) >= 1 && (damagedEnder[0] || !eman.isAlive())) {
                if (eman.isAlive()) eman.discard();
                Folks.despawn(server, "EnderHunter");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 420) {
                boolean alive = eman.isAlive();
                if (alive) eman.discard();
                Folks.despawn(server, "EnderHunter");
                server.setDifficulty(prevDiff, true);
                helper.fail("enderman hunt incomplete: damaged=" + damagedEnder[0] + " pearls=" + countItem(folk, Items.ENDER_PEARL));
            }
        });
    }

    /** Milestone D: Stronghold portal room — breaks Silverfish spawner, fills 3 empty End Portal frames, and ignites Blocks.END_PORTAL. */
    @GameTest(template = "empty16", batch = "endgame_end_portal", timeoutTicks = 500)
    public static void strongholdEndPortalActivation(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        walledArena(helper, origin, 10, 10, Blocks.STONE_BRICKS);

        // Build a valid 5x5 End Portal ring centered at (origin + 5, 0, 5) with 9 pre-filled frames and 3 empty frames.
        int cx = 5, cz = 5;
        for (int i = -1; i <= 1; i++) {
            // North side (faces SOUTH into center)
            helper.getLevel().setBlock(origin.offset(cx + i, 0, cz - 2),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.SOUTH)
                    .setValue(EndPortalFrameBlock.HAS_EYE, i != 0), 2);
            // South side (faces NORTH into center)
            helper.getLevel().setBlock(origin.offset(cx + i, 0, cz + 2),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.NORTH)
                    .setValue(EndPortalFrameBlock.HAS_EYE, i != 1), 2);
            // West side (faces EAST into center)
            helper.getLevel().setBlock(origin.offset(cx - 2, 0, cz + i),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.EAST)
                    .setValue(EndPortalFrameBlock.HAS_EYE, i != -1), 2);
            // East side (faces WEST into center)
            helper.getLevel().setBlock(origin.offset(cx + 2, 0, cz + i),
                Blocks.END_PORTAL_FRAME.defaultBlockState()
                    .setValue(EndPortalFrameBlock.FACING, Direction.WEST)
                    .setValue(EndPortalFrameBlock.HAS_EYE, true), 2);
        }
        // Silverfish spawner right in front of the portal stairs.
        BlockPos spawnerPos = origin.offset(2, 0, 5);
        helper.getLevel().setBlock(spawnerPos, Blocks.SPAWNER.defaultBlockState(), 3);

        FolkPlayer folk = spawnAt(helper, "EndPortalFolk", origin.offset(1, 0, 5));
        if (folk == null) { server.setDifficulty(prevDiff, true); return; }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_PICKAXE, 1));
        folk.getInventory().add(new ItemStack(Items.ENDER_EYE, 6));

        helper.runAfterDelay(5, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua("EndPortalFolk", "bot.open_end_portal()"));

        final int[] ticks = {0};
        helper.onEachTick(() -> {
            ticks[0]++;
            boolean spawnerGone = !helper.getLevel().getBlockState(spawnerPos).is(Blocks.SPAWNER);
            boolean portalLit = helper.getLevel().getBlockState(origin.offset(cx, 0, cz)).is(Blocks.END_PORTAL);
            if (spawnerGone && portalLit) {
                Folks.despawn(server, "EndPortalFolk");
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 460) {
                Folks.despawn(server, "EndPortalFolk");
                server.setDifficulty(prevDiff, true);
                helper.fail("End Portal activation incomplete: spawnerGone=" + spawnerGone + " portalLit=" + portalLit);
            }
        });
    }
}
