package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_plank_route")
@PrefixGameTestTemplate(false)
public class PlankRouteCaneTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void stockedTimberKeepsLocalObservationsWhenPlanksAreFarAway(GameTestHelper h) throws Exception {
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 64; x++) {
            for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        }
        var home = new BlockPos(5, 1, 7);
        var logs = new BlockPos(9, 1, 8);
        var planks = new BlockPos(47, 1, 8);
        var food = new BlockPos(8, 1, 4);
        var stone = new BlockPos(8, 1, 11);
        var metals = new BlockPos(8, 1, 13);
        var furnace = new BlockPos(11, 1, 11);
        for (var chest : new BlockPos[]{logs, planks, food, stone, metals}) h.setBlock(chest, Blocks.CHEST);
        h.setBlock(furnace, Blocks.FURNACE);
        ((ChestBlockEntity) h.getBlockEntity(logs)).setItem(0, new ItemStack(Items.SPRUCE_LOG, 64));
        ((ChestBlockEntity) h.getBlockEntity(planks)).setItem(0, new ItemStack(Items.SPRUCE_PLANKS, 32));
        ((ChestBlockEntity) h.getBlockEntity(stone)).setItem(0, new ItemStack(Items.TORCH, 32));
        ((ChestBlockEntity) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.CHARCOAL, 8));
        var foodChest = (ChestBlockEntity) h.getBlockEntity(food);
        var named = new ItemStack(Items.SUGAR_CANE, 2);
        named.setHoverName(Component.literal("Retained named cane"));
        foodChest.setItem(0, new ItemStack(Items.SUGAR_CANE, 64));
        foodChest.setItem(1, new ItemStack(Items.SUGAR_CANE, 64));
        foodChest.setItem(2, named.copy());
        foodChest.setItem(3, new ItemStack(Items.WHEAT_SEEDS, 8));
        foodChest.setItem(4, new ItemStack(Items.WHEAT, 64));
        foodChest.setItem(5, new ItemStack(Items.WHEAT, 64));

        String[] roots = new String[3];
        for (int i = 0; i < roots.length; i++) {
            int z = 5 + i * 2;
            h.setBlock(6, 0, z, Blocks.SAND);
            h.setBlock(7, 0, z, Blocks.WATER);
            for (int y = 1; y <= i + 1; y++) h.setBlock(6, y, z, Blocks.SUGAR_CANE);
            roots[i] = coordinates(h.absolutePos(new BlockPos(6, 1, z)));
        }
        var origin = h.absolutePos(home);
        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            bestTool=function() return {item='iron_axe'} end
            tools.upkeepNeeds=function() return {},'fixture tools ready' end
            survival.needsSupplies=function() return false end
            jobs.register('plank_route',function(p)
              if p.pass==2 then assert(goTo(%d.5,%d.5,.3,1200),'cannot return to the fixture departure') end
              local logs,choice,why=observeBaseWork()
              assert(logs==64,tostring(why))
              assert(choice==(p.pass==1 and 'wait' or 'harvest_cane'),tostring(choice)..': '..tostring(why))
              assert(distanceTo(%d.5,%d.5)>26,'stock planner retraced the plank route')
              if p.pass==2 then local ok,error=runChore(choice,logs);assert(ok,error) end
              memory.set('plank_route_done',p.pass)
              return true
            end)
            function update() tasks.step() end
            function on_task_done(_,ok,result)
              if not ok then memory.set('plank_route_failure',tostring(result)) end
            end
            """.formatted(origin.getX(), origin.getZ(), origin.getX(), origin.getZ());
        var name = WayfolkTests.spawn(h, home, policy);
        String setup = WayfolkTests.chestRegistration(h, "wood", logs)
            + WayfolkTests.chestRegistration(h, "wood", planks)
            + WayfolkTests.chestRegistration(h, "food", food)
            + WayfolkTests.chestRegistration(h, "stone", stone)
            + WayfolkTests.chestRegistration(h, "metals", metals)
            + "memory.set('storage_labeled',true);memory.set('storage_label_style','wall');memory.set('drop_off',{state='complete'});"
            + "memory.set('settlement',{schema=1,buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}});"
            + "memory.set('furnace'," + coordinates(h.absolutePos(furnace)) + ");"
            + "memory.set('sugar_cane_patch',{state='planted',cells={" + String.join(",", roots) + "}});"
            + "jobs.start('plank_route',{pass=1})";
        boolean[] configured = {false}, consumed = {false};
        h.onEachTick(() -> {
            if (WayfolkTests.lua(name, "tick").startsWith("error:")) return;
            if (!configured[0]) {
                h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "plank route fixture setup failed");
                configured[0] = true;
            }
            String failure = WayfolkTests.lua(name, "memory.get('plank_route_failure')");
            h.assertTrue("nil".equals(failure), "plank route failed: " + failure);
            if (!consumed[0] && "true".equals(WayfolkTests.lua(name, "memory.get('plank_route_done')==1 and not tasks.current()"))) {
                h.assertTrue(WayfolkTests.stored(h, food, Items.SUGAR_CANE) == 130, "stocked cane was harvested");
                for (int i = 0; i < roots.length; i++) {
                    for (int y = 1; y <= i + 1; y++) h.assertBlockPresent(Blocks.SUGAR_CANE, new BlockPos(6, y, 5 + i * 2));
                }
                // Another consumer uses the ordinary stored cane between passes.
                foodChest.setItem(0, ItemStack.EMPTY);
                foodChest.setItem(1, ItemStack.EMPTY);
                h.assertTrue(!WayfolkTests.lua(name, "jobs.start('plank_route',{pass=2})").startsWith("error:"), "second pass did not start");
                consumed[0] = true;
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(consumed[0] && "true".equals(WayfolkTests.lua(name, """
                local b=memory.get('sugar_cane_last_harvest')
                return memory.get('plank_route_done')==2 and not tasks.current() and
                  b and b.expected==3 and b.stored==3 and not memory.get('__transfer')
                """)), "depleted cane reserve was not replenished");
            h.assertTrue(WayfolkTests.stored(h, food, Items.SUGAR_CANE) == 5
                && ItemStack.isSameItemSameTags(foodChest.getItem(2), named) && foodChest.getItem(2).getCount() == 2,
                "plain cane delivery or named stock changed");
            for (int i = 0; i < roots.length; i++) {
                int z = 5 + i * 2;
                h.assertBlockPresent(Blocks.SUGAR_CANE, new BlockPos(6, 1, z));
                h.assertBlockPresent(Blocks.AIR, new BlockPos(6, 2, z));
                h.assertBlockPresent(Blocks.AIR, new BlockPos(6, 3, z));
                h.assertBlockPresent(Blocks.SAND, new BlockPos(6, 0, z));
                h.assertBlockPresent(Blocks.WATER, new BlockPos(7, 0, z));
            }
            h.assertTrue(WayfolkTests.stored(h, logs, Items.SPRUCE_LOG) == 64
                && WayfolkTests.stored(h, planks, Items.SPRUCE_PLANKS) == 32
                && WayfolkTests.stored(h, metals, Items.CHARCOAL) == 8, "unrelated stocks changed");
            System.out.println("PASS stocked plank survey stopped at distant planks; depleted pass stored three upper cane and kept all roots.");
            WayfolkTests.despawn(h, name);
        });
    }

    private static String coordinates(BlockPos p) {
        return "{x=" + p.getX() + ",y=" + p.getY() + ",z=" + p.getZ() + "}";
    }
}
