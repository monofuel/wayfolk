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
