package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Lean, real-world Forge GameTests covering the actual Wayfolk demo behaviors:
 *  1. Fake player spawns and walks via Nim/Lua bridge.
 *  2. Bare-hand tree harvesting (NO axe!) + deposit into an ordinary UNLABELED chest (zero permissions).
 *  3. Survival building of house, crafting_building, and storage_building via the unified Nim builder.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkDemoTests {
    private WayfolkDemoTests() {}

    private static FolkPlayer spawnAt(GameTestHelper helper, String name, BlockPos pos) {
        var server = helper.getLevel().getServer();
        server.getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false, server);
        var clearBox = new net.minecraft.world.phys.AABB(pos.offset(-20, -8, -20), pos.offset(20, 8, 20));
        for (var m : helper.getLevel().getEntitiesOfClass(net.minecraft.world.entity.monster.Monster.class, clearBox)) {
            m.discard();
        }
        Folks.despawn(server, name);
        if (!Folks.spawn(server, name)) {
            helper.fail("failed to spawn test folk " + name);
            return null;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            helper.fail("spawned folk missing: " + name);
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
                    // Seal random underground lava/water aquifers at Y=-58 so they never flood the test arena.
                    for (int dy = -2; dy <= 8; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty() || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                BlockPos subFloor = origin.offset(dx, -2, dz);
                if (!level.getBlockState(subFloor).getFluidState().isEmpty()) {
                    level.setBlock(subFloor, Blocks.STONE.defaultBlockState(), 3);
                }
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy <= 7; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                // Seal overhead with a transparent glass skylight cap so high-altitude worldgen gravel/water never falls in.
                level.setBlock(origin.offset(dx, 8, dz), Blocks.GLASS.defaultBlockState(), 3);
            }
        }
    }

    @GameTest(template = "empty16", timeoutTicks = 120)
    public static void folkSpawnsAndWalks(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 4);
        String name = "SmokeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin);
        if (folk == null) return;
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

    @GameTest(template = "empty16", timeoutTicks = 600)
    public static void bareHandTreeHarvestKeepsLogsWhenOnlyChestIsUnverified(GameTestHelper helper) {
        var level = helper.getLevel();
        long prevTime = level.getDayTime();
        level.setDayTime(1000L);
        level.updateSkyBrightness();
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        // Place a real natural oak tree (dirt below, 4 oak logs, leaves crown).
        BlockPos treeBase = origin.offset(4, 0, 4);
        helper.getLevel().setBlock(treeBase.below(), Blocks.DIRT.defaultBlockState(), 3);
        for (int dy = 0; dy < 4; dy++) {
            helper.getLevel().setBlock(treeBase.above(dy), Blocks.OAK_LOG.defaultBlockState(), 3);
        }
        for (int dx = -1; dx <= 1; dx++) {
            for (int dz = -1; dz <= 1; dz++) {
                helper.getLevel().setBlock(treeBase.offset(dx, 4, dz), Blocks.OAK_LEAVES.defaultBlockState(), 3);
            }
        }
        // Place a closer log-cornered house wall on grass (NO leaves) — must NEVER be chopped!
        BlockPos houseCorner = origin.offset(0, 0, 6);
        for (int dy = 0; dy < 3; dy++) {
            helper.getLevel().setBlock(houseCorner.above(dy), Blocks.OAK_LOG.defaultBlockState(), 3);
            helper.getLevel().setBlock(houseCorner.offset(1, dy, 0), Blocks.OAK_PLANKS.defaultBlockState(), 3);
        }
        // Place an ordinary UNLABELED chest nearby (zero registration, zero sign, zero permissions).
        BlockPos chestPos = origin.offset(1, 0, 2);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);

        String name = "LumberFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 4));
        if (folk == null) return;
        // Inventory is completely empty — NO AXE! Must punch the tree by hand!
        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.harvest_trees(3)");
            if (!res.equals("true")) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.harvest_trees failed: " + res);
            }
        });

        helper.runAfterDelay(520, () -> {
            int logsInChest = 0;
            if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity chest) {
                for (int i = 0; i < chest.getContainerSize(); i++) {
                    ItemStack s = chest.getItem(i);
                    if (s.is(Items.OAK_LOG)) logsInChest += s.getCount();
                }
            }
            int logsCarried = 0;
            for (ItemStack s : folk.getInventory().items) {
                if (s.is(Items.OAK_LOG)) logsCarried += s.getCount();
            }
            int remainingStanding = 0;
            for (int dy = 0; dy < 4; dy++) {
                if (helper.getLevel().getBlockState(treeBase.above(dy)).is(Blocks.OAK_LOG)) remainingStanding++;
            }
            int houseLogsIntact = 0;
            for (int dy = 0; dy < 3; dy++) {
                if (helper.getLevel().getBlockState(houseCorner.above(dy)).is(Blocks.OAK_LOG)) houseLogsIntact++;
            }
            String taskState = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
            Folks.despawn(helper.getLevel().getServer(), name);
            level.setDayTime(prevTime);
            level.updateSkyBrightness();
            if (houseLogsIntact < 3) {
                helper.fail("forestry chopped player house corner logs! intact=" + houseLogsIntact + "/3");
                return;
            }
            if (remainingStanding >= 4) {
                helper.fail("bot with no axe failed to chop any trunk logs by hand; task=" + taskState);
                return;
            }
            // Nearby alone is not evidence that this chest belongs to the settlement.
            if (logsInChest != 0 || logsCarried != 4 || remainingStanding != 0) {
                helper.fail("expected all four logs retained and the unverified chest untouched, got chest=" + logsInChest
                    + " carried=" + logsCarried + " remaining=" + remainingStanding + " task=" + taskState);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "demo_build", timeoutTicks = 660)
    public static void buildStorageBuildingInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        BlockPos site = origin.offset(3, 0, 3);
        String name = "BuilderFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 1));
        if (folk == null) return;
        // Give real oak logs only — builder must craft planks, crafting table, door, fences, and 4 chests itself!
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 48));
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('storage_building', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!res.equals("true")) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build failed: " + res);
            }
        });

        helper.runAfterDelay(600, () -> {
            int planksPlaced = 0;
            int chestsPlaced = 0;
            int linkedChests = 0;
            for (int dx = 0; dx < 5; dx++) {
                for (int dy = 0; dy < 6; dy++) {
                    for (int dz = 0; dz < 5; dz++) {
                        var state = helper.getLevel().getBlockState(site.offset(dx, dy, dz));
                        if (state.is(Blocks.OAK_PLANKS)) planksPlaced++;
                        if (state.is(Blocks.CHEST)) {
                            chestsPlaced++;
                            if (state.getValue(net.minecraft.world.level.block.ChestBlock.TYPE)
                                    != net.minecraft.world.level.block.state.properties.ChestType.SINGLE) {
                                linkedChests++;
                            }
                        }
                    }
                }
            }
            int invChests = folk.getInventory().countItem(Items.CHEST);
            int invPlanks = folk.getInventory().countItem(Items.OAK_PLANKS);
            Folks.despawn(helper.getLevel().getServer(), name);
            if (planksPlaced < 70 || chestsPlaced < 4 || linkedChests < 4) {
                helper.fail("storage_building incomplete: planks=" + planksPlaced
                    + " chests=" + chestsPlaced + " linked=" + linkedChests
                    + " invChests=" + invChests + " invPlanks=" + invPlanks);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "demo_house", timeoutTicks = 600)
    public static void buildHouseInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        BlockPos site = origin.offset(3, 0, 3);
        String name = "HouseFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 1));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 48));
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('house', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!res.equals("true")) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build house failed: " + res);
            }
        });

        helper.runAfterDelay(540, () -> {
            int planksPlaced = 0;
            int doorsPlaced = 0;
            for (int dx = 0; dx < 5; dx++) {
                for (int dy = 0; dy < 6; dy++) {
                    for (int dz = 0; dz < 5; dz++) {
                        var state = helper.getLevel().getBlockState(site.offset(dx, dy, dz));
                        if (state.is(Blocks.OAK_PLANKS)) planksPlaced++;
                        if (state.is(Blocks.OAK_DOOR)) doorsPlaced++;
                    }
                }
            }
            Folks.despawn(helper.getLevel().getServer(), name);
            if (planksPlaced < 35 || doorsPlaced < 1) {
                helper.fail("house incomplete: planks=" + planksPlaced + " doors=" + doorsPlaced);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "demo_craft", timeoutTicks = 640)
    public static void buildCraftingBuildingInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        BlockPos site = origin.offset(3, 0, 3);
        String name = "CraftFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(1, 0, 1));
        if (folk == null) return;
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 48));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 16));
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('crafting_building', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
            if (!res.equals("true")) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.build crafting_building failed: " + res);
            }
        });

        helper.runAfterDelay(580, () -> {
            int planksPlaced = 0;
            int tablesPlaced = 0;
            int furnacesPlaced = 0;
            int chestsPlaced = 0;
            for (int dx = 0; dx < 5; dx++) {
                for (int dy = 0; dy < 6; dy++) {
                    for (int dz = 0; dz < 5; dz++) {
                        var state = helper.getLevel().getBlockState(site.offset(dx, dy, dz));
                        if (state.is(Blocks.OAK_PLANKS)) planksPlaced++;
                        if (state.is(Blocks.CRAFTING_TABLE)) tablesPlaced++;
                        if (state.is(Blocks.FURNACE)) furnacesPlaced++;
                        if (state.is(Blocks.CHEST)) chestsPlaced++;
                    }
                }
            }
            String taskState = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
            BlockPos folkPos = folk.blockPosition();
            Folks.despawn(helper.getLevel().getServer(), name);
            if (planksPlaced < 30 || tablesPlaced < 1 || furnacesPlaced < 1 || chestsPlaced < 1) {
                helper.fail("crafting_building incomplete: planks=" + planksPlaced
                    + " tables=" + tablesPlaced + " furnaces=" + furnacesPlaced + " chests=" + chestsPlaced
                    + " pos=" + folkPos + " site=" + site + " task=" + taskState);
                return;
            }
            helper.succeed();
        });
    }

    @GameTest(template = "empty16", batch = "demo_enchant", timeoutTicks = 450)
    public static void enchantGearInSurvival(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        BlockPos chestPos = origin.offset(2, 0, 2);
        BlockPos tablePos = origin.offset(2, 0, 4);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        helper.getLevel().setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.OBSIDIAN, 4));
            chest.setItem(1, new ItemStack(Items.DIAMOND, 2));
            chest.setItem(2, new ItemStack(Items.SUGAR_CANE, 3));
            chest.setItem(3, new ItemStack(Items.LEATHER, 1));
            chest.setItem(4, new ItemStack(Items.IRON_INGOT, 6));
            chest.setItem(5, new ItemStack(Items.OAK_PLANKS, 4));
            chest.setItem(6, new ItemStack(Items.LAPIS_LAZULI, 6));
            chest.setChanged();
        }
        String name = "EnchantFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 3));
        if (folk == null) return;
        folk.experienceLevel = 0;
        folk.totalExperience = 0;
        folk.experienceProgress = 0;
        folk.giveExperienceLevels(6);
        helper.runAfterDelay(5, () -> {
            String res = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.enchant_gear('iron_pickaxe', '', %d, %d, %d)".formatted(
                chestPos.getX(), chestPos.getY(), chestPos.getZ()));
            if (!res.equals("true")) {
                Folks.despawn(helper.getLevel().getServer(), name);
                helper.fail("bot.enchant_gear failed: " + res);
            }
        });

        helper.runAfterDelay(380, () -> {
            int tablesPlaced = 0;
            for (int dx = 0; dx < 12; dx++) {
                for (int dz = 0; dz < 12; dz++) {
                    if (helper.getLevel().getBlockState(origin.offset(dx, 0, dz)).is(Blocks.ENCHANTING_TABLE)) {
                        tablesPlaced++;
                    }
                }
            }
            boolean hasEnchantedPick = false;
            int lapisRemaining = 0;
            for (ItemStack s : folk.getInventory().items) {
                if (s.is(Items.IRON_PICKAXE) && s.isEnchanted()) hasEnchantedPick = true;
                if (s.is(Items.LAPIS_LAZULI)) lapisRemaining += s.getCount();
            }
            int xpAfter = folk.experienceLevel;
            Folks.despawn(helper.getLevel().getServer(), name);
            if (tablesPlaced < 1) {
                helper.fail("expected EnchantFolk to craft and place an enchanting_table");
                return;
            }
            if (!hasEnchantedPick) {
                helper.fail("expected EnchantFolk to carry an enchanted iron_pickaxe (xp=" + xpAfter + " lapis=" + lapisRemaining + ")");
                return;
            }
            if (xpAfter >= 6) {
                helper.fail("expected vanilla enchanting to spend XP levels, still at " + xpAfter);
                return;
            }
            helper.succeed();
        });
    }
}
