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
    @GameTest(template = "empty16", timeoutTicks = 1600, batch = "fixed_building_site")
    public static void fixedLotRefusalsKeepTheirSiteAndAReservedLotKeepsItsPlan(GameTestHelper h) {
        WayfolkTests.floor(h);
        var origin = h.absolutePos(BlockPos.ZERO);
        var changed = new BlockPos(5, 1, 6);
        var name = WayfolkTests.spawn(h, new BlockPos(7, 1, 7), WayfolkTests.jobPolicy("fixed_building_lot", """
            local x,y,z=%d,%d,%d
            memory.set('house',{x0=x,x1=x+1,z0=z,z1=z+1,floorY=y,wood='oak',door='east'})
            local raw=regionBlocks
            local reads=0
            regionBlocks=function(...)
              reads=reads+1
              if reads==1 then
                memory.set('fixed_survey_started',true)
                while not memory.get('fixed_survey_changed') do coroutine.yield() end
              end
              return raw(...)
            end
            local refused={}
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(progress)
              if progress.phase=='surveying building sites' then refused[#refused+1]=progress end
              checkpoint(progress)
            end
            local entry,why=settlement.findSite('blocked_lot','requested house',
              {x=x+5.5,y=y+1,z=z+6.5,strict=true},'cobblestone')
            assert(not entry and not settlement.get().buildings.blocked_lot and #refused==3,why)
            for _,p in ipairs(refused) do
              assert(p.building=='blocked_lot' and p.x==x+5 and p.z==z+6)
            end
            entry,why=settlement.findSite('fixed_lot','requested house',
              {x=x+11.5,y=y+2,z=z+7.5,strict=true},'cobblestone')
            assert(entry,why)
            assert(entry.plan.x0==x+9 and entry.plan.z0==z+5 and entry.plan.floorY==y
              and entry.plan.material=='cobblestone' and #refused==4 and refused[4].building=='fixed_lot')
            local before=reads
            local resumed=settlement.findSite('fixed_lot','requested house',
              {x=x+5.5,y=y+1,z=z+6.5,strict=false},'oak_planks')
            assert(resumed and resumed.state=='planned' and resumed.plan.x0==entry.plan.x0
              and resumed.plan.floorY==entry.plan.floorY and resumed.plan.material=='cobblestone')
            return reads==before
            """.formatted(origin.getX(), origin.getY(), origin.getZ())));
        h.onEachTick(() -> {
            if ("true".equals(WayfolkTests.lua(name, "memory.get('fixed_survey_started')"))
                && h.getBlockState(changed).isAir()) {
                h.setBlock(changed, Blocks.GLASS);
                WayfolkTests.lua(name, "memory.set('fixed_survey_changed',true)");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "fixed lot selection is unfinished");
            h.assertBlockPresent(Blocks.GLASS, changed);
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1600, batch = "flexible_building_site")
    public static void flexibleLotUsesTheObservedReachableAlternative(GameTestHelper h) {
        WayfolkTests.floor(h);
        // Keep the enclosure above the full vertical terrain survey.
        for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
            h.setBlock(x, 11, z, Blocks.BEDROCK);
            boolean wall = x == -1 || x == 16 || z == -1 || z == 16;
            for (int y = 9; y <= 10; y++) h.setBlock(x, y, z, wall ? Blocks.BEDROCK : Blocks.AIR);
        }
        var origin = h.absolutePos(BlockPos.ZERO);
        var obstruction = new BlockPos(8, 1, 8);
        h.setBlock(obstruction, Blocks.GLASS);
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 7), WayfolkTests.jobPolicy("flexible_building_lot", """
            local x,y,z=%d,%d,%d
            memory.set('house',{x0=x,x1=x+1,z0=z,z1=z+1,floorY=y,wood='oak',door='east'})
            local entry,why=settlement.findSite('flexible_lot','requested storage',
              {x=x+8.5,y=y+1,z=z+8.5,strict=false},'cobblestone')
            assert(entry,why)
            local p=entry.plan
            assert(p.floorY==y and p.material=='cobblestone' and entry.purpose=='requested storage')
            assert(p.x0>x+8 or p.x1<x+8 or p.z0>z+8 or p.z1<z+8)
            local saved=settlement.get().buildings.flexible_lot
            return saved.state=='planned' and saved.plan.x0==p.x0 and saved.plan.z0==p.z0
            """.formatted(origin.getX(), origin.getY(), origin.getZ())));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "flexible lot selection is unfinished");
            h.assertBlockPresent(Blocks.GLASS, obstruction);
            WayfolkTests.despawn(h, name);
        });
    }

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
