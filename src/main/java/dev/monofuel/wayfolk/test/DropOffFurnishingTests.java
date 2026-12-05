package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_drop_off")
@PrefixGameTestTemplate(false)
public final class DropOffFurnishingTests {
    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "drop_off_creation")
    public static void createsJoinedDropOffWithoutRegisteringIt(GameTestHelper h) {
        WayfolkTests.doubleDropOffSortsBothHalvesAndKeepsUnknownItems(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 4000)
    public static void ordinaryFurnishingsReachBuildingStorageAfterReload(GameTestHelper h) {
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL, true);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        var dropOff = new BlockPos(3, 1, 7);
        var building = new BlockPos(13, 1, 5);
        var metals = new BlockPos(13, 1, 9);
        for (var chest : new BlockPos[]{dropOff, building, metals}) h.setBlock(chest, Blocks.CHEST);
        NewOwnerWoodTests.label(h, dropOff, "Drop Off");
        NewOwnerWoodTests.label(h, building, "Stone & Building");
        NewOwnerWoodTests.label(h, metals, "Ores & Metals");
        var input = (Container) h.getBlockEntity(dropOff);
        var namedShelf = new ItemStack(Items.BOOKSHELF);
        namedShelf.setHoverName(Component.literal("Keep with the owner's books"));
        var namedOre = new ItemStack(Items.RAW_IRON, 2);
        namedOre.setHoverName(Component.literal("Keep the named ore here"));
        var carriedOre = new ItemStack(Items.RAW_IRON);
        carriedOre.setHoverName(Component.literal("Keep this carried ore"));
        input.setItem(0, namedShelf.copy());
        input.setItem(1, namedOre.copy());
        input.setItem(9, new ItemStack(Items.PAPER, 30));
        input.setItem(18, new ItemStack(Items.BOOKSHELF, 2));
        input.setItem(20, new ItemStack(Items.RAW_IRON, 3));

        String setup = WayfolkTests.chestRegistration(h, "inbox", dropOff)
            + WayfolkTests.chestRegistration(h, "stone", building)
            + WayfolkTests.chestRegistration(h, "metals", metals)
            + """
            memory.set('requests',{{id=71,kind='mine_ore',status='blocked',original={raw_iron=2}}})
            memory.set('drop_off_armed',true)
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), """
            jobs.register('drop_off_fixture',function()
              local id=memory.get('__job').id
              local original=memory.get('drop_off_job')
              assert(not original or id==original,"Drop Off checkpoint changed")
              memory.set('drop_off_job',id)
              if not memory.get('drop_off_observed') then
                memory.set('drop_off_observed',assert(storage.inboxState()))
              end
              local ok,reason=storage.sortDropOff()
              assert(ok,reason)
              memory.set('drop_off_done',true)
              return true
            end)
            function update()
              if memory.get('drop_off_armed') and not memory.get('drop_off_done') and
                 not memory.get('drop_off_failed') and not tasks.current() then jobs.start('drop_off_fixture') end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('drop_off_failed',tostring(result)) end
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().add(carriedOre.copy());
        bot.getInventory().add(new ItemStack(Items.RAW_IRON, 2));
        int[] generation = {-1};
        boolean[] restored = {false};
        h.runAfterDelay(3, () -> {
            var result = WayfolkTests.lua(name, setup + "\nreturn true");
            h.assertTrue("true".equals(result), "fixture setup: " + result);
        });
        h.onEachTick(() -> {
            if (generation[0] >= 0 && !restored[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                restored[0] = true;
            }
            String fail = WayfolkTests.lua(name, "memory.get('drop_off_failed')");
            if ("error: no snapshot yet".equals(fail)) return;
            h.assertTrue("nil".equals(fail), "Drop Off job failed: " + fail);
            if (generation[0] < 0 && WayfolkTests.count(name, Items.BOOKSHELF) == 2
                && WayfolkTests.stored(h, building, Items.BOOKSHELF) == 0) {
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('drop_off_done') and not tasks.current()")),
                "Drop Off sorting did not finish");
            int shelves = WayfolkTests.stored(h, building, Items.BOOKSHELF);
            boolean namedInputUntouched = same(input.getItem(0), namedShelf) && same(input.getItem(1), namedOre);
            h.assertTrue(shelves == 2 && namedInputUntouched,
                "Drop Off sorting expected two shelved furnishings and untouched named input: shelved=" + shelves
                + ", named input untouched=" + namedInputUntouched);
            h.assertTrue(restored[0],
                "Drop Off did not resume across the in-transit reload");
            h.assertTrue(input.getItem(18).isEmpty() && input.getItem(20).isEmpty()
                && input.getItem(9).is(Items.PAPER) && input.getItem(9).getCount() == 30, "unclassified or routed items changed");
            h.assertTrue(WayfolkTests.stored(h, metals, Items.RAW_IRON) == 3
                && WayfolkTests.count(name, Items.RAW_IRON) == 3
                && bot.getInventory().items.stream().anyMatch(stack -> same(stack, carriedOre)),
                "reserved plain or unrelated named carried ore changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                local before=memory.get('drop_off_observed')
                return #memory.get('requests')==1 and r.id==71 and r.status=='blocked'
                  and r.original.raw_iron==2 and not memory.get('__transfer')
                  and before.known==5 and before.unknown==33
                """)), "retained request or transfer custody changed");
            System.out.println("PASS ordinary Drop Off furnishings and ore stored after reload, paper and named/reserved stacks preserved.");
            // Retire this fixture's source before the next batch scans loaded labels.
            h.setBlock(dropOff.north(), Blocks.AIR);
            WayfolkTests.despawn(h, name);
        });
    }

    private static boolean same(ItemStack actual, ItemStack expected) {
        return ItemStack.isSameItemSameTags(actual, expected) && actual.getCount() == expected.getCount();
    }
}
