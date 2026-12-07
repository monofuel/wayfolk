package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_ordinary_road_slabs")
@PrefixGameTestTemplate(false)
public final class HotbarMovementTests {
    @GameTest(template = "empty64x16", timeoutTicks = 100, batch = "hotbar_movement")
    public static void bringsTheFirstMatchingBagStackIntoAnUnpinnedSlot(GameTestHelper h) {
        WayfolkTests.floor(h);
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 2), """
            function update() tasks.step() end
            """);
        var inventory = Folks.get(name).getInventory();
        var named = new ItemStack(Items.STICK, 6);
        named.setHoverName(Component.literal("Keep these sticks"));
        for (int slot = 0; slot < 9; slot++) inventory.setItem(slot, new ItemStack(Items.DIRT));
        inventory.setItem(8, new ItemStack(Items.STONE_AXE));
        inventory.setItem(4, named.copy());
        inventory.setItem(12, new ItemStack(Items.COBBLESTONE, 3));
        inventory.setItem(14, new ItemStack(Items.COBBLESTONE, 8));

        h.startSequence().thenExecuteAfter(3, () -> WayfolkTests.lua(name, """
            task('hotbar test',function()
              memory.set('placed_slot',toHotbar('^cobblestone$','^dirt$') or -1)
              return true
            end)
            """))
            .thenWaitUntil(() -> h.assertTrue("4".equals(WayfolkTests.lua(name, "memory.get('placed_slot')")),
                "matching bag stack did not use the unpinned slot"))
            .thenExecute(() -> {
                h.assertTrue(ItemStack.matches(inventory.getItem(4), new ItemStack(Items.COBBLESTONE, 3)),
                    "wrong ordinary stack in the selected hotbar slot");
                h.assertTrue(ItemStack.matches(inventory.getItem(12), named)
                    && ItemStack.matches(inventory.getItem(14), new ItemStack(Items.COBBLESTONE, 8))
                    && inventory.getItem(7).is(Items.DIRT) && inventory.getItem(8).is(Items.STONE_AXE),
                    "hotbar swap lost the displaced stack or moved a pinned or later stack");
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }
}
