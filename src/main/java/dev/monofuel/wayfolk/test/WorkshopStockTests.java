package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Observe workshop material without transferring or cooking it. */
@GameTestHolder("wayfolk_workshop_stock")
@PrefixGameTestTemplate(false)
public class WorkshopStockTests {
    @GameTest(template = "empty16", timeoutTicks = 200)
    public static void oneDoubleChestCannotSupplyItsReservedOreTwice(GameTestHelper h) {
        WayfolkTests.floor(h);
        BlockPos left = new BlockPos(4, 1, 5);
        BlockPos right = left.east();
        var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        var leftItems = (Container) h.getBlockEntity(left);
        var rightItems = (Container) h.getBlockEntity(right);
        leftItems.setItem(0, new ItemStack(Items.RAW_IRON, 1));
        rightItems.setItem(0, new ItemStack(Items.RAW_IRON, 2));
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 8), """
            jobs.register('workshop_stock',function()
              local available=storage.smeltableStock(1)
              local total=storage.smeltableStock()
              memory.set('fixture_stock',tostring(available)..','..tostring(total))
              return true
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """);
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, WayfolkTests.chestRegistration(h, "metals", left)
            + WayfolkTests.chestRegistration(h, "metals", right) + """
            memory.set('requests',{{id=99,kind='craft',status='blocked',retryAt=tick+1000,
              outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={raw_iron=3}}}}})
            jobs.start('workshop_stock')
            """));
        h.onEachTick(() -> {
            String stock = WayfolkTests.lua(name, "memory.get('fixture_stock')");
            if (stock.equals("nil") || stock.equals("error: no snapshot yet")) return;
            h.assertTrue(stock.equals("0,3"), "workshop availability and total were " + stock);
            h.assertTrue(leftItems.getItem(0).is(Items.RAW_IRON) && leftItems.getItem(0).getCount() == 1
                && rightItems.getItem(0).is(Items.RAW_IRON) && rightItems.getItem(0).getCount() == 2
                && "true".equals(WayfolkTests.lua(name,
                    "memory.get('requests')[1].outputs[1].ingredientReserve.raw_iron==3 and memory.get('__transfer')==nil")),
                "observing stock moved metal or changed its reserve");
            Folks.despawn(h.getLevel().getServer(), name);
            h.succeed();
        });
    }
}
