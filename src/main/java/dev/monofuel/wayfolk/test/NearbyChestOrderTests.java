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
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Two independent storage placements from the same actor at nearby sites. */
@GameTestHolder("wayfolk_nearby_chest_orders")
@PrefixGameTestTemplate(false)
public final class NearbyChestOrderTests {
    @GameTest(template = "empty16", timeoutTicks = 3400)
    public static void aSecondNearbyChestOrderKeepsItsOwnSite(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        helper.assertTrue(server instanceof net.minecraft.gametest.framework.GameTestServer, "requires an isolated test world");
        var first = new BlockPos(6, 1, 8);
        var second = new BlockPos(7, 1, 8);
        var firstCell = first.north(2);
        var secondCell = second.south(2);
        var source = new BlockPos(4, 1, 5);
        var partialFloor = Blocks.SMOOTH_STONE_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.TOP);
        for (int x = 1; x <= 15; x++) for (int z = 1; z <= 14; z++) {
            helper.setBlock(x, 0, z, partialFloor);
            for (int y = 1; y <= 4; y++) helper.setBlock(x, y, z, Blocks.AIR);
            helper.setBlock(x, 5, z, Blocks.GLASS);
        }
        for (var cell : new BlockPos[]{first, second, firstCell, secondCell}) {
            helper.setBlock(cell.below(), Blocks.STONE);
        }
        helper.setBlock(source, Blocks.CHEST);
        var stock = (Container) helper.getBlockEntity(source);
        stock.setItem(0, new ItemStack(Items.CHEST, 4));
        var named = new ItemStack(Items.CHEST);
        named.setHoverName(Component.literal("Keep the sample chest"));
        stock.setItem(1, named.copy());
        var owner = NewOwnerWoodTests.player(helper, "NearbyChestOwner", new BlockPos(12, 1, 9));
        var actor = owner.getStringUUID();
        var botName = WayfolkTests.spawn(helper, new BlockPos(6, 1, 10),
            OrdinaryCraftSupplyTests.requestPolicy("place_chests", "{items={{item='chest',count=1}}}"));
        var bot = Folks.get(botName);
        var firstTarget = helper.absolutePos(first);
        var secondTarget = helper.absolutePos(second);
        boolean[] sent = {false};
        int[] generation = {-1};
        helper.runAfterDelay(3, () -> {
            helper.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + botName + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            send(owner, botName, firstTarget);
        });
        helper.onEachTick(() -> {
            var initial = WayfolkTests.lua(botName, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (!sent[0] && "working".equals(initial) && "true".equals(WayfolkTests.lua(botName,
                "local r=memory.get('requests')[1];return r.chestFetched==1 and r.chestConsumed==0"))) {
                helper.assertBlockPresent(Blocks.AIR, firstCell);
                helper.assertBlockPresent(Blocks.AIR, secondCell);
                sent[0] = true;
                send(owner, botName, secondTarget);
            }
            if ("blocked".equals(initial)) helper.fail("first chest order blocked: " + error(botName, 1));
            if (!"done".equals(initial)) return;
            helper.assertTrue(sent[0], "the second owner request was not sent while the first still worked");
            if (!"true".equals(WayfolkTests.lua(botName,
                "return memory.get('chat_sequence')==2 and #(memory.get('pending_chats') or {})==0"))) return;
            helper.assertTrue("2".equals(WayfolkTests.lua(botName, "return #memory.get('requests')")),
                "the first chest was placed, but the second accepted message was collapsed into the nearby first site");
            if (generation[0] < 0) {
                generation[0] = ReloadCoordinator.generation();
                helper.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "checkpoint reload did not start");
                return;
            }
            if (!WayfolkTests.reloaded(helper, bot, generation[0])) return;
            var later = WayfolkTests.lua(botName, "return memory.get('requests')[2].status");
            if ("blocked".equals(later)) helper.fail("second chest order blocked: " + error(botName, 2));
            if (!"done".equals(later)) return;
            assertSingle(helper, firstCell);
            assertSingle(helper, secondCell);
            helper.assertTrue(stock.getItem(0).getCount() == 2 && ItemStack.matches(stock.getItem(1), named)
                && WayfolkTests.count(botName, Items.CHEST) == 0, "the two placements changed the wrong stock");
            helper.assertTrue("true".equals(WayfolkTests.lua(botName, """
                local r=memory.get('requests')
                for i,job in ipairs(r) do
                  if job.id~=i or job.recipient~='%s' or job.actor~=job.recipient or job.count~=1
                    or job.chestFetched~=1 or job.chestConsumed~=1 or #job.chestPlan.cells~=1 then return false end
                end
                return r[1].target.x==%d and r[2].target.x==%d
                  and r[1].target.y==%d and r[2].target.y==%d
                  and r[1].target.z==%d and r[2].target.z==%d
                  and not memory.get('__transfer') and not next(memory.get('storage') or {})
                """.formatted(actor, firstTarget.getX(), secondTarget.getX(), firstTarget.getY(),
                secondTarget.getY(), firstTarget.getZ(), secondTarget.getZ()))), "request sites, owner or custody changed");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(helper, botName);
            helper.succeed();
        });
    }

    @GameTest(templateNamespace = "wayfolk_chest_approach", template = "empty16", timeoutTicks = 3600)
    public static void usesAnAccessibleChestSiteAfterCloserApproachesFail(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        helper.assertTrue(server instanceof net.minecraft.gametest.framework.GameTestServer, "requires an isolated test world");
        var anchor = new BlockPos(8, 1, 8);
        var destination = new BlockPos(12, 1, 8);
        var source = new BlockPos(10, 1, 11);
        var partialFloor = Blocks.SMOOTH_STONE_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.TOP);
        for (int x = 1; x <= 15; x++) for (int z = 1; z <= 14; z++) {
            helper.setBlock(x, 0, z, partialFloor);
            for (int y = 1; y <= 4; y++) helper.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = 3; x <= 7; x++) for (int z = 3; z <= 13; z++) {
            helper.setBlock(x, 0, z, Blocks.STONE);
            helper.setBlock(x, 4, z, Blocks.STONE);
            if (x == 3 || x == 7 || z == 3 || z == 13) {
                for (int y = 1; y <= 3; y++) helper.setBlock(x, y, z, Blocks.STONE);
            }
        }
        for (var cell : new BlockPos[]{anchor, destination, destination.south(2)}) {
            helper.setBlock(cell.below(), Blocks.STONE);
        }
        helper.setBlock(source, Blocks.CHEST);
        var stock = (Container) helper.getBlockEntity(source);
        stock.setItem(0, new ItemStack(Items.CHEST, 4));
        var named = new ItemStack(Items.CHEST);
        named.setHoverName(Component.literal("Keep this sample chest"));
        stock.setItem(1, named.copy());
        var owner = NewOwnerWoodTests.player(helper, "SiteChestOwner", new BlockPos(13, 1, 9));
        var target = helper.absolutePos(anchor);
        String botName = WayfolkTests.spawn(helper, new BlockPos(9, 1, 10),
            OrdinaryCraftSupplyTests.requestPolicy("place_chests", "{items={{item='chest',count=1}}}"));
        var bot = Folks.get(botName);
        int[] generation = {-1};
        helper.runAfterDelay(3, () -> {
            helper.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + botName + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            send(owner, botName, target);
        });
        helper.onEachTick(() -> {
            String status = WayfolkTests.lua(botName, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if ("blocked".equals(status)) {
                helper.assertBlockPresent(Blocks.AIR, destination);
                helper.fail("the reachable site was not used: " + error(botName, 1));
            }
            if (!"done".equals(status)) return;
            if (generation[0] < 0) {
                generation[0] = ReloadCoordinator.generation();
                helper.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "checkpoint reload did not start");
                return;
            }
            if (!WayfolkTests.reloaded(helper, bot, generation[0])) return;
            assertSingle(helper, destination);
            helper.assertTrue(stock.getItem(0).getCount() == 3 && ItemStack.matches(stock.getItem(1), named)
                && WayfolkTests.count(botName, Items.CHEST) == 0, "placement did not spend exactly one ordinary chest");
            for (int z = 5; z <= 11; z++) {
                helper.assertBlockPresent(Blocks.STONE, new BlockPos(7, 1, z));
                helper.assertBlockPresent(Blocks.AIR, new BlockPos(6, 1, z));
            }
            helper.assertTrue("true".equals(WayfolkTests.lua(botName, """
                local r=memory.get('requests')[1]
                return r.id==1 and r.recipient=='%s' and r.actor==r.recipient and r.count==1
                  and r.target.x==%d and r.target.y==%d and r.target.z==%d
                  and r.chestFetched==1 and r.chestConsumed==1 and not memory.get('__transfer')
                """.formatted(owner.getStringUUID(), target.getX(), target.getY(), target.getZ()))),
                "request site, recipient or custody changed");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(helper, botName);
            helper.succeed();
        });
    }

    private static void send(net.minecraft.server.level.ServerPlayer owner, String bot, BlockPos target) {
        String message = "Please place one chest near coordinates %d %d %d.".formatted(
            target.getX(), target.getY(), target.getZ());
        ReloadCoordinator.privateChat(bot, owner.getId(), owner.getGameProfile().getName(), message, owner.getStringUUID());
    }

    private static String error(String bot, int index) {
        return WayfolkTests.lua(bot, "return memory.get('requests')[" + index + "].error");
    }

    private static void assertSingle(GameTestHelper helper, BlockPos pos) {
        helper.assertBlockPresent(Blocks.CHEST, pos);
        var inventory = ChestBlock.getContainer((ChestBlock) Blocks.CHEST, helper.getBlockState(pos),
            helper.getLevel(), helper.absolutePos(pos), false);
        helper.assertTrue(inventory != null && inventory.getContainerSize() == 27,
            "the requested single chest does not open at " + pos);
    }
}
