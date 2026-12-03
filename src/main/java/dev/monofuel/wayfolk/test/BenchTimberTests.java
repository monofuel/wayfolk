package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_bench_timber")
@PrefixGameTestTemplate(false)
public class BenchTimberTests {
    @GameTest(template = "empty16", timeoutTicks = 4200)
    public static void privateBenchUsesNaturalTimberAndReplantsAfterReload(GameTestHelper h) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(h);
        var root = new BlockPos(11, 1, 7);
        h.setBlock(root.below(), Blocks.GRASS_BLOCK);
        for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
        h.setBlock(root.above(4), Blocks.OAK_LEAVES);
        h.setBlock(root.above(3).north(), Blocks.OAK_LEAVES);
        h.setBlock(root.above(3).south(), Blocks.OAK_LEAVES);
        h.setBlock(root.above(3).east(), Blocks.OAK_LEAVES);
        h.setBlock(root.above(3).west(), Blocks.OAK_LEAVES);
        var delivery = new BlockPos(3, 1, 9);
        h.setBlock(delivery, Blocks.CHEST);
        var named = new ItemStack(Items.OAK_LOG, 2);
        named.setHoverName(Component.literal("Keep these logs"));
        var owner = NewOwnerWoodTests.player(h, "BenchTimberCheck", new BlockPos(6, 1, 11));
        var actor = owner.getUUID().toString();
        String message = "Make one crafting bench and put it in shared storage.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalDecide=decide
            decide=function(key,instructions,options)
              if key:match('^chat_route:') then assert(options.task);on_decision(key,'task')
              elseif key:match('^intent:') then
                assert(options.craft_items)
                on_decision(key,'craft_items',{items={{item='crafting_table',count=1}}})
              else return normalDecide(key,instructions,options) end
              return true
            end
            """);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        inventory.setItem(0, new ItemStack(Items.STONE_AXE));
        inventory.setItem(1, named.copy());
        inventory.setItem(2, new ItemStack(Items.OAK_SAPLING));
        inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, 4));
        h.runAfterDelay(3, () -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, WayfolkTests.chestRegistration(h, "inbox", delivery) + """
                local deadline=wallClock()+1800
                memory.set('fixture_other_deadline',deadline)
                memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryClock=deadline,retryAt=tick+36000,retryClockTick=tick+36000,actor='%s',recipient='%s',
                  outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=4}}}}})
                return true
                """.formatted(actor, actor))), "private craft fixture setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });

        int[] generation = {-1};
        h.onEachTick(() -> {
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (phase.equals("blocked")) {
                h.fail("private bench blocked: " + WayfolkTests.lua(name, "return memory.get('requests')[2].error") +
                    "; trunk intact=" + h.getBlockState(root).is(Blocks.OAK_LOG));
            }
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, folk, generation[0])) return;
            if (generation[0] < 0 && inventory.getItem(0).getDamageValue() > 0 &&
                    "true".equals(WayfolkTests.lua(name, "return memory.get('forestry_cut')~=nil"))) {
                h.assertTrue(WayfolkTests.stored(h, delivery, Items.CRAFTING_TABLE) == 0, "bench delivered before reload");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "timber reload did not start");
                return;
            }
            if (!phase.equals("done")) return;
            h.assertTrue(generation[0] >= 0 && inventory.getItem(0).getDamageValue() == 4,
                "one four-log cut was required across reload");
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            for (int y = 1; y <= 3; y++) h.assertBlockPresent(Blocks.AIR, root.above(y));
            h.assertTrue(ItemStack.matches(inventory.getItem(1), named) &&
                WayfolkTests.count(name, Items.OAK_LOG) == 5 && WayfolkTests.count(name, Items.OAK_PLANKS) == 4 &&
                WayfolkTests.stored(h, delivery, Items.CRAFTING_TABLE) == 1,
                "actual logs, named stock, reserved planks and delivered bench did not conserve");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests')
                local other,r=rows[1],rows[2]
                local o=r.outputs[1]
                local f=memory.get('forestry_ledger').total
                return #rows==2 and other.id==1 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_other_deadline')
                  and other.outputs[1].ingredientReserve.oak_planks==4 and other.outputs[1].delivered==0
                  and r.id==2 and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and o.item=='crafting_table' and o.count==1 and o.delivered==1 and f.felled==1 and f.planted==1
                  and memory.get('forestry_cut')==nil and memory.get('__transfer')==nil
                """.formatted(actor, actor, message))), "private receipt, replanting or other reservation changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkBenchTimber").info(
                "PASS private bench delivered from fresh oak after a cut reload and replant; named logs and four reserved planks preserved");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
