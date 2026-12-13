package dev.monofuel.wayfolk;

import com.google.gson.Gson;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.logging.LogUtils;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;
import net.minecraft.ChatFormatting;
import net.minecraft.commands.CommandSource;
import net.minecraft.commands.CommandSourceStack;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import org.slf4j.Logger;

/**
 * Development API for coding agents: a JSON HTTP server on 127.0.0.1 that can
 * inspect and drive the running game. Only started in dev mode.
 */
public final class DevApi {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final Gson GSON = new Gson();
    private static final int TIMEOUT_SECONDS = 10;

    private static HttpServer http;
    private static ExecutorService executor;
    private static MinecraftServer server;
    private static volatile JsonObject cachedStatus = new JsonObject();
    private static volatile long statusTime;

    private DevApi() {}

    private static final class HttpError extends RuntimeException {
        final int status;

        HttpError(int status, String message) {
            super(message);
            this.status = status;
        }
    }

    public static void start(MinecraftServer mc) {
        server = mc;
        updateStatus();
        int port = Integer.parseInt(System.getenv().getOrDefault("WAYFOLK_DEV_PORT", "25595"));
        try {
            http = HttpServer.create(new InetSocketAddress("127.0.0.1", port), 0);
        } catch (IOException e) {
            LOGGER.error("wayfolk: dev API could not bind 127.0.0.1:{}", port, e);
            return;
        }
        route("/status", "GET", ex -> cachedStatus());
        route("/reload/status", "GET", ex -> ReloadCoordinator.status());
        route("/logs", "GET", ex -> logs(ex));
        route("/command", "POST", ex -> {
            String command = field(body(ex), "command");
            return onServer(() -> command(command));
        });
        route("/chat", "POST", ex -> {
            JsonObject req = body(ex);
            String from = field(req, "from");
            String text = field(req, "text");
            String to = req.has("to") ? req.get("to").getAsString() : "";
            return onServer(() -> chat(from, text, to));
        });
        route("/lua", "POST", ex -> {
            JsonObject req = body(ex);
            String folk = field(req, "folk");
            String code = field(req, "code");
            return onServer(() -> result(ReloadCoordinator.detached() ? "error: bot runtime paused for reload"
                : dev.monofuel.wayfolk.nim.Wayfolk.evalLua(folk, code)));
        });
        route("/reload/native", "POST", ex -> result(ReloadCoordinator.request("native")));
        route("/reload/lua", "POST", ex -> result(ReloadCoordinator.request("lua")));
        route("/racha/inbox", "GET", ex -> RachaBridge.inbox(queryLong(ex, "after", 0)));
        route("/racha/wait", "GET", ex -> RachaBridge.waitForNext(
            queryLong(ex, "after", 0), (int) queryLong(ex, "timeout", 45)));
        route("/racha/reply", "POST", ex -> {
            JsonObject req = body(ex);
            String text = field(req, "text");
            long id = req.has("id") ? req.get("id").getAsLong() : 0;
            boolean speak = !req.has("speak") || req.get("speak").getAsBoolean();
            String playerOverride = req.has("player") ? req.get("player").getAsString() : "";
            String botOverride = req.has("bot") ? req.get("bot").getAsString() : "";
            return onServer(() -> rachaReply(id, playerOverride, botOverride, text, speak));
        });
        executor = Executors.newFixedThreadPool(4, r -> {
            Thread t = new Thread(r, "wayfolk-dev-api");
            t.setDaemon(true);
            return t;
        });
        http.setExecutor(executor);
        http.start();
        DevLog.info("dev API on http://127.0.0.1:" + port);
    }

    public static boolean isRunning() {
        return http != null;
    }

    public static void stop() {
        if (http != null) {
            http.stop(0);
            http = null;
        }
        if (executor != null) {
            executor.shutdownNow();
            executor = null;
        }
        server = null;
    }

    private interface Handler {
        JsonObject handle(HttpExchange ex) throws IOException;
    }

    private static void route(String path, String method, Handler handler) {
        http.createContext(path, ex -> {
            int status = 200;
            JsonObject out;
            try {
                if (!ex.getRequestMethod().equals(method)) {
                    throw new HttpError(405, path + " expects " + method);
                }
                out = handler.handle(ex);
            } catch (HttpError e) {
                status = e.status;
                out = error(e.getMessage());
            } catch (Exception e) {
                status = 500;
                out = error(e.toString());
            }
            byte[] bytes = GSON.toJson(out).getBytes(StandardCharsets.UTF_8);
            ex.getResponseHeaders().set("Content-Type", "application/json");
            ex.sendResponseHeaders(status, bytes.length);
            try (OutputStream os = ex.getResponseBody()) {
                os.write(bytes);
            }
        });
    }

