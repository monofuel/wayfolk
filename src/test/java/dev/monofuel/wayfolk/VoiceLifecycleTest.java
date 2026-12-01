package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.nim.Wayfolk;
import dev.monofuel.wayfolk.voicenim.WayfolkVoice;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.WebSocket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/**
 * Loads the real voice and core libraries through JNI and exercises voice
 * start/stop, HTTP and WebSocket pairing with origin checks, durable pairing
 * confirmation, turn and reply routing, a core native hot reload while voice
 * keeps running, and ownership writes acknowledged through the host.
 */
public final class VoiceLifecycleTest {
    private static final String OWNER = "42608fe9-04b1-4a05-a918-dcf0f792ae1a";
    private static final String FRIEND = "b295befa-6919-4161-a29f-f3baf7b7cb77";

    private static JsonObject json(String text) { return JsonParser.parseString(text).getAsJsonObject(); }

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    /** Acts as the host IO thread for every queued native write. */
    private static void writeAll() throws Exception {
        while (Wayfolk.pendingWrites() > 0) {
            JsonObject write = json(Wayfolk.takeWrite());
            Path path = Path.of(write.get("path").getAsString());
            Files.createDirectories(path.getParent());
            Files.writeString(path, write.get("contents").getAsString());
            if (write.has("ack")) Wayfolk.writeCompleted(write.get("ack").getAsString(), true, "");
        }
    }

    private static JsonObject next(BlockingQueue<String> messages, String type) throws Exception {
        String text = messages.poll(10, TimeUnit.SECONDS);
        if (text == null) throw new AssertionError("no " + type + " message");
        JsonObject message = json(text);
        check(message.get("type").getAsString().equals(type), "expected " + type + ", got " + text);
        return message;
    }

    private static WebSocket connect(HttpClient client, int port, String origin, BlockingQueue<String> messages) throws Exception {
        return client.newWebSocketBuilder().header("Origin", origin)
            .buildAsync(URI.create("ws://127.0.0.1:" + port + "/ws"), new WebSocket.Listener() {
                private final StringBuilder text = new StringBuilder();
                @Override public CompletionStage<?> onText(WebSocket socket, CharSequence data, boolean last) {
                    text.append(data);
                    if (last) { messages.add(text.toString()); text.setLength(0); }
                    socket.request(1);
                    return null;
                }
            }).get(10, TimeUnit.SECONDS);
    }

    private static HttpResponse<String> post(HttpClient client, String url, String origin) throws Exception {
        var request = HttpRequest.newBuilder(URI.create(url)).POST(HttpRequest.BodyPublishers.noBody());
        if (origin != null) request.header("Origin", origin);
        return client.send(request.build(), HttpResponse.BodyHandlers.ofString());
    }

    private static String sessionState(HttpClient client, String base, String token) throws Exception {
        var request = HttpRequest.newBuilder(URI.create(base + "/api/session")).header("Authorization", "Bearer " + token).build();
        return json(client.send(request, HttpResponse.BodyHandlers.ofString()).body()).get("state").getAsString();
    }

    private static void reloadCore(Path directory, String library, int cycle) throws Exception {
        Wayfolk.requestQuiescence();
        while (!Wayfolk.quiescent()) Thread.onSpinWait();
        String snapshot = Wayfolk.exportState();
        Wayfolk.requestDispose();
        while (!Wayfolk.disposed()) Thread.onSpinWait();
        Wayfolk.shutdown();
        Path candidate = directory.resolve("core-" + cycle + ".so");
        Files.copy(Path.of(library), candidate);
        Wayfolk.prepareReload(candidate.toString());
        Wayfolk.activateReload();
        Wayfolk.restoreState(snapshot, cycle + 2);
        while (!Wayfolk.restoreStep()) Thread.onSpinWait();
        Wayfolk.commitReload();
    }

