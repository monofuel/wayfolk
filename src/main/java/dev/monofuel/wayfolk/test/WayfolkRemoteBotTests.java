package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.RemoteBots;
import dev.monofuel.wayfolk.Wayfolk;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Forge GameTest verifying the RemoteBots loopback HTTP API end-to-end:
 * Bearer auth, rich GET /state with ?after cursor, ordinary GET /chests,
 * POST /say, GET+POST /memory, POST /action (real road build), POST /queue,
 * and POST /cancel.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkRemoteBotTests {
    private WayfolkRemoteBotTests() {}

    private static HttpResponse<String> req(HttpClient client, String method, String url, String token, String body)
            throws Exception {
        var builder = HttpRequest.newBuilder(URI.create(url))
            .timeout(Duration.ofSeconds(10))
            .header("Authorization", "Bearer " + token)
            .header("Content-Type", "application/json");
        if ("POST".equals(method)) {
            builder.POST(HttpRequest.BodyPublishers.ofString(body == null ? "" : body));
        } else {
            builder.GET();
        }
        return client.send(builder.build(), HttpResponse.BodyHandlers.ofString());
    }

    @GameTest(template = "empty16", batch = "remote_http", timeoutTicks = 260)
    public static void remoteHttpApiParityEndToEnd(GameTestHelper helper) {
        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        for (int dx = -1; dx < 12; dx++) {
            for (int dz = -1; dz < 10; dz++) {
                helper.getLevel().setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 5; dy++) {
                    helper.getLevel().setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        BlockPos chestPos = origin.offset(2, 0, 2);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.IRON_INGOT, 11));
            c.setChanged();
        }

        String name = "RemoteParityFolk";
        String token = "test-remote-parity-token-123456";
        var server = helper.getLevel().getServer();
        int port;
        try {
            port = RemoteBots.startForTest(server, name, token);
        } catch (Exception e) {
            helper.fail("failed to start RemoteBots HTTP server: " + e.getMessage());
            return;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            RemoteBots.stop();
            helper.fail("RemoteBots did not spawn " + name);
            return;
        }
        folk.getInventory().clearContent();
        folk.getInventory().add(new ItemStack(Items.IRON_SHOVEL, 1));
        folk.teleportTo(helper.getLevel(), origin.getX() + 1.5, origin.getY(), origin.getZ() + 4.5, 0f, 0f);

        List<String> replies = new ArrayList<>();
        Folks.ReplyObserver obs = (speaker, recipient, text, isError) -> {
            if (!isError && speaker.equals(name)) replies.add(text);
        };
        Folks.addReplyObserver(obs);

        RemoteBots.injectMessageForTest(name, "Monofuel", "", "", "build a path east");

        String base = "http://127.0.0.1:" + port + "/v1/bots/" + name;
        BlockPos start = origin.offset(2, 0, 4);
        BlockPos end = origin.offset(7, 0, 4);
        CompletableFuture<String> apiChecks = new CompletableFuture<>();

        // Run HTTP calls off the server thread so server.submit() inside RemoteBots executes without deadlock.
        helper.runAfterDelay(5, () -> {
            CompletableFuture.runAsync(() -> {
                try {
                    HttpClient client = HttpClient.newHttpClient();
                    // 1. Unauthorized token must return 401.
                    var unauth = req(client, "GET", base + "/state", "wrong-token-value", null);
                    if (unauth.statusCode() != 401) {
                        apiChecks.complete("expected 401 for bad token, got " + unauth.statusCode());
                        return;
                    }
                    // 2. GET /state returns vitals, survival, runtime, and message inbox + cursor.
                    var stResp = req(client, "GET", base + "/state", token, null);
                    JsonObject st = JsonParser.parseString(stResp.body()).getAsJsonObject();
                    if (!st.get("ok").getAsBoolean() || !st.has("food") || !st.has("survival")
                            || st.getAsJsonArray("messages").size() != 1) {
                        apiChecks.complete("state missing parity fields: " + stResp.body());
                        return;
                    }
                    long lastId = st.get("lastMessageId").getAsLong();
                    var stAfter = JsonParser.parseString(req(client, "GET", base + "/state?after=" + lastId, token, null).body()).getAsJsonObject();
                    if (stAfter.getAsJsonArray("messages").size() != 0) {
                        apiChecks.complete("expected empty inbox after cursor " + lastId);
                        return;
                    }
                    // 3. GET /chests reads ordinary unlabeled chests.
                    var ch = JsonParser.parseString(req(client, "GET", base + "/chests?item=iron_ingot", token, null).body()).getAsJsonObject();
                    int iron = ch.getAsJsonObject("items").has("iron_ingot")
                        ? ch.getAsJsonObject("items").get("iron_ingot").getAsInt() : 0;
                    if (!ch.get("ok").getAsBoolean() || iron < 11) {
                        apiChecks.complete("expected >= 11 iron_ingot in chests, got " + ch);
                        return;
                    }
                    // 4. POST /memory and GET /memory round-trip.
                    var memSet = JsonParser.parseString(req(client, "POST", base + "/memory", token,
                        "{\"key\":\"base_note\",\"value\":\"north_tower\"}").body()).getAsJsonObject();
                    var memGet = JsonParser.parseString(req(client, "GET", base + "/memory", token, null).body()).getAsJsonObject();
                    if (!memSet.get("ok").getAsBoolean()
                            || !"north_tower".equals(memGet.getAsJsonObject("memory").get("base_note").getAsString())) {
                        apiChecks.complete("memory round-trip failed: " + memGet);
                        return;
                    }
                    // 5. POST /say delivers real chat reply.
                    var sayResp = JsonParser.parseString(req(client, "POST", base + "/say", token,
                        "{\"text\":\"Remote parity online.\"}").body()).getAsJsonObject();
                    if (!sayResp.get("ok").getAsBoolean()) {
                        apiChecks.complete("POST /say failed: " + sayResp);
                        return;
                    }
                    // 6. POST /queue + POST /cancel round-trip.
                    var qResp = JsonParser.parseString(req(client, "POST", base + "/queue", token,
                        "{\"action\":\"tend_crops\",\"summary\":\"tend crops\"}").body()).getAsJsonObject();
                    var cancelResp = JsonParser.parseString(req(client, "POST", base + "/cancel", token, "{}").body()).getAsJsonObject();
                    var stPostCancel = JsonParser.parseString(req(client, "GET", base + "/state", token, null).body()).getAsJsonObject();
                    if (!qResp.get("ok").getAsBoolean() || !cancelResp.get("ok").getAsBoolean()
                            || stPostCancel.getAsJsonObject("runtime").getAsJsonArray("queued").size() != 0) {
                        apiChecks.complete("queue/cancel failed: q=" + qResp + " c=" + cancelResp);
                        return;
                    }
                    // 7. POST /action executes a real survival road build.
                    String roadJson = String.format("{\"action\":\"build_road\",\"x1\":%d,\"z1\":%d,\"x2\":%d,\"z2\":%d}",
                        start.getX(), start.getZ(), end.getX(), end.getZ());
                    var actResp = JsonParser.parseString(req(client, "POST", base + "/action", token, roadJson).body()).getAsJsonObject();
                    if (!actResp.get("ok").getAsBoolean()) {
                        apiChecks.complete("POST /action build_road failed: " + actResp);
                        return;
                    }
                    apiChecks.complete("OK");
                } catch (Exception e) {
                    apiChecks.complete("HTTP check threw: " + e);
                }
            });
        });

        helper.onEachTick(() -> {
            if (!apiChecks.isDone()) {
                try { Thread.sleep(5); }
                catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
                return;
            }
            String httpResult = apiChecks.getNow("");
            if (!"OK".equals(httpResult)) {
                Folks.removeReplyObserver(obs);
                RemoteBots.stop();
                Folks.despawn(server, name);
                helper.fail("RemoteBots HTTP check failed: " + httpResult);
                return;
            }
            int pathBlocks = 0;
            for (int dx = 2; dx <= 7; dx++) {
                for (int dz = 4; dz <= 5; dz++) {
                    if (helper.getLevel().getBlockState(origin.offset(dx, -1, dz)).is(Blocks.DIRT_PATH)) {
                        pathBlocks++;
                    }
                }
            }
            boolean sawChat = replies.stream().anyMatch(r -> r.contains("Remote parity online."));
            if (pathBlocks >= 6 && sawChat) {
                Folks.removeReplyObserver(obs);
                RemoteBots.stop();
                Folks.despawn(server, name);
                helper.succeed();
            }
        });

        helper.runAfterDelay(240, () -> {
            String httpResult = apiChecks.getNow("HTTP checks did not finish");
            int pathBlocks = 0;
            for (int dx = 2; dx <= 7; dx++) {
                for (int dz = 4; dz <= 5; dz++) {
                    if (helper.getLevel().getBlockState(origin.offset(dx, -1, dz)).is(Blocks.DIRT_PATH)) {
                        pathBlocks++;
                    }
                }
            }
            boolean sawChat = replies.stream().anyMatch(r -> r.contains("Remote parity online."));
            Folks.removeReplyObserver(obs);
            RemoteBots.stop();
            Folks.despawn(server, name);
            helper.fail("RemoteBots parity timed out: http=" + httpResult
                + " pathBlocks=" + pathBlocks + " sawChat=" + sawChat + " replies=" + replies);
        });
    }
}
