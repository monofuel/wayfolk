package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.logging.LogUtils;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.MinecraftServer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.storage.LevelResource;
import org.slf4j.Logger;

/**
 * Thin loopback HTTP bridge giving off-server controllers full feature parity
 * with local companions: same FolkPlayer, same Nim primitives, same Lua engine.
 *
 * Routes (Bearer token auth per bot from wayfolk-remote.json):
 *   GET  /v1/bots/{name}/state[?after=ID] - position, vitals, inventory, survival, runtime, chat inbox
 *   GET  /v1/bots/{name}/chests[?item=..] - ordinary loaded chest counts & labeled locations
 *   POST /v1/bots/{name}/action           - invoke any unified Nim/Lua bot action JSON
 *   POST /v1/bots/{name}/queue            - push a multi-step action onto the persistent FIFO queue
 *   POST /v1/bots/{name}/cancel           - stop active task, clear FIFO queue, cancel background jobs
 *   POST /v1/bots/{name}/say              - send a public or private (UUID recipient) chat reply
 *   GET|POST /v1/bots/{name}/memory       - read or update persistent bot memory JSON
 *   POST /v1/bots/{name}/lua              - eval or replace the bot's Lua policy
 */
public final class RemoteBots implements AutoCloseable {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final int MAX_BODY = 65536;
    private static final int MAX_MESSAGES = 32;
    private static RemoteBots installed;

    private record InboxEvent(long id, String sender, String actor, String recipient, String text, BlockPos position) {
        JsonObject json() {
            var event = new JsonObject();
            event.addProperty("id", id);
            event.addProperty("sender", sender);
            event.addProperty("actor", actor);
            event.addProperty("recipient", recipient);
            event.addProperty("text", text);
            if (position != null) {
                var pos = new JsonObject();
                pos.addProperty("x", position.getX());
                pos.addProperty("y", position.getY());
                pos.addProperty("z", position.getZ());
                event.add("position", pos);
            }
            return event;
        }
    }

    private static final class Bot {
        final String name;
        final byte[] authorization;
        final String lease = UUID.randomUUID().toString();
        final ArrayDeque<InboxEvent> messages = new ArrayDeque<>();
        long messageSequence;

        Bot(String name, String token) {
            this.name = name;
            this.authorization = digest("Bearer " + token);
        }
    }

    private final MinecraftServer server;
    private final Map<String, Bot> bots;
    private final HttpServer http;
    private final ThreadPoolExecutor requests = new ThreadPoolExecutor(
        4, 4, 0, TimeUnit.SECONDS, new ArrayBlockingQueue<>(24),
        work -> {
            Thread thread = new Thread(work, "Wayfolk Remote HTTP");
            thread.setDaemon(true);
            return thread;
        });