    public static void main(String[] args) throws Exception {
        WayfolkVoice.load(args[0]);
        Wayfolk.load(args[1]);
        Wayfolk.reload(args[2]);
        Path directory = Files.createTempDirectory("wayfolk-voice-jni-");
        int port;
        try (ServerSocket socket = new ServerSocket(0)) { port = socket.getLocalPort(); }
        String base = "http://127.0.0.1:" + port, origin = base;
        HttpClient client = HttpClient.newHttpClient();

        // Ownership changes return pending, write nothing themselves and are
        // confirmed only through the host's acknowledgement.
        Wayfolk.start(directory.resolve("lua").toString());
        JsonObject assigned = json(Wayfolk.assignOwner("Wayfarer", "", OWNER, "monofuel"));
        check(assigned.get("pending").getAsBoolean(), "assignment waits for its write");
        check(!Files.exists(directory.resolve("ownership.json")), "assignment wrote on the calling thread");
        check(Wayfolk.takeOwnershipResult().isEmpty(), "result before the write");
        check(!Wayfolk.quiescent(), "an unsaved ownership change keeps the core busy");
        writeAll();
        JsonObject done = json(Wayfolk.takeOwnershipResult());
        check(done.get("ok").getAsBoolean() && done.get("ticket").getAsLong() == assigned.get("ticket").getAsLong(), done.toString());
        check(Files.readString(directory.resolve("ownership.json")).contains(OWNER), "ownership not saved");
        check(Wayfolk.authority("Wayfarer", OWNER).equals("owner"), "owner authority");
        check(Wayfolk.authority("Wayfarer", FRIEND).equals("none"), "stranger authority");
        check(json(Wayfolk.voiceTarget(OWNER, "")).get("bot").getAsString().equals("Wayfarer"), "default voice target");
        check(!json(Wayfolk.voiceTarget(FRIEND, "Wayfarer")).get("ok").getAsBoolean(), "a stranger paired an owned bot");

        String token = null;
        for (int cycle = 0; cycle < 5; cycle++) {
            WayfolkVoice.start(directory.resolve("voice").toString(), "127.0.0.1", port);
            check(client.send(HttpRequest.newBuilder(URI.create(base + "/healthz")).build(),
                HttpResponse.BodyHandlers.ofString()).statusCode() == 200, "health");
            check(post(client, base + "/api/sessions", null).statusCode() == 403, "missing origin accepted");
            check(post(client, base + "/api/sessions", "https://evil.example").statusCode() == 403, "cross-site origin accepted");
            if (token != null) check(sessionState(client, base, token).equals("paired"), "pairing lost across restart");

            JsonObject created = json(post(client, base + "/api/sessions", origin).body());
            String code = created.get("code").getAsString();
            BlockingQueue<String> messages = new LinkedBlockingQueue<>();
            WebSocket socket = connect(client, port, origin, messages);
            socket.sendText("{\"type\":\"auth\",\"token\":\"" + created.get("token").getAsString() + "\"}", true).get(5, TimeUnit.SECONDS);
            check(next(messages, "state").get("state").getAsString().equals("waiting"), "waiting");
            JsonObject paired = json(WayfolkVoice.pair(code, OWNER, "monofuel", "Wayfarer", "Wayfarer"));
            check(paired.get("ok").getAsBoolean() && paired.get("pending").getAsBoolean(), paired.toString());
            check(next(messages, "state").get("state").getAsString().equals("pairing"), "pairing");
            check(next(messages, "state").get("state").getAsString().equals("paired"), "paired");
            check(WayfolkVoice.nextNotice().contains("Voice paired with Wayfarer"), "pairing notice");
            check(!WayfolkVoice.pair(code, FRIEND, "treeform", "Wayfarer", "Wayfarer").contains("\"ok\":true"), "code reused");

            if (cycle == 0) reloadCore(directory, args[2], cycle);
            socket.sendText("{\"type\":\"text\",\"text\":\"come here " + cycle + "\"}", true).get(5, TimeUnit.SECONDS);
            check(next(messages, "heard").get("text").getAsString().equals("come here " + cycle), "heard");
            JsonObject turn = json(WayfolkVoice.takeTurn());
            check(turn.get("player").getAsString().equals(OWNER) && turn.get("bot").getAsString().equals("Wayfarer"), turn.toString());
            check(Wayfolk.authority(turn.get("bot").getAsString(), turn.get("player").getAsString()).equals("owner"),
                "core authority after reload");
            WayfolkVoice.reply("Wayfarer", OWNER, "On my way.");
            check(next(messages, "reply").get("text").getAsString().equals("On my way."), "reply");
            // The speech endpoint is deliberately unreachable in this test.
            check(next(messages, "error").get("error").getAsString().contains("couldn't speak"), "synthesis failure");
            if (cycle == 4) {
                WayfolkVoice.closeSession(turn.get("session").getAsString(), "ended");
                check(next(messages, "error").get("error").getAsString().equals("ended"), "close notice");
                check(next(messages, "state").get("state").getAsString().equals("expired"), "closed");
                check(WayfolkVoice.unpair(OWNER) >= 1, "earlier sessions remain until unpaired");
            }
            socket.abort();
            token = created.get("token").getAsString();

            // Stopping races server-thread calls without crashing the JVM.
            var failure = new java.util.concurrent.atomic.AtomicReference<Throwable>();
            Thread caller = new Thread(() -> {
                try { for (int i = 0; i < 2000; i++) { WayfolkVoice.takeTurn(); WayfolkVoice.nextNotice(); } }
                catch (Throwable e) { failure.set(e); }
            });
            caller.start();
            WayfolkVoice.stop();
            caller.join();
            if (failure.get() != null) throw new AssertionError("voice calls raced shutdown", failure.get());
            String store = Files.readString(directory.resolve("voice/sessions.json"));
            check(store.contains(OWNER) == (cycle < 4), "session store after cycle " + cycle + ": " + store);
            if (cycle == 4) token = null;
        }

        try (ServerSocket occupied = new ServerSocket(port)) {
            try {
                WayfolkVoice.start(directory.resolve("voice").toString(), "127.0.0.1", port);
                throw new AssertionError("occupied port accepted");
            } catch (RuntimeException expected) {
                if (expected instanceof UnsupportedOperationException) throw expected;
            }
        }

        Wayfolk.requestQuiescence();
        while (!Wayfolk.quiescent()) Thread.onSpinWait();
        Wayfolk.requestDispose();
        while (!Wayfolk.disposed()) Thread.onSpinWait();
        Wayfolk.shutdown();
        try (var paths = Files.walk(directory)) {
            for (Path path : paths.sorted(java.util.Comparator.reverseOrder()).toList()) Files.delete(path);
        }
    }
}
