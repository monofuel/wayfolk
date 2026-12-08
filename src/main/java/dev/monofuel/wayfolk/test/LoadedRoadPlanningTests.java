package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.StringJoiner;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_road_planning")
@PrefixGameTestTemplate(false)
public final class LoadedRoadPlanningTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void plansAFullBoardwalkFromLoadedUnlabeledStock(GameTestHelper h) {
        OrdinaryRoadSlabsTests.verifyRoad(h, false, true);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "road_surface_changed_during_read")
    public static void replacesTheStaleSurveyMaterialBeforePlanning(GameTestHelper h) {
        OrdinaryRoadSlabsTests.verifyChangedSurveyRoad(h);
    }

    @GameTest(templateNamespace = "wayfolk_raised_road_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "legacy_raised_road_renovation")
    public static void renovatesTheRecordedRaisedBoardwalk(GameTestHelper h) {
        WayfolkTests.raisedRoadIsReplacedWithBottomSlabsAcrossReload(h);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000, batch = "legacy_plank_placement")
    public static void settlesTheOriginalRoadPlankAcrossReload(GameTestHelper h) {
        WayfolkTests.floor(h);
        var route = new StringJoiner(";");
        var shoulder = new StringJoiner(";");
        for (int x = 3; x <= 7; x++) {
            for (int z = 6; z <= 7; z++) {
                h.setBlock(x, -1, z, Blocks.STONE);
                h.setBlock(x, 0, z, Blocks.OAK_PLANKS);
                BlockPos cell = h.absolutePos(new BlockPos(x, 0, z));
                (z == 6 ? route : shoulder).add(cell.getX() + "," + cell.getY() + "," + cell.getZ());
            }
        }
        var source = h.absolutePos(new BlockPos(2, 1, 6));
        var target = h.absolutePos(new BlockPos(7, 1, 6));
        var removed = new BlockPos(5, 0, 6);
        var original = h.absolutePos(removed);
        String body = """
            if not memory.get('fixture_legacy_road') then
              local a,b={x=%d,y=%d,z=%d},{x=%d,y=%d,z=%d}
              local v=settlement.get()
              v.buildings.home={id='home',purpose='home',state='existing',entrance=a,
                footprint={x0=a.x-2,x1=a.x-1,z0=a.z-1,z1=a.z+1}}
              v.buildings.workshop={id='workshop',purpose='workshop',state='existing',entrance=b,
                footprint={x0=b.x+1,x1=b.x+2,z0=b.z-1,z1=b.z+1}}
              v.roads.legacy={id='legacy',source=a,target=b,destination='workshop',state='building',
                block='oak_planks',surface='boardwalk',route='%s',shoulder='%s',retained='',
                offset={x=0,z=1},steps={},widthPlan=2,recessed=true,
                stepsPlanned=true,endpointPaved=true,levelled=true,networkRouting=2}
              memory.set('settlement',v)
              memory.set('requests',{{id=1,kind='craft',actor='other',recipient='other',status='blocked',
                retryAt=tick+90000,outputs={{item='oak_planks',count=1,delivered=0}}}})
              memory.set('fixture_legacy_road',true)
            end
            local ok,why=settlement.buildRoad('workshop')
            if not ok then memory.set('failure',why) end
            return ok
            """.formatted(source.getX(), source.getY(), source.getZ(), target.getX(), target.getY(), target.getZ(),
                route, shoulder);
        String gate = """
            local beginRoad=nativeBeginRoadBuild
            nativeBeginRoadBuild=function(road)
              if not memory.get('fixture_plank_removed') then
                memory.set('fixture_plank_read',true)
                while not memory.get('fixture_plank_removed') do coroutine.yield() end
              end
              return beginRoad(road)
            end
            local interact=interactBlock
            interactBlock=function(action,x,y,z,details)
              local result,why=interact(action,x,y,z,details)
              if result and action=='placeOrdinaryBlock' and details.placement.item=='oak_planks' then
                memory.set('fixture_plank_placed',true)
                while true do coroutine.yield() end
              end
              return result,why
            end
            local run=update
            function update()
              if not memory.get('fixture_plank_paused') then run() end
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(3, 1, 6), WayfolkTests.jobPolicy("legacy_road", body) + gate);
        var folk = Folks.get(name);
        var named = new ItemStack(Items.OAK_PLANKS);
        named.setHoverName(Component.literal("Keep the named road sample"));
        folk.getInventory().setItem(0, named.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.OAK_PLANKS, 2));
        int generation = ReloadCoordinator.generation();
        h.startSequence()
            .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('fixture_plank_read')")),
                WayfolkTests.lua(name, "memory.get('failure')") + " while surveying the retained plank road"))
            .thenExecute(() -> {
                h.setBlock(removed, Blocks.AIR);
                WayfolkTests.lua(name, "memory.set('fixture_plank_removed',true)");
            })
            .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('fixture_plank_placed')")),
                WayfolkTests.lua(name, "memory.get('failure')") + " while replacing the retained plank"))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, removed);
                h.assertTrue(WayfolkTests.count(name, Items.OAK_PLANKS) == 2, "the original road did not spend one plank");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local p=memory.get('__job').pending
                    return p.kind=='lay road plank' and p.road=='legacy' and p.destination=='workshop' and p.material=='oak_planks'
                      and p.x==%d and p.y==%d and p.z==%d and p.before==2
                    """.formatted(original.getX(), original.getY(), original.getZ()))), "the exact pending edit was not saved");
                WayfolkTests.lua(name, "memory.set('fixture_plank_paused',true);tasks.cancel()");
                h.getLevel().getServer().saveEverything(true, false, true);
                ReloadCoordinator.request("native");
            })
            .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, folk, generation), "road plank reload pending"))
            .thenExecute(() -> WayfolkTests.lua(name, "memory.set('fixture_plank_paused',nil)"))
            .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")),
                WayfolkTests.lua(name, "memory.get('failure')") + " while finishing both retained road lanes"))
            .thenExecute(() -> {
                for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
                    h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 0, z));
                }
                h.assertTrue(WayfolkTests.count(name, Items.OAK_PLANKS) == 2
                    && ItemStack.matches(named, folk.getInventory().getItem(0)), "reload changed reserved or named stock");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=settlement.get().roads.legacy
                    local q=memory.get('requests')[1]
                    local j=memory.get('__job')
                    return r.state=='complete' and r.width==2 and r.destination=='workshop'
                      and q.outputs[1].delivered==0 and (not j or not j.pending)
                    """)), "the retained destination or interrupted placement did not settle");
                System.out.println("PASS ordinary legacy plank placement, exact debit, native reload and two-lane verification");
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }
}
