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
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_full_pack_craft")
@PrefixGameTestTemplate(false)
public final class FullPackCraftTests {
    @GameTest(template = "empty16", timeoutTicks = 2400)
    public static void consumedIngredientMakesRoomInAFullPack(GameTestHelper h) {
        craft(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 2400, batch = "full_pack_without_room")
    public static void genuinelyFullPackRetainsEveryStack(GameTestHelper h) {
        craft(h, true);
    }

    private static void craft(GameTestHelper h, boolean retainsIron) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        WayfolkTests.floor(h);
        var destination = new BlockPos(8, 1, 7);
        var other = new BlockPos(7, 1, 9);
        h.setBlock(destination, Blocks.CHEST);
        h.setBlock(other, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Tool Order");
        var owner = NewOwnerWoodTests.player(h, retainsIron ? "PackTight" : "PackOwner", new BlockPos(5, 1, 10));
        var recipient = owner.getUUID().toString();
        String message = "Make a pair of shears and put them in Tool Order.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7),
            OrdinaryCraftSupplyTests.requestPolicy("craft_items", "{items={{item='shears',count=1}},name='Tool Order'}"));
        var bot = Folks.get(name);
        int iron = retainsIron ? 3 : 2;
        bot.getInventory().setItem(0, new ItemStack(Items.IRON_INGOT, iron));
        for (int slot = 1; slot < 36; slot++) {
            var personal = new ItemStack(Items.COBBLESTONE, 2);
            personal.setHoverName(Component.literal("Keep pack slot " + slot));
            bot.getInventory().setItem(slot, personal);
        }
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            if (retainsIron) WayfolkTests.lua(name, """
                memory.set('request_sequence',34)
                local other={id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,
                  retryClock=wallClock()+2400,retryClockTick=tick+48000,actor='22222222-2222-2222-2222-222222222222',
                  recipient='22222222-2222-2222-2222-222222222222',source={key='intent:other'},
                  outputs={{item='bucket',count=1,delivered=0,ingredientReserve={iron_ingot=1}}}}
                memory.set('requests',{other});memory.set('fixture_other_clock',other.retryClock)
                """);
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });

        int order = retainsIron ? 2 : 1;
        int[] generation = {-1};
        h.onEachTick(() -> {
            for (int slot = 1; slot < 36; slot++) {
                var stack = bot.getInventory().getItem(slot);
                h.assertTrue(stack.is(Items.COBBLESTONE) && stack.getCount() == 2
                    && stack.getHoverName().getString().equals("Keep pack slot " + slot),
                    "the craft touched an unrelated named stack");
            }
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[" + order + "];return r and r.status");
            if (!retainsIron && state.equals("blocked")) h.fail("craft did not use its freed ingredient slot: "
                + WayfolkTests.lua(name, "return memory.get('requests')[1].error"));
            if (retainsIron && state.equals("blocked")) {
                h.assertTrue(WayfolkTests.lua(name,"return memory.get('requests')[2].error").equals("no inventory space for the crafted items"),
                    "the blocked request did not report Minecraft's actual craft capacity result");
                h.assertTrue(WayfolkTests.count(name, Items.IRON_INGOT) == iron && WayfolkTests.count(name, Items.SHEARS) == 0
                    && WayfolkTests.stored(h, destination, Items.SHEARS) == 0, "a failed craft used ingredients or produced output");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local q=memory.get('requests');return q[2].id==35 and q[2].outputs[1].delivered==0
                      and q[1].id==34 and q[1].retryClock==memory.get('fixture_other_clock')
                      and q[1].outputs[1].ingredientReserve.iron_ingot==1
                    """)), "the capacity failure changed request custody");
            } else {
                if (retainsIron || !state.equals("done")) return;
                h.assertTrue(WayfolkTests.stored(h, destination, Items.SHEARS) == 1 && WayfolkTests.stored(h, other, Items.SHEARS) == 0
                    && bot.getInventory().getItem(0).isEmpty(), "the output did not leave its one freed slot for the requested chest");
                var pos = h.absolutePos(destination);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[1];local o=r.outputs[1];local dest=o.destination
                    return r.recipient=='%s' and r.source.text=='%s' and o.item=='shears' and o.count==1 and o.delivered==1
                      and dest.x==%d and dest.y==%d and dest.z==%d and not memory.get('__transfer')
                    """.formatted(recipient, message, pos.getX(), pos.getY(), pos.getZ()))), "the original craft receipt changed");
            }
            if (generation[0] < 0) {
                generation[0] = ReloadCoordinator.generation();
                server.saveEverything(true, false, true);
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            } else if (WayfolkTests.reloaded(h, bot, generation[0])) {
                WayfolkTests.despawn(h, name);
                server.getPlayerList().remove(owner);
                h.succeed();
            }
        });
    }
}
