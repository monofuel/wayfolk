package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_tree_reload_focus")
@PrefixGameTestTemplate(false)
public class TreeReloadFocusTests {
    @GameTest(template="empty16",timeoutTicks=20000,batch="tree_reload_focus")
    public static void retainedTreeReloadLedger(GameTestHelper h) {
        WayfolkTests.nativeReloadOnTreePillar(h);
    }

    @GameTest(templateNamespace = "wayfolk_pillar_stock", template = "empty16", timeoutTicks = 3200)
    public static void temporaryPillarKeepsNamedAndReservedStockAcrossNativeReload(GameTestHelper h) {
        WayfolkTests.floor(h);
        var start = new BlockPos(7, 1, 7);
        var name = WayfolkTests.spawn(h, start, """
            jobs.register('fixture_ordinary_pillar',function()
              if not memory.get('fixture_issued_pillar') then
                if not pillarStep() then memory.set('fixture_pillar_failed',true);return false end
                memory.set('fixture_issued_pillar',true)
                while not reloadRequested do coroutine.yield() end
                jobs.checkpoint({phase='waiting on the real pillar'})
              end
              collectDrops(3)
              memory.set('fixture_pillar_done',true)
              return true
            end)
            function update()
              if not memory.get('fixture_reserved') then
                memory.set('fixture_reserved',true)
                memory.set('requests',{{id=34,kind='craft',status='blocked',retryAt=tick+20000,
                  actor='another-owner',recipient='another-owner',source={key='other:receipt'},
                  outputs={{item='coarse_dirt',count=4,delivered=0,ingredientReserve={dirt=2}}}}})
              end
              if not memory.get('fixture_pillar_done') and not tasks.current() then jobs.start('fixture_ordinary_pillar') end
              tasks.step()
            end
            """);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var named = new ItemStack(Items.DIRT, 3);
        named.setHoverName(Component.literal("Keep the named dirt"));
        inventory.setItem(0, named.copy());
        inventory.setItem(1, new ItemStack(Items.DIRT, 3));
        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(inventory.getItem(0), named), "a temporary pillar spent named dirt");
            h.assertTrue(!"true".equals(WayfolkTests.lua(name, "return memory.get('fixture_pillar_failed')")),
                "the bot refused an available ordinary scaffold slot");
            if (generation[0] < 0) {
                var issued = WayfolkTests.lua(name, "return memory.get('fixture_issued_pillar')");
                if (!issued.equals("true")) return;
                h.assertBlockPresent(Blocks.DIRT, start);
                h.assertTrue(WayfolkTests.count(name, Items.DIRT) == 5, "the pillar did not spend exactly one ordinary dirt");
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
                return;
            }
            if (!WayfolkTests.reloaded(h, folk, generation[0])
                || !"true".equals(WayfolkTests.lua(name, "return memory.get('fixture_pillar_done')"))) return;
            h.assertBlockPresent(Blocks.AIR, start);
            h.assertTrue(folk.onGround() && folk.getY() < h.absolutePos(start).getY() + .1,
                "the actor did not return to supported ground");
            h.assertTrue(WayfolkTests.count(name, Items.DIRT) == 6, "owned dirt was lost or duplicated");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.id==34 and r.outputs[1].ingredientReserve.dirt==2 and r.outputs[1].delivered==0
                  and r.recipient=='another-owner' and memory.get('__job')==nil
                """)), "the unrelated reservation or the settled pillar checkpoint changed");
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
