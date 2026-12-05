package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_access_wear")
@PrefixGameTestTemplate(false)
public final class AccessWearTests {
    private enum Scenario { EXTERNAL_EDIT, CONFIRMED, ALTERNATE, PARTLY_OPEN, FLUID }

    @GameTest(template = "empty16", timeoutTicks = 2200, batch = "access_unrelated_tool")
    public static void anotherWornPickDoesNotConfirmAnEditedAccessBlock(GameTestHelper h) throws Exception {
        exercise(h, Scenario.EXTERNAL_EDIT);
    }

    @GameTest(template = "empty16", timeoutTicks = 2200, batch = "access_confirmed_tool")
    public static void aVanillaAccessCutRetainsItsToolAndPickupAcrossReload(GameTestHelper h) throws Exception {
        exercise(h, Scenario.CONFIRMED);
    }

    @GameTest(template = "empty16", timeoutTicks = 2200, batch = "access_alternate_heading")
    public static void retainedFailedHeadingIsNotSurveyedAgain(GameTestHelper h) throws Exception {
        exercise(h, Scenario.ALTERNATE);
    }

    @GameTest(templateNamespace = "wayfolk_partly_open_access", template = "empty16", timeoutTicks = 2200, batch = "access_open")
    public static void dryAirInTheAccessStepAllowsTheRemainingPhysicalCut(GameTestHelper h) throws Exception {
        exercise(h, Scenario.PARTLY_OPEN);
    }

    @GameTest(templateNamespace = "wayfolk_partly_open_access", template = "empty16", timeoutTicks = 2200, batch = "access_fluid")
    public static void fluidBesideTheAccessStepKeepsTheFaceIntact(GameTestHelper h) throws Exception {
        exercise(h, Scenario.FLUID);
    }

