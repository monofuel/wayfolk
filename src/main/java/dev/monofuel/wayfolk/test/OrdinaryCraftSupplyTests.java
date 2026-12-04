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

/** Exercises a real craft and delivery from ordinary loaded stock. */
@GameTestHolder("wayfolk_ordinary_craft_supply")
@PrefixGameTestTemplate(false)
public class OrdinaryCraftSupplyTests {
    @GameTest(template = "empty64x16", timeoutTicks = 2800, batch = "ordinary_craft_supply")
    public static void craftFromDistantUnlabeledStockAndDeliverToNamedChest(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 1; x < 39; x++) for (int z = 2; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 3; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        var source = new BlockPos(34, 1, 7);
        var result = new BlockPos(9, 1, 8);
        var neighbor = new BlockPos(6, 1, 6);
        for (var pos : new BlockPos[]{source, result, neighbor}) h.setBlock(pos, Blocks.CHEST);
        NewOwnerWoodTests.label(h, result, "Tool Order");
        var supplies = (Container) h.getBlockEntity(source);
        var unrelated = (Container) h.getBlockEntity(neighbor);
        var protectedStock = new ItemStack(Items.IRON_INGOT, 5);
        protectedStock.setHoverName(Component.literal("Keep this iron"));
        var protectedTool = new ItemStack(Items.SHEARS);
        protectedTool.setHoverName(Component.literal("Keep these shears"));
        supplies.setItem(0, protectedStock.copy());
        supplies.setItem(1, new ItemStack(Items.IRON_INGOT, 7));
        unrelated.setItem(0, protectedTool.copy());
        var owner = NewOwnerWoodTests.player(h, "OrdinaryCraft", new BlockPos(3, 1, 10));
        var recipient = owner.getUUID().toString();
        String message = "Make two shears and put them in Tool Order.";
        var start = new BlockPos(3, 1, 7);
        var name = WayfolkTests.spawn(h, start, WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.craft_items)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'craft_items',{items={{item='shears',count=2}},name='Tool Order'})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var bot = Folks.get(name);
        h.assertTrue(bot.blockPosition().distSqr(h.absolutePos(source)) > 24 * 24,
            "the loaded supply must start outside the general block inspection radius");
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(supplies.getItem(0), protectedStock)
                && ItemStack.matches(unrelated.getItem(0), protectedTool), "unrelated or named stock changed");
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (state.equals("blocked")) h.fail("ordinary craft blocked: " + WayfolkTests.lua(name,
                "return memory.get('requests')[1].error") + "; ordinary iron left=" + supplies.getItem(1).getCount()
                + "; delivered=" + WayfolkTests.stored(h, result, Items.SHEARS));
            if (!state.equals("done")) return;
            h.assertTrue(supplies.getItem(1).is(Items.IRON_INGOT) && supplies.getItem(1).getCount() == 3
                && WayfolkTests.stored(h, result, Items.SHEARS) == 2
                && WayfolkTests.stored(h, source, Items.SHEARS) == 0
                && WayfolkTests.stored(h, neighbor, Items.SHEARS) == 1
                && WayfolkTests.count(name, Items.IRON_INGOT) == 0 && WayfolkTests.count(name, Items.SHEARS) == 0,
                "withdrawal, ingredients or finished items did not conserve at the selected chests");
            var target = h.absolutePos(result);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1];local o=r.outputs[1];local d=o.destination
                return r.recipient=='%s' and r.source.text=='%s' and o.item=='shears'
                  and o.count==2 and o.delivered==2 and d.x==%d and d.y==%d and d.z==%d
                  and #(memory.get('shared_storage') or {})==0 and #storage.chests('metals')==0
                  and memory.get('__transfer')==nil
                """.formatted(recipient, message, target.getX(), target.getY(), target.getZ()))),
                "exact private delivery receipt, conversation or storage setup changed");
            WayfolkTests.despawn(h, name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }
}
