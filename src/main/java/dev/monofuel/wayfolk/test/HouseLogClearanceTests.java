package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraft.world.level.block.RotatedPillarBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_house_log_clearance")
@PrefixGameTestTemplate(false)
public final class HouseLogClearanceTests {
    @GameTest(template = "empty16", timeoutTicks = 3200, batch = "house_placed_beam")
    public static void aBuiltBeamIsNotClearedAsATree(GameTestHelper h) {
        build(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 5200, batch = "house_rooted_tree")
    public static void aRootedTreeCanBeClearedFromTheHouseSite(GameTestHelper h) {
        build(h, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "house_reload_after_clearance")
    public static void ordinaryHouseCompletesAcrossNativeReload(GameTestHelper h) {
        WayfolkTests.nativeReloadDuringHouse(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 10000, batch = "house_existing_chest_and_bench")
    public static void ordinaryHouseCraftsMaterialsAroundTheExistingBench(GameTestHelper h) {
        WayfolkTests.buildAroundChestAndBench(h);
    }

    @GameTest(templateNamespace = "wayfolk_house_loaded_material", template = "empty16",
        timeoutTicks = 4800, batch = "house_loaded_planks")
    public static void ordinaryHouseDrawsExactPlanksFromAnUnlabeledChest(GameTestHelper h) {
        WayfolkTests.floor(h);
        var source = new BlockPos(3, 1, 2);
        var neighbor = new BlockPos(3, 1, 4);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(neighbor, Blocks.CHEST);
        var stock = (Container) h.getBlockEntity(source);
        var unrelated = (Container) h.getBlockEntity(neighbor);
        var named = new ItemStack(Items.OAK_PLANKS, 8);
        named.setHoverName(Component.literal("Keep these boards"));
        var carried = named.copy();
        carried.setCount(2);
        stock.setItem(0, named.copy());
        stock.setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
        stock.setItem(2, new ItemStack(Items.OAK_PLANKS, 16));
        var foreign = new ItemStack(Items.SPRUCE_PLANKS, 32);
        unrelated.setItem(0, foreign.copy());

        var corner = h.absolutePos(new BlockPos(5, 0, 5));
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 6), housePolicy(corner));
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        inventory.setItem(0, new ItemStack(Items.OAK_DOOR));
        inventory.setItem(1, carried.copy());
        inventory.setItem(2, new ItemStack(Items.DIRT, 8));
        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(stock.getItem(0), named)
                && ItemStack.matches(unrelated.getItem(0), foreign)
                && inventory.items.stream().anyMatch(s -> ItemStack.matches(s, carried)),
                "legacy house touched named or unrelated stock");
            if (generation[0] < 0 && h.getBlockState(new BlockPos(6, 1, 5)).is(Blocks.OAK_PLANKS)) {
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
            var result = WayfolkTests.lua(name, "return memory.get('fixture_house_result')");
            int ordinary = stock.getItem(1).getCount() + stock.getItem(2).getCount();
            if (result.equals("blocked")) h.fail("the original house blocked with " + ordinary
                + " ordinary planks still in the unregistered chest");
            if (!result.equals("built") || generation[0] < 0 || !WayfolkTests.reloaded(h, folk, generation[0])) return;
            for (int x = 5; x <= 9; x++) for (int z = 5; z <= 9; z++)
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 4, z));
            h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(5, 1, 7));
            h.assertTrue(ordinary == 9 && WayfolkTests.count(name, Items.OAK_PLANKS) == 2
                && WayfolkTests.count(name, Items.OAK_DOOR) == 0, "expected exactly 71 ordinary planks and one ordinary door");
            h.assertTrue("true".equals(WayfolkTests.lua(name,
                "return not memory.get('chest') and not memory.get('storage') and not memory.get('__transfer')")),
                "a direct loaded withdrawal created a storage registry or left a transfer");
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    private static void build(GameTestHelper h, boolean natural) {
        WayfolkTests.floor(h);
        var obstacle = new BlockPos(7, 1, 7);
        var beam = Blocks.OAK_LOG.defaultBlockState().setValue(RotatedPillarBlock.AXIS, Direction.Axis.X);
        if (natural) {
            h.setBlock(obstacle.below(), Blocks.DIRT);
            for (int y = 1; y <= 4; y++) h.setBlock(7, y, 7, Blocks.OAK_LOG);
            var leaves = Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true);
            for (var side : Direction.Plane.HORIZONTAL) h.setBlock(obstacle.above(3).relative(side), leaves);
            h.setBlock(obstacle.above(4), leaves);
        } else {
            h.getLevel().setBlockAndUpdate(h.absolutePos(obstacle), beam);
            h.getLevel().setBlockAndUpdate(h.absolutePos(obstacle.east()), beam);
        }
        var corner = h.absolutePos(new BlockPos(5, 0, 5));
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 6), housePolicy(corner));
        var inventory = Folks.get(name).getInventory();
        inventory.setItem(0, new ItemStack(Items.STONE_AXE));
        inventory.setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
        inventory.setItem(2, new ItemStack(Items.OAK_PLANKS, 20));
        inventory.setItem(3, new ItemStack(Items.OAK_DOOR));
        inventory.setItem(4, new ItemStack(Items.DIRT, 8));
        h.onEachTick(() -> {
            if (!natural) h.assertTrue(h.getBlockState(obstacle).equals(beam) && h.getBlockState(obstacle.east()).equals(beam),
                "the house job cut an existing horizontal beam off a stone floor");
            var result = WayfolkTests.lua(name, "return memory.get('fixture_house_result')");
            if (result.equals("nil") || result.startsWith("error:")) return;
            if (natural) {
                h.assertTrue(result.equals("built") && WayfolkTests.count(name, Items.OAK_LOG) == 4,
                    "the house job did not use normal cuts through the selected rooted trunk");
                h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(5, 1, 7));
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(7, 4, 7));
                h.assertBlockPresent(Blocks.DIRT, obstacle.below());
            } else {
                h.assertTrue(result.equals("blocked") && inventory.getItem(0).getDamageValue() == 0
                    && WayfolkTests.count(name, Items.OAK_PLANKS) == 84,
                    "the known occupied site should leave its existing blocks and supplies intact");
            }
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    private static String housePolicy(BlockPos corner) {
        return """
            jobs.register('legacy_house_clearance',function()
              local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
              jobs.plan(plan)
              local ok=buildHouse(plan,nil)
              memory.set('fixture_house_result',ok and 'built' or 'blocked')
              return true
            end)
            function update()
              if not memory.get('fixture_house_result') and not tasks.current() then
                jobs.start('legacy_house_clearance')
              end
              tasks.step()
            end
            """.formatted(corner.getX(), corner.getZ(), corner.getX()+4, corner.getZ()+4, corner.getY());
    }
}
