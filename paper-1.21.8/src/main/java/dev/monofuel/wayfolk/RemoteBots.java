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
import java.util.HexFormat;
import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import org.slf4j.Logger;
import net.minecraft.server.MinecraftServer;
import net.minecraft.core.BlockPos;
import net.minecraft.world.level.GameType;
import net.minecraft.world.level.storage.LevelResource;

/** Opt-in loopback host transport. Lua planning and execution stay in native Wayfolk. */
public final class RemoteBots implements AutoCloseable {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final int MAX_SCRIPT = 8192;
    private static final int MAX_RECEIPTS = 4096;
    private static final int MAX_MESSAGES = 16;
    private static RemoteBots installed;

    private record InboxEvent(long id, String sender, String actor, String recipient, String text, BlockPos position) {
        JsonObject json() {
            var event = new JsonObject();
            event.addProperty("id", id);
            event.addProperty("sender", sender);
            event.addProperty("text", text);
            event.addProperty("actor", actor);
            event.addProperty("recipient", recipient);
            event.addProperty("authority", "unowned");
            if (position != null) {
                var observed = new JsonObject();
                observed.addProperty("x", position.getX());
                observed.addProperty("y", position.getY());
                observed.addProperty("z", position.getZ());
                event.add("position", observed);
            }
            return event;
        }
    }

    private static final class Work {
        final String id, source;
        final InboxEvent event;
        volatile String reply;
        volatile boolean cancellation, terminal;
        boolean started, cancelSent;

        Work(String id, String source, InboxEvent event) {
            this.id = id;
            this.source = source;
            this.event = event;
            reply = receipt(id, "queued", "").toString();
        }
    }

    private static final class Bot {
        final String name;
        final byte[] authorization;
        final Path receipts;
        final String lease = UUID.randomUUID().toString();
        final ArrayDeque<InboxEvent> messages = new ArrayDeque<>();
        volatile Map<Long, InboxEvent> inbox = Map.of();
        volatile String view;
        volatile String inboxView;
        volatile boolean online;
        volatile Work work;
        int entityId;
        long messageSequence;

        Bot(String name, String token, Path receipts) {
            this.name = name;
            authorization = digest("Bearer " + token);
            this.receipts = receipts;
            view = receipt("", "offline", "").toString();
            inboxView = view;
        }
    }

    private final Map<String, Bot> bots;
    private final HttpServer http;
    private final ThreadPoolExecutor requests = executor(4, 24, "Wayfolk Remote HTTP");
    private final ThreadPoolExecutor writes = executor(1, Bridge.MAX_FOLKS, "Wayfolk Remote receipts");

    private static ThreadPoolExecutor executor(int parallelism, int queued, String name) {
        return new ThreadPoolExecutor(parallelism, parallelism, 0, TimeUnit.SECONDS,
            new ArrayBlockingQueue<>(queued), work -> {
                Thread thread = new Thread(work, name);
                thread.setDaemon(true);
                return thread;
            });
    }

