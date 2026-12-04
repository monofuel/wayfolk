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
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_bench_replant_supply")
@PrefixGameTestTemplate(false)
public final class BenchReplantSupplyTests {
    @GameTest(template = "empty64x16", timeoutTicks = 4000)
    public static void benchUsesOnlyOrdinaryReplantStockFromADistantChest(GameTestHelper h) {
        var level = h.getLevel();
        var server = level.getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        level.getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        level.getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 1; x < 42; x++) for (int z = 2; z < 13; z++) {
            h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
            for (int y = 1; y <= 5; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        var root = new BlockPos(9, 1, 8);
        for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
        for (int dx = -1; dx <= 1; dx++) for (int dz = -1; dz <= 1; dz++) {
            h.setBlock(root.offset(dx, 4, dz),
                Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true));
        }
        var source = new BlockPos(35, 1, 6);
        var destination = new BlockPos(10, 1, 5);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(destination, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Bench Order");
        var supplies = (Container) h.getBlockEntity(source);
        var named = new ItemStack(Items.OAK_SAPLING, 2);
        named.setHoverName(Component.literal("Keep these saplings"));
        supplies.setItem(0, named.copy());
        supplies.setItem(1, new ItemStack(Items.OAK_SAPLING, 3));
        var owner = NewOwnerWoodTests.player(h, "BenchSupply", new BlockPos(3, 1, 10));
        var recipient = owner.getUUID().toString();
        var start = new BlockPos(3, 1, 6);
        String message = "Craft one crafting table and put it in Bench Order.";
        var name = WayfolkTests.spawn(h, start, OrdinaryCraftSupplyTests.requestPolicy("craft_items",
            "{items={{item='crafting_table',count=1}},name='Bench Order'}"));
        var actor = Folks.get(name);
        h.assertTrue(actor.blockPosition().distSqr(h.absolutePos(source)) > 24 * 24,
            "the only ordinary replant stock must be beyond local inspection range");
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(supplies.getItem(0), named), "named replant stock changed");
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (state.equals("blocked")) h.fail("bench blocked: " + WayfolkTests.lua(name, """
                local r=memory.get('requests')[1];local o=r.outputs[1]
                return tostring(r.error).."; "..tostring(o.preparationBlocker)
                """) + "; ordinary saplings left=" + supplies.getItem(1).getCount()
                + "; delivered=" + WayfolkTests.stored(h, destination, Items.CRAFTING_TABLE));
            if (!state.equals("done")) return;
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            for (int y = 1; y < 4; y++) h.assertBlockPresent(Blocks.AIR, root.above(y));
            h.assertTrue(supplies.getItem(1).is(Items.OAK_SAPLING) && supplies.getItem(1).getCount() == 2,
                "one ordinary sapling must fund the actual replant");
            h.assertTrue(WayfolkTests.stored(h, destination, Items.CRAFTING_TABLE) == 1
                && WayfolkTests.count(name, Items.CRAFTING_TABLE) == 0
                && WayfolkTests.count(name, Items.OAK_LOG) == 3,
                "exact table delivery and remaining timber did not conserve");
            var point = h.absolutePos(destination);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1];local o=r.outputs[1];local d=o.destination
                return r.recipient=='%s' and r.source.text=='%s' and o.delivered==1
                  and d.x==%d and d.y==%d and d.z==%d and not memory.get('__transfer')
                  and #(memory.get('shared_storage') or {})==0
                """.formatted(recipient, message, point.getX(), point.getY(), point.getZ()))),
                "original private goal or physical custody receipt changed");
            WayfolkTests.despawn(h, name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }
}