    private static void exercise(GameTestHelper h, Scenario scenario) throws Exception {
        boolean removedByEdit = scenario == Scenario.EXTERNAL_EDIT;
        boolean partlyOpen = scenario == Scenario.PARTLY_OPEN || scenario == Scenario.FLUID;
        boolean alternateHeading = scenario == Scenario.ALTERNATE || partlyOpen;
        boolean fluid = scenario == Scenario.FLUID;
        WayfolkTests.floor(h);
        BlockPos before = new BlockPos(5, 1, 7);
        BlockPos face = alternateHeading ? before.south().above() : new BlockPos(7, 2, 7);
        if (alternateHeading) {
            if (!partlyOpen) h.setBlock(before.south(), Blocks.STONE);
            h.setBlock(before.south().below(2), Blocks.STONE);
        }
        var water = before.south().east();
        if (fluid) h.setBlock(water, Blocks.WATER);
        h.setBlock(face, Blocks.STONE);
        var p = h.absolutePos(face);
        var stand = h.absolutePos(before);
        var policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            local settleAccess=goalSkills.resolveAccess
            goalSkills.resolveAccess=function(request,search,persist)
              if not memory.get('edited_access') then
                memory.set('waiting_for_access_reload',true)
                while not memory.get('access_reload_finished') do
                  jobs.checkpoint({phase='waiting before the real access receipt'})
                  coroutine.yield()
                end
              end
              return settleAccess(request,search,persist)
            end
            jobs.register('access_wear_case',function(payload)
              local search=memory.get('access_search')
              local function persist() memory.set('access_search',search) end
              local function prepare(harvest) return mining.carriedTool(harvest)~=nil end
              local ok,why=goalSkills.prospectLeg(payload,search,persist,prepare)
              memory.set('access_result',{ok=ok,reason=why})
              return ok
            end)
            function update()
              if not tasks.current() and memory.get('access_search') and not memory.get('access_result') then
                jobs.start('access_wear_case',{id=41,origin={x=%d+.5,y=%d,z=%d+.5}})
              end
              if tasks.current() then tasks.step() end
            end
            """.formatted(stand.getX(),stand.getY(),stand.getZ());
        if (alternateHeading) {
            var failed = h.absolutePos(before.east().below(2));
            policy += """
                local observe=inspectBlock
                inspectBlock=function(x,y,z,...)
                  if x==%d and y==%d and z==%d then
                    memory.set('failed_heading_surveys',(memory.get('failed_heading_surveys') or 0)+1)
                  end
                  return observe(x,y,z,...)
                end
                """.formatted(failed.getX(), failed.getY(), failed.getZ());
        }

        String name = WayfolkTests.spawn(h, before, policy);
        var folk = Folks.get(name);
        var pack = folk.getInventory();
        pack.setItem(0, new ItemStack(Items.STONE_PICKAXE));
        var worn = new ItemStack(Items.STONE_PICKAXE);
        worn.setDamageValue(4);
        pack.setItem(1, worn.copy());
        h.runAfterDelay(3, () -> {
            if (removedByEdit) h.setBlock(face, Blocks.AIR);
            String pending = removedByEdit ? """
                dig.pending={x=%d,y=%d,z=%d,block='stone',tool='stone_pickaxe',toolSlot=0,damage=0,maxDamage=%d}
                """.formatted(p.getX(),p.getY(),p.getZ(),worn.getMaxDamage()) : "";
            if (alternateHeading) pending = """
                dig.cells=nil
                dig.heading={1,0}
                dig.attempted['%d,%d,%d']=true
                """.formatted(stand.getX()+1,stand.getY()-1,stand.getZ());
            if (fluid) pending += """
                dig.attempted['%d,%d,%d']=true
                dig.attempted['%d,%d,%d']=true
                """.formatted(stand.getX()-1, stand.getY()-1, stand.getZ(), stand.getX(), stand.getY()-1, stand.getZ()-1);
            String setup = """
                local dig={steps=0,opened={},attempted={},cells={{x=%d,y=%d,z=%d}},index=1,
                  stand={x=%d+.5,y=%d,z=%d+.5},destination={x=%d+.5,y=%d,z=%d+.5}}
                %s
                memory.set('edited_access',%s)
                memory.set('access_search',{visited={},blocked={},dig=dig})
                return true
                """.formatted(p.getX(),p.getY(),p.getZ(),stand.getX(),stand.getY(),stand.getZ(),
                    p.getX(),p.getY()-1,p.getZ(),pending,removedByEdit);
            h.assertTrue("true".equals(WayfolkTests.lua(name,setup)), "access receipt setup failed");
        });
        int[] generation = {-1};
        boolean[] resumed = {false};
        h.onEachTick(() -> {
            if (removedByEdit || resumed[0]) return;
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, "return memory.get('waiting_for_access_reload')"))) {
                h.assertBlockPresent(Blocks.AIR, face);
                h.assertTrue(pack.getItem(0).getDamageValue()==1 && ItemStack.matches(pack.getItem(1),worn),
                    "the selected ordinary tool must have taken exactly one use");
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "access reload did not start");
            }
            if (generation[0] >= 0 && WayfolkTests.reloaded(h, folk, generation[0])) {
                WayfolkTests.lua(name, "memory.set('access_reload_finished',true)");
                resumed[0] = true;
            }
        });
        h.succeedWhen(() -> {
            String result = WayfolkTests.lua(name, """
                local p=memory.get('access_result')
                if not p then return 'working' end
                return p.ok and 'confirmed' or p.reason
                """);
            if (fluid) {
                h.assertTrue(result.contains("no dry stable"), "the wet approach was not refused: " + result);
                h.assertBlockPresent(Blocks.WATER, water);
                h.assertBlockPresent(Blocks.STONE, face);
                h.assertTrue(pack.getItem(0).getDamageValue()==0 && ItemStack.matches(pack.getItem(1),worn)
                    && WayfolkTests.count(name,Items.COBBLESTONE)==0, "the wet approach changed tool or inventory");
                WayfolkTests.despawn(h,name);
                return;
            }
            h.assertTrue(removedByEdit || resumed[0], "actual access cut did not resume: " + result);
            h.assertBlockPresent(Blocks.AIR, face);
            h.assertTrue(ItemStack.matches(pack.getItem(1),worn), "the unrelated worn tool changed");
            if (removedByEdit) {
                h.assertTrue(result.contains("no confirmed tool-use receipt"),
                    "an edit was falsely credited to the ordinary pick: " + result);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local dig=memory.get('access_search').dig
                    return dig.pending~=nil and #dig.opened==0
                    """)) && pack.getItem(0).getDamageValue()==0 && WayfolkTests.count(name,Items.COBBLESTONE)==0,
                    "an unproved cut was accepted or produced credited stock");
            } else {
                h.assertTrue(resumed[0] && result.equals("confirmed"), "actual access cut did not resume: " + result);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                  local dig=memory.get('access_search').dig
                  return not dig.pending and #dig.opened==1
                  """)) && pack.getItem(0).getDamageValue()==1 && WayfolkTests.count(name,Items.COBBLESTONE)==1,
                    "the real cut, pickup or tool wear was lost or counted twice");
                if (alternateHeading) {
                    String scans = WayfolkTests.lua(name, "return memory.get('failed_heading_surveys') or 0");
                    h.assertTrue(scans.equals("0"), "the retained failed heading was surveyed again: " + scans);
                }
            }
            WayfolkTests.despawn(h,name);
        });
    }
}
