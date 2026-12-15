package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.voicenim.WayfolkVoice;
import java.util.UUID;
import net.minecraft.ChatFormatting;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraftforge.fml.loading.FMLPaths;

/**
 * Thin bridge to the native browser voice service. The listener, pairing codes
 * and speech workers live in libwayfolk_voice; this class only starts it,
 * routes recognized turns into the ordinary private chat path and hands
 * private bot replies back for display and speech.
 */
public final class Voice {
    private static final int MAX_TURNS_PER_TICK = 16;
    private static boolean loaded, running;

    private Voice() {}

    /** Load the shared speech binding without opening a browser listener. */
    public static synchronized void ensureLoaded() {
        if (!loaded) {
            WayfolkVoice.load(NativeLoader.extract("libwayfolk_voice.so").toString());
            loaded = true;
        }
    }

    /** Starts the listener when WAYFOLK_VOICE_PORT is set; normal play is unaffected otherwise. */
    public static void start() {
        String port = System.getenv("WAYFOLK_VOICE_PORT");
        if (port == null || port.isBlank() || running) return;
        start(FMLPaths.GAMEDIR.get().resolve("wayfolk/voice").toAbsolutePath().toString(),
            System.getenv().getOrDefault("WAYFOLK_VOICE_ADDRESS", "127.0.0.1"), port);
    }

    /** Starts the listener with an explicit session directory; GameTests use an isolated one. */
    public static void start(String directory, String address, String port) {
        if (running) return;
        try {
            ensureLoaded();
            WayfolkVoice.start(directory, address, Integer.parseInt(port));
            running = true;
            String host = address.equals("0.0.0.0") ? "127.0.0.1" : address.contains(":") ? "[" + address + "]" : address;
            DevLog.info("voice: listening on http://" + host + ":" + port + "/ (bind " + address + ")");
        } catch (RuntimeException | LinkageError e) {
            DevLog.info("voice disabled: " + e.getMessage());
        }
    }

    public static void stop() {
        if (!running) return;
        running = false;
        try { WayfolkVoice.stop(); }
        catch (RuntimeException e) { DevLog.info("voice shutdown failed: " + e.getMessage()); }
    }

    public static boolean running() { return running; }

    /**
     * Binds a waiting browser to the command sender's authenticated UUID and a
     * bot that native ownership already allowed them to use. The pairing is
     * confirmed to the player later, once it has been saved.
     */
    public static String pair(String code, ServerPlayer player, String bot) {
        if (!running) return "Voice isn't enabled on this server.";
        FolkPlayer folk = Folks.get(bot);
        String botName = folk != null ? folk.getGameProfile().getName() : bot;
        JsonObject result = JsonParser.parseString(WayfolkVoice.pair(code, player.getUUID().toString(),
            player.getGameProfile().getName(), bot, botName)).getAsJsonObject();
        DevLog.info("voice: pair by " + player.getUUID() + " for " + bot + " ok=" + result.get("ok").getAsBoolean());
        return result.get("message").getAsString();
    }

    public static long unpair(ServerPlayer player) {
        return running ? WayfolkVoice.unpair(player.getUUID().toString()) : 0;
    }

    /** Ends every browser paired with a bot, for example when its owner is cleared. */
    public static long endBot(String bot, String text) {
        return running ? WayfolkVoice.endBot(bot, text) : 0;
    }

    /** Shows and speaks a private bot reply in the recipient's paired browsers. */
    public static void reply(String bot, String recipient, String text) {
        reply(bot, recipient, text, true);
    }

    /** Shows a private bot reply, speaking it unless audio was already streamed incrementally. */
    public static void reply(String bot, String recipient, String text, boolean speak) {
        if (!running) return;
        try {
            if (speak) WayfolkVoice.reply(bot, recipient, text);
            else WayfolkVoice.showReply(bot, recipient, text);
        } catch (RuntimeException e) { DevLog.info("voice reply failed: " + e.getMessage()); }
    }

    /** Queues an incremental spoken clause while the LLM reply is still streaming. */
    public static void speakChunk(String bot, String recipient, String text) {
        if (!running || text == null || text.isBlank()) return;
        try { WayfolkVoice.speakChunk(bot, recipient, text); }
        catch (RuntimeException e) { DevLog.info("voice speakChunk failed: " + e.getMessage()); }
    }

