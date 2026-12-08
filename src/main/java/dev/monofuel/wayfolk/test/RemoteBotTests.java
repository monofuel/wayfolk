package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.sun.net.httpserver.HttpServer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.RemoteBots;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_remote")
@PrefixGameTestTemplate(false)
public class RemoteBotTests {
    private static final String BOT = "RemoteForester";
    private static final String GOAL = "Gather eight spruce logs and put them in the Timber Drop chest";

    @GameTest(template="empty16", timeoutTicks=4500, batch="remote")
    public static void remoteControllerDeliversEightSpruceLogsAcrossReconnect(GameTestHelper helper) throws Exception {
        remoteWoodDelivery(helper, false);
    }

    @GameTest(templateNamespace = "wayfolk_remote_wood_owner", template = "empty16", timeoutTicks = 4500)
    public static void remoteWoodKeepsTheOriginalPrivateRequester(GameTestHelper helper) throws Exception {
        remoteWoodDelivery(helper, true);
    }

    private static void remoteWoodDelivery(GameTestHelper helper, boolean addressed) throws Exception {
        WayfolkTests.floor(helper);
        extendDryArena(helper);
        var server = helper.getLevel().getServer();
        var wood = new BlockPos(3, 1, 7);
        var other = new BlockPos(3, 1, 5);
        var tools = new BlockPos(5, 1, 7);
        helper.setBlock(wood, Blocks.CHEST);
        helper.setBlock(other, Blocks.CHEST);
        helper.setBlock(tools, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, wood, "Timber Drop");
        NewOwnerWoodTests.label(helper, other, "Wood");
        NewOwnerWoodTests.label(helper, tools, "Tools");
        var woodChest = (Container) helper.getBlockEntity(wood);
        woodChest.setItem(1, new ItemStack(Items.SPRUCE_LOG, 3));
        ((Container) helper.getBlockEntity(other)).setItem(0, new ItemStack(Items.SPRUCE_LOG, 2));
        ((Container) helper.getBlockEntity(tools)).setItem(0, new ItemStack(Items.IRON_AXE));
        spruce(helper, 12, 3);
        spruce(helper, 12, 11);
        helper.setBlock(8, 0, 3, Blocks.DIRT);
        for (int y=1; y<=4; y++) helper.setBlock(8, y, 3, Blocks.OAK_LOG);
        Path root = server.getWorldPath(LevelResource.ROOT);
        Files.createDirectories(root);
        Path configuration = root.resolve("wayfolk-remote.json");
        String token = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
        Files.writeString(configuration, "{\"port\":" + port + ",\"bots\":{\"" + BOT + "\":\"" + token + "\"}}");
        RemoteBots.start(server);
        var folk = Folks.get(BOT);
        helper.assertTrue(folk != null, "dedicated remote bot was not spawned");
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(4, 1, 4)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 0, 0);
        folk.getInventory().setItem(0, new ItemStack(Items.IRON_AXE));
        folk.getInventory().setItem(1, new ItemStack(Items.SPRUCE_SAPLING, 6));
        folk.getInventory().setItem(4, new ItemStack(Items.SPRUCE_LOG, 5));
        var named = new ItemStack(Items.SPRUCE_LOG, 2);
        named.setHoverName(Component.literal("Keep these logs"));
        folk.getInventory().setItem(5, named.copy());
        var firstLeg = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(31, 1, 9)));
        var secondLeg = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(9, 1, 9)));
        helper.assertTrue(start.distanceTo(firstLeg) > 24, "the first walk must cross the former cutoff");
        var owner = addressed ? RemoteInboxTests.human(server, "TimberRequester", new RemoteInboxTests.Witness()) : null;
        if (owner != null) {
            owner.setPos(start.x, start.y, start.z - 2);
            helper.runAfterDelay(6, () -> ReloadCoordinator.privateChat(BOT, owner.getId(),
                owner.getGameProfile().getName(), GOAL, owner.getUUID().toString()));
        }
        var result = CompletableFuture.supplyAsync(() -> {
            try {
                if (addressed) return boundJob(BOT, GOAL, "00000000000000000000000000000026", port, token,
                    "local result = gather_wood('spruce', 8, 'Timber Drop'); return result.ok, result.reason");
                return checkWire(root, port, token, firstLeg, secondLeg);
            }
            catch (Exception e) { throw new IllegalStateException(e); }
        });
        boolean[] sawRequest = {false};
        boolean[] boundRequester = {false};
        helper.onEachTick(() -> {
            if (owner != null && !boundRequester[0]) {
                var binding = WayfolkTests.lua(BOT, """
                    local r=(memory.get('requests') or {})[1]
                    if not r or r.kind~='wood' then return 'waiting' end
                    return r.actor=='%s' and r.recipient=='%s' and r.sender=='TimberRequester'
                      and r.exactWood.item=='spruce_log' and r.exactWood.count==8 and r.destination=='Timber Drop'
                      and r.source and r.source.text=='%s'
                    """.formatted(owner.getStringUUID(), owner.getStringUUID(), GOAL));
                sawRequest[0] |= !binding.equals("waiting");
                boundRequester[0] = binding.equals("true");
            }
            if (!result.isDone()) {
                try { Thread.sleep(15); }
                catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new IllegalStateException(e); }
                return;
            }
            try {
                var reply = result.join();
                helper.assertTrue("done".equals(reply.get("state").getAsString()), reply.toString());
                var transfer = reply.getAsJsonArray("results").get(0).getAsJsonObject();
                int timberCount = WayfolkTests.stored(helper, wood, Items.SPRUCE_LOG);
                int otherCount = WayfolkTests.stored(helper, other, Items.SPRUCE_LOG);
                helper.assertTrue(transfer.get("count").getAsInt() == 8 && "spruce_log".equals(transfer.get("item").getAsString())
                    && "Timber Drop".equals(transfer.get("destination").getAsString()),
                    "delivery disagrees with the goal: " + transfer + "; Timber Drop=" + timberCount + ", Wood=" + otherCount);
                helper.assertTrue(timberCount == 11, "Timber Drop must contain its original 3 plus exactly 8");
                helper.assertTrue(otherCount == 2, "the adjacent Wood chest changed");
                helper.assertTrue(WayfolkTests.count(BOT, Items.SPRUCE_LOG) == 7
                    && folk.getInventory().items.stream().anyMatch(item -> item.is(Items.SPRUCE_LOG)
                    && item.hasCustomHoverName() && item.getCount() == 2), "pre-existing carried stock changed");
                for (int z : new int[]{3, 11}) {
                    helper.assertTrue(helper.getBlockState(new BlockPos(12, 1, z)).is(Blocks.SPRUCE_SAPLING), "not replanted");
                    for (int y=2; y<=4; y++) helper.assertTrue(helper.getBlockState(new BlockPos(12, y, z)).isAir(), "left part of a trunk");
                }
                helper.assertTrue(helper.getBlockState(new BlockPos(8, 1, 3)).is(Blocks.OAK_LOG), "wrong species harvested");
                if (owner != null) helper.assertTrue(sawRequest[0] && boundRequester[0],
                    "the physically delivered remote wood request did not preserve its addressed requester");
                helper.succeed();
            } finally {
                if (owner != null) server.getPlayerList().remove(owner);
                RemoteBots.stop();
                Folks.despawn(server, BOT);
            }
        });
    }

    @GameTest(templateNamespace = "wayfolk_remote_mine_site", template = "empty16",
        timeoutTicks = 3000, batch = "remote_mine_site")
    public static void boundMiningUsesTheRequestedSite(GameTestHelper helper) throws Exception {
        mineAtRequestedSite(helper, false);
    }

    @GameTest(templateNamespace = "wayfolk_remote_mine_crowded", template = "empty16",
        timeoutTicks = 3000, batch = "remote_mine_crowded")
    public static void boundMiningSeparatesOldOreAndFreshLootAmongClutter(GameTestHelper helper) throws Exception {
        mineAtRequestedSite(helper, true);
    }

    private static void mineAtRequestedSite(GameTestHelper helper, boolean crowded) throws Exception {
        WayfolkTests.floor(helper);
        extendDryArena(helper);
        var server = helper.getLevel().getServer();
        var nearerOre = new BlockPos(7, 1, 9);
        var requestedOre = new BlockPos(28, 1, 9);
        var storage = new BlockPos(4, 1, 6);
        var otherStorage = new BlockPos(4, 1, 8);
        helper.setBlock(nearerOre, Blocks.IRON_ORE);
        helper.setBlock(requestedOre, Blocks.IRON_ORE);
        helper.setBlock(storage, Blocks.CHEST);
        helper.setBlock(otherStorage, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, storage, "Blue Crate");
        var chest = (Container) helper.getBlockEntity(storage);
        chest.setItem(0, new ItemStack(Items.RAW_IRON, 4));
        String miner = crowded ? "CrowdedSiteMiner" : "RemoteSiteMiner";
        Path root = server.getWorldPath(LevelResource.ROOT);
        Files.createDirectories(root);
        String token = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            port = socket.getLocalPort();
        }
        Files.writeString(root.resolve("wayfolk-remote.json"),
            "{\"port\":" + port + ",\"bots\":{\"" + miner + "\":\"" + token + "\"}}");
        RemoteBots.start(server);
        var folk = Folks.get(miner);
        helper.assertTrue(folk != null, "remote miner did not spawn");
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(4, 1, 9)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 0, 0);
        folk.getInventory().setItem(0, new ItemStack(Items.IRON_PICKAXE));
        folk.getInventory().setItem(4, new ItemStack(Items.RAW_IRON, 3));
        var named = new ItemStack(Items.RAW_IRON, 2);
        named.setHoverName(Component.literal("Original raw iron"));
        folk.getInventory().setItem(5, named);
        var witness = new RemoteInboxTests.Witness();
        var player = RemoteInboxTests.human(server, crowded ? "ClutterMiner" : "SiteMiner", witness);
        player.setPos(start.x, start.y, start.z - 2);
        var position = helper.absolutePos(requestedOre);
        var oldAt = Vec3.atBottomCenterOf(helper.absolutePos(requestedOre.south(3)));
        var oldOre = new ItemEntity(helper.getLevel(), oldAt.x, oldAt.y, oldAt.z, new ItemStack(Items.RAW_IRON, 2));
        oldOre.setDeltaMovement(Vec3.ZERO);
        helper.getLevel().addFreshEntity(oldOre);
        var litter = crowded ? MiningApproachTests.putPickupClutter(helper, 27.5, 7.5)
            : java.util.List.<ItemEntity>of();
        String goal = "Mine one raw iron at %d %d %d and store it in the chest labeled Blue Crate."
            .formatted(position.getX(), position.getY(), position.getZ());
        String jobId = crowded ? "00000000000000000000000000000018" : "00000000000000000000000000000017";
        helper.runAfterDelay(6, () -> ReloadCoordinator.privateChat(miner, player.getId(),
            player.getGameProfile().getName(), goal, player.getUUID().toString()));
        var result = CompletableFuture.supplyAsync(() -> {
            try {
                return mineAtBoundSite(miner, goal, jobId, port, token);
            } catch (Exception e) {
                throw new IllegalStateException(e);
            }
        });
        boolean[] sawPriorPickup = {false};
        helper.onEachTick(() -> {
            if (!sawPriorPickup[0] && !oldOre.isAlive() && helper.getLevel().getBlockState(position).is(Blocks.IRON_ORE)) {
                sawPriorPickup[0] = WayfolkTests.count(miner, Items.RAW_IRON) == 7;
            }
            if (!result.isDone()) {
                try {
                    Thread.sleep(12);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    throw new IllegalStateException(e);
                }
                return;
            }
            try {
                var reply = result.join();
                helper.assertTrue("done".equals(reply.get("state").getAsString()), reply.toString());
                var mined = reply.getAsJsonArray("results").get(0).getAsJsonObject();
                helper.assertTrue("mine".equals(mined.get("skill").getAsString())
                    && "raw_iron".equals(mined.get("item").getAsString()) && mined.get("count").getAsInt() == 1
                    && "Blue Crate".equals(mined.get("destination").getAsString()), "wrong original mining receipt: " + mined);
                helper.assertBlockPresent(Blocks.AIR, requestedOre);
                helper.assertBlockPresent(Blocks.IRON_ORE, nearerOre);
                helper.assertTrue(chest.countItem(Items.RAW_IRON) == 5
                    && WayfolkTests.stored(helper, otherStorage, Items.RAW_IRON) == 0,
                    "the source cut did not deliver one new raw iron to the exact labeled chest");
                helper.assertTrue("true".equals(WayfolkTests.lua(miner, "return not next(memory.get('storage') or {})")),
                    "the request created a storage registry");
                int carried = WayfolkTests.count(miner, Items.RAW_IRON);
                int wear = folk.getInventory().getItem(0).getDamageValue();
                boolean namedIntact = ItemStack.matches(folk.getInventory().getItem(5), named);
                helper.assertTrue(sawPriorPickup[0] && !oldOre.isAlive()
                    && carried == 7 && namedIntact && wear == 1,
                    "wrong mining custody: sawPriorPickup=" + sawPriorPickup[0] + ", oldDropAlive="
                        + oldOre.isAlive() + ", carried=" + carried + ", namedIntact=" + namedIntact + ", toolWear=" + wear);
                helper.assertTrue(litter.stream().allMatch(ItemEntity::isAlive)
                    && WayfolkTests.count(miner, Items.STICK) == 0, "mining moved unrelated items");
                helper.succeed();
            } finally {
                server.getPlayerList().remove(player);
                RemoteBots.stop();
                Folks.despawn(server, miner);
            }
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 3500, batch = "remote_structure")
    public static void submittedLuaBuildsTheWholePyramidUsingLoadedStock(GameTestHelper helper) throws Exception {
        WayfolkTests.floor(helper);
        var server = helper.getLevel().getServer();
        var source = new BlockPos(3, 1, 5);
        helper.setBlock(source, Blocks.CHEST);
        var supplies = (Container) helper.getBlockEntity(source);
        supplies.setItem(0, new ItemStack(Items.COBBLESTONE, 35));
        var named = new ItemStack(Items.COBBLESTONE, 2);
        named.setHoverName(Component.literal("Keep these stones"));
        supplies.setItem(1, named.copy());
        supplies.setItem(2, new ItemStack(Items.OAK_LOG));
        var namedLogs = new ItemStack(Items.OAK_LOG, 2);
        namedLogs.setHoverName(Component.literal("Keep these logs"));
        supplies.setItem(3, namedLogs.copy());
        var benchOrder = new BlockPos(4, 1, 10);
        helper.setBlock(benchOrder, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, benchOrder, "Bench Order");

        String builder = "RemoteBuilder";
        String token = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            port = socket.getLocalPort();
        }
        Path root = server.getWorldPath(LevelResource.ROOT);
        Files.createDirectories(root);
        var botTokens = new JsonObject();
        botTokens.addProperty(builder, token);
        var configuration = new JsonObject();
        configuration.addProperty("port", port);
        configuration.add("bots", botTokens);
        Files.writeString(root.resolve("wayfolk-remote.json"), configuration.toString());
        RemoteBots.start(server);
        var folk = Folks.get(builder);
        helper.assertTrue(folk != null, "remote builder did not spawn");
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(4, 1, 8)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 0, 0);
        folk.getInventory().setItem(0, new ItemStack(Items.COBBLESTONE, 3));
        var at = helper.absolutePos(new BlockPos(7, 1, 8));
        var result = CompletableFuture.supplyAsync(() -> {
            try {
                var controller = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
                var job = URI.create("http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port
                    + "/v1/bots/" + builder + "/jobs/00000000000000000000000000000018");
                String program = """
                    local built = build_structure('pyramid', 5, 3, 5, 'cobblestone', %d, %d, %d)
                    if not built.ok then return false, built.reason end
                    local crafted = craft('crafting_table', 1, 'Bench Order')
                    return crafted.ok, crafted.reason
                    """.formatted(at.getX(), at.getY(), at.getZ());
                var admitted = request(controller, job, "PUT", token, program);
                require(admitted.statusCode() == 202, "remote building task was not admitted: " + admitted.body());
                var completed = terminal(controller, job, token);
                var reconnect = request(controller, job, "PUT", token, program);
                require(reconnect.statusCode() == 200 && completed.equals(JsonParser.parseString(reconnect.body())),
                    "reconnect changed the original structure receipt");
                return completed;
            } catch (Exception e) {
                throw new IllegalStateException(e);
            }
        });
        helper.onEachTick(() -> {
            if (!result.isDone()) {
                try {
                    Thread.sleep(12);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    throw new IllegalStateException(e);
                }
                return;
            }
            try {
                var reply = result.join();
                helper.assertTrue("done".equals(reply.get("state").getAsString()), reply.toString());
                var built = reply.getAsJsonArray("results").get(0).getAsJsonObject();
                helper.assertTrue(built.get("ok").getAsBoolean() && built.get("placed").getAsInt() == 35
                    && built.get("needed").getAsInt() == 35, "the remote receipt disagrees with the original geometry");
                for (int layer = 0; layer < 3; layer++) {
                    for (int x = 8; x <= 14; x++) {
                        for (int z = 5; z <= 11; z++) {
                            boolean expected = x >= 9 + layer && x <= 13 - layer && z >= 6 + layer && z <= 10 - layer;
                            helper.assertBlockPresent(expected ? Blocks.COBBLESTONE : Blocks.AIR, new BlockPos(x, 1 + layer, z));
                        }
                    }
                }
                helper.assertTrue(supplies.getItem(0).isEmpty() && ItemStack.matches(supplies.getItem(1), named)
                    && WayfolkTests.count(builder, Items.COBBLESTONE) == 3,
                    "building used custom or prior carried stock instead of exactly 35 loaded materials");
                var crafted = reply.getAsJsonArray("results").get(1).getAsJsonObject();
                helper.assertTrue(crafted.get("ok").getAsBoolean()
                    && crafted.get("item").getAsString().equals("crafting_table")
                    && crafted.get("count").getAsInt() == 1
                    && crafted.get("destination").getAsString().equals("Bench Order"),
                    "remote craft lost the requested item, count or destination");
                helper.assertTrue(WayfolkTests.stored(helper, benchOrder, Items.CRAFTING_TABLE) == 1
                    && WayfolkTests.count(builder, Items.CRAFTING_TABLE) == 0
                    && supplies.getItem(2).isEmpty() && ItemStack.matches(supplies.getItem(3), namedLogs),
                    "remote craft did not deliver the bench from exactly one ordinary log");
                helper.succeed();
            } finally {
                RemoteBots.stop();
                Folks.despawn(server, builder);
            }
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2400, batch = "remote_field_station")
    public static void remoteIronPickConfirmsItsOwnFieldTable(GameTestHelper helper) throws Exception {
        var server = helper.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        WayfolkTests.floor(helper);
        var destination = new BlockPos(5, 1, 10);
        helper.setBlock(destination, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, destination, "Tool Order");

        String bot = "RemoteFieldSmith";
        String token = UUID.randomUUID().toString();
        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            port = socket.getLocalPort();
        }
        var root = server.getWorldPath(LevelResource.ROOT);
        Files.createDirectories(root);
        var configuration = new JsonObject();
        var bots = new JsonObject();
        bots.addProperty(bot, token);
        configuration.addProperty("port", port);
        configuration.add("bots", bots);
        Files.writeString(root.resolve("wayfolk-remote.json"), configuration.toString());
        RemoteBots.start(server);
        var folk = Folks.get(bot);
        helper.assertTrue(folk != null, "remote field crafter did not spawn");
        var origin = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(6, 1, 7)));
        folk.teleportTo(helper.getLevel(), origin.x, origin.y, origin.z, 0, 0);
        var inventory = folk.getInventory();
        inventory.setItem(0, new ItemStack(Items.CRAFTING_TABLE));
        inventory.setItem(1, new ItemStack(Items.IRON_INGOT, 3));
        inventory.setItem(2, new ItemStack(Items.STICK, 2));
        var named = new ItemStack(Items.CRAFTING_TABLE);
        named.setHoverName(Component.literal("Keep this table"));
        inventory.setItem(3, named.copy());
        var endpoint = URI.create("http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port
            + "/v1/bots/" + bot + "/jobs/00000000000000000000000000000019");
        String program = "local result = craft('iron_pickaxe', 1, 'Tool Order'); return result.ok, result.reason";
        var outcome = CompletableFuture.supplyAsync(() -> {
            try {
                var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
                var admitted = request(client, endpoint, "PUT", token, program);
                require(admitted.statusCode() == 202, "remote field craft was not admitted: " + admitted.body());
                var result = terminal(client, endpoint, token);
                var retry = request(client, endpoint, "PUT", token, program);
                require(retry.statusCode() == 200 && result.equals(JsonParser.parseString(retry.body())),
                    "reconnect changed the confirmed field craft");
                return result;
            } catch (Exception error) {
                throw new IllegalStateException(error);
            }
        });
        helper.onEachTick(() -> {
            if (!outcome.isDone()) {
                try {
                    Thread.sleep(12);
                } catch (InterruptedException error) {
                    Thread.currentThread().interrupt();
                    throw new IllegalStateException(error);
                }
                return;
            }
            try {
                var result = outcome.join();
                helper.assertTrue(result.get("state").getAsString().equals("done"), result.toString());
                var craft = result.getAsJsonArray("results").get(0).getAsJsonObject();
                helper.assertTrue(craft.get("ok").getAsBoolean() && craft.get("item").getAsString().equals("iron_pickaxe")
                    && craft.get("count").getAsInt() == 1 && craft.get("destination").getAsString().equals("Tool Order"),
                    "remote craft changed the accepted output or destination");
                helper.assertTrue(WayfolkTests.stored(helper, destination, Items.IRON_PICKAXE) == 1
                    && inventory.countItem(Items.IRON_PICKAXE) == 0 && inventory.countItem(Items.IRON_INGOT) == 0
                    && inventory.countItem(Items.STICK) == 0 && inventory.countItem(Items.CRAFTING_TABLE) == 1
                    && inventory.items.stream().anyMatch(item -> ItemStack.matches(item, named)),
                    "the confirmed job did not conserve the recipe inputs and named table");
                int tables = 0;
                for (int x = 3; x <= 9; x++) for (int z = 4; z <= 10; z++) {
                    if (helper.getBlockState(new BlockPos(x, 1, z)).is(Blocks.CRAFTING_TABLE)) tables++;
                }
                helper.assertTrue(tables == 1, "the remote craft did not place exactly one nearby table");
                helper.succeed();
            } finally {
                RemoteBots.stop();
                Folks.despawn(server, bot);
            }
        });
    }

    private static JsonObject mineAtBoundSite(String miner, String goal, String jobId, int port, String token)
        throws Exception {
        return boundJob(miner, goal, jobId, port, token,
            "local result = mine('raw_iron', 1, 'Blue Crate'); return result.ok, result.reason");
    }

    private static JsonObject boundJob(String actor, String goal, String jobId, int port, String token, String script)
        throws Exception {
        var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
        URI endpoint = URI.create("http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port
            + "/v1/bots/" + actor);
        URI inbox = URI.create(endpoint + "?inbox=1");
        String event = null;
        for (int i = 0; i < 250 && event == null; i++) {
            var snapshot = JsonParser.parseString(request(client, inbox, "GET", token, "").body()).getAsJsonObject();
            if (snapshot.has("messages")) {
                for (var message : snapshot.getAsJsonArray("messages")) {
                    var candidate = message.getAsJsonObject();
                    if (goal.equals(candidate.get("text").getAsString())) {
                        event = snapshot.get("session").getAsString() + ":" + candidate.get("id").getAsString();
                        break;
                    }
                }
            }
            if (event == null) Thread.sleep(20);
        }
        require(event != null, "the authenticated controller did not receive the original goal");
        URI job = URI.create(endpoint + "/jobs/" + jobId);
        var submission = HttpRequest.newBuilder(job).timeout(Duration.ofSeconds(5))
            .header("Authorization", "Bearer " + token).header("X-Wayfolk-Event", event)
            .PUT(HttpRequest.BodyPublishers.ofString(script)).build();
        var admitted = client.send(submission, HttpResponse.BodyHandlers.ofString());
        require(admitted.statusCode() == 202, "bound request was not admitted: " + admitted.body());
        var completed = terminal(client, job, token);
        var retry = client.send(submission, HttpResponse.BodyHandlers.ofString());
        require(retry.statusCode() == 200 && completed.equals(JsonParser.parseString(retry.body())),
            "reconnect changed the original bound receipt");
        return completed;
    }

    private static void extendDryArena(GameTestHelper helper) {
        // The target crosses the default arena wall into the surrounding terrain.
        for (int x = 16; x <= 33; x++) {
            for (int z = 6; z <= 12; z++) {
                helper.setBlock(x, 0, z, Blocks.STONE);
                helper.setBlock(x, 9, z, Blocks.BEDROCK);
                boolean wall = x == 33 || z == 6 || z == 12;
                for (int y = 1; y <= 8; y++) {
                    helper.setBlock(x, y, z, wall ? Blocks.BEDROCK : Blocks.AIR);
                }
            }
        }
    }

    private static void spruce(GameTestHelper helper, int x, int z) {
        helper.setBlock(x, 0, z, Blocks.DIRT);
        for (int y=1; y<=4; y++) helper.setBlock(x, y, z, Blocks.SPRUCE_LOG);
        var leaves = Blocks.SPRUCE_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true);
        for (int dx=-1; dx<=1; dx++) {
            for (int dz=-1; dz<=1; dz++) helper.setBlock(x+dx, 5, z+dz, leaves);
        }
    }

    private static JsonObject checkWire(Path root, int port, String token, Vec3 firstLeg, Vec3 secondLeg) throws Exception {
        String base = "http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port;
        URI endpoint = URI.create(base + "/v1/bots/" + BOT);
        var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
        require(request(client, endpoint, "GET", "", "").statusCode() == 401, "missing controller credential was accepted");
        URI invalid = endpoint.resolve(endpoint.getPath() + "/jobs/00000000000000000000000000000001");
        require(request(client, invalid, "PUT", token, "while true do end").statusCode() == 202, "plan was not admitted");
        var rejected = terminal(client, invalid, token);
        require("blocked".equals(rejected.get("state").getAsString()) && rejected.toString().contains("budget"), rejected.toString());
        URI runaway = endpoint.resolve(endpoint.getPath() + "/jobs/00000000000000000000000000000003");
        require(request(client, runaway, "PUT", token, "local before = observe(); while true do end").statusCode() == 202,
            "program did not reach a real observation before the bound");
        var expired = terminal(client, runaway, token);
        require("blocked".equals(expired.get("state").getAsString()) && expired.toString().contains("budget")
            && expired.getAsJsonArray("results").size() == 1, expired.toString());
        // The next real job needs to start on the same bot without admin cleanup.
        checkAdaptiveJob(client, endpoint, token, firstLeg, secondLeg);
        checkUnknownCraft(client, endpoint, token);

        String executable = System.getenv("WAYFOLK_REMOTE_TEST_CONTROLLER");
        require(executable != null, "build the reference controller for this namespace");
        Path state = root.resolve("reference-task.json").toAbsolutePath();
        Path log = root.resolve("reference-task.log").toAbsolutePath();
        var calls = new AtomicInteger();
        var model = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 4);
        model.createContext("/v1/responses", exchange -> {
            try (exchange) {
                String prompt = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
                require(prompt.contains(GOAL), "reference did not submit the original natural goal");
                calls.incrementAndGet();
                require(prompt.contains("game_action"), "reference did not offer the shared game action tool");
                byte[] answer = """
                    {"output":[{"type":"function_call","call_id":"wood-turn","name":"game_action",
                    "arguments":"{\\"action\\":\\"gather_wood\\",\\"name\\":\\"Timber Drop\\",\\"items\\":[{\\"item\\":\\"spruce_log\\",\\"count\\":8}]}"}]}
                    """.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(200, answer.length);
                exchange.getResponseBody().write(answer);
            }
        });
        model.start();
        String modelUrl = base.substring(0, base.lastIndexOf(':') + 1) + model.getAddress().getPort() + "/v1";
        try {
            Process first = controller(executable, state, log, base, token, modelUrl, "goal");
            URI job;
            String source;
            try {
                long deadline = System.nanoTime()+TimeUnit.SECONDS.toNanos(15);
                while (!Files.exists(state) && first.isAlive() && System.nanoTime()<deadline) Thread.sleep(20);
                var accepted = JsonParser.parseString(Files.readString(state)).getAsJsonObject();
                job = endpoint.resolve(endpoint.getPath()+"/jobs/"+accepted.get("id").getAsString());
                while (System.nanoTime()<deadline && first.isAlive()) {
                    var status=request(client, job, "GET", token, "");
                    if (status.body().contains("\"running\"")) break;
                    Thread.sleep(20);
                }
                require(first.isAlive(), "first client exited before disconnect: " + Files.readString(log));
                require(request(client, job, "GET", token, "").body().contains("\"running\""), "no physical job was running at disconnect");
                source=JsonParser.parseString(Files.readString(state)).getAsJsonObject().get("lua").getAsString();
            } finally {
                first.destroyForcibly();
                require(first.waitFor(5, TimeUnit.SECONDS), "first reference client did not exit");
            }
            require(request(client, job, "PUT", token, "walk_to(0,64,0)").statusCode() == 409, "same ID accepted changed Lua");
            Process next = controller(executable, state, log, base, token, modelUrl, "resume");
            try {
                require(next.waitFor(90, TimeUnit.SECONDS) && next.exitValue() == 0, "resumed controller failed: " + Files.readString(log));
            } finally { if (next.isAlive()) next.destroyForcibly(); }
            var outcome = JsonParser.parseString(Files.readString(state)).getAsJsonObject().getAsJsonObject("outcome");
            var retry = request(client, job, "PUT", token, source);
            require(retry.statusCode() == 200 && outcome.equals(JsonParser.parseString(retry.body())), "terminal retry changed the result");
            require(calls.get() == 1, "reference re-interpreted an already accepted goal");
            return outcome;
        } finally { model.stop(0); }
    }

    private static void checkUnknownCraft(HttpClient client, URI endpoint, String token) throws Exception {
        URI job = endpoint.resolve(endpoint.getPath() + "/jobs/00000000000000000000000000000004");
        String source = """
            observe()
            local craftAttempt = craft("copper_pickaxe", 1)
            observe()
            if craftAttempt.ok then return false, "an unknown item was crafted" end
            return true
            """;
        require(request(client, job, "PUT", token, source).statusCode() == 202, "unknown-item probe did not reach the craft skill");
        var outcome = terminal(client, job, token);
        var results = outcome.getAsJsonArray("results");
        require("done".equals(outcome.get("state").getAsString()) && results.size() == 3,
            "the unknown-item craft did not return a refusal and two observations");
        var before = results.get(0).getAsJsonObject();
        var refused = results.get(1).getAsJsonObject();
        var after = results.get(2).getAsJsonObject();
        require("copper_pickaxe".equals(refused.get("item").getAsString()) && refused.get("count").getAsInt() == 0
            && !refused.get("ok").getAsBoolean()
            && "the requested item or quantity could not be confirmed".equals(refused.get("reason").getAsString()),
            "the craft skill did not report the exact unsupported request");
        require(before.get("inventoryKnown").getAsBoolean() && after.get("inventoryKnown").getAsBoolean()
            && before.get("inventory").equals(after.get("inventory")),
            "the unsupported craft changed or obscured carried stock");
    }

    private static void checkAdaptiveJob(HttpClient client, URI endpoint, String token, Vec3 firstLeg, Vec3 secondLeg) throws Exception {
        URI job = endpoint.resolve(endpoint.getPath() + "/jobs/00000000000000000000000000000002");
        String program = """
            local function at(view, x, y, z)
              local p = view.position
              return view.onGround and (p.x-x)^2 + (p.z-z)^2 <= 0.49 and (p.y-y)^2 <= 0.36
            end
            local before = observe()
            local plain, named = 0, 0
            for _, stack in ipairs(before.inventory or {}) do
              if stack.item == "spruce_log" then
                if stack.custom == false then plain = plain + stack.count end
                if stack.custom == true then named = named + stack.count end
              end
            end
            if not before.inventoryKnown or plain ~= 5 or named ~= 2 then
              return false, "carried stock observation did not match the world"
            end
            local x1, y1, z1 = %s, %s, %s
            local first = walk_to(x1, y1, z1)
            if not first.ok or not at(observe(), x1, y1, z1) then
              return false, "first arrival was not confirmed"
            end
            local x2, y2, z2 = %s, %s, %s
            local second = walk_to(x2, y2, z2)
            if not second.ok or not at(observe(), x2, y2, z2) then
              return false, "second arrival was not confirmed"
            end
            return true
            """.formatted(firstLeg.x, firstLeg.y, firstLeg.z, secondLeg.x, secondLeg.y, secondLeg.z);
        require(request(client, job, "PUT", token, program).statusCode() == 202, "adaptive program was not admitted");
        var outcome = terminal(client, job, token);
        require("done".equals(outcome.get("state").getAsString()), outcome.toString());
        var results = outcome.getAsJsonArray("results");
        require(results.size() == 5, "expected two real walks and three observations in one job");
        for (int i=0; i<results.size(); i++) {
            var receipt = results.get(i).getAsJsonObject();
            require(receipt.get("ok").getAsBoolean()
                && receipt.get("skill").getAsString().equals(i%2==0 ? "observe" : "walk_to"), outcome.toString());
        }
        var returned = request(HttpClient.newHttpClient(), job, "PUT", token, program);
        require(returned.statusCode() == 200 && outcome.equals(JsonParser.parseString(returned.body())),
            "adaptive receipt changed on a new connection");
    }

    private static Process controller(String executable, Path state, Path log, String base, String token, String modelUrl, String command) throws Exception {
        var builder = command.equals("goal") ? new ProcessBuilder(executable, command, state.toString(), GOAL)
            : new ProcessBuilder(executable, command, state.toString());
        var env = builder.environment();
        env.put("WAYFOLK_REMOTE_URL", base);
        env.put("WAYFOLK_REMOTE_BOT", BOT);
        env.put("WAYFOLK_REMOTE_TOKEN", token);
        env.put("WAYFOLK_LLM_BASE_URL", modelUrl);
        env.put("WAYFOLK_LLM_API_KEY", "none");
        env.put("WAYFOLK_LLM_MODEL", "local");
        return builder.redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.appendTo(log.toFile())).start();
    }

    private static HttpResponse<String> request(HttpClient client, URI endpoint, String method, String token, String body) throws Exception {
        var request = HttpRequest.newBuilder(endpoint).timeout(Duration.ofSeconds(5));
        if (!token.isEmpty()) request.header("Authorization", "Bearer " + token);
        return client.send(request.method(method, HttpRequest.BodyPublishers.ofString(body)).build(), HttpResponse.BodyHandlers.ofString());
    }

    private static JsonObject terminal(HttpClient client, URI job, String token) throws Exception {
        for (int i=0; i<1000; i++) {
            var result=JsonParser.parseString(request(client, job, "GET", token, "").body()).getAsJsonObject();
            String state=result.get("state").getAsString();
            if (!state.equals("queued") && !state.equals("running")) return result;
            Thread.sleep(20);
        }
        throw new IllegalStateException("expected a terminal result");
    }

    private static void require(boolean ok, String message) {
        if (!ok) throw new IllegalStateException(message);
    }
}
