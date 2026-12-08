package dev.monofuel.wayfolk;

import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.mcpnim.WayfolkMcp;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.UUID;
import net.minecraft.server.MinecraftServer;
import net.minecraft.world.level.storage.LevelResource;
import net.fabricmc.loader.api.FabricLoader;

public final class DevMcp {
    private record Observation(long nativeId, int generation, long deadline) {}
    private static final Map<String, Observation> READS = new HashMap<>();
    private static boolean enabled, paused;
    private static String worldId = "", lastReload = "";
    private static JsonObject previousSignals = new JsonObject();
    private static long lastCache;
    private static MinecraftServer activeServer;
    private static final java.util.Set<Long> REPLAYED = new java.util.HashSet<>();

    private DevMcp() {}

    public static void start() {
        if (!DevMode.api() || DevMcp.class.getResource("/natives/linux-x86_64/libwayfolk_mcp.so") == null) return;
        try {
            WayfolkMcp.load(NativeLoader.extract("libwayfolk_mcp.so").toString());
            int port = Integer.parseInt(System.getenv().getOrDefault("WAYFOLK_DEV_MCP_PORT", "25596"));
            WayfolkMcp.start(FabricLoader.getInstance().getGameDir().resolve("wayfolk/dev-mcp").toAbsolutePath().toString(), port);
            enabled = true;
            Runtime.getRuntime().addShutdownHook(new Thread(() -> {
                try { WayfolkMcp.stop(); }
                catch (RuntimeException e) { DevLog.info("MCP shutdown failed: " + e.getMessage()); }
            }, "Wayfolk MCP shutdown"));
            ReloadCoordinator.prepareLuaDirectory();
            cache(null);
            DevLog.info("dev MCP: http://127.0.0.1:" + port + "/mcp");
        } catch (RuntimeException | LinkageError e) {
            if (enabled) {
                try { WayfolkMcp.stop(); }
                catch (RuntimeException cleanup) { DevLog.info("MCP cleanup failed: " + cleanup.getMessage()); }
            }
            enabled = false;
            DevLog.info("dev MCP disabled: " + e.getMessage());
        }
    }

    public static boolean enabled() { return enabled; }

    public static void worldStarted(MinecraftServer server) {
        if (!enabled) return;
        activeServer = server;
        try {
            Path identity = server.getWorldPath(LevelResource.ROOT).resolve("wayfolk-world-id");
            if (!Files.exists(identity)) ReloadCoordinator.atomicWrite(identity, UUID.randomUUID().toString());
            worldId = UUID.fromString(Files.readString(identity).trim()).toString();
            previousSignals = new JsonObject();
            event("world_opened", new JsonObject());
            cache(server);
        } catch (Exception e) { failure("world identity", e.getMessage()); }
    }

    public static void worldStopped() {
        if (!enabled) return;
        event("world_closed", new JsonObject());
        for (String id : READS.keySet()) answer(id, error("unavailable", "world closed"));
        READS.clear();
        worldId = "";
        activeServer = null;
        cache(null);
    }

    public static void event(String kind, JsonObject data) {
        if (!enabled) return;
        try {
            JsonObject value = new JsonObject();
            value.addProperty("kind", kind);
            value.addProperty("worldId", worldId);
            value.addProperty("generation", ReloadCoordinator.generation());
            value.add("data", data);
            WayfolkMcp.publish(value.toString());
        } catch (RuntimeException e) { DevLog.info("MCP event failed: " + e.getMessage()); }
    }

    public static void humanChat(int entityId, String name, String text) {
        JsonObject data = new JsonObject();
        data.addProperty("player", name); data.addProperty("entityId", entityId); data.addProperty("text", text);
        event("human_chat", data);
    }

    public static void reply(String folk, String text, String trace) {
        JsonObject data = new JsonObject();
        data.addProperty("folk", folk); data.addProperty("text", text); data.addProperty("trace", trace);
        event("bot_reply", data);
    }

    public static void failure(String source, String detail) {
        JsonObject data = new JsonObject();
        data.addProperty("source", source); data.addProperty("detail", detail);
        event("runtime_failure", data);
    }

