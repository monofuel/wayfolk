package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_craft_alternate_table")
@PrefixGameTestTemplate(false)
public class CraftAlternateTableTests {
    @GameTest(template = "empty16", timeoutTicks = 2600, batch = "craft_table_disappears")
    public static void privateCraftReachesAnotherTableWhenPreferredIsRemoved(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var wood = new BlockPos(3, 1, 9);
        var stone = new BlockPos(14, 1, 8);
        var old = new BlockPos(7, 1, 5);
        var alternate = new BlockPos(13, 1, 12);
        h.setBlock(wood, Blocks.CHEST);
        h.setBlock(stone, Blocks.CHEST);
        NewOwnerWoodTests.label(h, stone, "Building");
        h.setBlock(old, Blocks.CRAFTING_TABLE);
        h.setBlock(alternate, Blocks.CRAFTING_TABLE);
        var oldPos = h.absolutePos(old);
        var alternatePos = h.absolutePos(alternate);
        var woodStock = (Container) h.getBlockEntity(wood);
        var named = new ItemStack(Items.OAK_PLANKS, 4);
        named.setHoverName(Component.literal("Named oak planks"));
        woodStock.setItem(0, named.copy());
        woodStock.setItem(1, new ItemStack(Items.OAK_PLANKS, 8));
        var owner = NewOwnerWoodTests.player(h, "TableAlternate", new BlockPos(13, 1, 7));
        var actor = owner.getUUID().toString();
        String request = "Make one chest and put it in the Building chest.";
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 6), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local nextAction
            agentTurn=function(key,_,_,actions)
              assert(actions.craft_items)
              nextAction=key
              return true
            end
            function update()
              if nextAction then
                local key=nextAction
                nextAction=nil
                on_agent_action(key,'craft_items',{name='Building',items={{item='chest',count=1}}})
                on_decision(key,'reply',{text=''})
              end
              return normalUpdate()
            end
            local walk=goTo
            goTo=function(x,z,radius,...)
              local old=x==%d+.5 and z==%d+.5 and radius==2.5
              if old and not memory.get('fixture_removed') then
                memory.set('fixture_remove',true)
                while not memory.get('fixture_removed') do coroutine.yield() end
              end
              local ok,why=walk(x,z,radius,...)
              if old and ok then memory.set('fixture_old_arrival',true) end
              return ok,why
            end
            local recipeAction=craftRecipe
            craftRecipe=function(recipe,item,use)
              local t=memory.get('crafting_table')
              if item=='chest' and t and t.x==%d and t.y==%d and t.z==%d then
                memory.set('fixture_alternate_ready',true)
                while not memory.get('fixture_resume') do
                  jobs.checkpoint({phase='fixture holding the ready alternate table'})
                  waitTicks(1)
                end
              end
              return recipeAction(recipe,item,use)
            end
            """.formatted(oldPos.getX(), oldPos.getZ(), alternatePos.getX(), alternatePos.getY(), alternatePos.getZ()));
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.OAK_PLANKS, 2));
        h.runAfterDelay(3, () -> {
            String setup = WayfolkTests.chestRegistration(h, "wood", wood) + """
                memory.set('crafting_table',{x=%d,y=%d,z=%d})
                local due=tick+20000
                memory.set('request_sequence',910)
                memory.set('requests',{{id=910,kind='craft',status='blocked',blockedAt=tick,
                  retryAt=due,retryClockTick=due,retryClock=wallClock()+1000,actor='%s',recipient='%s',
                  outputs={{item='oak_door',count=1,delivered=0,ingredientReserve={oak_planks=2}}}}})
                memory.set('fixture_clock',memory.get('requests')[1].retryClock)
                return true
                """.formatted(oldPos.getX(), oldPos.getY(), oldPos.getZ(), actor, actor);
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "alternate-table fixture setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), request, actor);
        });
        boolean[] removed = {false}, resumed = {false};
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (!removed[0] && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_remove')"))) {
                h.setBlock(old, Blocks.AIR);
                WayfolkTests.lua(name, "memory.set('fixture_removed',true)");
                removed[0] = true;
                return;
            }
            if (generation[0] >= 0 && !resumed[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[2]
                    if not r or r.id~=911 or r.outputs[1].ingredientReserve.oak_planks~=8 then return false end
                    memory.set('fixture_resume',true)
                    return true
                    """)), "reload lost the accepted recipe or reserved inputs");
                resumed[0] = true;
                return;
            }
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_alternate_ready')"))) {
                h.assertTrue(removed[0] && WayfolkTests.count(name, Items.OAK_PLANKS) == 10
                    && WayfolkTests.stored(h, stone, Items.CHEST) == 0, "expected held inputs before the alternate-table reload");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "alternate-table reload did not start");
                return;
            }
            String status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if (status.equals("blocked")) {
                h.assertTrue(removed[0] && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_old_arrival')")),
                    "the active request did not reach the removed station in this control");
                h.fail("private craft blocked after reaching the removed table: "
                    + WayfolkTests.lua(name, "memory.get('requests')[2].outputs[1].blocked"));
            }
            if (!status.equals("done")) return;
            h.assertTrue(removed[0] && resumed[0] && WayfolkTests.count(name, Items.OAK_PLANKS) == 2
                && WayfolkTests.stored(h, stone, Items.CHEST) == 1 && woodStock.getItem(1).isEmpty()
                && ItemStack.matches(woodStock.getItem(0), named), "alternate table did not conserve exact input and output");
            h.assertBlockPresent(Blocks.AIR, old);
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, alternate);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local r=rows[2];local other=rows[1]
                local t=memory.get('crafting_table')
                return #rows==2 and r.id==911 and r.actor=='%s' and r.recipient=='%s'
                  and r.source.text=='%s' and r.outputs[1].delivered==1 and r.outputs[1].count==1
                  and t.x==%d and t.y==%d and t.z==%d and other.id==910 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_clock') and other.outputs[1].ingredientReserve.oak_planks==2
                  and other.outputs[1].delivered==0 and memory.get('__transfer')==nil
                """.formatted(actor, actor, request, alternatePos.getX(), alternatePos.getY(), alternatePos.getZ()))),
                "alternate-workstation request, destination, or older reserved stock changed");
            System.out.println("PASS same private chest request recovered the reachable alternate table after removal and native reload");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

}
