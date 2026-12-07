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
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_craft_routine")
@PrefixGameTestTemplate(false)
public final class CraftRoutineTests {
    @GameTest(template = "empty16", timeoutTicks = 3200)
    public static void privateRoutineKeepsTheSameOutputsAcrossReload(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var chest = new BlockPos(8, 1, 7);
        h.setBlock(chest, Blocks.CHEST);
        var stock = (Container) h.getBlockEntity(chest);
        var named = new ItemStack(Items.SPRUCE_PLANKS, 4);
        named.setHoverName(Component.literal("Keep these planks"));
        stock.setItem(0, named.copy());
        stock.setItem(1, new ItemStack(Items.OAK_PLANKS, 8));
        stock.setItem(2, new ItemStack(Items.IRON_INGOT, 4));
        var owner = NewOwnerWoodTests.player(h, "RoutineMaker", new BlockPos(9, 1, 10));
        var actor = owner.getUUID().toString();
        var policy = WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              local repeatKit=memory.get('routine_fixture_repeat')
              local action=repeatKit and 'run_craft_skill' or 'learn_craft_skill'
              assert(actions[action])
              local arguments=repeatKit and {name='field_kit'} or
                {name='Field Kit',items={{item='crafting_table',count=1},{item='shears',count=1}}}
              pending={key=key,action=action,arguments=arguments}
              return true
            end
            function update()
              if pending then
                local turn=pending;pending=nil
                on_agent_action(turn.key,turn.action,turn.arguments)
                on_agent_reply(turn.key,{text=''})
              end
              return normalUpdate()
            end
            """;
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 7), policy);
        var folk = Folks.get(name);
        int[] generation = {-1};
        String learned = """
            local r=(memory.get('requests') or {})[1]
            local kit=(memory.get('craft_skills') or {})[1]
            return r and r.status=='done' and r.recipient=='%s' and r.skillRecorded and
              kit and kit.owner=='%s' and kit.scope=='private' and kit.key=='field_kit' and
              kit.version==1 and kit.successes==1 and kit.lastRequest==r.id and
              #kit.outputs==2 and kit.outputs[1].item=='crafting_table' and kit.outputs[1].count==1 and
              kit.outputs[2].item=='shears' and kit.outputs[2].count==1 and
              kit.outputs[1].delivered==nil and kit.outputs[2].delivered==nil
            """.formatted(actor, actor);
        h.startSequence().thenExecuteAfter(3, () ->
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),
                "tell " + name + " Learn Field Kit with one crafting table and one pair of shears."))
            .thenWaitUntil(() -> {
                h.assertTrue(WayfolkTests.stored(h, chest, Items.CRAFTING_TABLE) == 1
                    && WayfolkTests.stored(h, chest, Items.SHEARS) == 1, "the learned recipe outputs have not been delivered");
                h.assertTrue("true".equals(WayfolkTests.lua(name, learned)), "the actual outputs have no matching private routine");
            })
            .thenExecute(() -> {
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "routine reload did not start");
            })
            .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, folk, generation[0]), "routine has not reloaded"))
            .thenExecute(() -> {
                h.assertTrue("true".equals(WayfolkTests.lua(name, learned)), "the exact stored routine changed across reload");
                WayfolkTests.lua(name, "memory.set('routine_fixture_repeat',true)");
                server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " Make Field Kit again.");
            })
            .thenWaitUntil(() -> {
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local requests=memory.get('requests') or {}
                    local kit=(memory.get('craft_skills') or {})[1]
                    local r=requests[2]
                    return #requests==2 and r.status=='done' and r.recipient=='%s' and r.skillRecorded
                      and r.outputs[1].delivered==1 and r.outputs[2].delivered==1
                      and kit.successes==2 and kit.version==1 and kit.lastRequest==r.id
                      and #crafting.visibleSkills('%s',true)==1 and #crafting.visibleSkills('%s',false)==0
                      and #crafting.visibleSkills('other-player',true)==0 and memory.get('__transfer')==nil
                    """.formatted(actor, actor, actor))), "the repeated request has not delivered the same private outputs exactly once");
                h.assertTrue(WayfolkTests.stored(h, chest, Items.CRAFTING_TABLE) == 2
                    && WayfolkTests.stored(h, chest, Items.SHEARS) == 2
                    && WayfolkTests.count(name, Items.CRAFTING_TABLE) == 0 && WayfolkTests.count(name, Items.SHEARS) == 0
                    && WayfolkTests.stored(h, chest, Items.OAK_PLANKS) + WayfolkTests.count(name, Items.OAK_PLANKS) == 0
                    && WayfolkTests.stored(h, chest, Items.IRON_INGOT) + WayfolkTests.count(name, Items.IRON_INGOT) == 0
                    && ItemStack.matches(stock.getItem(0), named), "repeat changed the physical output, cost, destination or named stock");
            })
            .thenExecute(() -> {
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }
}
