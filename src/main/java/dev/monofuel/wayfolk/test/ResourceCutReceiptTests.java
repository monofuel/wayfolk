package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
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

@GameTestHolder("wayfolk_resource_cut_receipt")
@PrefixGameTestTemplate(false)
public final class ResourceCutReceiptTests {
    private static final String INTERRUPT_AFTER_SWING = """
        local breakBlock=mining.breakBlock
        mining.breakBlock=function(...)
          local ok,why=breakBlock(...)
          if ok and not memory.get('cut_interrupted') then
            memory.set('cut_interrupted',true)
            while not memory.get('cut_continue') do
              jobs.checkpoint({phase='holding after a physical ore cut'})
              coroutine.yield()
            end
          end
          return ok,why
        end
        """;

    @GameTest(template = "empty16", timeoutTicks = 2200, batch = "resource_cut_reload")
    public static void realOreCutSurvivesReloadBeforePickup(GameTestHelper h) {
        exercise(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 2200, batch = "resource_cut_edited")
    public static void replacementAfterRealSwingLeavesCutUnconfirmed(GameTestHelper h) {
        exercise(h, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 2800, batch = "explicit_cut_reload")
    public static void explicitCutResumesTheSamePrivateDelivery(GameTestHelper h) {
        explicit(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 2800, batch = "explicit_cut_edited")
    public static void explicitCutRetainsReplacementAndDoesNotMineASubstitute(GameTestHelper h) {
        explicit(h, true);
    }

    private static void explicit(GameTestHelper h, boolean replace) {
        WayfolkTests.floor(h);
        var ore = new BlockPos(10, 1, 5);
        var spare = new BlockPos(14, 1, 9);
        var chest = new BlockPos(5, 1, 5);
        h.setBlock(ore, Blocks.IRON_ORE);
        h.setBlock(spare, Blocks.IRON_ORE);
        h.setBlock(chest, Blocks.CHEST);
        NewOwnerWoodTests.label(h,chest,"Iron Order");
        var target = (Container) h.getBlockEntity(chest);
        String policy = OrdinaryCraftSupplyTests.requestPolicy("mine_ore",
            "{items={{item='raw_iron',count=1}},destination='Iron Order'}") + INTERRUPT_AFTER_SWING;
        var name = WayfolkTests.spawn(h, new BlockPos(8, 1, 5), policy);
        var folk = Folks.get(name);
        var pack = folk.getInventory();
        var named = new ItemStack(Items.RAW_IRON, 2);
        named.setHoverName(Component.literal("Keep named iron"));
        pack.setItem(0, new ItemStack(Items.STONE_PICKAXE));
        pack.setItem(1, named.copy());
        var owner = NewOwnerWoodTests.player(h,replace ? "ChangedIron" : "RetainedIron",new BlockPos(9, 1, 6));
        String actor = owner.getUUID().toString();
        h.runAfterDelay(3, () -> {
            var server = h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),
                "Mine one raw iron here and put it in Iron Order.",actor);
        });

        int[] generation = {-1};
        boolean[] released = {false};
        h.onEachTick(() -> {
            if (released[0] || !"true".equals(WayfolkTests.lua(name, "return memory.get('cut_interrupted')"))) return;
            if (generation[0] < 0) {
                h.assertBlockPresent(Blocks.AIR, ore);
                h.assertTrue(pack.getItem(0).getDamageValue()==1 && target.countItem(Items.RAW_IRON)==0,
                    "the fixture must interrupt an actual swing before the delivery");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[1]
                    return r and r.active and r.active.block=='iron_ore' and r.active.toolSlot==0
                      and r.active.damage==0 and not r.active.broken and r.minedBlocks==0
                    """)), "the original pre-swing receipt was not saved");
                if (replace) {
                    h.setBlock(ore, Blocks.GRANITE);
                } else {
                    generation[0] = ReloadCoordinator.generation();
                    h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"explicit cut reload was not admitted");
                    return;
                }
            }
            if (replace || WayfolkTests.reloaded(h,folk,generation[0])) {
                WayfolkTests.lua(name, "memory.set('cut_continue',true)");
                released[0] = true;
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(released[0], "the explicit cut has not reached the interruption");
            h.assertBlockPresent(Blocks.IRON_ORE, spare);
            h.assertBlockPresent(replace ? Blocks.GRANITE : Blocks.AIR, ore);
            h.assertTrue(pack.getItem(0).getDamageValue()==1 && ItemStack.matches(pack.getItem(1),named),
                "the selected tool or unrelated named stack changed");
            h.assertTrue(target.countItem(Items.RAW_IRON)==(replace ? 0 : 1),"the requested chest quantity is wrong");
            String receipt = WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                if not (r and not r.autoDiscover and r.count==1 and r.actor=='%s' and r.recipient=='%s'
                    and r.requestedDestination=='Iron Order') then return false end
                if %s then
                  return r.status=='blocked' and r.active and not r.active.broken and r.active.toolSlot==0
                    and r.minedBlocks==0 and not r.yield.raw_iron and r.error:find('changed before',1,true)~=nil
                    and r.noProgress==1 and r.retryAt-r.blockedAt==6000
                    and r.retryClockTick==r.retryAt and r.retryClock>wallClock()
                end
                return r.status=='done' and not r.active and r.minedBlocks==1 and r.stored.raw_iron==1
                """.formatted(actor,actor,replace));
            h.assertTrue(receipt.equals("true"),"the private explicit receipt, cut credit or refusal changed");
            WayfolkTests.despawn(h,name);
        });
    }

    private static void exercise(GameTestHelper h, boolean replace) {
        WayfolkTests.floor(h);
        var ore = new BlockPos(8, 1, 7);
        h.setBlock(ore, Blocks.IRON_ORE);
        String policy = WayfolkTests.normalPolicy("wait") + "\n" + INTERRUPT_AFTER_SWING + """
            jobs.register('resource_cut_fixture',function()
              local step=memory.get('fixture_step')
              local function save() memory.set('fixture_step',step) end
              local function match(observed) return goalSkills.resourceMatches('raw_iron',observed,true) end
              local function prepare(harvest) return mining.carriedTool(harvest)~=nil end
              local ok,why=goalSkills.extract({},step,save,match,prepare)
              memory.set('fixture_result',{ok=ok,reason=why})
              return ok
            end)
            function update()
              if not tasks.current() and memory.get('fixture_step') and not memory.get('fixture_result') then
                jobs.start('resource_cut_fixture',{})
              end
              if tasks.current() then tasks.step() end
            end
            """;
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), policy);
        var folk = Folks.get(name);
        var pack = folk.getInventory();
        var named = new ItemStack(Items.RAW_IRON, 2);
        named.setHoverName(Component.literal("Keep named iron"));
        pack.setItem(0, new ItemStack(Items.STONE_PICKAXE));
        pack.setItem(1, named.copy());
        pack.setItem(2, new ItemStack(Items.RAW_IRON, 2));
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, """
            memory.set('fixture_step',{item='raw_iron',count=1,patterns={'iron_ore'}})
            """));

        int[] generation = {-1};
        boolean[] released = {false};
        h.onEachTick(() -> {
            if (released[0] || !"true".equals(WayfolkTests.lua(name, "return memory.get('cut_interrupted')"))) return;
            if (generation[0] < 0) {
                h.assertBlockPresent(Blocks.AIR, ore);
                h.assertTrue(pack.getItem(0).getDamageValue()==1, "the physical ore cut must spend exactly one tool use");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local step=memory.get('fixture_step')
                    return step.cut and step.cut.stage=='breaking' and step.cut.toolSlot==0
                      and step.cut.before==2 and not step.breaks and step.harvested==0
                    """)), "fixture did not interrupt the saved cut before its receipt");
                if (replace) {
                    h.setBlock(ore, Blocks.GRANITE);
                } else {
                    generation[0] = ReloadCoordinator.generation();
                    h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "cut reload was not admitted");
                    return;
                }
            }
            if (replace || WayfolkTests.reloaded(h,folk,generation[0])) {
                WayfolkTests.lua(name, "memory.set('cut_continue',true)");
                released[0] = true;
            }
        });
        h.succeedWhen(() -> {
            var result = WayfolkTests.lua(name, """
                local result=memory.get('fixture_result')
                return result and (result.ok and 'finished' or result.reason) or 'working'
                """);
            h.assertTrue(released[0] && !result.equals("working"), "the interrupted cut is still running");
            h.assertTrue(pack.getItem(0).getDamageValue()==1 && ItemStack.matches(pack.getItem(1),named),
                "the selected tool or unrelated named stack changed");
            if (replace) {
                h.assertBlockPresent(Blocks.GRANITE, ore);
                h.assertTrue(result.contains("changed before its break was confirmed"), "the physical edit was credited: " + result);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local step=memory.get('fixture_step')
                    return step.cut and step.cut.stage=='breaking' and not step.breaks and step.harvested==0
                    """)), "the changed face did not retain the original uncredited cut");
            } else {
                h.assertBlockPresent(Blocks.AIR, ore);
                h.assertTrue(result.equals("finished") && WayfolkTests.count(name,Items.RAW_IRON)==5,
                    "the original ore pickup did not finish exactly once: " + result);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local step=memory.get('fixture_step')
                    return not step.cut and step.breaks==1 and step.harvested==1
                    """)), "the reload duplicated or lost the cut and pickup");
            }
            WayfolkTests.despawn(h,name);
        });
    }
}
