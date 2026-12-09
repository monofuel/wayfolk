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
 * Loopback Streamable HTTP MCP server for off-server remote bots, powered by
 * Nim's mcport/mcp_core (`native/remote_mcp.nim`).
 *
 * Endpoint:
 *   POST http://127.0.0.1:<port>/mcp
 *   Authorization: Bearer <bot-token from wayfolk-remote.json>
 *
 * Exposes standard MCP tools with full companion parity:
 *   get_state, check_chests, run_action, queue_action, cancel_all,
 *   say, get_memory, set_memory, run_lua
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
            Thread thread = new Thread(work, "Wayfolk Remote MCP");
            thread.setDaemon(true);
            return thread;
        });

    private RemoteBots(MinecraftServer server, int port, Map<String, Bot> bots) throws IOException {
        this.server = server;
        this.bots = bots;
        this.http = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), 24);
        this.http.createContext("/mcp", this::handleMcp);
        this.http.createContext("/llms.txt", this::handleLlmsTxt);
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
            LOGGER.info("wayfolk: remote MCP listening on http://127.0.0.1:{}/mcp", port);
        } catch (IOException | RuntimeException e) {
            LOGGER.error("wayfolk: remote MCP startup failed", e);
            stop();
        }
    }

    public static void stop() {
        if (installed == null) return;
        installed.close();
        installed = null;
    }

    /** Starts an isolated loopback RemoteBots MCP server on an ephemeral port for integration tests. */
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

    private Bot authenticate(String authHeader) {
        if (authHeader == null || authHeader.isEmpty()) return null;
        byte[] candidate = digest(authHeader);
        Bot matched = null;
        for (Bot bot : bots.values()) {
            if (MessageDigest.isEqual(bot.authorization, candidate)) {
                matched = bot;
            }
        }
        return matched;
    }

    private String onServerString(Supplier<String> task) {
        try {
            return server.submit(task).get(10, TimeUnit.SECONDS);
        } catch (Exception e) {
            return errorJson(e.getMessage() == null ? e.toString() : e.getMessage());
        }
    }

    private void handleLlmsTxt(HttpExchange exchange) throws IOException {
        try (exchange) {
            if (!"GET".equals(exchange.getRequestMethod())) {
                respond(exchange, 405, errorJson("method not allowed; use GET /llms.txt"));
                return;
            }
            if (ReloadCoordinator.detached()) {
                respond(exchange, 503, errorJson("runtime reloading"));
                return;
            }
            String text = Wayfolk.remoteLlmsTxt();
            byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
            exchange.getResponseHeaders().set("Cache-Control", "no-store");
            exchange.sendResponseHeaders(200, bytes.length);
            exchange.getResponseBody().write(bytes);
        } catch (Exception e) {
            respond(exchange, 500, errorJson(e.getMessage() == null ? e.toString() : e.getMessage()));
        }
    }

    private void handleMcp(HttpExchange exchange) throws IOException {
        try (exchange) {
            if (!"/mcp".equals(exchange.getRequestURI().getRawPath())) {
                respond(exchange, 404, errorJson("not found"));
                return;
            }
            if (!"POST".equals(exchange.getRequestMethod())) {
                respond(exchange, 405, errorJson("method not allowed; use POST /mcp"));
                return;
            }
            if (exchange.getRequestHeaders().getFirst("Origin") != null) {
                respond(exchange, 403, errorJson("browser origin forbidden"));
                return;
            }
            Bot bot = authenticate(exchange.getRequestHeaders().getFirst("Authorization"));
            if (bot == null) {
                respond(exchange, 401, errorJson("unauthorized"));
                return;
            }
            if (ReloadCoordinator.detached()) {
                respond(exchange, 503, errorJson("runtime reloading"));
                return;
            }
            String body = readBody(exchange);
            String reply = onServerString(() -> {
                String hostData = "";
                try {
                    JsonObject rpc = JsonParser.parseString(body).getAsJsonObject();
                    if (rpc.has("method") && "tools/call".equals(rpc.get("method").getAsString())
                            && rpc.has("params") && rpc.get("params").isJsonObject()) {
                        JsonObject params = rpc.getAsJsonObject("params");
                        String toolName = params.has("name") ? params.get("name").getAsString() : "";
                        JsonObject args = params.has("arguments") && params.get("arguments").isJsonObject()
                            ? params.getAsJsonObject("arguments") : new JsonObject();
                        if ("get_state".equals(toolName)) {
                            long after = args.has("after") && args.get("after").isJsonPrimitive()
                                ? args.get("after").getAsLong() : 0L;
                            hostData = stateJson(bot, after).toString();
                        } else if ("check_chests".equals(toolName)) {
                            String item = args.has("item") && args.get("item").isJsonPrimitive()
                                ? args.get("item").getAsString() : "";
                            hostData = chestsJson(bot, item).toString();
                        }
                    }
                } catch (RuntimeException ignored) {}
                return Wayfolk.remoteMcp(bot.name, bot.lease, body, hostData);
            });
            if (reply == null || reply.isEmpty()) {
                exchange.sendResponseHeaders(204, -1);
            } else {
                respond(exchange, 200, reply);
            }
        } catch (Exception e) {
            respond(exchange, 400, errorJson(e.getMessage() == null ? e.toString() : e.getMessage()));
        }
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