    private RemoteBots(MinecraftServer server, int port, Map<String, Bot> bots) throws IOException {
        this.server = server;
        this.bots = bots;
        this.http = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), 24);
        this.http.createContext("/v1/bots/", this::handle);
        this.http.setExecutor(requests);
        this.http.start();
    }

    public static void start(MinecraftServer server) {
        Path config = server.getWorldPath(LevelResource.ROOT).resolve("wayfolk-remote.json");
        if (installed != null || !Files.isRegularFile(config)) return;
        try {
            if (Files.size(config) > 16384) throw new IOException("remote configuration is too large");
            JsonObject doc = JsonParser.parseString(Files.readString(config)).getAsJsonObject();
            int port = doc.get("port").getAsInt();
            JsonObject names = doc.getAsJsonObject("bots");
            if (port < 1024 || port > 65535 || names.size() == 0 || names.size() > Bridge.MAX_FOLKS - Folks.names().size()) {
                throw new IOException("invalid remote port or insufficient free bot slots");
            }
            Map<String, Bot> configured = new LinkedHashMap<>();
            for (var entry : names.entrySet()) {
                String name = entry.getKey();
                String token = entry.getValue().getAsString();
                if (!name.matches("[A-Za-z0-9_]{1,16}") || token.length() < 16 || token.length() > 256) {
                    throw new IOException("invalid remote bot name or token");
                }
                configured.put(name, new Bot(name, token));
            }
            installed = new RemoteBots(server, port, configured);
            for (Bot bot : configured.values()) {
                if (Folks.get(bot.name) == null) Folks.spawn(server, bot.name);
                Wayfolk.remoteControl(bot.name, bot.lease, "enable", "", "");
            }
            LOGGER.info("wayfolk: remote API listening on http://127.0.0.1:{}/v1/bots/", port);
        } catch (IOException | RuntimeException e) {
            LOGGER.error("wayfolk: remote API startup failed", e);
            stop();
        }
    }

    public static void stop() {
        if (installed == null) return;
        installed.close();
        installed = null;
    }

    /** Starts an isolated loopback RemoteBots HTTP server on an ephemeral port for integration tests. */
    public static int startForTest(MinecraftServer server, String botName, String token) throws IOException {
        stop();
        Map<String, Bot> configured = new LinkedHashMap<>();
        Bot bot = new Bot(botName, token);
        configured.put(botName, bot);
        installed = new RemoteBots(server, 0, configured);
        if (Folks.get(botName) == null) Folks.spawn(server, botName);
        Wayfolk.remoteControl(bot.name, bot.lease, "enable", "", "");
        return installed.http.getAddress().getPort();
    }

    /** Appends an inbound chat message directly for deterministic integration tests. */
    public static void injectMessageForTest(String botName, String sender, String actor, String recipient, String text) {
        if (installed == null) return;
        Bot bot = installed.bots.get(botName);
        if (bot != null) append(bot, sender, actor, recipient, text);
    }

    @Override
    public void close() {
        http.stop(0);
        requests.shutdownNow();
    }

    static void tick(MinecraftServer server) {}

    static void addressed(String sender, String actor, String message) {
        if (installed == null) return;
        String line = message.strip();
        int split = line.indexOf(' ');
        if (split <= 0) return;
        String address = line.substring(0, split).toLowerCase(Locale.ROOT);
        if (address.startsWith("@")) address = address.substring(1);
        if (address.endsWith(",") || address.endsWith(":")) address = address.substring(0, address.length() - 1);
        for (Bot bot : installed.bots.values()) {
            if (address.equals(bot.name.toLowerCase(Locale.ROOT))) {
                append(bot, sender, actor, "", line.substring(split + 1).strip());
                return;
            }
        }
    }

    static boolean privateMessage(String name, String sender, String recipient, String text) {
        Bot bot = installed == null ? null : installed.bots.get(name);
        if (bot == null) return false;
        append(bot, sender, recipient, recipient, text);
        return true;
    }

    private static void append(Bot bot, String sender, String actor, String recipient, String text) {
        if (text.isBlank() || text.length() > 1024) return;
        synchronized (bot.messages) {
            if (bot.messages.size() == MAX_MESSAGES) bot.messages.removeFirst();
            bot.messages.addLast(new InboxEvent(++bot.messageSequence, sender, actor, recipient, text, null));
        }
    }

    private JsonObject onServer(Supplier<JsonObject> task) {
        try {
            return server.submit(task).get(10, TimeUnit.SECONDS);
        } catch (Exception e) {
            var err = new JsonObject();
            err.addProperty("ok", false);
            err.addProperty("error", e.getMessage() == null ? e.toString() : e.getMessage());
            return err;
        }
    }

    private void handle(HttpExchange exchange) throws IOException {
        try (exchange) {
            String[] path = exchange.getRequestURI().getRawPath().split("/", -1);
            Bot bot = path.length >= 4 ? bots.get(path[3]) : null;
            String auth = exchange.getRequestHeaders().getFirst("Authorization");
            if (bot == null || auth == null || !MessageDigest.isEqual(bot.authorization, digest(auth))) {
                respond(exchange, 401, errorJson("unauthorized"));
                return;
            }
            if (ReloadCoordinator.detached()) {
                respond(exchange, 503, errorJson("runtime reloading"));
                return;
            }
            String method = exchange.getRequestMethod();
            String endpoint = path.length >= 5 ? path[4] : "state";
            String rawQuery = exchange.getRequestURI().getRawQuery();
            if (method.equals("GET") && endpoint.equals("state")) {
                long after = parseLongParam(rawQuery, "after", 0L);
                respond(exchange, 200, onServer(() -> stateJson(bot, after)).toString());
            } else if (method.equals("GET") && endpoint.equals("chests")) {
                String item = parseStringParam(rawQuery, "item");
                respond(exchange, 200, onServer(() -> chestsJson(bot, item)).toString());
            } else if (method.equals("POST") && endpoint.equals("action")) {
                String body = readBody(exchange);
                respond(exchange, 200, onServer(() -> {
                    String recipient = "";
                    try {
                        JsonObject parsed = JsonParser.parseString(body).getAsJsonObject();
                        if (parsed.has("recipient") && parsed.get("recipient").isJsonPrimitive()) {
                            recipient = parsed.get("recipient").getAsString();
                        }
                    } catch (RuntimeException ignored) {}
                    String out = Wayfolk.remoteControl(bot.name, bot.lease, "action", recipient, body);
                    return JsonParser.parseString(out).getAsJsonObject();
                }).toString());
            } else if (method.equals("POST") && endpoint.equals("queue")) {
                String body = readBody(exchange);
                respond(exchange, 200, onServer(() -> {
                    String out = Wayfolk.remoteControl(bot.name, bot.lease, "queue", "", body);
                    return JsonParser.parseString(out).getAsJsonObject();
                }).toString());
            } else if (method.equals("POST") && endpoint.equals("cancel")) {
                respond(exchange, 200, onServer(() -> {
                    String out = Wayfolk.remoteControl(bot.name, bot.lease, "cancel", "", "");
                    return JsonParser.parseString(out).getAsJsonObject();
                }).toString());
            } else if (method.equals("POST") && endpoint.equals("say")) {
                String body = readBody(exchange);
                respond(exchange, 200, onServer(() -> {
                    String out = Wayfolk.remoteControl(bot.name, bot.lease, "say", "", body);
                    return JsonParser.parseString(out).getAsJsonObject();
                }).toString());
            } else if (endpoint.equals("memory") && (method.equals("GET") || method.equals("POST"))) {
                String body = method.equals("POST") ? readBody(exchange) : "";
                respond(exchange, 200, onServer(() -> {
                    String out = Wayfolk.remoteControl(bot.name, bot.lease, "memory", "", body);
                    return JsonParser.parseString(out).getAsJsonObject();
                }).toString());
            } else if (method.equals("POST") && endpoint.equals("lua")) {
                String body = readBody(exchange);
                respond(exchange, 200, onServer(() -> runLua(bot, body)).toString());
            } else {
                respond(exchange, 404, errorJson("unknown endpoint"));
            }
        } catch (Exception e) {
            respond(exchange, 400, errorJson(e.getMessage() == null ? e.toString() : e.getMessage()));
        }
    }

    private static String parseStringParam(String rawQuery, String key) {
        if (rawQuery == null || rawQuery.isEmpty()) return "";
        for (String pair : rawQuery.split("&")) {
            int eq = pair.indexOf('=');
            String k = eq >= 0 ? pair.substring(0, eq) : pair;
            if (k.equals(key) && eq >= 0) {
                return java.net.URLDecoder.decode(pair.substring(eq + 1), StandardCharsets.UTF_8);
            }
        }
        return "";
    }

    private static long parseLongParam(String rawQuery, String key, long fallback) {
        String raw = parseStringParam(rawQuery, key);
        if (raw.isEmpty()) return fallback;
        try { return Long.parseLong(raw); }
        catch (NumberFormatException ignored) { return fallback; }
    }

    private JsonObject stateJson(Bot bot, long afterMessageId) {
        var out = new JsonObject();
        FolkPlayer folk = Folks.get(bot.name);
        if (folk == null) {
            out.addProperty("ok", false);
            out.addProperty("online", false);
            return out;
        }
        out.addProperty("ok", true);
        out.addProperty("online", true);
        out.addProperty("bot", bot.name);
        out.addProperty("dimension", folk.level().dimension().location().toString());
        out.addProperty("x", folk.getX());
        out.addProperty("y", folk.getY());
        out.addProperty("z", folk.getZ());
        out.addProperty("health", folk.getHealth());
        out.addProperty("maxHealth", folk.getMaxHealth());
        out.addProperty("food", folk.getFoodData().getFoodLevel());
        out.addProperty("saturation", folk.getFoodData().getSaturationLevel());
        out.addProperty("experienceLevel", folk.experienceLevel);
        out.addProperty("inWater", folk.isInWater());
        out.addProperty("riding", folk.isPassenger());
        var inv = new JsonArray();
        for (int i = 0; i < folk.getInventory().items.size(); i++) {
            ItemStack s = folk.getInventory().items.get(i);
            if (s.isEmpty()) continue;
            var entry = new JsonObject();
            entry.addProperty("slot", i);
            entry.addProperty("item", BuiltInRegistries.ITEM.getKey(s.getItem()).getPath());
            entry.addProperty("count", s.getCount());
            entry.addProperty("enchanted", s.isEnchanted());
            entry.addProperty("custom", Survival.custom(s));
            inv.add(entry);
        }
        out.add("inventory", inv);
        out.add("survival", JsonParser.parseString(Survival.inspect(folk)));
        out.add("runtime", JsonParser.parseString(Wayfolk.remoteControl(bot.name, bot.lease, "status", "", "")));
        var msgs = new JsonArray();
        long lastId;
        synchronized (bot.messages) {
            lastId = bot.messageSequence;
            for (InboxEvent ev : bot.messages) {
                if (ev.id > afterMessageId) msgs.add(ev.json());
            }
        }
        out.addProperty("lastMessageId", lastId);
        out.add("messages", msgs);
        return out;
    }

    private JsonObject chestsJson(Bot bot, String item) {
        FolkPlayer folk = Folks.get(bot.name);
        if (folk == null) {
            var err = new JsonObject();
            err.addProperty("ok", false);
            err.addProperty("error", "bot offline");
            return err;
        }
        var out = LoadedChests.counts(folk, item);
        out.add("locations", LoadedChests.destinations(folk).get("chests"));
        return out;
    }

    private JsonObject runLua(Bot bot, String body) {
        var req = JsonParser.parseString(body).getAsJsonObject();
        String code = req.get("code").getAsString();
        boolean replace = req.has("replace") && req.get("replace").getAsBoolean();
        var out = new JsonObject();
        if (replace) {
            String err = Wayfolk.setPolicy(bot.name, code);
            out.addProperty("ok", err.isEmpty());
            if (!err.isEmpty()) out.addProperty("error", err);
        } else {
            String res = Wayfolk.evalLua(bot.name, code);
            out.addProperty("ok", !res.startsWith("error:"));
            out.addProperty("result", res);
        }
        return out;
    }

    private static String readBody(HttpExchange exchange) throws IOException {
        byte[] bytes = exchange.getRequestBody().readNBytes(MAX_BODY + 1);
        if (bytes.length > MAX_BODY) throw new IOException("request body exceeds 64 KiB");
        return new String(bytes, StandardCharsets.UTF_8);
    }

    private static byte[] digest(String value) {
        try { return MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8)); }
        catch (NoSuchAlgorithmException e) { throw new AssertionError(e); }
    }

    private static String errorJson(String message) {
        var obj = new JsonObject();
        obj.addProperty("ok", false);
        obj.addProperty("error", message);
        return obj.toString();
    }

    private static void respond(HttpExchange exchange, int code, String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().set("Content-Type", "application/json");
        exchange.getResponseHeaders().set("Cache-Control", "no-store");
        exchange.sendResponseHeaders(code, bytes.length);
        exchange.getResponseBody().write(bytes);
    }
}
