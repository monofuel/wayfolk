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
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_tool_arrival")
@PrefixGameTestTemplate(false)
public final class ToolArrivalTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void toolChangedDuringApproachKeepsOwnerAxeAndCompletesHarvest(GameTestHelper h) {
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 55; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);

        var tools = new BlockPos(35, 1, 7);
        var wood = new BlockPos(22, 1, 9);
        var defaultWood = new BlockPos(20, 1, 12);
        var tree = new BlockPos(39, 1, 7);
        var otherTree = new BlockPos(46, 1, 7);
        var saplings = new ItemStack(Items.OAK_SAPLING, 8);
        var retained = new ItemStack(Items.IRON_AXE);
        retained.setHoverName(Component.literal("Owner's axe"));
        var spare = new ItemStack(Items.IRON_AXE);
        spare.setDamageValue(5);
        h.setBlock(tools, Blocks.CHEST);
        h.setBlock(wood, Blocks.CHEST);
        h.setBlock(defaultWood, Blocks.CHEST);
        NewOwnerWoodTests.label(h, wood, "Log Order");
        NewOwnerWoodTests.label(h, defaultWood, "Wood");
        var toolBox = (Container) h.getBlockEntity(tools);
        var woodBox = (Container) h.getBlockEntity(wood);
        toolBox.setItem(0, new ItemStack(Items.IRON_AXE));
        toolBox.setItem(1, spare);
        woodBox.setItem(0, saplings);
        for (var stem : new BlockPos[]{tree, otherTree}) {
            for (int y = 0; y < 4; y++) h.setBlock(stem.above(y), Blocks.OAK_LOG);
            for (int dx = -1; dx <= 1; dx++) for (int dz = -1; dz <= 1; dz++) {
                h.setBlock(stem.offset(dx, 4, dz),
                    Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true));
            }
        }

        var owner = NewOwnerWoodTests.player(h, "AxeChangeOwner", new BlockPos(3, 1, 12));
        String actor = owner.getUUID().toString();
        String name = WayfolkTests.spawn(h, new BlockPos(4, 1, 7), WayfolkTests.normalPolicy("wait") + """
            local normalUpdate=update
            local pending
            survival.poll=function() end
            function agentTurn(key,_,_,actions)
              assert(actions.gather_wood)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'gather_wood',{items={{item='oak_log',count=4}},name='Log Order'})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        bot.getInventory().add(new ItemStack(Items.OAK_SAPLING, 2));
        var start = bot.getX();
        var target = h.absolutePos(tools);
        boolean[] begun = {false}, swapped = {false}, restored = {false};
        int[] generation = {-1};
        h.runAfterDelay(4, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            h.assertTrue(bot.blockPosition().distSqr(target) > 24 * 24, "the unlabeled tool chest starts beyond inspection range");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Please gather four oak logs and put them in Log Order.", actor);
            begun[0] = true;
        });
        h.onEachTick(() -> {
            if (!begun[0]) return;
            if (generation[0] >= 0 && !restored[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                restored[0] = true;
            }
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1]; return r and r.status");
            if (!swapped[0] && "working".equals(state) && bot.getX() - start > 4
                && target.getX() + 0.5 - bot.getX() > 6 && WayfolkTests.count(name, Items.IRON_AXE) == 0) {
                owner.getInventory().add(toolBox.removeItemNoUpdate(0));
                toolBox.setItem(0, retained.copy());
                swapped[0] = true;
            }
            if ("blocked".equals(state)) {
                boolean tookNamed = bot.getInventory().items.stream().anyMatch(ItemStack::hasCustomHoverName);
                h.fail("wood request blocked after the tool swap: named axe carried=" + tookNamed + ", "
                    + WayfolkTests.lua(name, "memory.get('requests')[1].error") + ", original tools still stored="
                    + WayfolkTests.stored(h, tools, Items.IRON_AXE));
            }
            if ("done".equals(state)) {
                h.assertTrue(WayfolkTests.stored(h, wood, Items.OAK_LOG) == 4
                    && WayfolkTests.stored(h, defaultWood, Items.OAK_LOG) == 0,
                    "wrong wood result: Log Order=" + WayfolkTests.stored(h, wood, Items.OAK_LOG)
                    + ", Wood=" + WayfolkTests.stored(h, defaultWood, Items.OAK_LOG));
            }
            if (swapped[0] && generation[0] < 0 && toolBox.getItem(1).isEmpty()
                && WayfolkTests.count(name, Items.IRON_AXE) == 1) {
                h.assertBlockPresent(Blocks.OAK_LOG, tree);
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(swapped[0] && restored[0] && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return #memory.get('requests')==1 and r.id==1 and r.kind=='wood' and r.status=='done'
                  and r.recipient=='%s' and r.actor=='%s' and r.delivered==4
                  and r.exactWood.item=='oak_log' and r.exactWood.count==4 and r.exactWood.destination=='Log Order'
                  and r.wood.stored.oak_log==4 and not memory.get('__transfer')
                  and #storage.chests('tools')==0
                """.formatted(actor, actor))), "same private harvest did not finish after the tool exchange and reload");
            h.assertTrue(ItemStack.isSameItemSameTags(toolBox.getItem(0), retained) && toolBox.getItem(0).getCount() == 1
                && toolBox.getItem(1).isEmpty(), "the owner's named axe was moved");
            h.assertTrue(owner.getInventory().items.stream().anyMatch(s -> s.is(Items.IRON_AXE) && s.getDamageValue() == 0),
                "the owner did not retain the original spare they took");
            h.assertTrue(bot.getInventory().items.stream().anyMatch(s -> s.is(Items.IRON_AXE)
                && !s.hasCustomHoverName() && s.getDamageValue() == 9), "the selected ordinary spare did not do four breaks");
            h.assertTrue(WayfolkTests.stored(h, wood, Items.OAK_LOG) == 4
                && WayfolkTests.count(name, Items.OAK_LOG) == 0, "fresh harvested logs were not stored exactly");
            h.assertBlockPresent(Blocks.OAK_SAPLING, tree);
            for (int y = 1; y < 4; y++) h.assertBlockPresent(Blocks.AIR, tree.above(y));
            for (int y = 0; y < 4; y++) h.assertBlockPresent(Blocks.OAK_LOG, otherTree.above(y));
            System.out.println("PASS exchanged axe stayed with its owner; ordinary spare broke four logs, replanted and stored across reload.");
            WayfolkTests.despawn(h, name);
            owner.connection.disconnect(Component.literal("isolated test complete"));
        });
    }
}