    /**
     * Routes recognized turns as private chat from the paired player to the
     * paired bot. The UUID comes from the pairing command's server-authenticated
     * sender, never from the browser or the recognized text. Authority is
     * checked again here, so a revoked delegate's browser stops at once.
     */
    public static void tick(MinecraftServer server) {
        if (!running) return;
        for (int i = 0; i < MAX_TURNS_PER_TICK; i++) {
            String json = WayfolkVoice.nextNotice();
            if (json.isEmpty()) break;
            JsonObject notice = JsonParser.parseString(json).getAsJsonObject();
            ServerPlayer player = server.getPlayerList().getPlayer(UUID.fromString(notice.get("player").getAsString()));
            if (player != null) player.sendSystemMessage(Component.literal(notice.get("message").getAsString()));
        }
        // Turns wait in the voice library while native code is being replaced.
        if (ReloadCoordinator.detached()) return;
        for (int i = 0; i < MAX_TURNS_PER_TICK; i++) {
            String json = WayfolkVoice.takeTurn();
            if (json.isEmpty()) return;
            JsonObject turn = JsonParser.parseString(json).getAsJsonObject();
            String session = turn.get("session").getAsString();
            String bot = turn.get("bot").getAsString();
            String playerUuid = turn.get("player").getAsString();
            ServerPlayer player = server.getPlayerList().getPlayer(UUID.fromString(playerUuid));
            FolkPlayer folk = Folks.get(bot);
            // Voice requires an owned bot: an unowned bot or a player without
            // owner or delegate authority ends the session.
            String authority = dev.monofuel.wayfolk.nim.Wayfolk.authority(bot, playerUuid);
            if (player == null || player instanceof FolkPlayer) {
                WayfolkVoice.notice(session, "Join the Minecraft server so your bot can find you, then try again.");
            } else if (!authority.equals("owner") && !authority.equals("delegate")) {
                DevLog.info("voice: ended session of " + playerUuid + " for " + bot + " without authority");
                WayfolkVoice.closeSession(session, (folk != null ? folk.getGameProfile().getName() : bot) +
                    " no longer takes requests from you, so this voice session ended.");
            } else if (folk == null || !folk.identityName().equals(bot)) {
                WayfolkVoice.notice(session, "That bot isn't in the world right now.");
            } else {
                String spoken = turn.get("text").getAsString();
                if (authority.equals("owner") && DevApi.isRunning()
                        && RachaBridge.isAllowedPlayer(playerUuid, player.getGameProfile().getName())) {
                    String rachaPrompt = RachaBridge.extractPromptForPlayer(playerUuid, spoken);
                    if (rachaPrompt != null) {
                        boolean listening = RachaBridge.isWatcherConnected();
                        RachaBridge.Message msg = RachaBridge.enqueue(
                            playerUuid, player.getGameProfile().getName(), bot, rachaPrompt, spoken);
                        DevLog.info("voice: racha bridge #" + msg.id() + " from " + playerUuid + " (watcher=" + listening + ")");
                        player.sendSystemMessage(
                            Component.literal("[Voice -> Racha] <" + player.getGameProfile().getName() + "> " + spoken)
                                .withStyle(ChatFormatting.GOLD));
                        Folks.playCue(player, Folks.CueKind.VOICE_HEARD);
                        if (!listening) {
                            String offline = "Racha isn't actively listening right now, so I saved your message for later.";
                            player.sendSystemMessage(Component.literal("[Racha] " + offline).withStyle(ChatFormatting.LIGHT_PURPLE));
                            Folks.flashHud(player, "Racha", offline, ChatFormatting.LIGHT_PURPLE);
                            Voice.reply(bot + "|Racha", playerUuid, offline, true);
                        } else {
                            Folks.markThinking(server, player.getUUID(), bot, "Racha");
                            WayfolkVoice.notice(session, "status:Waiting for Racha…");
                        }
                        continue;
                    }
                }
                DevLog.info("voice: turn from " + playerUuid + " to " + bot);
                player.sendSystemMessage(
                    Component.literal("[Voice] <" + player.getGameProfile().getName() + "> " + spoken)
                        .withStyle(ChatFormatting.AQUA));
                Folks.playCue(player, Folks.CueKind.VOICE_HEARD);
                Folks.markThinking(server, player.getUUID(), bot, folk.getGameProfile().getName());
                ReloadCoordinator.privateChat(bot, player.getId(), player.getGameProfile().getName(),
                    spoken, playerUuid);
            }
        }
    }
}
