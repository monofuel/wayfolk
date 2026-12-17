package dev.monofuel.wayfolk.test;

import com.google.gson.JsonArray;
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
import java.util.HashSet;
import java.util.List;
import java.util.Set;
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
 * Forge GameTest verifying the RemoteBots mcport MCP server end-to-end:
 * Bearer auth on POST /mcp, MCP initialize + notifications/initialized,
 * tools/list catalog, and tools/call for get_state (with after cursor),
 * check_chests, set_memory/get_memory, say, queue_action/cancel_all,
 * run_action (real road build), and run_lua.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkRemoteBotTests {
    private WayfolkRemoteBotTests() {}

    private static HttpResponse<String> mcpPost(HttpClient client, String url, String token, String body)
            throws Exception {
        var builder = HttpRequest.newBuilder(URI.create(url))
            .timeout(Duration.ofSeconds(10))
            .header("Authorization", "Bearer " + token)
            .header("Content-Type", "application/json")
            .POST(HttpRequest.BodyPublishers.ofString(body));
        return client.send(builder.build(), HttpResponse.BodyHandlers.ofString());
    }

    private static JsonObject callTool(HttpClient client, String url, String token, int id, String name, String argsJson)
            throws Exception {
        String body = "{\"jsonrpc\":\"2.0\",\"id\":" + id + ",\"method\":\"tools/call\",\"params\":{\"name\":\""
            + name + "\",\"arguments\":" + argsJson + "}}";
        var resp = mcpPost(client, url, token, body);
        if (resp.statusCode() != 200) {
            throw new IllegalStateException("MCP tools/call " + name + " returned HTTP " + resp.statusCode() + ": " + resp.body());
        }
        JsonObject env = JsonParser.parseString(resp.body()).getAsJsonObject();
        if (env.has("error")) {
            throw new IllegalStateException("MCP RPC error on " + name + ": " + env.get("error"));
        }
        JsonObject res = env.getAsJsonObject("result");
        if (res.has("structuredContent") && res.get("structuredContent").isJsonObject()) {
            return res.getAsJsonObject("structuredContent");
        }
        String text = res.getAsJsonArray("content").get(0).getAsJsonObject().get("text").getAsString();
        return JsonParser.parseString(text).getAsJsonObject();
    }

    @GameTest(template = "empty16", batch = "remote_http", timeoutTicks = 600)
    public static void remoteMcpParityEndToEnd(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        var prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        var level = helper.getLevel();
        for (int dx = -2; dx <= 12; dx++) {
            for (int dz = -2; dz <= 10; dz++) {
                boolean rim = (dx == -2 || dx == 12 || dz == -2 || dz == 10);
                if (rim) {
                    for (int dy = -1; dy <= 5; dy++) {
                        BlockPos p = origin.offset(dx, dy, dz);
                        var st = level.getBlockState(p);
                        if (!st.getFluidState().isEmpty()
                                || st.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) {
                            level.setBlock(p, Blocks.STONE.defaultBlockState(), 3);
                        }
                    }
                    continue;
                }
                level.setBlock(origin.offset(dx, -2, dz), Blocks.DIRT.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.GRASS_BLOCK.defaultBlockState(), 3);
                for (int dy = 0; dy < 5; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
                level.setBlock(origin.offset(dx, 5, dz), Blocks.STONE.defaultBlockState(), 3);
            }
        }
        helper.getLevel().setBlock(origin.offset(1, 0, 1), Blocks.TORCH.defaultBlockState(), 3);
        BlockPos chestPos = origin.offset(2, 0, 2);
        helper.getLevel().setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (helper.getLevel().getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.IRON_INGOT, 11));
            c.setChanged();
        }

        String name = "RemoteParityFolk";
        String token = "test-remote-parity-token-123456";
        int port;
        try {
            port = RemoteBots.startForTest(server, name, token);
        } catch (Exception e) {
            server.setDifficulty(prevDiff, true);
            helper.fail("failed to start RemoteBots MCP server: " + e.getMessage());
            return;
        }
        FolkPlayer folk = Folks.get(name);
        if (folk == null) {
            RemoteBots.stop();
            server.setDifficulty(prevDiff, true);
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

        String mcpUrl = "http://127.0.0.1:" + port + "/mcp";
        BlockPos start = origin.offset(2, 0, 4);
        BlockPos end = origin.offset(7, 0, 4);
        CompletableFuture<String> apiChecks = new CompletableFuture<>();

        helper.runAfterDelay(5, () -> {
            CompletableFuture.runAsync(() -> {
                try {
                    HttpClient client = HttpClient.newHttpClient();
                    // 0. Public GET /llms.txt returns MCP connection instructions without auth.
                    var llmsResp = client.send(HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + "/llms.txt"))
                        .timeout(Duration.ofSeconds(10)).GET().build(), HttpResponse.BodyHandlers.ofString());
                    if (llmsResp.statusCode() != 200 || !llmsResp.body().contains("Wayfolk Remote Bot MCP Guide")) {
                        apiChecks.complete("expected 200 llms.txt guide, got " + llmsResp.statusCode());
                        return;
                    }
                    // 1. Unauthorized Bearer token returns 401.
                    var unauth = mcpPost(client, mcpUrl, "wrong-token-value",
                        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\",\"params\":{}}");
                    if (unauth.statusCode() != 401) {
                        apiChecks.complete("expected 401 for bad token, got " + unauth.statusCode());
                        return;
                    }
                    // 2. MCP initialize handshake & notifications/initialized (HTTP 204).
                    var initResp = mcpPost(client, mcpUrl, token,
                        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"test\",\"version\":\"1.0\"}}}");
                    JsonObject init = JsonParser.parseString(initResp.body()).getAsJsonObject();
                    if (!init.has("result") || !init.getAsJsonObject("result").has("instructions")) {
                        apiChecks.complete("initialize missing instructions: " + initResp.body());
                        return;
                    }
                    var notifResp = mcpPost(client, mcpUrl, token,
                        "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\",\"params\":{}}");
                    if (notifResp.statusCode() != 204) {
                        apiChecks.complete("expected 204 for notification, got " + notifResp.statusCode());
                        return;
                    }
                    // 3. tools/list advertises all 10 parity MCP tools, and resources/list + resources/read expose docs.
                    var listResp = mcpPost(client, mcpUrl, token,
                        "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\",\"params\":{}}");
                    JsonArray tools = JsonParser.parseString(listResp.body()).getAsJsonObject()
                        .getAsJsonObject("result").getAsJsonArray("tools");
                    Set<String> names = new HashSet<>();
                    for (var t : tools) names.add(t.getAsJsonObject().get("name").getAsString());
                    for (String req : List.of("get_state", "check_chests", "run_action", "queue_action",
                            "cancel_all", "say", "get_memory", "set_memory", "run_lua", "read_docs")) {
                        if (!names.contains(req)) {
                            apiChecks.complete("tools/list missing " + req + ": " + names);
                            return;
                        }
                    }
                    var resListResp = mcpPost(client, mcpUrl, token,
                        "{\"jsonrpc\":\"2.0\",\"id\":21,\"method\":\"resources/list\",\"params\":{}}");
                    JsonArray resources = JsonParser.parseString(resListResp.body()).getAsJsonObject()
                        .getAsJsonObject("result").getAsJsonArray("resources");
                    boolean hasLuaRes = false;
                    for (var r : resources) {
                        if ("wayfolk://docs/lua-api".equals(r.getAsJsonObject().get("uri").getAsString())) {
                            hasLuaRes = true;
                        }
                    }
                    if (!hasLuaRes) {
                        apiChecks.complete("resources/list missing wayfolk://docs/lua-api: " + resources);
                        return;
                    }
                    var resReadResp = mcpPost(client, mcpUrl, token,
                        "{\"jsonrpc\":\"2.0\",\"id\":22,\"method\":\"resources/read\",\"params\":{\"uri\":\"wayfolk://docs/lua-api\"}}");
                    if (!resReadResp.body().contains("bot.place_block(x, y, z, item)")) {
                        apiChecks.complete("resources/read lua-api missing signature: " + resReadResp.body());
                        return;
                    }
                    JsonObject docsIndex = callTool(client, mcpUrl, token, 23, "read_docs", "{}");
                    JsonObject docsLua = callTool(client, mcpUrl, token, 24, "read_docs", "{\"topic\":\"lua-api\"}");
                    JsonObject docsQuery = callTool(client, mcpUrl, token, 25, "read_docs", "{\"query\":\"enchanting bookshelves\"}");
                    if (!docsIndex.get("ok").getAsBoolean()
                            || !docsLua.get("ok").getAsBoolean()
                            || !docsLua.get("content").getAsString().contains("on_chat(senderId, sender, text, key, recipient, actor)")
                            || !docsQuery.get("ok").getAsBoolean()
                            || !docsQuery.get("known").getAsBoolean()) {
                        apiChecks.complete("read_docs checks failed: lua=" + docsLua + " q=" + docsQuery);
                        return;
                    }
                    // 4. get_state returns vitals, survival, runtime, and message inbox + cursor.
                    JsonObject st = callTool(client, mcpUrl, token, 3, "get_state", "{}");
                    if (!st.get("ok").getAsBoolean() || !st.has("food") || !st.has("survival")
                            || st.getAsJsonArray("messages").size() != 1) {
                        apiChecks.complete("get_state missing parity fields: " + st);
                        return;
                    }
                    long lastId = st.get("lastMessageId").getAsLong();
                    JsonObject stAfter = callTool(client, mcpUrl, token, 4, "get_state", "{\"after\":" + lastId + "}");
                    if (stAfter.getAsJsonArray("messages").size() != 0) {
                        apiChecks.complete("expected empty inbox after cursor " + lastId);
                        return;
                    }
                    // 5. check_chests reads ordinary unlabeled chests.
                    JsonObject ch = callTool(client, mcpUrl, token, 5, "check_chests", "{\"item\":\"iron_ingot\"}");
                    int iron = ch.getAsJsonObject("items").has("iron_ingot")
                        ? ch.getAsJsonObject("items").get("iron_ingot").getAsInt() : 0;
                    if (!ch.get("ok").getAsBoolean() || iron < 11) {
                        apiChecks.complete("expected >= 11 iron_ingot in chests, got " + ch);
                        return;
                    }
                    // 6. set_memory + get_memory round-trip.
                    JsonObject memSet = callTool(client, mcpUrl, token, 6, "set_memory",
                        "{\"key\":\"base_note\",\"value\":\"north_tower\"}");
                    JsonObject memGet = callTool(client, mcpUrl, token, 7, "get_memory", "{}");
                    if (!memSet.get("ok").getAsBoolean()
                            || !"north_tower".equals(memGet.getAsJsonObject("memory").get("base_note").getAsString())) {
                        apiChecks.complete("memory round-trip failed: " + memGet);
                        return;
                    }
                    // 7. say delivers real chat reply.
                    JsonObject sayResp = callTool(client, mcpUrl, token, 8, "say",
                        "{\"text\":\"Remote MCP parity online.\"}");
                    if (!sayResp.get("ok").getAsBoolean()) {
                        apiChecks.complete("say failed: " + sayResp);
                        return;
                    }
                    // 8. queue_action + cancel_all round-trip.
                    JsonObject qResp = callTool(client, mcpUrl, token, 9, "queue_action",
                        "{\"action\":\"tend_crops\",\"summary\":\"tend crops\"}");
                    JsonObject cancelResp = callTool(client, mcpUrl, token, 10, "cancel_all", "{}");
                    JsonObject stPostCancel = callTool(client, mcpUrl, token, 11, "get_state", "{}");
                    if (!qResp.get("ok").getAsBoolean() || !cancelResp.get("ok").getAsBoolean()
                            || stPostCancel.getAsJsonObject("runtime").getAsJsonArray("queued").size() != 0) {
                        apiChecks.complete("queue/cancel failed: q=" + qResp + " c=" + cancelResp);
                        return;
                    }
                    // 9. run_lua sandbox eval (scalars, JSON-serialized Lua tables, and signature-aware errors).
                    JsonObject luaResp = callTool(client, mcpUrl, token, 12, "run_lua",
                        "{\"code\":\"return 2 + 2\"}");
                    if (!luaResp.get("ok").getAsBoolean() || !"4".equals(luaResp.get("result").getAsString())) {
                        apiChecks.complete("run_lua failed: " + luaResp);
                        return;
                    }
                    JsonObject luaTable = callTool(client, mcpUrl, token, 26, "run_lua",
                        "{\"code\":\"return {x = me.x, task = bot.task().kind, ok = true}\"}");
                    if (!luaTable.get("ok").getAsBoolean()
                            || !luaTable.get("result").getAsString().contains("\"task\":\"tkNone\"")) {
                        apiChecks.complete("run_lua table JSON serialization failed: " + luaTable);
                        return;
                    }
                    JsonObject luaBadArgs = callTool(client, mcpUrl, token, 27, "run_lua",
                        "{\"code\":\"bot.place_block('cobblestone', 0, 0, 0)\"}");
                    if (luaBadArgs.get("ok").getAsBoolean()
                            || !luaBadArgs.get("result").getAsString().contains("bot.place_block(x, y, z, item)")) {
                        apiChecks.complete("run_lua bad-arg error missing signature: " + luaBadArgs);
                        return;
                    }
                    // 10. run_action triggers a real multi-tick survival skill (build_road).
                    JsonObject actResp = callTool(client, mcpUrl, token, 13, "run_action",
                        "{\"action\":\"build_road\",\"x1\":" + start.getX() + ",\"z1\":" + start.getZ()
                        + ",\"x2\":" + end.getX() + ",\"z2\":" + end.getZ() + "}");
                    if (!actResp.get("ok").getAsBoolean()) {
                        apiChecks.complete("run_action build_road failed: " + actResp);
                        return;
                    }
                    apiChecks.complete("");
                } catch (Exception e) {
                    apiChecks.complete("MCP check threw: " + e.getMessage());
                }
            });
        });

        final int[] settleTicks = {0};
        helper.onEachTick(() -> {
            if (!apiChecks.isDone()) {
                try { Thread.sleep(5); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
                return;
            }
            String err = apiChecks.getNow("");
            if (!err.isEmpty()) {
                Folks.removeReplyObserver(obs);
                RemoteBots.stop();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail(err);
                return;
            }
            int roadBlocks = 0;
            for (int dx = 2; dx <= 7; dx++) {
                var st = helper.getLevel().getBlockState(origin.offset(dx, -1, 4));
                if (st.is(Blocks.DIRT_PATH) || st.is(Blocks.COBBLESTONE)) roadBlocks++;
            }
            boolean gotSay = replies.stream().anyMatch(r -> r.contains("Remote MCP parity online."));
            settleTicks[0]++;
            if (roadBlocks >= 4 && gotSay) {
                Folks.removeReplyObserver(obs);
                RemoteBots.stop();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (settleTicks[0] >= 180) {
                Folks.removeReplyObserver(obs);
                RemoteBots.stop();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("remote MCP parity incomplete: roadBlocks=" + roadBlocks
                    + " gotSay=" + gotSay + " replies=" + replies);
            }
        });
    }
}
