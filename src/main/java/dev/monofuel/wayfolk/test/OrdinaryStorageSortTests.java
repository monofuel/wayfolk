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

@GameTestHolder("wayfolk_ordinary_storage_sort")
@PrefixGameTestTemplate(false)
public final class OrdinaryStorageSortTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3600)
    public static void normalChoreUsesObservedCategoryChestsAndKeepsReservedAndNamedStacks(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        for (int x = 1; x < 45; x++) for (int z = 2; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 5; y++) {
                boolean edge = x == 1 || x == 44 || z == 2 || z == 11 || y == 5;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var food = new BlockPos(37, 1, 6);
        var metals = new BlockPos(9, 1, 9);
        var neighbor = new BlockPos(5, 1, 4);
        h.setBlock(food, Blocks.CHEST);
        h.setBlock(metals, Blocks.CHEST);
        h.setBlock(neighbor, Blocks.CHEST);
        NewOwnerWoodTests.label(h, food, "Food");
        NewOwnerWoodTests.label(h, metals, "Ores & Metals");
        var neighborChest = (Container) h.getBlockEntity(neighbor);
        var kept = new ItemStack(Items.BREAD, 2);
        kept.setHoverName(Component.literal("Keep this display bread"));
        neighborChest.setItem(0, kept.copy());
        var keptMetal = new ItemStack(Items.RAW_IRON, 2);
        keptMetal.setHoverName(Component.literal("Historical iron sample"));
        var keptAxe = new ItemStack(Items.IRON_AXE);
        keptAxe.setHoverName(Component.literal("Keep this axe"));

        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("organize") + """
            jobs.register('sort_fixture',function()
              local ok,reason=upkeep.run('organize')
              memory.set('sort_fixture_result',ok and 'sorted' or tostring(reason))
              return ok
            end)
            function update()
              if not tasks.current() and not memory.get('sort_fixture_result') and memory.get('sort_fixture_start') then
                jobs.start('sort_fixture')
              end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.RAW_IRON, 5));
        bot.getInventory().setItem(1, keptMetal.copy());
        bot.getInventory().setItem(2, new ItemStack(Items.BREAD, 7));
        bot.getInventory().setItem(3, keptAxe.copy());
        bot.getInventory().setItem(4, new ItemStack(Items.IRON_AXE));
        h.runAfterDelay(5, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('requests',{{id=6,kind='craft',status='blocked',retryAt=tick+9000,
              outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={raw_iron=2}}}}})
            memory.set('sort_fixture_start',true)
            return storage.workshopReserve('raw_iron')==2 and #((memory.get('storage') or {}).metals or {})==0 and #((memory.get('storage') or {}).food or {})==0
            """)), "must start with exact reserves and no registrations"));

        int[] reload = {-1};
        h.onEachTick(() -> {
            if (reload[0] >= 0) return;
            int deposited = WayfolkTests.stored(h, metals, Items.RAW_IRON) + WayfolkTests.stored(h, food, Items.BREAD);
            if (deposited == 0 || deposited == 10) return;
            reload[0] = ReloadCoordinator.generation();
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload was not admitted");
        });
        h.succeedWhen(() -> {
            h.assertTrue("sorted".equals(WayfolkTests.lua(name, "memory.get('sort_fixture_result')")), "sorting result: " +
                WayfolkTests.lua(name, "memory.get('sort_fixture_result')"));
            h.assertTrue(WayfolkTests.stored(h, food, Items.BREAD) == 7 && WayfolkTests.stored(h, metals, Items.RAW_IRON) == 3,
                "ordinary bread and the exact iron surplus must reach their actual titled chests");
            h.assertTrue(WayfolkTests.count(name, Items.BREAD) == 0 && WayfolkTests.count(name, Items.RAW_IRON) == 4 &&
                ItemStack.matches(bot.getInventory().getItem(1), keptMetal) && ItemStack.matches(neighborChest.getItem(0), kept)
                && WayfolkTests.count(name, Items.IRON_AXE) == 2
                && bot.getInventory().items.stream().anyMatch(stack -> ItemStack.matches(stack, keptAxe)),
                "named carried sample, neighbor stock or reserved iron changed");
            h.assertTrue(reload[0] >= 0 && WayfolkTests.reloaded(h, bot, reload[0]), "expected native reload between the two deposits");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.id==6 and r.status=='blocked' and r.outputs[1].delivered==0 and
                  storage.workshopReserve('raw_iron')==2 and #((memory.get('storage') or {}).metals or {})==0 and
                  #((memory.get('storage') or {}).food or {})==0 and memory.get('__transfer')==nil
                """)), "sorting altered the held request or created a registration");
            WayfolkTests.despawn(h, name);
        });
    }

}
