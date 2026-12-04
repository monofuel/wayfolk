package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_workshop_fuel")
@PrefixGameTestTemplate(false)
public class LoadedWorkshopFuelTests {
    @GameTest(template = "empty16", timeoutTicks = 2200)
    public static void ordinaryCoalInAnUnlabeledChestPreventsUnneededCharcoal(GameTestHelper h) {
        WayfolkTests.floor(h);
        var wood = new BlockPos(3, 1, 5);
        var metals = new BlockPos(11, 1, 7);
        var coal = new BlockPos(14, 1, 13);
        var oven = new BlockPos(8, 1, 5);
        for (var cell : new BlockPos[]{wood, metals, coal}) h.setBlock(cell, Blocks.CHEST);
        h.setBlock(oven, Blocks.FURNACE);
        var woodStock = (Container)h.getBlockEntity(wood);
        woodStock.setItem(0, new ItemStack(Items.OAK_LOG, 6));
        woodStock.setItem(1, new ItemStack(Items.STICK, 8));
        var fuelStock = (Container)h.getBlockEntity(coal);
        var named = new ItemStack(Items.COAL, 3);
        named.setHoverName(Component.literal("Keep marked coal"));
        fuelStock.setItem(0, named.copy());
        fuelStock.setItem(1, new ItemStack(Items.COAL, 2));
        var furnace = (Container)h.getBlockEntity(oven);
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 6), WayfolkTests.normalPolicy("wait") + """
            jobs.register('fuel_stock_fixture',function()
              local ok,why=upkeep.run('fuel')
              memory.set('fuel_stock_fixture',ok and 'done' or why)
              return ok
            end)
            function update() tasks.step() end
            """);
        var bot = Folks.get(name);
        var start = bot.position();
        var at = h.absolutePos(oven);
        h.runAfterDelay(3, () -> {
            h.assertTrue(h.getLevel().hasChunkAt(h.absolutePos(coal)), "fuel source is not loaded");
            String setup = WayfolkTests.chestRegistration(h, "wood", wood)
                + WayfolkTests.chestRegistration(h, "metals", metals) + """
                memory.set('house',{wood='oak'})
                memory.set('furnace',{x=%d,y=%d,z=%d})
                memory.set('stock_targets',{fuel=2})
                jobs.start('fuel_stock_fixture')
                return true
                """.formatted(at.getX(), at.getY(), at.getZ());
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "fuel fixture failed to start");
        });
        h.onEachTick(() -> h.assertTrue(furnace.isEmpty(),
            "the workshop started burning logs despite two ordinary loaded coal"));
        h.succeedWhen(() -> {
            h.assertTrue("done".equals(WayfolkTests.lua(name, "memory.get('fuel_stock_fixture')")),
                "fuel stock check did not finish");
            h.assertTrue(bot.position().distanceTo(start) < 0.5 && furnace.isEmpty(),
                "the fulfilled fuel check walked or altered the furnace");
            h.assertTrue(woodStock.getItem(0).getCount() == 6 && woodStock.getItem(1).getCount() == 8
                && ItemStack.matches(fuelStock.getItem(0), named) && fuelStock.getItem(1).getCount() == 2
                && WayfolkTests.stored(h, metals, Items.CHARCOAL) == 0, "the fulfilled fuel check consumed or moved stock");
            WayfolkTests.despawn(h, name);
        });
    }
}