    private RemoteBots(int port, Map<String, Bot> bots) throws IOException {
        this.bots = bots;
        http = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), 24);
        http.createContext("/v1/bots/", this::handle);
        http.setExecutor(requests);
        http.start();
    }

    public static void start(MinecraftServer server) {
        Path root = server.getWorldPath(LevelResource.ROOT);
        Path config = root.resolve("wayfolk-remote.json");
        if (installed != null || !Files.isRegularFile(config)) return;
        try {
            if (Files.size(config) > 16384) throw new IOException("remote configuration is too large");
            JsonObject document = JsonParser.parseString(Files.readString(config)).getAsJsonObject();
            int port = document.get("port").getAsInt();
            JsonObject names = document.getAsJsonObject("bots");
            if (port < 1024 || port > 65535 || names.size() == 0 || names.size() > Bridge.MAX_FOLKS - Folks.names().size()) {
                throw new IOException("invalid remote port or insufficient free bot slots");
            }
            Map<String, Bot> configured = new LinkedHashMap<>();
            var seenNames = new java.util.HashSet<String>();
            var seenTokens = new java.util.HashSet<String>();
            for (var entry : names.entrySet()) {
                String name = entry.getKey();
                String token = entry.getValue().getAsString();
                if (!name.matches("[A-Za-z0-9_]{1,16}") || token.length() < 32 || token.length() > 256
                        || !token.matches("[A-Za-z0-9_~-]+") || !seenTokens.add(token)
                        || !seenNames.add(name.toLowerCase(java.util.Locale.ROOT)) || Folks.get(name) != null
                        || configOwner(name)) {
                    throw new IOException("remote configuration needs distinct tokens and dedicated, unowned bot names");
                }
                configured.put(name, new Bot(name, token, root.resolve("wayfolk-remote-receipts").resolve(name)));
            }
            installed = new RemoteBots(port, configured);
            for (Bot bot : installed.bots.values()) {
                if (Folks.spawn(server, bot.name)) installed.bind(bot, Folks.get(bot.name));
            }
            LOGGER.info("wayfolk: remote protocol listening on loopback port {}", port);
        } catch (IOException | RuntimeException e) {
            // Errors in an optional control service must leave ordinary companions available.
            LOGGER.error("wayfolk: remote protocol configuration or dedicated bot bind failed", e);
            stop();
        }
    }

    private static boolean configOwner(String name) {
        return !"unowned".equals(Wayfolk.authority(name, ""));
    }

    private void bind(Bot bot, FolkPlayer player) {
        try {
            if (player == null || !player.identityName().equals(bot.name)
                    || player.gameMode.getGameModeForPlayer() != GameType.SURVIVAL || configOwner(bot.name)) {
                throw new IllegalStateException("remote bot needs its own survival actor");
            }
            control(bot, "enable", "", "");
            bot.entityId = player.getId();
            refresh(bot, player);
        } catch (RuntimeException e) {
            // A configured actor must never fall through to autonomous local work.
            if (player != null && player.identityName().equals(bot.name)) Folks.despawn(player.level().getServer(), bot.name);
            throw e;
        }
    }

    public static void stop() {
        if (installed == null) return;
        installed.close();
        installed = null;
    }

    @Override
    public void close() {
        http.stop(0);
        requests.shutdownNow();
        writes.shutdown();
    }

    static void tick(MinecraftServer server) {
        if (installed != null && !ReloadCoordinator.detached()) installed.step(server.getTickCount());
    }

    static void addressed(String sender, String actor, String message) {
        if (installed == null) return;
        String line = message.strip();
        int split = line.indexOf(' ');
        if (split <= 0) return;
        String address = line.substring(0, split).toLowerCase(Locale.ROOT);
        if (address.startsWith("@")) address = address.substring(1);
        if (address.endsWith(",") || address.endsWith(":")) address = address.substring(0, address.length()-1);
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
        if (!bot.online || text.isBlank() || text.length() > 1024 || actor.isEmpty()) return;
        var folk = Folks.get(bot.name);
        if (folk == null || !actor.matches("[0-9a-fA-F-]{36}")) return;
        var player = folk.level().getServer().getPlayerList().getPlayer(UUID.fromString(actor));
        if (player == null || player instanceof FolkPlayer || !player.getGameProfile().getName().equals(sender)) return;
        BlockPos position = player.level() == folk.level() && player.onGround() ? player.blockPosition() : null;
        if (bot.messages.size() == MAX_MESSAGES) bot.messages.removeFirst();
        bot.messages.addLast(new InboxEvent(++bot.messageSequence, sender, actor, recipient, text, position));
    }

    private static void refresh(Bot bot, FolkPlayer player) {
        var view = receipt("", "online", "");
        view.addProperty("bot", bot.name);
        view.addProperty("session", bot.lease);
        view.addProperty("inbox", 1);
        view.addProperty("lastMessage", bot.messageSequence);
        var position = new JsonObject();
        position.addProperty("x", player.getX());
        position.addProperty("y", player.getY());
        position.addProperty("z", player.getZ());
        view.add("position", position);
        view.addProperty("dimension", player.level().dimension().location().toString());
        var messages = new JsonArray();
        var publicMessages = new JsonArray();
        Map<Long, InboxEvent> inbox = new LinkedHashMap<>();
        for (InboxEvent event : bot.messages) {
            var payload = event.json();
            messages.add(payload);
            if (event.recipient().isEmpty()) {
                var legacy = new JsonObject();
                legacy.addProperty("id", event.id());
                legacy.addProperty("sender", event.sender());
                legacy.addProperty("text", event.text());
                publicMessages.add(legacy);
            }
            inbox.put(event.id(), event);
        }
        bot.inbox = Map.copyOf(inbox);
        view.add("messages", messages);
        bot.inboxView = view.toString();
        view.remove("inbox");
        view.remove("lastMessage");
        view.add("messages", publicMessages);
        bot.view = view.toString();
        bot.online = true;
    }

    private void step(int tick) {
        boolean admitted = false;
        for (Bot bot : bots.values()) {
            FolkPlayer player = Folks.get(bot.name);
            Work work = bot.work;
            if (player == null || player.getId() != bot.entityId || player.isDeadOrDying()
                    || configOwner(bot.name) || player.gameMode.getGameModeForPlayer() != GameType.SURVIVAL) {
                if (bot.online) control(bot, "suspend", "", "");
                bot.online = false;
                bot.view = receipt("", "offline", "").toString();
                bot.inboxView = bot.view;
                if (work != null && !work.terminal) finish(bot, work,
                    receipt(work.id, "interrupted", "the bound survival actor is no longer available"));
                continue;
            }
            if (!bot.online) continue;
            if (tick % 20 == 0) refresh(bot, player);
            if (work == null || work.terminal) continue;
            try {
                JsonObject outcome;
                if (!work.started) {
                    if (work.cancellation) {
                        finish(bot, work, receipt(work.id, "cancelled", "cancelled before starting"));
                        continue;
                    }
                    if (admitted) continue;
                    admitted = true;
                    work.started = true;
                    if (work.event == null) {
                        outcome = control(bot, "submit", work.id, work.source);
                    } else {
                        var payload = work.event.json();
                        payload.addProperty("lua", work.source);
                        outcome = control(bot, "submit_event", work.id, payload.toString());
                    }
                } else if (work.cancellation && !work.cancelSent) {
                    work.cancelSent = true;
                    outcome = control(bot, "cancel", work.id, "");
                } else if (tick % 5 == 0) {
                    outcome = control(bot, "status", work.id, "");
                } else continue;
                if (outcome.has("error")) finish(bot, work, receipt(work.id, "blocked", outcome.get("error").getAsString()));
                else if (!"running".equals(outcome.get("state").getAsString())) finish(bot, work, outcome);
                else work.reply = outcome.toString();
            } catch (RuntimeException e) {
                String message = e.getMessage();
                finish(bot, work, receipt(work.id, "blocked", message == null ? "remote skill failed" : message));
            }
        }
    }

    private static JsonObject control(Bot bot, String action, String id, String source) {
        return JsonParser.parseString(Wayfolk.remoteControl(bot.name, bot.lease, action, id, source)).getAsJsonObject();
    }

    private void finish(Bot bot, Work work, JsonObject outcome) {
        work.terminal = true;
        writes.execute(() -> {
            try {
                ReloadCoordinator.atomicWrite(bot.receipts.resolve(work.id + ".result"), outcome.toString());
                work.reply = outcome.toString();
                bot.work = null;
            } catch (IOException e) {
                LOGGER.error("wayfolk: unable to save remote job outcome", e);
                var failure = receipt(work.id, "persistence_error", "outcome could not be stored; do not resubmit with another ID");
                failure.add("outcome", outcome);
                work.reply = failure.toString();
            }
        });
    }

    private void handle(HttpExchange exchange) throws IOException {
        try (exchange) {
            String[] path = exchange.getRequestURI().getRawPath().split("/", -1);
            Bot bot = path.length >= 4 ? bots.get(path[3]) : null;
            String authorization = exchange.getRequestHeaders().getFirst("Authorization");
            if (bot == null || authorization == null || !MessageDigest.isEqual(bot.authorization, digest(authorization))) {
                respond(exchange, 401, receipt("", "unauthorized", "").toString());
                return;
            }
            String method = exchange.getRequestMethod();
            if (path.length == 4 && method.equals("GET")) {
                respond(exchange, 200, "inbox=1".equals(exchange.getRequestURI().getRawQuery()) ? bot.inboxView : bot.view);
                return;
            }
            if (path.length != 6 || !path[4].equals("jobs") || !path[5].matches("[0-9a-f]{32}")) {
                respond(exchange, 404, receipt("", "not_found", "").toString());
                return;
            }
            if (!method.equals("GET") && !method.equals("PUT") && !method.equals("DELETE")) {
                respond(exchange, 405, receipt("", "method_not_allowed", "").toString());
                return;
            }
            String id = path[5];
            byte[] bytes = method.equals("PUT") ? exchange.getRequestBody().readNBytes(MAX_SCRIPT + 1) : new byte[0];
            if (method.equals("PUT") && (bytes.length == 0 || bytes.length > MAX_SCRIPT)) {
                respond(exchange, 400, receipt(id, "invalid", "Lua source must be 1 to 8192 bytes").toString());
                return;
            }
            synchronized (bot) {
                try { job(exchange, bot, id, method, bytes); }
                catch (IOException e) {
                    LOGGER.error("wayfolk: remote receipt storage failed", e);
                    respond(exchange, 503, receipt(id, "unavailable", "receipt storage is unavailable; retry with the same ID").toString());
                }
            }
        }
    }

    private static void job(HttpExchange exchange, Bot bot, String id, String method, byte[] bytes) throws IOException {
        Path admission = bot.receipts.resolve(id + ".submitted");
        Path outcome = bot.receipts.resolve(id + ".result");
        String source;
        try {
            source = StandardCharsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString();
        } catch (java.nio.charset.CharacterCodingException e) {
            respond(exchange, 400, receipt(id, "invalid", "Lua source must be UTF-8").toString());
            return;
        }
        String eventKey = method.equals("PUT") ? exchange.getRequestHeaders().getFirst("X-Wayfolk-Event") : null;
        if (eventKey != null && !eventKey.matches("[0-9a-f-]{36}:[1-9][0-9]{0,17}")) {
            respond(exchange, 400, receipt(id, "invalid", "invalid event identity").toString());
            return;
        }
        String hash = HexFormat.of().formatHex(digest(eventKey == null ? source : eventKey + "\n" + source));
        Work work = bot.work;
        boolean same = work != null && work.id.equals(id);
        if (Files.exists(admission)) {
            if (method.equals("PUT") && !Files.readString(admission).equals(hash)) {
                respond(exchange, 409, receipt(id, "conflict", "this ID already has different Lua").toString());
            } else if (same) {
                if (method.equals("DELETE") && !work.terminal) work.cancellation = true;
                respond(exchange, 200, work.reply);
            } else if (Files.exists(outcome)) {
                respond(exchange, 200, Files.readString(outcome));
            } else {
                respond(exchange, 200, receipt(id, "interrupted", "a previous server session accepted this ID; inspect retained work").toString());
            }
        } else if (!method.equals("PUT")) {
            respond(exchange, 404, receipt(id, "not_found", "").toString());
        } else if (!bot.online || work != null) {
            respond(exchange, 409, receipt(id, "busy", "the remote actor is offline or already has an active job").toString());
        } else {
            InboxEvent event = null;
            if (eventKey != null) {
                int colon = eventKey.indexOf(':');
                if (eventKey.substring(0, colon).equals(bot.lease)) {
                    event = bot.inbox.get(Long.parseLong(eventKey.substring(colon + 1)));
                }
                if (event == null) {
                    respond(exchange, 409, receipt(id, "event_unavailable", "the original player message is no longer available").toString());
                    return;
                }
            }
            Files.createDirectories(bot.receipts);
            try (var files = Files.list(bot.receipts)) {
                if (files.filter(path -> path.getFileName().toString().endsWith(".submitted")).limit(MAX_RECEIPTS).count() == MAX_RECEIPTS) {
                    respond(exchange, 503, receipt(id, "unavailable", "the durable receipt limit has been reached").toString());
                    return;
                }
            }
            if (eventKey != null) {
                Path binding = bot.receipts.resolve("event-" + eventKey.replace(':', '-') + ".bound");
                if (Files.exists(binding)) {
                    if (!Files.readString(binding).equals(id + "\n" + hash)) {
                        respond(exchange, 409, receipt(id, "conflict", "the message already has a different job").toString());
                        return;
                    }
                } else {
                    ReloadCoordinator.atomicWrite(binding, id + "\n" + hash);
                }
            }
            // Publish the durable ID before making any physical work visible to the tick.
            ReloadCoordinator.atomicWrite(admission, hash);
            Work accepted = new Work(id, source, event);
            bot.work = accepted;
            respond(exchange, 202, accepted.reply);
        }
    }

    private static byte[] digest(String value) {
        try { return MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8)); }
        catch (NoSuchAlgorithmException e) { throw new AssertionError(e); }
    }

    private static JsonObject receipt(String id, String state, String reason) {
        var response = new JsonObject();
        response.addProperty("version", 1);
        response.addProperty("id", id);
        response.addProperty("state", state);
        if (!reason.isEmpty()) response.addProperty("reason", reason);
        return response;
    }

    private static void respond(HttpExchange exchange, int code, String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().set("Content-Type", "application/json");
        exchange.getResponseHeaders().set("Cache-Control", "no-store");
        exchange.sendResponseHeaders(code, bytes.length);
        exchange.getResponseBody().write(bytes);
    }
}
