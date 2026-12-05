package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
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

@GameTestHolder("wayfolk_field_craft_stone")
@PrefixGameTestTemplate(false)
public final class FieldCraftStoneTests {
    @GameTest(template = "empty16", timeoutTicks = 4600)
    public static void craftsTheRequestedLeverFromExposedStoneWithoutAHouse(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        WayfolkTests.floor(h);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.DIRT);
        var exposed = new BlockPos(9, 1, 6);
        var destination = new BlockPos(3, 1, 4);
        var unrelated = new BlockPos(3, 1, 8);
        h.setBlock(exposed, Blocks.STONE);
        h.setBlock(destination, Blocks.CHEST);
        h.setBlock(unrelated, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Field Order");
        var owner = NewOwnerWoodTests.player(h, "FieldStone", new BlockPos(5, 1, 10));
        var recipient = owner.getUUID().toString();
        String message = "Make one lever and put it in Field Order.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 6),
            OrdinaryCraftSupplyTests.requestPolicy("craft_items", "{items={{item='lever',count=1}},name='Field Order'}"));
        var bot = Folks.get(name);
        var named = new ItemStack(Items.COBBLESTONE, 2);
        named.setHoverName(Component.literal("Keep these field stones"));
        bot.getInventory().setItem(0, new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().setItem(1, new ItemStack(Items.STICK, 2));
        bot.getInventory().setItem(10, named.copy());
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            WayfolkTests.lua(name, """
                memory.set('request_sequence',34)
                local other={id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,
                  retryClock=wallClock()+2400,retryClockTick=tick+48000,actor='22222222-2222-2222-2222-222222222222',
                  recipient='22222222-2222-2222-2222-222222222222',source={key='intent:other'},
                  outputs={{item='stone_hoe',count=1,delivered=0,ingredientReserve={stick=1}}}}
                memory.set('requests',{other});memory.set('fixture_other_clock',other.retryClock)
                """);
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });

        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(bot.getInventory().getItem(10), named), "named cobblestone changed");
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (state.equals("blocked")) h.fail("normal lever request blocked: " + WayfolkTests.lua(name,
                "return memory.get('requests')[2].error") + "; stone standing=" + h.getBlockState(exposed).is(Blocks.STONE)
                + "; delivered=" + WayfolkTests.stored(h, destination, Items.LEVER));
            if (generation[0] < 0 && h.getBlockState(exposed).isAir()) {
                generation[0] = ReloadCoordinator.generation();
                server.saveEverything(true, false, true);
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload after the physical cut failed");
                return;
            }
            if (!state.equals("done") || !WayfolkTests.reloaded(h, bot, generation[0])) return;
            h.assertTrue(generation[0] >= 0 && h.getBlockState(exposed).isAir()
                && h.getBlockState(exposed.below()).is(Blocks.DIRT) && bot.getInventory().getItem(0).getDamageValue() == 1,
                "the requested lever should cost exactly one actual stone cut with the soil intact");
            h.assertTrue(WayfolkTests.stored(h, destination, Items.LEVER) == 1
                && WayfolkTests.stored(h, unrelated, Items.LEVER) == 0 && WayfolkTests.count(name, Items.LEVER) == 0
                && WayfolkTests.count(name, Items.COBBLESTONE) == 2 && WayfolkTests.count(name, Items.STICK) == 1,
                "the original output or inventory custody changed");
            var pos = h.absolutePos(destination);
            var receipt = """
                local q=memory.get('requests');local r=q[2];local o=r.outputs[1];local dest=o.destination
                return not memory.get('house') and r.id==35 and r.recipient=='%s' and r.source.text=='%s'
                  and o.item=='lever' and o.count==1 and o.delivered==1 and dest.x==%d and dest.y==%d and dest.z==%d
                  and q[1].id==34 and q[1].retryClock==memory.get('fixture_other_clock')
                  and q[1].outputs[1].ingredientReserve.stick==1 and not memory.get('__transfer')
                """.formatted(recipient, message, pos.getX(), pos.getY(), pos.getZ());
            h.assertTrue("true".equals(WayfolkTests.lua(name, receipt)), "original request or other reserve was lost");
            var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var output = signals.getAsJsonArray("requests").get(1).getAsJsonObject().getAsJsonArray("outputs").get(0).getAsJsonObject();
            var quarry = output.getAsJsonObject("recipeQuarry");
            var step = quarry.getAsJsonObject("step");
            h.assertTrue(quarry.get("returned").getAsBoolean() && step.get("item").getAsString().equals("cobblestone")
                && step.get("count").getAsInt() == 1 && step.get("harvested").getAsInt() == 1,
                "the typed observation lost the original quarry and its return receipt");
            WayfolkTests.despawn(h, name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }
}
