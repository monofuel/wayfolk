package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_upkeep_stock")
@PrefixGameTestTemplate(false)
public class LoadedUpkeepStockTests {
    @GameTest(template = "empty64x16", timeoutTicks = 2400, batch = "loaded_stone_execution")
    public static void stoneUpkeepSkipsQuarryWhenAnUnlabeledLoadedChestHasEnough(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        var source = new BlockPos(36, 1, 8);
        var marker = new BlockPos(8, 0, 8);
        h.setBlock(5, 0, 8, Blocks.STONE);
        h.setBlock(source.below(), Blocks.STONE);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(marker, Blocks.STONE);
        var named = new ItemStack(Items.COBBLESTONE, 4);
        named.setHoverName(Component.literal("Keep this named stone"));
        var stock = (Container) h.getBlockEntity(source);
        stock.setItem(0, named.copy());
        stock.setItem(1, new ItemStack(Items.COBBLESTONE, 8));
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 8), WayfolkTests.normalPolicy("wait") + """
            jobs.register('loaded_stone_fixture',function()
              local ok,why=upkeep.run('stone')
              memory.set('loaded_stone_fixture',ok and 'done' or why)
              return ok
            end)
            function update() tasks.step() end
            """);
        var bot = Folks.get(name);
        var initial = bot.position();
        var target = h.absolutePos(source);
        h.assertTrue(h.getLevel().hasChunkAt(target) && bot.blockPosition().distSqr(target) > 24 * 24,
            "the source must start loaded beyond the old block inspection radius");
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, "jobs.start('loaded_stone_fixture')"));
        h.succeedWhen(() -> {
            var result = WayfolkTests.lua(name, "memory.get('loaded_stone_fixture')");
            if (!result.equals("nil") && !result.equals("done") && !result.startsWith("error:")) {
                h.fail("stone upkeep ignored loaded cobblestone: " + result);
            }
            h.assertTrue(result.equals("done"), "stone upkeep has not completed");
            h.assertBlockPresent(Blocks.STONE, marker);
            h.assertTrue(bot.position().distanceTo(initial) < 0.5 && ItemStack.matches(stock.getItem(0), named)
                && stock.getItem(1).is(Items.COBBLESTONE) && stock.getItem(1).getCount() == 8
                && WayfolkTests.count(name, Items.COBBLESTONE) == 0, "stocked stone prompted travel, withdrawal or mining");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return #((memory.get('storage') or {}).stone or {})==0 and #(memory.get('shared_storage') or {})==0
                  and memory.get('surface_stone_batch')==nil and memory.get('surface_stone_mined')==nil
                """)), "the stocked chore registered a chest or committed a quarry");
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 3500)
    public static void upkeepCountsUnlabeledStockWithoutWalkingOrMovingIt(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 2; x <= 39; x++) for (int z = 3; z <= 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 4; y++) {
                boolean edge = x == 2 || x == 39 || z == 3 || z == 12 || y == 4;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var start = new BlockPos(5, 1, 8);
        var resource = new BlockPos(36, 1, 8);
        var oven = new BlockPos(10, 1, 6);
        h.setBlock(resource, Blocks.CHEST);
        h.setBlock(oven, Blocks.FURNACE);
        var stock = (Container) h.getBlockEntity(resource);
        var named = new ItemStack(Items.OAK_LOG, 9);
        named.setHoverName(Component.literal("Keep these logs"));
        stock.setItem(0, named.copy());
        stock.setItem(1, new ItemStack(Items.OAK_LOG, 64));
        stock.setItem(2, new ItemStack(Items.SPRUCE_LOG, 13));
        stock.setItem(3, new ItemStack(Items.OAK_PLANKS, 32));
        stock.setItem(4, new ItemStack(Items.TORCH, 32));
        stock.setItem(5, new ItemStack(Items.COAL, 8));
        stock.setItem(6, new ItemStack(Items.WHEAT_SEEDS, 8));
        var name = WayfolkTests.spawn(h, start, WayfolkTests.normalPolicy("wait") + """
            local readLoaded=storage.loadedIngredients
            local observed
            storage.loadedIngredients=function(...)
              local supplies,why=readLoaded(...)
              if supplies then observed=nativeUpkeepStock(supplies) end
              return supplies,why
            end
            jobs.register('loaded_upkeep_stock_fixture',function()
              local logs,choice,why=observeBaseWork()
              memory.set('loaded_upkeep_stock',{logs=logs,choice=choice,why=why,planks=observed and observed.planks})
              return true
            end)
            function update()
              if memory.get('loaded_upkeep_armed') and not memory.get('loaded_upkeep_stock')
                and not tasks.current() then jobs.start('loaded_upkeep_stock_fixture') end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.STONE_SWORD));
        bot.getInventory().add(new ItemStack(Items.STONE_HOE));
        var f = h.absolutePos(oven);
        var initial = bot.position();
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('furnace',{x=%d,y=%d,z=%d})
            memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
            memory.set('loaded_upkeep_armed',true)
            return true
            """.formatted(f.getX(),f.getY(),f.getZ()))), "fixture initialization failed"));
        h.succeedWhen(() -> {
            var result = WayfolkTests.lua(name, """
                local r=memory.get('loaded_upkeep_stock')
                if not r then return nil end
                return table.concat({r.logs or 'unknown',r.choice or 'none',r.why or ''},',')
                """);
            h.assertTrue(!result.equals("nil") && !result.startsWith("error:"), "upkeep has not completed its stock observation");
            h.assertTrue(result.startsWith("77,") && !result.startsWith("77,wood,") && !result.startsWith("77,planks,"),
                "the observed 77 ordinary logs and 32 planks did not reach the actual upkeep selector: " + result);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local observed=memory.get('loaded_upkeep_stock')
                return observed.logs==77 and observed.planks==32
                    and not next(memory.get('storage') or {}) and not next(memory.get('shared_storage') or {})
                """)), "loaded stock facts or absence of registration changed");
            h.assertTrue(bot.position().distanceTo(initial)<0.5 && ItemStack.matches(stock.getItem(0),named)
                && stock.getItem(1).getCount()==64 && stock.getItem(2).getCount()==13
                && stock.getItem(3).getCount()==32 && stock.getItem(4).getCount()==32
                && stock.getItem(5).getCount()==8 && stock.getItem(6).getCount()==8,
                "read-only upkeep observations moved the player or supplies");
            WayfolkTests.despawn(h,name);
        });
    }
}
