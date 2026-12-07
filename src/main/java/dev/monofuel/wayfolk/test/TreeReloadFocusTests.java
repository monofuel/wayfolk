package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.AABB;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_tree_reload_focus")
@PrefixGameTestTemplate(false)
public class TreeReloadFocusTests {
    @GameTest(template="empty16",timeoutTicks=20000,batch="tree_reload_focus")
    public static void retainedTreeReloadLedger(GameTestHelper h) {
        WayfolkTests.nativeReloadOnTreePillar(h);
    }

    @GameTest(template = "empty16", timeoutTicks = 2400, batch = "owned_dirt_around_wall")
    public static void recoversOwnedDirtFromAnotherStanceWithoutBreakingTheWall(GameTestHelper h) {
        WayfolkTests.floor(h);
        var start = new BlockPos(5, 1, 7);
        var target = new BlockPos(8, 1, 7);
        var wall = new BlockPos(7, 1, 7);
        var otherDirt = target.south();
        h.setBlock(target, Blocks.DIRT);
        h.setBlock(otherDirt, Blocks.DIRT);
        h.setBlock(wall, Blocks.GLASS);
        h.setBlock(wall.above(), Blocks.GLASS);
        var actual = h.absolutePos(target);
        var name = WayfolkTests.spawn(h, start, WayfolkTests.normalPolicy("wait") + """
            jobs.register('retained_dirt_fixture',function()
              local target={x=%d,y=%d,z=%d,block='dirt'}
              jobs.confirmTemporary(target.x,target.y,target.z,target.block)
              if not jobs.removeOwnedTemporary(target,true) then
                memory.set('fixture_dirt_result','could not find a clear stance');return false
              end
              memory.set('fixture_dirt_stance',{x=me.x,z=me.z})
              jobs.forgetTemporary(nativePillarCell(target,0).key)
              collectDrops(4,120,{dirt=true},{x=target.x+.5,z=target.z+.5})
              memory.set('fixture_dirt_result','done')
              return true
            end)
            update=function()
              if not memory.get('fixture_dirt_result') and not tasks.current() then jobs.start('retained_dirt_fixture') end
              tasks.step()
            end
            """.formatted(actual.getX(), actual.getY(), actual.getZ()));
        var at = h.absolutePos(start);
        h.succeedWhen(() -> {
            String outcome = WayfolkTests.lua(name, "memory.get('fixture_dirt_result')");
            if (!outcome.equals("nil") && !outcome.equals("done") && !outcome.startsWith("error:")) h.fail(outcome);
            h.assertTrue(outcome.equals("done"), "owned dirt recovery has not completed");
            h.assertBlockPresent(Blocks.AIR, target);
            h.assertBlockPresent(Blocks.DIRT, otherDirt);
            h.assertBlockPresent(Blocks.GLASS, wall);
            h.assertBlockPresent(Blocks.GLASS, wall.above());
            h.assertTrue(WayfolkTests.count(name, Items.DIRT) == 1, "the one owned dirt item was not collected");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local pose=memory.get('fixture_dirt_stance')
                return (pose.x-%f)^2+(pose.z-%f)^2>1 and memory.get('__job')==nil
                """.formatted(at.getX() + 0.5, at.getZ() + 0.5))), "the actor did not move to another stance and settle the journal");
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(templateNamespace = "wayfolk_pillar_stock", template = "empty16", timeoutTicks = 3200, batch = "restore_owned_soil")
    public static void restoresOnlyAnOpenOwnedPitUsingOrdinaryDirt(GameTestHelper h) {
        WayfolkTests.floor(h);
        var start = new BlockPos(7, 1, 7);
        var open = new BlockPos(5, 0, 7);
        var edited = new BlockPos(9, 0, 7);
        for (var pit : new BlockPos[]{open, edited}) {
            h.setBlock(pit, Blocks.DIRT);
            h.setBlock(pit.below(), Blocks.STONE);
        }
        var left = h.absolutePos(open);
        var right = h.absolutePos(edited);
        var name = WayfolkTests.spawn(h, start, """
            jobs.register('fixture_restore_soil',function()
              if not memory.get('fixture_opened_soil') then
                for _,p in ipairs({{x=%d,y=%d,z=%d},{x=%d,y=%d,z=%d}}) do
                  if not mineAt(p.x,p.y,p.z,100,'dirt') then error('failed to dig fixture soil') end
                  jobs.confirmExcavation(p.x,p.y,p.z,'dirt')
                end
                memory.set('fixture_opened_soil',true)
                while not reloadRequested do coroutine.yield() end
                jobs.checkpoint({phase='both owned excavations observed'})
              end
              memory.set('fixture_restored_soil',true)
              return true
            end)
            function update()
              if not memory.get('fixture_reserved_soil') then
                memory.set('fixture_reserved_soil',true)
                memory.set('requests',{{id=34,kind='craft',status='blocked',retryAt=tick+20000,
                  actor='another-owner',recipient='another-owner',source={key='other:receipt'},
                  outputs={{item='coarse_dirt',count=4,delivered=0,ingredientReserve={dirt=2}}}}})
              end
              if not memory.get('fixture_restored_soil') and not tasks.current() then jobs.start('fixture_restore_soil') end
              tasks.step()
            end
            """.formatted(left.getX(), left.getY(), left.getZ(), right.getX(), right.getY(), right.getZ()));
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var named = new ItemStack(Items.DIRT, 3);
        named.setHoverName(Component.literal("Keep the named soil"));
        inventory.setItem(0, named.copy());
        inventory.setItem(1, new ItemStack(Items.DIRT, 3));
        var dropArea = new AABB(left).inflate(1).minmax(new AABB(right).inflate(1));
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (generation[0] < 0) {
                if (!"true".equals(WayfolkTests.lua(name, "return memory.get('fixture_opened_soil')"))) return;
                h.assertBlockPresent(Blocks.AIR, open);
                h.assertBlockPresent(Blocks.AIR, edited);
                h.assertTrue(WayfolkTests.count(name, Items.DIRT) + looseDirt(h, dropArea) == 8,
                    "both physical soil cuts must produce exactly two dirt");
                h.setBlock(edited, Blocks.STONE_BRICKS);
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
                return;
            }
            if (!WayfolkTests.reloaded(h, folk, generation[0])
                || !"true".equals(WayfolkTests.lua(name, "return memory.get('fixture_restored_soil')"))) return;
            h.assertBlockPresent(Blocks.DIRT, open);
            h.assertBlockPresent(Blocks.STONE_BRICKS, edited);
            h.assertTrue(ItemStack.matches(inventory.getItem(0), named), "excavation recovery spent named dirt");
            h.assertTrue(WayfolkTests.count(name, Items.DIRT) + looseDirt(h, dropArea) == 7,
                "recovery must consume exactly one ordinary dirt");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.id==34 and r.outputs[1].ingredientReserve.dirt==2 and r.outputs[1].delivered==0
                  and r.recipient=='another-owner' and memory.get('__job')==nil
                """)), "restoration changed the other reservation or retained an owned excavation");
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    private static int looseDirt(GameTestHelper h, AABB area) {
        return h.getLevel().getEntitiesOfClass(ItemEntity.class, area, entity -> entity.getItem().is(Items.DIRT))
            .stream().mapToInt(entity -> entity.getItem().getCount()).sum();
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
