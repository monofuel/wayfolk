package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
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
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 6), """
            jobs.register('legacy_house_clearance',function()
              local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
              jobs.plan(plan)
              local ok=buildHouse(plan,nil)
              memory.set('fixture_house_result',ok and 'built' or 'blocked')
              return true
            end)
            function update()
              if not memory.get('fixture_house_started') then
                memory.set('fixture_house_started',true)
                jobs.start('legacy_house_clearance')
              end
              tasks.step()
            end
            """.formatted(corner.getX(), corner.getZ(), corner.getX()+4, corner.getZ()+4, corner.getY()));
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
}
