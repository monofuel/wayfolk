package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_drop_off")
@PrefixGameTestTemplate(false)
public final class LoadedDropOffTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3600)
    public static void sortsActualDropOffStockAcrossReloadWithoutRegistration(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        for (int x = 1; x < 45; x++) for (int z = 2; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 5; y++) {
                boolean edge = x == 1 || x == 44 || z == 2 || z == 11 || y == 5;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var dropOff = new BlockPos(37, 1, 6);
        var peer = dropOff.east();
        var food = new BlockPos(5, 1, 4);
        var metals = new BlockPos(9, 1, 9);
        var doubleChest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(dropOff, doubleChest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(peer, doubleChest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        for (var chest : new BlockPos[]{food, metals}) h.setBlock(chest, Blocks.CHEST);
        NewOwnerWoodTests.label(h, dropOff, "Drop Off");
        NewOwnerWoodTests.label(h, peer, "Drop Off");
        NewOwnerWoodTests.label(h, food, "Food");
        NewOwnerWoodTests.label(h, metals, "Ores & Metals");
        var source = (Container) h.getBlockEntity(dropOff);
        var otherHalf = (Container) h.getBlockEntity(peer);
        var namedBread = new ItemStack(Items.BREAD, 2);
        namedBread.setHoverName(Component.literal("Keep this loaf"));
        source.setItem(0, new ItemStack(Items.BREAD, 7));
        source.setItem(1, namedBread.copy());
        otherHalf.setItem(2, new ItemStack(Items.RAW_IRON, 5));
        var keepsake = new ItemStack(Items.NAME_TAG);
        keepsake.setHoverName(Component.literal("Reminder"));
        source.setItem(3, keepsake.copy());

        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("sort_drop_off") + """
            local normalCheckpoint=jobs.checkpoint
            jobs.checkpoint=function(data)
              normalCheckpoint(data)
              if data.phase=='sorting drop-off' and not memory.get('drop_fixture_crossed') then
                memory.set('drop_fixture_crossed',true)
                while not memory.get('drop_fixture_released') do
                  normalCheckpoint({phase='retaining carried drop-off loot'})
                  coroutine.yield()
                end
              end
            end
            jobs.register('drop_fixture',function()
              if not memory.get('drop_fixture_stock') then
                local observed=storage.inboxState()
                memory.set('drop_fixture_stock',observed and observed.known)
              end
              local ok,reason=upkeep.run('sort_drop_off')
              memory.set('drop_fixture_result',ok and 'sorted' or tostring(reason))
              return ok
            end)
            function update()
              if not tasks.current() and not memory.get('drop_fixture_result') and memory.get('drop_fixture_start') then
                jobs.start('drop_fixture')
              end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.RAW_IRON, 2));
        h.runAfterDelay(5, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('requests',{{id=5,kind='craft',status='blocked',retryAt=tick+9000,
              outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={raw_iron=2}}}}})
            memory.set('drop_fixture_start',true)
            return storage.workshopReserve('raw_iron')==2 and #((memory.get('storage') or {}).inbox or {})==0
            """)), "must start with measured reserve and no inbox registration"));

        int[] reload = {-1};
        boolean[] released = {false};
        h.onEachTick(() -> {
            if (reload[0] >= 0) {
                if (!released[0] && WayfolkTests.reloaded(h, bot, reload[0])) {
                    released[0] = true;
                    h.assertTrue(WayfolkTests.count(name, Items.BREAD) == 7
                        && WayfolkTests.stored(h, food, Items.BREAD) == 0, "the same carried loot must survive reload before deposit");
                    WayfolkTests.lua(name, "memory.set('drop_fixture_released',true)");
                }
                return;
            }
            if (!"true".equals(WayfolkTests.lua(name, "memory.get('drop_fixture_crossed')"))) return;
            h.assertTrue(source.getItem(0).isEmpty() && WayfolkTests.count(name, Items.BREAD) == 7 &&
                WayfolkTests.stored(h, food, Items.BREAD) == 0, "reload must cross real carried loot before delivery");
            reload[0] = ReloadCoordinator.generation();
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload was not admitted");
        });
        h.succeedWhen(() -> {
            h.assertTrue(WayfolkTests.stored(h, food, Items.BREAD) == 7 && WayfolkTests.stored(h, metals, Items.RAW_IRON) == 5,
                "exact source items did not reach their physical category chests: " + WayfolkTests.lua(name, "memory.get('drop_fixture_result')"));
            h.assertTrue(reload[0] >= 0 && released[0] && WayfolkTests.reloaded(h, bot, reload[0]), "carried loot did not cross native reload");
            h.assertTrue(source.getItem(0).isEmpty() && otherHalf.getItem(2).isEmpty() && ItemStack.matches(source.getItem(1), namedBread)
                && ItemStack.matches(source.getItem(3), keepsake), "source stock was not conserved");
            h.assertTrue(WayfolkTests.count(name, Items.BREAD) == 0 && WayfolkTests.count(name, Items.RAW_IRON) == 2 &&
                "true".equals(WayfolkTests.lua(name, """
                  local r=memory.get('requests')[1]
                  return r.id==5 and r.status=='blocked' and storage.workshopReserve('raw_iron')==2 and memory.get('drop_fixture_stock')==12 and
                    #((memory.get('storage') or {}).inbox or {})==0 and memory.get('__transfer')==nil
                  """)), "unrelated carried reserve changed or a transfer remains active");
            WayfolkTests.despawn(h, name);
        });
    }
}
