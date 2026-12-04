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

@GameTestHolder("wayfolk_furnace_output")
@PrefixGameTestTemplate(false)
public final class FurnaceOutputUpkeepTests {
    @GameTest(template = "empty16", timeoutTicks = 5000)
    public static void homesteadStoresFinishedFurnaceOutputWithoutNewOre(GameTestHelper h) {
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL, true);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        var furnace = new BlockPos(4, 1, 8);
        var wood = new BlockPos(5, 1, 5);
        var stone = new BlockPos(7, 1, 5);
        var metals = new BlockPos(12, 1, 8);
        var food = new BlockPos(9, 1, 5);
        for (var chest : new BlockPos[]{wood, stone, metals, food}) h.setBlock(chest, Blocks.CHEST);
        NewOwnerWoodTests.label(h, metals, "Metals & Fuel");
        h.setBlock(furnace, Blocks.FURNACE);
        var oven = (Container) h.getBlockEntity(furnace);
        // Let Minecraft produce the actual output before the bot can schedule work.
        oven.setItem(0, new ItemStack(Items.RAW_IRON, 3));
        oven.setItem(1, new ItemStack(Items.COAL));
        var timber = (Container) h.getBlockEntity(wood);
        timber.setItem(0, new ItemStack(Items.OAK_LOG, 64));
        timber.setItem(1, new ItemStack(Items.OAK_PLANKS, 32));
        ((Container) h.getBlockEntity(stone)).setItem(0, new ItemStack(Items.TORCH, 32));
        ((Container) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.COAL, 8));
        ((Container) h.getBlockEntity(food)).setItem(0, new ItemStack(Items.WHEAT_SEEDS, 8));

        var name = WayfolkTests.spawn(h, new BlockPos(4, 1, 7), WayfolkTests.normalPolicy("smelt_metals") + """
            jobs.register('finished_furnace_fixture',function()
              local job=memory.get('__job').id
              local original=memory.get('finished_furnace_job')
              assert(not original or original==job,'finished output checkpoint changed')
              memory.set('finished_furnace_job',job)
              if not memory.get('finished_furnace_choice') then
                local _,choice=observeBaseWork()
                assert(choice=='smelt_metals','homestead skipped three finished furnace ingots without raw supplies')
                memory.set('finished_furnace_choice',choice)
              end
              local ok,reason=runChore('smelt_metals',64)
              assert(ok,reason)
              memory.set('finished_furnace_done',true)
              return true
            end)
            function update()
              if memory.get('finished_furnace_armed') and not memory.get('finished_furnace_done') and
                 not memory.get('finished_furnace_failure') and not tasks.current() then jobs.start('finished_furnace_fixture') end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('finished_furnace_failure',tostring(result)) end
            end
            """);
        var bot = Folks.get(name);
        var named = new ItemStack(Items.IRON_INGOT, 2);
        named.setHoverName(Component.literal("Retain the owner's ingots"));
        bot.getInventory().add(named.copy());
        bot.getInventory().add(new ItemStack(Items.IRON_INGOT, 2));
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        var ovenAt = h.absolutePos(furnace);
        String setup = WayfolkTests.chestRegistration(h, "wood", wood)
            + WayfolkTests.chestRegistration(h, "stone", stone)
            + WayfolkTests.chestRegistration(h, "metals", metals)
            + WayfolkTests.chestRegistration(h, "food", food)
            + """
            memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
            memory.set('furnace',{x=%d,y=%d,z=%d})
            memory.set('requests',{{id=71,kind='craft',status='blocked',actor='other',recipient='other',
              outputs={{item='shears',count=1,delivered=0,ingredientReserve={iron_ingot=2}}}}})
            memory.set('finished_furnace_armed',true)
            return true
            """.formatted(ovenAt.getX(), ovenAt.getY(), ovenAt.getZ());

        boolean[] armed = {false}, restored = {false};
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (!armed[0]) {
                if (!oven.getItem(0).isEmpty() || oven.getItem(2).getCount() != 3) return;
                h.assertTrue(oven.getItem(2).is(Items.IRON_INGOT) && oven.getItem(1).isEmpty(),
                    "ordinary furnace output or fuel did not settle");
                h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "finished-output fixture setup failed");
                armed[0] = true;
            }
            if (generation[0] >= 0 && !restored[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                restored[0] = true;
            }
            var fail = WayfolkTests.lua(name, "memory.get('finished_furnace_failure')");
            h.assertTrue("nil".equals(fail), "finished-output job failed: " + fail);
            if (generation[0] < 0 && oven.getItem(2).isEmpty() && WayfolkTests.count(name, Items.IRON_INGOT) == 7
                && WayfolkTests.stored(h, metals, Items.IRON_INGOT) == 0
                && "true".equals(WayfolkTests.lua(name, """
                    local b=memory.get('metal_batch')
                    return b and b.startup and b.collected==3 and b.remaining==0 and b.requestId==nil
                    """))) {
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(restored[0] && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]; local o=r.outputs[1]
                return memory.get('finished_furnace_done') and not tasks.current() and
                  #memory.get('requests')==1 and r.id==71 and r.status=='blocked' and r.recipient=='other' and
                  o.item=='shears' and o.count==1 and o.delivered==0 and o.ingredientReserve.iron_ingot==2
                  and not memory.get('metal_batch') and not memory.get('__transfer')
                """)), "ordinary upkeep did not store only the finished batch through reload");
            h.assertTrue(oven.isEmpty() && WayfolkTests.stored(h, metals, Items.IRON_INGOT) == 3
                && WayfolkTests.stored(h, metals, Items.COAL) == 8, "finished ingots or unrelated fuel did not reconcile");
            h.assertTrue(WayfolkTests.count(name, Items.IRON_INGOT) == 4
                && bot.getInventory().items.stream().anyMatch(s -> ItemStack.isSameItemSameTags(s, named) && s.getCount() == 2),
                "named or reserved carried ingots changed");
            System.out.println("PASS ordinary upkeep stored three finished ingots after reload with no new ore; other reserves and fuel preserved.");
            WayfolkTests.despawn(h, name);
        });
    }
}
