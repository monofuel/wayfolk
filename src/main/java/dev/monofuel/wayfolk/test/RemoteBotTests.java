package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.sun.net.httpserver.HttpServer;
import dev.monofuel.wayfolk.Folks;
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
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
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
    private static final String GOAL = "Gather eight spruce logs and put them in Wood storage";

    @GameTest(template="empty16", timeoutTicks=4500, batch="remote")
    public static void remoteControllerDeliversEightSpruceLogsAcrossReconnect(GameTestHelper helper) throws Exception {
        WayfolkTests.floor(helper);
        var server = helper.getLevel().getServer();
        var wood = new BlockPos(3, 1, 7);
        var tools = new BlockPos(5, 1, 7);
        helper.setBlock(wood, Blocks.CHEST);
        helper.setBlock(tools, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, wood, "Wood");
        NewOwnerWoodTests.label(helper, tools, "Tools");
        var woodChest = (Container) helper.getBlockEntity(wood);
        woodChest.setItem(0, new ItemStack(Items.SPRUCE_SAPLING, 6));
        woodChest.setItem(1, new ItemStack(Items.SPRUCE_LOG, 3));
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
        folk.getInventory().setItem(4, new ItemStack(Items.SPRUCE_LOG, 5));
        var named = new ItemStack(Items.SPRUCE_LOG, 2);
        named.setHoverName(Component.literal("Keep these logs"));
        folk.getInventory().setItem(5, named);
        var result = CompletableFuture.supplyAsync(() -> {
            try { return checkWire(root, port, token); }
            catch (Exception e) { throw new IllegalStateException(e); }
        });
        helper.onEachTick(() -> {
            if (!result.isDone()) {
                try { Thread.sleep(15); }
                catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new IllegalStateException(e); }
                return;
            }
            try {
                var reply = result.join();
                helper.assertTrue("done".equals(reply.get("state").getAsString()), reply.toString());
                var transfer = reply.getAsJsonArray("results").get(0).getAsJsonObject();
                helper.assertTrue(transfer.get("count").getAsInt() == 8 && "spruce_log".equals(transfer.get("item").getAsString())
                    && "wood".equals(transfer.get("destination").getAsString()), "delivery receipt disagrees with the goal");
                helper.assertTrue(WayfolkTests.stored(helper, wood, Items.SPRUCE_LOG) == 11, "Wood chest must contain its original 3 plus exactly 8");
                helper.assertTrue(WayfolkTests.count(BOT, Items.SPRUCE_LOG) == 7
                    && folk.getInventory().items.stream().anyMatch(item -> item.is(Items.SPRUCE_LOG)
                    && item.hasCustomHoverName() && item.getCount() == 2), "pre-existing carried stock changed");
                for (int z : new int[]{3, 11}) {
                    helper.assertTrue(helper.getBlockState(new BlockPos(12, 1, z)).is(Blocks.SPRUCE_SAPLING), "not replanted");
                    for (int y=2; y<=4; y++) helper.assertTrue(helper.getBlockState(new BlockPos(12, y, z)).isAir(), "left part of a trunk");
                }
                helper.assertTrue(helper.getBlockState(new BlockPos(8, 1, 3)).is(Blocks.OAK_LOG), "wrong species harvested");
                helper.succeed();
            } finally {
                RemoteBots.stop();
                Folks.despawn(server, BOT);
            }
        });
    }

    private static void spruce(GameTestHelper helper, int x, int z) {
        helper.setBlock(x, 0, z, Blocks.DIRT);
        for (int y=1; y<=4; y++) helper.setBlock(x, y, z, Blocks.SPRUCE_LOG);
        var leaves = Blocks.SPRUCE_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true);
        for (int dx=-1; dx<=1; dx++) {
            for (int dz=-1; dz<=1; dz++) helper.setBlock(x+dx, 5, z+dz, leaves);
        }
    }

    private static JsonObject checkWire(Path root, int port, String token) throws Exception {
        String base = "http://" + InetAddress.getLoopbackAddress().getHostName() + ":" + port;
        URI endpoint = URI.create(base + "/v1/bots/" + BOT);
        var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
        require(request(client, endpoint, "GET", "", "").statusCode() == 401, "missing controller credential was accepted");
        URI invalid = endpoint.resolve(endpoint.getPath() + "/jobs/00000000000000000000000000000001");
        require(request(client, invalid, "PUT", token, "while true do end").statusCode() == 202, "plan was not admitted");
        var rejected = terminal(client, invalid, token);
        require("blocked".equals(rejected.get("state").getAsString()) && rejected.toString().contains("budget"), rejected.toString());

        String executable = System.getenv("WAYFOLK_REMOTE_TEST_CONTROLLER");
        require(executable != null, "build the reference controller for this namespace");
        Path state = root.resolve("reference-task.json").toAbsolutePath();
        Path log = root.resolve("reference-task.log").toAbsolutePath();
        var calls = new AtomicInteger();
        var model = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 4);
        model.createContext("/v1/chat/completions", exchange -> {
            try (exchange) {
                String prompt = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
                require(prompt.contains(GOAL), "reference did not submit the original natural goal");
                calls.incrementAndGet();
                var message = new JsonObject();
                message.addProperty("content", "{\"choice\":\"gather_wood\",\"items\":[{\"item\":\"spruce_log\",\"count\":8}]}");
                var choice = new JsonObject();
                choice.add("message", message);
                var choices = new com.google.gson.JsonArray();
                choices.add(choice);
                var response = new JsonObject();
                response.add("choices", choices);
                byte[] answer = response.toString().getBytes(StandardCharsets.UTF_8);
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

    private static Process controller(String executable, Path state, Path log, String base, String token, String modelUrl, String command) throws Exception {
        var builder = command.equals("goal") ? new ProcessBuilder(executable, command, state.toString(), GOAL)
            : new ProcessBuilder(executable, command, state.toString());
        var env = builder.environment();
        env.put("WAYFOLK_REMOTE_URL", base);
        env.put("WAYFOLK_REMOTE_BOT", BOT);
        env.put("WAYFOLK_REMOTE_TOKEN", token);
        env.put("WAYFOLK_LLM_BASE_URL", modelUrl);
        env.put("WAYFOLK_LLM_API_KEY", "none");
        env.put("WAYFOLK_DECIDE_MODEL", "local");
        env.put("WAYFOLK_DECIDE_TRACE", "0");
        return builder.redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.appendTo(log.toFile())).start();
    }

    private static HttpResponse<String> request(HttpClient client, URI endpoint, String method, String token, String body) throws Exception {
        var request = HttpRequest.newBuilder(endpoint).timeout(Duration.ofSeconds(5));
        if (!token.isEmpty()) request.header("Authorization", "Bearer " + token);
        return client.send(request.method(method, HttpRequest.BodyPublishers.ofString(body)).build(), HttpResponse.BodyHandlers.ofString());
    }

    private static JsonObject terminal(HttpClient client, URI job, String token) throws Exception {
        for (int i=0; i<100; i++) {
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