    private static JsonObject error(String kind, String detail) {
        JsonObject value = new JsonObject();
        value.addProperty("ok", false); value.addProperty("error", kind); value.addProperty("detail", detail);
        return value;
    }

    private static JsonObject success(String key, String value) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", true); result.addProperty(key, value);
        return result;
    }

    private static void answer(String id, JsonObject value) { WayfolkMcp.answer(id, value.toString()); }

    private static void cache(MinecraftServer server) {
        JsonObject value = server == null ? new JsonObject() : DevApi.cachedStatus();
        value.addProperty("worldId", worldId);
        value.addProperty("generation", ReloadCoordinator.generation());
        value.addProperty("worldAvailable", server != null && !worldId.isEmpty());
        value.addProperty("devPaused", paused);
        value.addProperty("sampledAt", System.currentTimeMillis());
        value.add("reload", ReloadCoordinator.status());
        WayfolkMcp.status(value.toString());
        lastCache = System.nanoTime();
    }

    public static String control(String action) {
        if (!enabled) return "development MCP is disabled";
        if (action.equals("pause")) paused = true;
        else if (action.equals("resume")) paused = false;
        JsonObject data = new JsonObject(); data.addProperty("paused", paused);
        event("dev_control", data);
        cache(activeServer);
        return "development work " + (paused ? "paused" : "enabled") + "; gameplay continues";
    }

    public static void tick(MinecraftServer server) {
        if (!enabled) return;
        try {
            Iterator<Map.Entry<String, Observation>> reads = READS.entrySet().iterator();
            while (reads.hasNext()) {
                var entry = reads.next();
                var read = entry.getValue();
                if (read.generation != ReloadCoordinator.generation() || ReloadCoordinator.detached()) {
                    answer(entry.getKey(), error("reloading", "observation generation changed")); reads.remove(); continue;
                }
                String result = Wayfolk.devInspectResult(read.nativeId);
                if (!result.isEmpty()) { WayfolkMcp.answer(entry.getKey(), result); reads.remove(); }
                else if (System.nanoTime() >= read.deadline) {
                    Wayfolk.devInspectCancel(read.nativeId);
                    answer(entry.getKey(), error("timeout", "observation expired")); reads.remove();
                }
            }
            for (int count = 0; count < 4; count++) {
                String request = WayfolkMcp.take();
                if (request.isEmpty()) break;
                JsonObject node = JsonParser.parseString(request).getAsJsonObject();
                String id = node.get("id").getAsString();
                try {
                    JsonObject args = node.getAsJsonObject("arguments");
                    if (worldId.isEmpty()) { answer(id, error("unavailable", "no active world")); continue; }
                    if (!args.has("worldId") || !worldId.equals(args.get("worldId").getAsString()) ||
                        !args.has("generation") || args.get("generation").getAsInt() != ReloadCoordinator.generation()) {
                        answer(id, error("stale_runtime", "refresh status before submitting a world request")); continue;
                    }
                    String tool = node.get("tool").getAsString();
                    if (tool.equals("eval_lua") || tool.equals("deploy_lua") || tool.equals("request_reload") || tool.equals("replay_message")) {
                        JsonObject lease = JsonParser.parseString(WayfolkMcp.work()).getAsJsonObject();
                        if (!lease.has("owner") || !lease.get("owner").getAsString().equals(args.get("owner").getAsString()) ||
                            lease.get("expires").getAsLong() <= System.currentTimeMillis() / 1000) {
                            answer(id, error("writer_required", "writer lease changed before dispatch")); continue;
                        }
                    }
                    if (paused && (tool.equals("eval_lua") || tool.equals("deploy_lua") || tool.equals("request_reload") || tool.equals("replay_message"))) {
                        answer(id, error("paused", "development paused by player")); continue;
                    }
                    if (ReloadCoordinator.detached()) { answer(id, error("reloading", "runtime detached")); continue; }
                    switch (tool) {
                        case "inspect" -> {
                            String name = args.get("read_tool").getAsString();
                            if (name.equals("lookup_minecraft_fact")) {
                                WayfolkMcp.answer(id, Wayfolk.devFact(args.getAsJsonObject("read_arguments").get("query").getAsString()));
                            } else {
                                long token = Wayfolk.devInspect(args.get("folk").getAsString(), name, args.get("read_arguments").toString());
                                READS.put(id, new Observation(token, ReloadCoordinator.generation(), System.nanoTime() + 9_000_000_000L));
                            }
                        }
                        case "eval_lua" -> {
                            String result = Wayfolk.evalLua(args.get("folk").getAsString(), args.get("code").getAsString());
                            answer(id, result.startsWith("error:") ? error("lua_error", result) : success("result", result));
                        }
                        case "replay_message" -> answer(id, replay(server, args.get("eventId").getAsLong()));
                        case "request_reload" -> answer(id, success("request", ReloadCoordinator.request(args.get("kind").getAsString())));
                        case "deploy_lua" -> answer(id, success("request", ReloadCoordinator.deployLua(args.getAsJsonObject("bundle"))));
                        default -> answer(id, error("unknown_tool", tool));
                    }
                } catch (RuntimeException e) { answer(id, error("request_failed", e.getMessage())); }
            }
            if (System.nanoTime() - lastCache >= 1_000_000_000L) {
                cache(server);
                JsonObject reload = ReloadCoordinator.status();
                String fingerprint = reload.get("requestId") + ":" + reload.get("phase") + ":" + reload.get("reason");
                if (!fingerprint.equals(lastReload)) { lastReload = fingerprint; event("reload_outcome", reload); }
                if (!ReloadCoordinator.detached()) emitSignals(JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject());
            }
        } catch (RuntimeException e) { DevLog.info("MCP dispatch failed: " + e.getMessage()); }
    }

    private static void emitSignals(JsonObject signals) {
        for (var folk : signals.entrySet()) {
            JsonObject current = folk.getValue().getAsJsonObject();
            JsonObject previous = previousSignals.has(folk.getKey()) ? previousSignals.getAsJsonObject(folk.getKey()) : new JsonObject();
            for (var signal : current.entrySet()) {
                if (signal.getValue().equals(previous.get(signal.getKey()))) continue;
                JsonObject data = new JsonObject(); data.addProperty("folk", folk.getKey()); data.add("value", signal.getValue());
                switch (signal.getKey()) {
                    case "requests", "homestead_blocked", "cleanup_blocked" -> data.addProperty("signal", signal.getKey());
                }
                String kind = switch (signal.getKey()) {
                    case "capability_requests" -> "capability_gap";
                    case "runtime_failure" -> "runtime_failure";
                    case "homestead_blocked", "cleanup_blocked" -> "significant_blocker";
                    default -> "request_transition";
                };
                event(kind, data);
            }
        }
        previousSignals = signals;
    }

    private static JsonObject replay(MinecraftServer server, long eventId) {
        String text = WayfolkMcp.event(eventId);
        if (text.isEmpty()) return error("event_unavailable", "event outside retained journal window");
        JsonObject event = JsonParser.parseString(text).getAsJsonObject();
        if (REPLAYED.contains(eventId) || (event.has("replayed") && event.get("replayed").getAsBoolean()))
            return error("already_replayed", "inspect the original request before sending another");
        if (!worldId.equals(event.get("worldId").getAsString()) || !event.get("kind").getAsString().equals("human_chat"))
            return error("invalid_event", "expected human_chat from this world");
        JsonObject data = event.getAsJsonObject("data");
        var player = server.getPlayerList().getPlayerByName(data.get("player").getAsString());
        if (player == null) return error("player_unavailable", "original player is offline");
        ReloadCoordinator.chat(player.getId(), player.getGameProfile().name(), data.get("text").getAsString(), player.getUUID().toString());
        REPLAYED.add(eventId);
        JsonObject replay = new JsonObject(); replay.addProperty("sourceEventId", eventId);
        event("message_replayed", replay);
        return success("result", "original message submitted");
    }
}
