package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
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

@GameTestHolder("wayfolk_ordinary_replant")
@PrefixGameTestTemplate(false)
public final class OrdinaryReplantTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3000)
    public static void fetchOrdinarySaplingsFromALoadedUnlabeledChest(GameTestHelper h) throws Exception {
        BlockPos source = new BlockPos(36, 1, 8);
        BlockPos first = new BlockPos(8, 1, 7);
        BlockPos second = new BlockPos(8, 1, 10);
        for (int x = 1; x < 39; x++) for (int z = 2; z < 13; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 4; y++) {
                boolean edge = x == 1 || x == 38 || z == 2 || z == 12 || y == 4;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(first.below(), Blocks.GRASS_BLOCK);
        h.setBlock(second.below(), Blocks.GRASS_BLOCK);
        Container chest = (Container) h.getBlockEntity(source);
        var namedStock = new ItemStack(Items.SPRUCE_SAPLING, 2);
        namedStock.setHoverName(Component.literal("Display saplings"));
        chest.setItem(0, namedStock.copy());
        chest.setItem(1, new ItemStack(Items.SPRUCE_SAPLING, 3));
        var namedCarried = new ItemStack(Items.SPRUCE_SAPLING);
        namedCarried.setHoverName(Component.literal("Keepsake"));

        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            jobs.register('ordinary_replant',function()
              local supplies=storage.loadedIngredients()
              memory.set('fixture_observed',supplies and supplies.spruce_sapling and supplies.spruce_sapling.count)
              local ok,why=runChore('replant',64)
              memory.set('fixture_replant',ok and 'done' or tostring(why))
              return ok,why
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 8), policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, namedCarried.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.SPRUCE_SAPLING, 2));
        h.runAfterDelay(3, () -> {
            String setup = "memory.set('planted_trees',{" + owed(h.absolutePos(first)) + "," +
                owed(h.absolutePos(second)) + "});" + """
                memory.set('requests',{{kind='craft',id=51,status='blocked',owner='OtherOwner',
                  retryClock=1770000000,outputs={{item='spruce_sapling',count=2}}}})
                jobs.start('ordinary_replant')
                """;
            h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "replant fixture could not start");
        });
        int generation = ReloadCoordinator.generation();
        boolean[] reload = {false};
        h.succeedWhen(() -> {
            String actual = WayfolkTests.lua(name, "memory.get('fixture_replant') or ''");
            if (!actual.isEmpty() && !actual.equals("done")) h.fail(actual);
            h.assertTrue("done".equals(actual), "actual replant still pending");
            if (!reload[0]) {
                h.getLevel().getServer().saveEverything(true, false, true);
                ReloadCoordinator.request("native");
                reload[0] = true;
            }
            h.assertTrue(WayfolkTests.reloaded(h, folk, generation), "native reload still pending");
            h.assertBlockPresent(Blocks.SPRUCE_SAPLING, first);
            h.assertBlockPresent(Blocks.SPRUCE_SAPLING, second);
            h.assertTrue(chest.getItem(1).is(Items.SPRUCE_SAPLING) && chest.getItem(1).getCount()==1
                    && ItemStack.matches(chest.getItem(0), namedStock)
                    && ItemStack.matches(folk.getInventory().getItem(0), namedCarried)
                    && WayfolkTests.count(name, Items.SPRUCE_SAPLING)==3,
                "loaded surplus, other reserved stock or named saplings changed incorrectly");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local a,b=table.unpack(forestry.records())
                local other=memory.get('requests')[1]
                return a and b and a.state=='planted' and b.state=='planted'
                  and memory.get('fixture_observed')==3 and memory.get('forestry_ledger').total.planted==2
                  and other.id==51 and other.retryClock==1770000000 and other.outputs[1].count==2
                  and not memory.get('storage') and not memory.get('shared_storage') and not memory.get('__transfer')
                """)), "exact replant receipts, no registration and other request custody");
            WayfolkTests.despawn(h, name);
        });
    }

    private static String owed(BlockPos cell) {
        return "{x=%d,y=%d,z=%d,species='spruce',pass='prior wood trip',state='owed'}"
            .formatted(cell.getX(), cell.getY(), cell.getZ());
    }
}
