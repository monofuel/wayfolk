package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.RemoteBots;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_remote_restart")
@PrefixGameTestTemplate(false)
public final class RemoteRestartTests {
    private static final String BOT = "RestartCrafter";
    private static final String JOB = "00000000000000000000000000000012";
    private static final String SOURCE = "craft(\"crafting_table\", 1)";

    @GameTest(template = "empty16", timeoutTicks = 1800)
    public static void durableReceiptSurvivesFullServerRestart(GameTestHelper helper) throws Exception {
        String phase = System.getenv("WAYFOLK_TEST_RESTART_PHASE");
        helper.assertTrue("submit".equals(phase) || "recover".equals(phase), "use the two-process restart runner");
        var server = helper.getLevel().getServer();
        Path root = server.getWorldPath(LevelResource.ROOT);
        Path config = root.resolve("wayfolk-remote.json");
        Path proof = root.resolve("restart-proof.json");
        BlockPos destination;
        JsonObject expected = new JsonObject();
        if (phase.equals("submit")) {
            // Keep the physical receipt outside GameTest's template reset box.
            var relative = new BlockPos(4, 1, 25);
            destination = helper.absolutePos(relative);
            String token = UUID.randomUUID().toString();
            int port;
            try (var socket = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) { port = socket.getLocalPort(); }
            Files.writeString(config, "{\"port\":" + port + ",\"bots\":{\"" + BOT + "\":\"" + token + "\"}}");
            for (int x=2; x<8; x++) for (int z=21; z<29; z++) {
                helper.setBlock(x, 0, z, Blocks.STONE);
                helper.setBlock(x, 1, z, Blocks.AIR);
                helper.setBlock(x, 2, z, Blocks.AIR);
            }
            helper.setBlock(relative, Blocks.CHEST);
            NewOwnerWoodTests.label(helper, relative, "Drop Off");
            RemoteBots.start(server);
            var actor = Folks.get(BOT);
            helper.assertTrue(actor != null, "missing restart-test actor");
            var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(4, 1, 23)));
            actor.teleportTo(helper.getLevel(), start.x, start.y, start.z, 0, 0);
            actor.getInventory().setItem(4, new ItemStack(Items.OAK_LOG));
        } else {
            expected = JsonParser.parseString(Files.readString(proof)).getAsJsonObject();
            destination = new BlockPos(expected.get("x").getAsInt(), expected.get("y").getAsInt(), expected.get("z").getAsInt());
            helper.assertTrue(benches(helper, destination) == 1, "saved world did not retain the original delivery");
        }

        var setup = JsonParser.parseString(Files.readString(config)).getAsJsonObject();
        String token = setup.getAsJsonObject("bots").get(BOT).getAsString();
        URI endpoint = URI.create("http://" + InetAddress.getLoopbackAddress().getHostName()
            + ":" + setup.get("port").getAsInt() + "/v1/bots/" + BOT);
        var work = CompletableFuture.supplyAsync(() -> {
            try {
                return execute(endpoint, token, phase);
            } catch (Exception error) {
                throw new IllegalStateException(error);
            }
        });
        final JsonObject before = expected;
        helper.onEachTick(() -> {
            if (!work.isDone()) {
                try { Thread.sleep(15); }
                catch (InterruptedException error) { Thread.currentThread().interrupt(); throw new IllegalStateException(error); }
                return;
            }
            JsonObject actual = work.join();
            helper.assertTrue("done".equals(actual.getAsJsonObject("receipt").get("state").getAsString()), "original request did not complete");
            helper.assertTrue(benches(helper, destination) == 1, "delivery was missing or repeated");
            var crafter = Folks.get(BOT);
            helper.assertTrue(crafter != null && crafter.getInventory().countItem(Items.OAK_LOG) == 0
                && crafter.getInventory().countItem(Items.OAK_PLANKS) == 0,
                "the remote recipe must use exactly one oak log and all four of its crafted planks");
            if (phase.equals("submit")) {
                actual.addProperty("x", destination.getX());
                actual.addProperty("y", destination.getY());
                actual.addProperty("z", destination.getZ());
                try { Files.writeString(proof, actual.toString()); }
                catch (Exception error) { throw new IllegalStateException(error); }
                server.saveEverything(true, false, true);
            } else {
                helper.assertTrue(!before.get("session").equals(actual.get("session")), "test did not open a new server session");
                helper.assertTrue(!before.get("process").equals(actual.get("process")), "test did not start a distinct JVM");
                helper.assertTrue(before.get("receipt").equals(actual.get("receipt")), "same ID changed its durable outcome");
            }
            helper.succeed();
        });
    }

    private static int benches(GameTestHelper helper, BlockPos position) {
        if (!(helper.getLevel().getBlockEntity(position) instanceof Container chest)) return -1;
        int count = 0;
        for (int i=0; i<chest.getContainerSize(); i++) if (chest.getItem(i).is(Items.CRAFTING_TABLE)) count += chest.getItem(i).getCount();
        return count;
    }

    private static JsonObject execute(URI endpoint, String token, String phase) throws Exception {
        var http = HttpClient.newHttpClient();
        var view = send(http, endpoint, token, "GET", "");
        JsonObject state = JsonParser.parseString(view.body()).getAsJsonObject();
        if (!"online".equals(state.get("state").getAsString())) throw new IllegalStateException("dedicated actor is offline");
        URI job = URI.create(endpoint + "/jobs/" + JOB);
        var admitted = send(http, job, token, "PUT", SOURCE);
        if (admitted.statusCode() != (phase.equals("submit") ? 202 : 200)) {
            throw new IllegalStateException("unexpected status for " + phase + ": " + admitted.statusCode());
        }
        JsonObject outcome = JsonParser.parseString(admitted.body()).getAsJsonObject();
        for (int tries=0; tries<250 && ("queued".equals(outcome.get("state").getAsString())
                || "running".equals(outcome.get("state").getAsString())); tries++) {
            Thread.sleep(40);
            outcome = JsonParser.parseString(send(http, job, token, "GET", "").body()).getAsJsonObject();
        }
        var result = new JsonObject();
        result.add("session", state.get("session"));
        result.addProperty("process", ProcessHandle.current().pid());
        result.add("receipt", outcome);
        return result;
    }

    private static HttpResponse<String> send(HttpClient http, URI uri, String token, String method, String body) throws Exception {
        return http.send(HttpRequest.newBuilder(uri).timeout(Duration.ofSeconds(4)).header("Authorization", "Bearer " + token)
            .method(method, HttpRequest.BodyPublishers.ofString(body)).build(), HttpResponse.BodyHandlers.ofString());
    }
}
