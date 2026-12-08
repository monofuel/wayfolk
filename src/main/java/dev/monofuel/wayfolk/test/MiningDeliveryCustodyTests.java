package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Changes a selected slot before the ordinary dispatcher reaches its deposit. */
@GameTestHolder("wayfolk_mining_delivery_custody")
@PrefixGameTestTemplate(false)
public class MiningDeliveryCustodyTests {
    @GameTest(templateNamespace = "wayfolk_mined_partial_delivery", template = "empty16",
        timeoutTicks = 4500, batch = "mining_delivery_partial")
    public static void privateMiningKeepsThePartlyFilledNamedDestinationAcrossReload(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var chosen = new BlockPos(9,1,5);
        var alternate = new BlockPos(2,1,10);
        for (var chest : new BlockPos[]{chosen,alternate}) {
            h.setBlock(chest,Blocks.CHEST);
            NewOwnerWoodTests.label(h,chest,"Ore Order");
        }
        for (int x=8; x<=11; x++) h.setBlock(x,1,8,Blocks.IRON_ORE);
        var selected = (Container) h.getBlockEntity(chosen);
        selected.setItem(0,new ItemStack(Items.RAW_IRON,62));
        for (int slot=1; slot<selected.getContainerSize(); slot++) {
            selected.setItem(slot,new ItemStack(Items.DIRT,64));
        }
        var owner = NewOwnerWoodTests.player(h,"PartialOreOwner",new BlockPos(8,1,6));
        var actor = owner.getStringUUID();
        var policy = OrdinaryCraftSupplyTests.requestPolicy("mine_ore",
            "{items={{item='raw_iron',count=4}},destination='Ore Order'}") + """
            local transfer=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot,...)
              local moved,reason=transfer(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='mining_delivery' and moved>0 and not memory.get('fixture_partial') then
                memory.set('fixture_partial',{moved=moved,requested=count,slot=fromSlot,stored=payload.stored})
                local progress={phase='after physical partial ore deposit',request=payload.id}
                while not memory.get('fixture_partial_resume') do
                  jobs.checkpoint(progress)
                  coroutine.yield()
                end
              end
              return moved,reason
            end
            """;
        var name = WayfolkTests.spawn(h,new BlockPos(9,1,6),policy);
        var folk = Folks.get(name);
        var named = new ItemStack(Items.RAW_IRON,2);
        named.setHoverName(Component.literal("Keep named iron"));
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        folk.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,2));
        folk.getInventory().setItem(2,named.copy());
        h.runAfterDelay(3,()->{
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),
                "Mine four raw iron here and put it in Ore Order.",actor);
        });
        int[] generation={-1};
        boolean[] restored={false},reopened={false};
        var target = h.absolutePos(chosen);
        String retainsChosen = """
            local r=memory.get('requests')[1];local d=r.destinations.raw_iron
            return r.recipient=='%s' and r.requestedDestination=='Ore Order' and r.count==4 and r.minedBlocks==4
              and r.yield.raw_iron==4 and r.original.raw_iron==2 and d.x==%d and d.y==%d and d.z==%d
              and not r.active and not memory.get('__transfer')
            """.formatted(actor,target.getX(),target.getY(),target.getZ());
        h.onEachTick(()->{
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status or 'pending'");
            if(generation[0]<0 && "true".equals(WayfolkTests.lua(name,"return memory.get('fixture_partial')~=nil"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                    local p=memory.get('fixture_partial')
                    return p.moved==2 and p.requested==4 and p.stored==0
                      and memory.get('requests')[1].stored.raw_iron==2
                    """)) && "true".equals(WayfolkTests.lua(name,retainsChosen)),"physical partial transfer did not pin the actual chosen chest");
                h.assertTrue(WayfolkTests.stored(h,chosen,Items.RAW_IRON)==64 && WayfolkTests.stored(h,alternate,Items.RAW_IRON)==0,
                    "the first chest did not physically accept only its remaining capacity");
                generation[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"partial mining reload was not admitted");
                return;
            }
            if(generation[0]>=0 && !restored[0] && WayfolkTests.reloaded(h,folk,generation[0])) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,retainsChosen)),"reload lost delivery custody");
                WayfolkTests.lua(name,"memory.set('fixture_partial_resume',true)");
                restored[0]=true;
            }
            if(!state.equals("blocked") || reopened[0]) return;
            h.assertTrue(restored[0] && "true".equals(WayfolkTests.lua(name,"""
                local r=memory.get('requests')[1]
                return r.stored.raw_iron==2 and r.error:find('room',1,true)~=nil and r.retryAt>tick
                  and r.noProgress==0 and r.retryAt-r.blockedAt==600
                  and r.retryClockTick==r.retryAt and r.retryClock>wallClock()
                """)),"the full named chest did not leave the genuine remainder and retry");
            h.assertTrue(WayfolkTests.stored(h,chosen,Items.RAW_IRON)==64 && WayfolkTests.stored(h,alternate,Items.RAW_IRON)==0
                && WayfolkTests.count(name,Items.RAW_IRON)==6,"the full chest changed the remaining, old or alternate stock");
            selected.setItem(1,ItemStack.EMPTY); // Free one real slot in the same fixture chest.
            reopened[0]=true;
        });
        h.succeedWhen(()->{
            h.assertTrue(reopened[0] && "true".equals(WayfolkTests.lua(name,"""
                local r=memory.get('requests')[1]
                return r.status=='done' and r.stored.raw_iron==4
                """)) && "true".equals(WayfolkTests.lua(name,retainsChosen)),"the original pending quantity is not yet delivered");
            for(int x=8; x<=11; x++) h.assertBlockPresent(Blocks.AIR,new BlockPos(x,1,8));
            h.assertTrue(WayfolkTests.stored(h,chosen,Items.RAW_IRON)==66 && WayfolkTests.stored(h,alternate,Items.RAW_IRON)==0
                && WayfolkTests.count(name,Items.RAW_IRON)==4 && ItemStack.matches(folk.getInventory().getItem(2),named)
                && folk.getInventory().getItem(0).getDamageValue()==4,"the named remainder, old stock or physical mining changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningDelivery").info(
                "PASS two-plus-two physical mined delivery across reload and full-chest retry at one named chest");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "mining_delivery_custody")
    public static void privateMiningPreservesChangedSlotAndStoresFreshOre(GameTestHelper h) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var ore = new BlockPos(10, 1, 5);
        var first = new BlockPos(5, 1, 5);
        var fallback = new BlockPos(2, 1, 9);
        h.setBlock(ore, Blocks.IRON_ORE);
        h.setBlock(first, Blocks.CHEST);
        h.setBlock(fallback, Blocks.CHEST);
        var policy = WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.mine_ore)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending
                pending=nil
                on_agent_action(key,'mine_ore',{name='',items={{item='raw_iron',count=1}}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            local transfer=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='mining_delivery' and not memory.get('fixture_swapped') then
                memory.set('fixture_slot',fromSlot)
                memory.set('fixture_target',{x=target.x,y=target.y,z=target.z})
                while not memory.get('fixture_swapped') do coroutine.yield() end
              end
              local moved,why=transfer(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='mining_delivery' and not memory.get('fixture_deposit') then
                memory.set('fixture_deposit',{moved=moved,why=why or ''})
              end
              return moved,why
            end
            """;
        var name = WayfolkTests.spawn(h, new BlockPos(8, 1, 5), policy);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        inventory.setItem(0, new ItemStack(Items.STONE_PICKAXE));
        var named = new ItemStack(Items.RAW_IRON, 2);
        named.setHoverName(Component.literal("Keep my raw iron"));
        inventory.setItem(1, named.copy());

        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "MineDepositCheck"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var entrance = h.absoluteVec(new Vec3(9.5, 1, 6.5));
        owner.teleportTo(h.getLevel(), entrance.x, entrance.y, entrance.z, 0, 0);
        String request = "Mine one raw iron here and put it in storage.";
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " " + request);
        });

        int[] changedSlot = {-1};
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (changedSlot[0] < 0) {
                var selected = WayfolkTests.lua(name, "memory.get('fixture_slot') or -1");
                if (selected.equals("error: no snapshot yet")) return;
                int slot = (int) Double.parseDouble(selected);
                if (slot < 0) return;
                var expected = h.absolutePos(first);
                h.assertTrue("true".equals(WayfolkTests.lua(name,
                    "local p=memory.get('fixture_target');return p.x==" + expected.getX() +
                    " and p.y==" + expected.getY() + " and p.z==" + expected.getZ())), "fixture selected the wrong chest");
                var fresh = inventory.getItem(slot);
                h.assertTrue(fresh.is(Items.RAW_IRON) && fresh.getCount() == 1 && !fresh.hasCustomHoverName(),
                    "expected the actual ordinary mined drop");
                h.assertBlockPresent(Blocks.AIR, ore);
                h.assertTrue(inventory.getItem(0).getDamageValue() > 0, "stone pickaxe did not wear");
                h.assertTrue(ItemStack.matches(inventory.getItem(1), named), "unexpected personal stock before swap");
                inventory.setItem(slot, inventory.getItem(1));
                inventory.setItem(1, fresh);
                changedSlot[0] = slot;
                WayfolkTests.lua(name, "memory.set('fixture_swapped',true)");
                return;
            }

            var firstChest = (Container) h.getBlockEntity(first);
            for (int i = 0; i < firstChest.getContainerSize(); i++) {
                h.assertTrue(!firstChest.getItem(i).hasCustomHoverName(), "stale mining slot deposited named ore");
            }
            var state = WayfolkTests.lua(name, "memory.get('requests')[1].status");
            if (state.equals("blocked")) h.fail("mining delivery blocked: " + WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            if (!state.equals("done")) return;
            if (generation[0] < 0) {
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
                return;
            }
            if (!WayfolkTests.reloaded(h, folk, generation[0])) return;
            h.assertTrue("true".equals(WayfolkTests.lua(name,
                "local d=memory.get('fixture_deposit');return d and d.moved==0 and d.why:find('the selected ordinary source changed',1,true)~=nil")),
                "the first real transfer did not refuse the changed ordinary source");
            h.assertTrue(ItemStack.matches(inventory.getItem(changedSlot[0]), named), "personal raw iron changed");
            h.assertTrue(WayfolkTests.stored(h, first, Items.RAW_IRON) == 0 &&
                WayfolkTests.stored(h, fallback, Items.RAW_IRON) == 1 &&
                WayfolkTests.count(name, Items.RAW_IRON) == 2, "fresh drop or personal stock was not conserved");
            h.assertTrue("true".equals(WayfolkTests.lua(name,
                "local rows=memory.get('requests');local r=rows[1];return #rows==1 and r.id==1 and r.item=='raw_iron'" +
                " and r.count==1 and r.minedBlocks==1 and r.yield.raw_iron==1 and r.stored.raw_iron==1" +
                " and #r.cells==1 and r.cells[1].block=='iron_ore' and r.cells[1].gained.raw_iron==1" +
                " and r.actor=='" + owner.getUUID() + "' and r.recipient=='" + owner.getUUID() + "'" +
                " and r.source.text=='" + request + "' and r.active==nil and memory.get('__transfer')==nil")),
                "private mining delivery and exact transfer receipt did not survive reload");
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningDelivery").info(
                "PASS refused changed named slot, conserved two named raw iron and stored one fresh raw iron after fallback and reload");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