    private static JsonObject onServer(Supplier<JsonObject> work) {
        MinecraftServer mc = server;
        if (mc == null) {
            throw new HttpError(503, "server not running");
        }
        try {
            return mc.submit(work).get(TIMEOUT_SECONDS, TimeUnit.SECONDS);
        } catch (java.util.concurrent.ExecutionException e) {
            Throwable cause = e.getCause();
            if (cause instanceof HttpError he) {
                throw he;
            }
            throw new HttpError(500, String.valueOf(cause));
        } catch (Exception e) {
            throw new HttpError(504, "timed out waiting for the server thread");
        }
    }

    private static JsonObject body(HttpExchange ex) throws IOException {
        String text = new String(ex.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
        try {
            return JsonParser.parseString(text).getAsJsonObject();
        } catch (RuntimeException e) {
            throw new HttpError(400, "body must be a JSON object");
        }
    }

    private static String field(JsonObject obj, String name) {
        if (!obj.has(name) || !obj.get(name).isJsonPrimitive()) {
            throw new HttpError(400, "missing string field \"" + name + "\"");
        }
        return obj.get(name).getAsString();
    }

    private static JsonObject error(String message) {
        JsonObject o = new JsonObject();
        o.addProperty("error", message);
        return o;
    }

    private static JsonObject result(String text) {
        JsonObject o = new JsonObject();
        o.addProperty("result", text);
        return o;
    }

    private static JsonObject status() {
        JsonObject o = new JsonObject();
        o.addProperty("tick", server.getTickCount());
        JsonArray folks = new JsonArray();
        JsonArray players = new JsonArray();
        for (ServerPlayer p : server.getPlayerList().getPlayers()) {
            JsonObject e = new JsonObject();
            e.addProperty("name", p.getGameProfile().getName());
            if (p instanceof FolkPlayer folk) e.addProperty("identity", folk.identityName());
            e.addProperty("id", p.getId());
            e.addProperty("x", p.getX());
            e.addProperty("y", p.getY());
            e.addProperty("z", p.getZ());
            e.addProperty("health", p.getHealth());
            (p instanceof FolkPlayer ? folks : players).add(e);
        }
        o.add("folks", folks);
        o.add("players", players);
        o.addProperty("bridge", Bridge.stats());
        o.addProperty("nativeReload", DevMode.nativeReload());
        o.addProperty("nativeGeneration", DevMode.generation());
        o.add("reload", ReloadCoordinator.status());
        return o;
    }

    public static void updateStatus() {
        if (server == null) return;
        cachedStatus = status();
        statusTime = System.nanoTime();
    }

    static JsonObject cachedStatus() {
        JsonObject value = cachedStatus.deepCopy();
        value.add("reload", ReloadCoordinator.status());
        value.addProperty("statusAgeMs", TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - statusTime));
        return value;
    }

    private static JsonObject logs(HttpExchange ex) {
        long since = 0;
        String query = ex.getRequestURI().getRawQuery();
        if (query != null) {
            for (String part : query.split("&")) {
                String[] kv = part.split("=", 2);
                if (kv.length == 2 && kv[0].equals("since")) {
                    try {
                        since = Long.parseLong(URLDecoder.decode(kv[1], StandardCharsets.UTF_8));
                    } catch (NumberFormatException e) {
                        throw new HttpError(400, "since must be a number");
                    }
                }
            }
        }
        JsonArray lines = new JsonArray();
        long last = since;
        for (DevLog.Entry e : DevLog.since(since)) {
            JsonObject line = new JsonObject();
            line.addProperty("seq", e.seq());
            line.addProperty("millis", e.millis());
            line.addProperty("line", e.line());
            lines.add(line);
            last = e.seq();
        }
        JsonObject o = new JsonObject();
        o.add("lines", lines);
        o.addProperty("next", last);
        return o;
    }

