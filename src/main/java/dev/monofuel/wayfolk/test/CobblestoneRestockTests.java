package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_cobblestone_restock")
@PrefixGameTestTemplate(false)
public class CobblestoneRestockTests {
    @GameTest(template = "empty16", timeoutTicks = 4800)
    public static void minesOnlyTheMissingOrdinaryCobblestoneAndRestoresTheGround(GameTestHelper h) {
        h.assertTrue(h.getLevel().getServer() instanceof GameTestServer, "requires an isolated world");
        WayfolkTests.floor(h);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, -1, z, Blocks.STONE);
        var chest = new BlockPos(12, 1, 12);
        h.setBlock(chest, Blocks.CHEST);
        NewOwnerWoodTests.label(h, chest, "Stone & Building");
        var stock = (Container) h.getBlockEntity(chest);
        var kept = new ItemStack(Items.COBBLESTONE, 3);
        kept.setHoverName(Component.literal("Keep these stone samples"));
        stock.setItem(0, kept.copy());
        stock.setItem(1, new ItemStack(Items.COBBLESTONE, 6));
        var home = h.absolutePos(new BlockPos(0, 0, 0));
        var name = WayfolkTests.spawn(h, new BlockPos(7, 1, 7), WayfolkTests.normalPolicy("wait") + """
            jobs.register('stone_stock_fixture',function()
              local id=memory.get('__job').id
              local retained=memory.get('stone_stock_job')
              assert(not retained or retained==id,'reload replaced the original quarry job')
              memory.set('stone_stock_job',id)
              local ok,why=upkeep.run('stone')
              memory.set('stone_stock_result',ok and 'done' or why or 'stone restocking did not settle')
              return ok
            end)
            function update()
              if memory.get('stone_stock_armed') and not memory.get('stone_stock_result') and not tasks.current() then
                jobs.start('stone_stock_fixture')
              end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.WOODEN_PICKAXE));
        bot.getInventory().setItem(1, new ItemStack(Items.DIRT, 4));
        bot.getInventory().setItem(2, kept.copy());
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('house',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,wood='oak',door='east'})
            memory.set('stone_stock_armed',true)
            return true
            """.formatted(home.getX(), home.getX() + 2, home.getZ(), home.getZ() + 2, home.getY()))),
            "the ordinary stone chore did not start"));
        int[] before = {-1};
        h.onEachTick(() -> {
            if (before[0] < 0 && "true".equals(WayfolkTests.lua(name, "return (memory.get('surface_stone_mined') or 0)>0"))) {
                before[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "stone reload did not start");
            }
        });
        h.succeedWhen(() -> {
            var result = WayfolkTests.lua(name, "memory.get('stone_stock_result')");
            if (!result.equals("nil") && !result.equals("done") && !result.startsWith("error:")) h.fail(result);
            h.assertTrue(result.equals("done") && before[0] >= 0 && WayfolkTests.reloaded(h, bot, before[0]),
                "stone restocking did not complete through reload");
            h.assertTrue(ItemStack.matches(stock.getItem(0), kept)
                && stock.getItem(1).is(Items.COBBLESTONE) && stock.getItem(1).getCount() == 8
                && ItemStack.matches(bot.getInventory().getItem(2), kept)
                && bot.getInventory().getItem(0).getDamageValue() == 2 && WayfolkTests.count(name, Items.DIRT) == 2,
                "wrong quarry quantity, restored soil or named stock");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return memory.get('surface_stone_mined')==2 and not memory.get('surface_stone_batch')
                  and not memory.get('__transfer') and #((memory.get('storage') or {}).stone or {})==0
                """)), "stone restocking retained a quarry or transfer receipt or required registration");
            int soil = 0;
            for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
                h.assertTrue(!h.getBlockState(new BlockPos(x, 0, z)).isAir(), "quarry left an open hole");
                if (h.getBlockState(new BlockPos(x, 0, z)).is(Blocks.DIRT)) soil++;
            }
            h.assertTrue(soil == 2, "exactly two quarry cells should have been restored");
            WayfolkTests.despawn(h, name);
        });
    }
}
