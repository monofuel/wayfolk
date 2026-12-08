package dev.monofuel.wayfolk.test;

import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_building_survey")
@PrefixGameTestTemplate(false)
public class BuildingSurveyTests {
    @GameTest(template = "empty16", timeoutTicks = 1600)
    public static void surveyUsesTheChangedPhysicalSlabAtTheRoadBoundary(GameTestHelper h) {
        WayfolkTests.floor(h);
        var origin = h.absolutePos(new BlockPos(5, 0, 5));
        var border = new BlockPos(4, 0, 5);
        var observed = h.absolutePos(border);
        // Place the completed raised road edge within the building survey's one-cell border.
        var roadBlock = border.south().above();
        var road = h.absolutePos(roadBlock);
        h.setBlock(border, Blocks.OAK_SLAB);
        h.setBlock(roadBlock, Blocks.OAK_PLANKS);
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 6), WayfolkTests.jobPolicy("survey_building", """
            local x,y,z=%d,%d,%d
            local plan=housePlan(x,z,x+4,z+4,y,'oak','west')
            local value=settlement.get()
            value.roads.edge={block='oak_planks',route='%d,%d,%d',progress=1}
            memory.set('settlement',value)
            local real=inspectBlock
            inspectBlock=function(x,y,z,...)
              if x==%d and y==%d and z==%d then
                memory.set('fixture_border_read',true)
                while not memory.get('fixture_border_changed') do coroutine.yield() end
              end
              return real(x,y,z,...)
            end
            local site,why=settlement.survey(plan,{id='fixture_shell',state='building',plan=plan})
            assert(site,why)
            return site:get(%d,%d,%d)=='birch_slab'
            """.formatted(origin.getX(), origin.getY(), origin.getZ(), road.getX(), road.getY(), road.getZ(),
                observed.getX(), observed.getY(), observed.getZ(), observed.getX(), observed.getY(), observed.getZ())));
        h.onEachTick(() -> {
            if ("true".equals(WayfolkTests.lua(name, "memory.get('fixture_border_read')"))
                && h.getBlockState(border).is(Blocks.OAK_SLAB)) {
                h.setBlock(border, Blocks.BIRCH_SLAB);
                WayfolkTests.lua(name, "memory.set('fixture_border_changed',true)");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "survey has not accepted the live floor");
            h.assertBlockPresent(Blocks.BIRCH_SLAB, border);
            h.assertBlockPresent(Blocks.OAK_PLANKS, roadBlock);
            WayfolkTests.despawn(h, name);
        });
    }
}
