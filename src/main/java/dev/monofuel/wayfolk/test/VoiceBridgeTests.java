package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Voice;
import dev.monofuel.wayfolk.Wayfolk;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.WebSocket;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ConcurrentLinkedQueue;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Exercises the Forge side of voice ownership with an isolated voice listener,
 * an isolated bot and clearly tagged test players ("wft" names). Real browsers
 * and real humans are not involved; this covers command permissions, the
 * per-turn checks in Voice.tick and the private reply path back to a browser.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class VoiceBridgeTests {
    private static final class Witness extends FolkConnection {
        final List<Packet<?>> packets = new ArrayList<>();
        @Override public void send(Packet<?> packet) { packets.add(packet); }
        @Override public void send(Packet<?> packet, PacketSendListener listener) { packets.add(packet); }
        boolean contains(String text) {
            return packets.stream().anyMatch(p -> p instanceof ClientboundSystemChatPacket s && s.content().getString().contains(text));
        }
    }

    /** A minimal browser: collects the service's text messages. */
    private static final class Browser implements WebSocket.Listener {
        final ConcurrentLinkedQueue<JsonObject> messages = new ConcurrentLinkedQueue<>();
        private final StringBuilder partial = new StringBuilder();
        WebSocket socket;

        @Override public CompletionStage<?> onText(WebSocket webSocket, CharSequence data, boolean last) {
            partial.append(data);
            if (last) {
                messages.add(JsonParser.parseString(partial.toString()).getAsJsonObject());
                partial.setLength(0);
            }
            webSocket.request(1);
            return null;
        }

        @Override public CompletionStage<?> onBinary(WebSocket webSocket, ByteBuffer data, boolean last) {
            webSocket.request(1);
            return null;
        }

        boolean saw(String type, String field, String text) {
            return messages.stream().anyMatch(m -> type.equals(m.get("type").getAsString())
                && m.has(field) && m.get(field).getAsString().contains(text));
        }

        void send(String type, String text) {
            JsonObject message = new JsonObject();
            message.addProperty("type", type);
            if (text != null) message.addProperty("text", text);
            socket.sendText(message.toString(), true).join();
        }
    }

    private static final class Fixture {
        final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
        final Browser browser = new Browser();
        Path directory;
        int port;
        String origin, bot, sessionToken, uCode, uToken;
        Witness ownerPackets = new Witness(), strangerPackets = new Witness();
        ServerPlayer owner, stranger;
        int turnsBeforeClear;

        JsonObject request(String method, String path, String token) {
            try {
                var builder = HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + path))
                    .timeout(Duration.ofSeconds(5)).header("Origin", origin)
                    .method(method, HttpRequest.BodyPublishers.noBody());
                if (token != null) builder.header("Authorization", "Bearer " + token);
                var response = http.send(builder.build(), HttpResponse.BodyHandlers.ofString());
                return JsonParser.parseString(response.body()).getAsJsonObject();
            } catch (Exception e) {
                throw new IllegalStateException("voice HTTP " + path + " failed: " + e.getMessage(), e);
            }
        }

        String state(String token) { return request("GET", "/api/session", token).get("state").getAsString(); }
    }

    private static ServerPlayer human(MinecraftServer server, GameProfile profile, Witness connection) {
        var player = new ServerPlayer(server, server.overworld(), profile);
        server.getPlayerList().placeNewPlayer(connection, player);
        return player;
    }

    private static int run(MinecraftServer server, net.minecraft.commands.CommandSourceStack source, String command) {
        return server.getCommands().performPrefixedCommand(source, command);
    }

    private static String turnCount(String bot) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(bot, "#(memory.get('voice_turns') or {})");
    }

    private static void recordingPolicy(GameTestHelper h, String bot) {
        String error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(bot,
            "function on_chat(id,sender,text,key,recipient,actor) local rows=memory.get('voice_turns') or {}; "
            + "rows[#rows+1]={sender=sender,text=text,recipient=recipient,actor=actor}; memory.set('voice_turns',rows); "
            + "if text=='ping' then say('VOICE-PONG') end end; function update() end");
        h.assertTrue(error.isEmpty(), error);
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "voice_ownership_bridge")
    public static void voiceBridgeChecksServerIdentityAuthorityAndReplies(GameTestHelper h) {
        var server = h.getLevel().getServer();
        var f = new Fixture();
        String suffix = Long.toString(System.nanoTime() % 1_000_000, 36);
        f.bot = "Vox" + suffix;
        h.assertTrue(Folks.spawn(server, f.bot), "could not spawn the isolated voice bot");
        recordingPolicy(h, f.bot);
        f.owner = human(server, new GameProfile(UUID.randomUUID(), "wftOwner" + suffix), f.ownerPackets);
        f.stranger = human(server, new GameProfile(UUID.randomUUID(), "wftOther" + suffix), f.strangerPackets);
        String ownerUuid = f.owner.getUUID().toString();
        h.startSequence().thenExecuteAfter(2, () -> {
            try {
                f.directory = Files.createTempDirectory("wayfolk-voice-gametest");
                try (var socket = new ServerSocket(0, 0, InetAddress.getLoopbackAddress())) { f.port = socket.getLocalPort(); }
            } catch (Exception e) { throw new IllegalStateException(e); }
            f.origin = "http://127.0.0.1:" + f.port;
            Voice.start(f.directory.toString(), "127.0.0.1", Integer.toString(f.port));
            h.assertTrue(Voice.running(), "isolated voice listener did not start");
            // Owner assignment is operator-only; a player cannot assign themselves.
            h.assertTrue(!f.owner.createCommandSourceStack().hasPermission(2), "test player unexpectedly has operator permission");
            h.assertTrue(run(server, f.owner.createCommandSourceStack(), "wayfolk owner " + f.bot + " " + f.owner.getGameProfile().getName()) == 0,
                "a non-operator assigned an owner");
            h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.authority(f.bot, ownerUuid).equals("unowned"), "ownership changed without an operator");
            h.assertTrue(run(server, server.createCommandSourceStack(), "wayfolk owner " + f.bot + " " + f.owner.getGameProfile().getName()) == 1,
                "the operator owner command was not accepted");
        }).thenWaitUntil(() -> h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.authority(f.bot, ownerUuid).equals("owner"), "owner not saved"))
        .thenExecute(() -> {
            JsonObject session = f.request("POST", "/api/sessions", null);
            f.uCode = session.get("code").getAsString();
            f.uToken = session.get("token").getAsString();
            // The command sender's authenticated UUID decides; naming the bot does not help a stranger.
            h.assertTrue(run(server, f.stranger.createCommandSourceStack(), "wayfolk pair " + f.uCode + " " + f.bot) == 0,
                "a stranger paired with an owned bot");
            h.assertTrue(f.state(f.uToken).equals("waiting"), "a refused pairing spent or bound the code");
            h.assertTrue(run(server, f.owner.createCommandSourceStack(), "wayfolk pair " + f.uCode) == 1, "the owner could not pair");
        }).thenWaitUntil(() -> h.assertTrue(f.state(f.uToken).equals("paired"), "pairing was not saved"))
        .thenExecute(() -> {
            h.assertTrue(run(server, f.owner.createCommandSourceStack(), "wayfolk unpair") == 1, "unpair did not end the session");
            h.assertTrue(f.state(f.uToken).equals("expired"), "unpaired session still active");
            JsonObject session = f.request("POST", "/api/sessions", null);
            f.sessionToken = session.get("token").getAsString();
            h.assertTrue(run(server, f.owner.createCommandSourceStack(), "wayfolk pair " + session.get("code").getAsString()) == 1,
                "the owner could not pair again");
        }).thenWaitUntil(() -> {
            h.assertTrue(f.state(f.sessionToken).equals("paired"), "second pairing was not saved");
            h.assertTrue(f.ownerPackets.contains("Voice paired with"), "pairing confirmation did not reach the owner");
        }).thenExecute(() -> {
            f.browser.socket = f.http.newWebSocketBuilder().header("Origin", f.origin)
                .buildAsync(URI.create("ws://127.0.0.1:" + f.port + "/ws"), f.browser).join();
            JsonObject auth = new JsonObject();
            auth.addProperty("type", "auth");
            auth.addProperty("token", f.sessionToken);
            f.browser.socket.sendText(auth.toString(), true).join();
            f.browser.send("text", "ping");
        }).thenWaitUntil(() -> {
            // Browser → Voice.tick → private chat → Lua → private reply → Folks.tick → Voice.reply → browser.
            h.assertTrue(f.browser.saw("reply", "text", "VOICE-PONG"), "the private reply did not return to the browser");
            h.assertTrue(f.ownerPackets.contains("VOICE-PONG"), "the owner did not get the private reply in game");
        }).thenExecute(() -> {
            h.assertTrue("1".equals(turnCount(f.bot)), "the voice turn was not delivered exactly once");
            h.assertTrue("true".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(f.bot,
                "local t=memory.get('voice_turns')[1]; return t.actor=='" + ownerUuid + "' and t.recipient=='" + ownerUuid
                + "' and t.sender=='" + f.owner.getGameProfile().getName() + "'")), "the voice turn did not carry the paired server identity");
            h.assertTrue(!f.strangerPackets.contains("VOICE-PONG"), "another player received the private reply");
            // An offline player's turn is not delivered.
            server.getPlayerList().remove(f.owner);
            f.browser.send("text", "offline ping");
        }).thenWaitUntil(() -> h.assertTrue(f.browser.saw("error", "error", "Join the Minecraft server"), "offline turn was not refused"))
        .thenExecute(() -> {
            h.assertTrue("1".equals(turnCount(f.bot)), "an offline player's turn reached the bot");
            f.ownerPackets = new Witness();
            f.owner = human(server, f.owner.getGameProfile(), f.ownerPackets);
            h.assertTrue(Folks.despawn(server, f.bot), "could not despawn the voice bot");
            f.browser.send("text", "ghost ping");
        }).thenWaitUntil(() -> h.assertTrue(f.browser.saw("error", "error", "isn't in the world"), "a turn for an absent bot was not refused"))
        .thenExecute(() -> {
            h.assertTrue(Folks.spawn(server, f.bot), "could not respawn the voice bot");
            recordingPolicy(h, f.bot);
        }).thenExecuteAfter(2, () -> {
            f.turnsBeforeClear = Integer.parseInt(turnCount(f.bot));
            // A turn already queued when the operator clears the owner is
            // checked again at dispatch and never reaches the bot.
            f.browser.send("text", "after clear");
            long deadline = System.currentTimeMillis() + 3000;
            while (!f.browser.saw("heard", "text", "after clear") && System.currentTimeMillis() < deadline) {
                try { Thread.sleep(10); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
            }
            h.assertTrue(f.browser.saw("heard", "text", "after clear"), "the service did not queue the turn");
            h.assertTrue(run(server, server.createCommandSourceStack(), "wayfolk owner " + f.bot + " clear") == 1, "clear owner was not accepted");
            h.assertTrue(f.state(f.sessionToken).equals("expired"), "clearing the owner left the voice session open");
        }).thenWaitUntil(() -> {
            h.assertTrue(f.browser.saw("error", "error", "no longer has an owner"), "the browser was not told why its session ended");
            h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.authority(f.bot, ownerUuid).equals("unowned"), "clear was not saved");
        }).thenExecuteAfter(3, () -> {
            h.assertTrue(Integer.parseInt(turnCount(f.bot)) == f.turnsBeforeClear, "a turn queued before the clear reached the bot");
            f.browser.socket.abort();
            Voice.stop();
            try (var files = Files.walk(f.directory)) {
                files.sorted(Comparator.reverseOrder()).forEach(path -> path.toFile().delete());
            } catch (Exception e) { throw new IllegalStateException(e); }
            server.getPlayerList().remove(f.owner);
            server.getPlayerList().remove(f.stranger);
            Folks.despawn(server, f.bot);
        }).thenSucceed();
    }
}