    private static JsonObject command(String command) {
        List<String> output = new ArrayList<>();
        CommandSource capture = new CommandSource() {
            @Override
            public void sendSystemMessage(Component message) {
                output.add(message.getString());
            }

            @Override
            public boolean acceptsSuccess() {
                return true;
            }

            @Override
            public boolean acceptsFailure() {
                return true;
            }

            @Override
            public boolean shouldInformAdmins() {
                return false;
            }
        };
        CommandSourceStack source = server.createCommandSourceStack().withSource(capture).withPermission(4);
        String line = command.startsWith("/") ? command.substring(1) : command;
        int code = server.getCommands().performPrefixedCommand(source, line);
        DevLog.info("dev API command: /" + line);
        JsonObject o = new JsonObject();
        o.addProperty("result", code);
        JsonArray out = new JsonArray();
        output.forEach(out::add);
        o.add("output", out);
        return o;
    }

    private static JsonObject chat(String from, String text, String to) {
        ServerPlayer player = server.getPlayerList().getPlayerByName(from);
        if (player instanceof FolkPlayer) {
            throw new HttpError(400, from + " is a bot");
        }
        int senderId = player == null ? -1 : player.getId();
        if (player == null) {
            boolean allowed = java.util.Arrays.stream(server.getPlayerList().getWhiteListNames()).anyMatch(from::equals);
            if (!allowed) throw new HttpError(400, from + " is neither online nor whitelisted");
        } else if (to.isEmpty()) {
            Folks.broadcastChat(server, player, text);
        }
        var profile = player == null ? server.getProfileCache().get(from).orElseThrow()
            : player.getGameProfile();
        if (!to.isEmpty()) {
            FolkPlayer target = Folks.get(to);
            if (target == null) throw new HttpError(400, to + " is not a live bot");
            ReloadCoordinator.privateChat(target.identityName(), senderId, from, text, profile.getId().toString());
            return result("private message submitted");
        }
        DevLog.info("chat <" + from + "> " + text + " (dev API" + (player == null ? ", offline" : "") + ")");
        DevMcp.humanChat(senderId, from, text);
        ReloadCoordinator.chat(senderId, from, text, profile.getId().toString());
        return result("sent");
    }

    private static long queryLong(HttpExchange ex, String name, long defaultValue) {
        String query = ex.getRequestURI().getRawQuery();
        if (query == null) return defaultValue;
        for (String part : query.split("&")) {
            String[] kv = part.split("=", 2);
            if (kv.length == 2 && kv[0].equals(name)) {
                try {
                    return Long.parseLong(URLDecoder.decode(kv[1], StandardCharsets.UTF_8));
                } catch (NumberFormatException e) {
                    throw new HttpError(400, name + " must be a number");
                }
            }
        }
        return defaultValue;
    }

    private static JsonObject rachaReply(long id, String playerOverride, String botOverride, String text, boolean speak) {
        RachaBridge.Message msg = RachaBridge.find(id);
        String playerUuid = !playerOverride.isBlank() ? playerOverride : (msg != null ? msg.playerUuid() : "");
        String bot = !botOverride.isBlank() ? botOverride : (msg != null ? msg.bot() : "Wayfarer");
        if (playerUuid.isBlank()) {
            // Fall back to the first online non-bot player if no voice message has arrived yet.
            for (ServerPlayer p : server.getPlayerList().getPlayers()) {
                if (!(p instanceof FolkPlayer)) {
                    playerUuid = p.getUUID().toString();
                    break;
                }
            }
        }
        if (playerUuid.isBlank()) {
            throw new HttpError(400, "no target player UUID (provide 'player' or wait for a Hey Racha voice turn)");
        }
        UUID uuid;
        try {
            uuid = UUID.fromString(playerUuid);
        } catch (IllegalArgumentException e) {
            throw new HttpError(400, "invalid player UUID: " + playerUuid);
        }
        Folks.clearThinking(server, bot, playerUuid);
        ServerPlayer player = server.getPlayerList().getPlayer(uuid);
        if (player != null && !(player instanceof FolkPlayer)) {
            player.sendSystemMessage(Component.literal("[Racha] " + text).withStyle(ChatFormatting.LIGHT_PURPLE));
            Folks.flashHud(player, "Racha", text, ChatFormatting.LIGHT_PURPLE);
        }
        Voice.reply(bot + "|Racha", playerUuid, text, speak);
        DevLog.info("voice: racha reply to " + playerUuid + " (speak=" + speak + ")");
        JsonObject out = new JsonObject();
        out.addProperty("ok", true);
        out.addProperty("playerUuid", playerUuid);
        out.addProperty("bot", bot);
        return out;
    }
}
