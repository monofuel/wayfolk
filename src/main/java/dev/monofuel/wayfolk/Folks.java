package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import com.mojang.logging.LogUtils;
import dev.monofuel.wayfolk.nim.Reply;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import net.minecraft.ChatFormatting;
import net.minecraft.core.BlockPos;
import net.minecraft.network.chat.ChatType;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.sounds.SoundEvents;
import net.minecraft.sounds.SoundSource;
import net.minecraft.world.level.levelgen.Heightmap;
import net.minecraft.world.level.storage.LevelResource;
import org.slf4j.Logger;

/** The fake players in the world. Called on the server thread. */
public final class Folks {
    private static final Logger LOGGER = LogUtils.getLogger();
    public interface ReplyObserver {
        void onReply(String speaker, String recipient, String text, boolean isError);
    }
    private static final java.util.List<ReplyObserver> REPLY_OBSERVERS = new java.util.concurrent.CopyOnWriteArrayList<>();

    public static void addReplyObserver(ReplyObserver observer) {
        if (observer != null) REPLY_OBSERVERS.add(observer);
    }

    public static void removeReplyObserver(ReplyObserver observer) {
        if (observer != null) REPLY_OBSERVERS.remove(observer);
    }

    private static final Map<String, FolkPlayer> FOLKS = new LinkedHashMap<>();
    private static final Map<String, JsonObject> LAST_DEATHS = new LinkedHashMap<>();
    private static final Map<String, String> KNOWN_IDENTITIES = new LinkedHashMap<>();
    private static final Map<String, net.minecraft.server.level.ServerLevel> KNOWN_LEVELS = new LinkedHashMap<>();
    private static MinecraftServer attachedServer;
    private static final int RESPAWN_AFTER_TICKS = 20;
    /** Authenticated humans still being given their own bot, with the tick of the next naming attempt. */
    private static final Map<UUID, Integer> ONBOARDING = new LinkedHashMap<>();
    /** Humans whose own bot is saved and in the world (or could not be spawned) until they rejoin. */
    private static final Set<UUID> ONBOARDED = new java.util.HashSet<>();
    private static final int ONBOARD_SCAN_TICKS = 20;
    private static final int ONBOARD_RETRY_TICKS = 600;
    private static final String[] THINKING_SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };
    private static final long THINKING_TIMEOUT_MS = 180_000L;
    private record ThinkingState(String botIdentity, String botName, long startedAtMs) {}
    private static final Map<UUID, ThinkingState> THINKING = new LinkedHashMap<>();

    public enum CueKind { VOICE_HEARD, REPLY_READY, ALERT }

    /** Play a subtle non-intrusive audio cue for VR players (voice heard, reply/task ready, or alert). */
    public static void playCue(ServerPlayer player, CueKind kind) {
        if (player == null || player instanceof FolkPlayer) return;
        switch (kind) {
            case VOICE_HEARD -> player.playNotifySound(SoundEvents.EXPERIENCE_ORB_PICKUP, SoundSource.PLAYERS, 0.22f, 1.45f);
            case REPLY_READY -> player.playNotifySound(SoundEvents.NOTE_BLOCK_CHIME.value(), SoundSource.PLAYERS, 0.32f, 1.15f);
            case ALERT -> player.playNotifySound(SoundEvents.NOTE_BLOCK_PLING.value(), SoundSource.PLAYERS, 0.45f, 0.70f);
        }
    }

    /** Flash a short one-line bot status/reply on the vanilla action bar (visible directly on the Vivecraft VR HUD). */
    public static void flashHud(ServerPlayer player, String botName, String text, ChatFormatting color) {
        if (player == null || player instanceof FolkPlayer || text == null || text.isBlank()) return;
        String clean = text.replace('\n', ' ').trim();
        if (clean.length() > 68) clean = clean.substring(0, 65).trim() + "…";
        String prefix = (botName == null || botName.isBlank()) ? "" : (botName + ": ");
        player.displayClientMessage(Component.literal(prefix + clean).withStyle(color), true);
    }

    /** Show a VR-friendly action-bar spinner to this player while a bot is generating a reply. */
    public static void markThinking(MinecraftServer server, UUID playerUuid, String botIdentity, String botName) {
        if (playerUuid == null) return;
        String display = (botName == null || botName.isBlank()) ? "AI" : botName;
        THINKING.put(playerUuid, new ThinkingState(botIdentity == null ? "" : botIdentity, display, System.currentTimeMillis()));
        if (server != null) {
            ServerPlayer player = server.getPlayerList().getPlayer(playerUuid);
            if (player != null && !(player instanceof FolkPlayer)) {
                player.displayClientMessage(
                    Component.literal(THINKING_SPINNER[0] + " Waiting for " + display + "…").withStyle(ChatFormatting.GOLD), true);
            }
        }
    }

    /** Clear the action-bar spinner once the bot replies (or fails). */
    public static void clearThinking(MinecraftServer server, String speakerIdentity, String recipientUuid) {
        if (THINKING.isEmpty()) return;
        if (recipientUuid != null && !recipientUuid.isBlank()) {
            try {
                UUID id = UUID.fromString(recipientUuid);
                if (THINKING.remove(id) != null && server != null) {
                    ServerPlayer player = server.getPlayerList().getPlayer(id);
                    if (player != null && !(player instanceof FolkPlayer)) {
                        player.displayClientMessage(Component.empty(), true);
                    }
                }
            } catch (IllegalArgumentException ignored) {}
            return;
        }
        var it = THINKING.entrySet().iterator();
        while (it.hasNext()) {
            var entry = it.next();
            if (speakerIdentity == null || speakerIdentity.isBlank()
                    || entry.getValue().botIdentity().equalsIgnoreCase(speakerIdentity)
                    || entry.getValue().botName().equalsIgnoreCase(speakerIdentity)) {
                UUID id = entry.getKey();
                it.remove();
                if (server != null) {
                    ServerPlayer player = server.getPlayerList().getPlayer(id);
                    if (player != null && !(player instanceof FolkPlayer)) {
                        player.displayClientMessage(Component.empty(), true);
                    }
                }
            }
        }
    }

    private static void tickThinking(MinecraftServer server) {
        if (THINKING.isEmpty() || server.getTickCount() % 4 != 0) return;
        long now = System.currentTimeMillis();
        String frame = THINKING_SPINNER[(server.getTickCount() / 4) % THINKING_SPINNER.length];
        var it = THINKING.entrySet().iterator();
        while (it.hasNext()) {
            var entry = it.next();
            ServerPlayer player = server.getPlayerList().getPlayer(entry.getKey());
            if (player == null || player instanceof FolkPlayer) {
                it.remove();
                continue;
            }
            if (now - entry.getValue().startedAtMs() > THINKING_TIMEOUT_MS) {
                it.remove();
                player.displayClientMessage(Component.empty(), true);
                continue;
            }
            long elapsedSec = Math.max(0L, (now - entry.getValue().startedAtMs()) / 1000L);
            String label;
            ChatFormatting color;
            if (elapsedSec >= 15L) {
                label = frame + " Still waiting for first token (" + elapsedSec + "s — model may be stalled)";
                color = ChatFormatting.RED;
            } else if (elapsedSec >= 5L) {
                label = frame + " Waiting for first token (" + elapsedSec + "s)…";
                color = ChatFormatting.YELLOW;
            } else {
                label = frame + " Waiting for " + entry.getValue().botName() + "…";
                color = ChatFormatting.GOLD;
            }
            player.displayClientMessage(Component.literal(label).withStyle(color), true);
        }
    }

    private static Set<String> ownerOnlineOnly() {
        String configured = System.getProperty("wayfolk.ownerOnlineOnly",
            System.getenv().getOrDefault("WAYFOLK_OWNER_ONLINE_ONLY", ""));
        Set<String> identities = new java.util.HashSet<>();
        for (String identity : configured.split(",")) {
            if (!identity.isBlank()) identities.add(identity.trim());
        }
        return identities;
    }

    private static boolean ownerIsOnline(MinecraftServer server, String identity) {
        for (ServerPlayer player : server.getPlayerList().getPlayers()) {
            if (!(player instanceof FolkPlayer) && !(player instanceof net.minecraftforge.common.util.FakePlayer)
                    && "owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(identity, player.getUUID().toString()))) {
                return true;
            }
        }
        return false;
    }

    /** Retire only configured owned bots whose actual owner account is absent. */
    public static void reconcileOwnerPresence(MinecraftServer server) {
        if (ReloadCoordinator.detached()) return;
        Set<String> selected = ownerOnlineOnly();
        if (selected.isEmpty()) return;
        Set<String> owned = new java.util.HashSet<>(java.util.Arrays.asList(
            dev.monofuel.wayfolk.nim.Wayfolk.ownedBots().split("\n")));
        for (String identity : names().toArray(new String[0])) {
            if (selected.contains(identity) && owned.contains(identity) && !ownerIsOnline(server, identity)) {
                despawn(server, identity);
            }
        }
    }

    private Folks() {}

    public static UUID uuidFor(String name) {
        return UUID.nameUUIDFromBytes(("wayfolk:" + name).getBytes(StandardCharsets.UTF_8));
    }

    public static boolean isFolk(ServerPlayer player) {
        return player instanceof FolkPlayer folk && FOLKS.get(folk.identityName()) == player;
    }

    public static FolkPlayer get(String name) {
        FolkPlayer stable = FOLKS.get(name);
        if (stable != null) return stable;
        return FOLKS.values().stream().filter(p -> p.getGameProfile().getName().equalsIgnoreCase(name)).findFirst().orElse(null);
    }

    public static Set<String> names() {
        return FOLKS.keySet();
    }

    /** Keep administrative respawns by a presented name on the original save. */
    static void rememberName(FolkPlayer player) {
        KNOWN_LEVELS.put(player.identityName(), player.serverLevel());
        KNOWN_IDENTITIES.put(player.identityName().toLowerCase(Locale.ROOT), player.identityName());
        KNOWN_IDENTITIES.put(player.getGameProfile().getName().toLowerCase(Locale.ROOT), player.identityName());
    }

    /** Returns false if the name is taken. */
    public static boolean spawn(MinecraftServer server, String name) {
        if (ReloadCoordinator.detached()) throw new IllegalStateException("Wayfolk reload in progress; spawn after it finishes");
        String identity = KNOWN_IDENTITIES.getOrDefault(name.toLowerCase(Locale.ROOT), name);
        if (get(identity) != null || get(name) != null || server.getPlayerList().getPlayerByName(name) != null
                || server.getPlayerList().getPlayerByName(identity) != null) {
            return false;
        }
        GameProfile profile = new GameProfile(uuidFor(identity), identity);
        FolkPlayer player = new FolkPlayer(server, server.overworld(), profile);
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player);
        if (player.isDeadOrDying()) {
            // Saved dead: a fake player has no client to press "Respawn".
            player.setHealth(player.getMaxHealth());
            player.deathTime = 0;
        }
        FOLKS.put(identity, player);
        rememberName(player);
        dev.monofuel.wayfolk.nim.Wayfolk.addFolkNamed(identity, player.getId(), player.getGameProfile().getName());
        return true;
    }

    /**
     * Starts the default folk and every bot with a durable owner, each once,
     * through the normal spawn path. Saved player data keeps each bot's UUID,
     * chosen name and equipment; native state is keyed by the same identity.
     */
    public static void restore(MinecraftServer server, String defaultName) {
        Set<String> wanted = new java.util.LinkedHashSet<>();
        Set<String> owned = new java.util.HashSet<>();
        // Dedicated multiplayer servers spawn per-player bots on join; only restore owned bots there.
        if (!server.isDedicatedServer()) {
            wanted.add(defaultName);
        }
        for (String identity : dev.monofuel.wayfolk.nim.Wayfolk.ownedBots().split("\n")) {
            if (!identity.isEmpty()) { wanted.add(identity); owned.add(identity); }
        }
        Set<String> selected = ownerOnlineOnly();
        for (String identity : wanted) {
            if (selected.contains(identity) && owned.contains(identity) && !ownerIsOnline(server, identity)) continue;
            if (FOLKS.size() >= Bridge.MAX_FOLKS) {
                LOGGER.warn("wayfolk: not restoring {}; {} folks is the bridge limit", identity, Bridge.MAX_FOLKS);
                continue;
            }
            try {
                if (spawn(server, identity)) DevLog.info("spawned " + identity);
            } catch (RuntimeException e) {
                LOGGER.error("wayfolk: could not restore {}", identity, e);
            }
        }
    }

    /** Returns false if there is no folk with that name. */
    public static boolean despawn(MinecraftServer server, String name) {
        if (ReloadCoordinator.detached()) throw new IllegalStateException("Wayfolk reload in progress; despawn after it finishes");
        FolkPlayer player = get(name);
        if (player == null) {
            return false;
        }
        String identity = player.identityName();
        rememberName(player);
        FOLKS.remove(identity);
        dev.monofuel.wayfolk.nim.Wayfolk.removeFolk(identity);
        player.connection.onDisconnect(Component.literal("Despawned"));
        DevLog.info("despawned " + name);
        return true;
    }

    /** Starts the native side and hands it every live folk and player. */
    public static void attach(MinecraftServer server) {
        if (attachedServer != server) {
            KNOWN_IDENTITIES.clear();
            KNOWN_LEVELS.clear();
            ONBOARDING.clear();
            attachedServer = server;
        }
        // Native ownership may have been restored from another state; the
        // periodic scan checks every online human again.
        ONBOARDED.clear();
        dev.monofuel.wayfolk.nim.Wayfolk.start(Wayfolk.luaDir());
        Bridge.bind();
        for (Map.Entry<String, FolkPlayer> e : FOLKS.entrySet()) {
            rememberName(e.getValue());
            dev.monofuel.wayfolk.nim.Wayfolk.addFolkNamed(e.getKey(), e.getValue().getId(), e.getValue().getGameProfile().getName());
        }
        for (ServerPlayer player : server.getPlayerList().getPlayers()) {
            if (!(player instanceof FolkPlayer)) {
                dev.monofuel.wayfolk.nim.Wayfolk.playerIdentity(player.getId(), player.getGameProfile().getName(), player.getUUID().toString());
            }
        }
    }

    /** Stops the native side (Lua states, worker threads); folks stay in the world. */
    public static void detach(MinecraftServer server) {
        pause();
        dev.monofuel.wayfolk.nim.Wayfolk.shutdown();
    }

    public static void pause() {
        for (FolkPlayer folk : FOLKS.values()) {
            folk.slot = -1;
            folk.neutralize();
        }
    }

    public static void resume() { ReloadCoordinator.flushHumanEvents(); }

    /** Server-generated speech has no authenticated player chat session. */
    public static void broadcastChat(MinecraftServer server, ServerPlayer speaker, String text) {
        server.getPlayerList().broadcastSystemMessage(
            ChatType.bind(ChatType.CHAT, speaker).decorate(Component.literal(text)), false);
    }

    /** Private bot speech never falls back to a public broadcast when the recipient leaves. */
    public static boolean privateReply(MinecraftServer server, ServerPlayer speaker, String recipient, String text) {
        ServerPlayer player = server.getPlayerList().getPlayer(UUID.fromString(recipient));
        if (player == null || player instanceof FolkPlayer) return false;
        player.sendSystemMessage(ChatType.bind(ChatType.MSG_COMMAND_INCOMING, speaker).decorate(Component.literal(text)));
        return true;
    }

    public static void despawnAll(MinecraftServer server) {
        for (String name : names().toArray(new String[0])) {
            despawn(server, name);
        }
    }

    /** Record real death coordinates, keepInventory state, and dropped items before vanilla death drops them. */
    static void recordDeath(FolkPlayer folk) {
        boolean keepInv = folk.serverLevel().getGameRules().getBoolean(net.minecraft.world.level.GameRules.RULE_KEEPINVENTORY);
        JsonObject info = new JsonObject();
        info.addProperty("dimension", folk.serverLevel().dimension().location().toString());
        info.addProperty("x", folk.getX());
        info.addProperty("y", folk.getY());
        info.addProperty("z", folk.getZ());
        info.addProperty("tick", folk.serverLevel().getServer().getTickCount());
        info.addProperty("keepInventory", keepInv);
        var items = new com.google.gson.JsonArray();
        int totalCount = 0;
        if (!keepInv) {
            for (var stack : folk.getInventory().items) {
                if (stack.isEmpty()) continue;
                var row = new JsonObject();
                row.addProperty("item", net.minecraft.core.registries.BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath());
                row.addProperty("count", stack.getCount());
                row.addProperty("custom", Survival.custom(stack));
                items.add(row);
                totalCount += stack.getCount();
            }
            for (var stack : folk.getInventory().armor) {
                if (stack.isEmpty()) continue;
                var row = new JsonObject();
                row.addProperty("item", net.minecraft.core.registries.BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath());
                row.addProperty("count", stack.getCount());
                row.addProperty("custom", Survival.custom(stack));
                items.add(row);
                totalCount += stack.getCount();
            }
        }
        info.addProperty("droppedCount", totalCount);
        info.add("items", items);
        LAST_DEATHS.put(folk.identityName(), info);
    }

    static JsonObject lastDeath(String identity) {
        return LAST_DEATHS.get(identity);
    }

    static void clearLastDeath(String identity) {
        LAST_DEATHS.remove(identity);
    }

    /** Respawns folks that died; nobody is there to press "Respawn" for them. */
    private static void respawnDead(MinecraftServer server) {
        for (Map.Entry<String, FolkPlayer> e : FOLKS.entrySet().toArray(new Map.Entry[0])) {
            FolkPlayer folk = e.getValue();
            if (folk.isDeadOrDying() && folk.deathTime >= RESPAWN_AFTER_TICKS) {
                String name = e.getKey();
                BlockPos bedPos = folk.getRespawnPosition();
                var bedDim = folk.getRespawnDimension();
                float bedAngle = folk.getRespawnAngle();
                boolean bedForced = folk.isRespawnForced();
                DevLog.info(name + " died (" + folk.getCombatTracker().getDeathMessage().getString()
                    + ") at " + folk.blockPosition().toShortString() + ", respawning");
                despawn(server, name);
                spawn(server, name);
                FolkPlayer fresh = FOLKS.get(name);
                if (fresh != null) {
                    boolean placedAtBed = false;
                    if (bedPos != null) {
                        var respawnLevel = server.getLevel(bedDim);
                        if (respawnLevel != null) {
                            var found = net.minecraft.world.entity.player.Player
                                .findRespawnPositionAndUseSpawnBlock(respawnLevel, bedPos, bedAngle, bedForced, true);
                            if (found.isPresent()) {
                                var pt = found.get();
                                fresh.setRespawnPosition(bedDim, bedPos, bedAngle, bedForced, false);
                                fresh.teleportTo(respawnLevel, pt.x, pt.y, pt.z, bedAngle, 0);
                                placedAtBed = true;
                            }
                        }
                    }
                    if (!placedAtBed) {
                        BlockPos top = server.overworld().getHeightmapPos(
                            Heightmap.Types.MOTION_BLOCKING_NO_LEAVES, server.overworld().getSharedSpawnPos());
                        fresh.teleportTo(server.overworld(), top.getX() + 0.5, top.getY(), top.getZ() + 0.5, 0, 0);
                    }
                }
            }
        }
    }

    /**
     * True only for a real client on a server that authenticates players with
     * Mojang's session service, so the UUID is the server-verified account and
     * not a client-chosen name or UUID. Bots, Forge fake players, in-memory
     * fixture connections and the GameTest server never qualify.
     */
    public static boolean authenticatedHuman(MinecraftServer server, ServerPlayer player) {
        return !(player instanceof FolkPlayer) && !(player instanceof net.minecraftforge.common.util.FakePlayer)
            && player.connection != null && !(player.connection.connection instanceof FolkConnection)
            && player.getUUID().version() == 4 && server.usesAuthentication()
            && !(server instanceof net.minecraft.gametest.framework.GameTestServer);
    }

    /**
     * Gives an authenticated human their own persistent bot, or brings back the
     * one they already own. The caller establishes authentication. A new bot's
     * ownership is saved first; it joins only after the durable write succeeds.
     */
    public static void onboard(MinecraftServer server, ServerPlayer player) {
        ONBOARDED.remove(player.getUUID());
        ONBOARDING.put(player.getUUID(), 0);
        // The bot itself joins on the next tick rather than inside this player's login.
        if (!ReloadCoordinator.detached()) onboardStep(server, player.getUUID(), false);
    }

    private static void onboardPlayers(MinecraftServer server) {
        if (server.getTickCount() % ONBOARD_SCAN_TICKS == 0) {
            // Covers humans already online at startup or a native reload, and
            // joins that arrived while the native side was detached.
            for (ServerPlayer player : server.getPlayerList().getPlayers()) {
                if (!ONBOARDED.contains(player.getUUID()) && authenticatedHuman(server, player)) {
                    ONBOARDING.putIfAbsent(player.getUUID(), 0);
                }
            }
        }
        for (UUID uuid : ONBOARDING.keySet().toArray(new UUID[0])) {
            try {
                onboardStep(server, uuid, true);
            } catch (RuntimeException e) {
                // Keep the rest of the tick running; the player's next join retries.
                ONBOARDING.remove(uuid);
                ONBOARDED.add(uuid);
                LOGGER.error("wayfolk: onboarding {} failed", uuid, e);
            }
        }
    }

    private static JsonObject provision(UUID owner, String ownerName, String bot) {
        return JsonParser.parseString(dev.monofuel.wayfolk.nim.Wayfolk.onboardOwner(owner.toString(), ownerName, bot,
            bot.isEmpty() ? "" : uuidFor(bot).toString())).getAsJsonObject();
    }

    private static void onboardStep(MinecraftServer server, UUID uuid, boolean spawnNow) {
        ServerPlayer owner = server.getPlayerList().getPlayer(uuid);
        if (owner == null || owner instanceof FolkPlayer) {
            // Offline: the next join continues from whatever was saved.
            ONBOARDING.remove(uuid);
            return;
        }
        String ownerName = owner.getGameProfile().getName();
        JsonObject state = provision(uuid, ownerName, "");
        if (state.get("bot").getAsString().isEmpty()) {
            int now = server.getTickCount();
            if (now < ONBOARDING.get(uuid)) return;
            ONBOARDING.put(uuid, now + ONBOARD_RETRY_TICKS);
            if (FOLKS.size() >= Bridge.MAX_FOLKS) {
                DevLog.info("onboarding: no bot for " + ownerName + "; " + Bridge.MAX_FOLKS + " folks is the bridge limit");
                return;
            }
            state = assignNewBot(server, uuid, ownerName);
            if (state == null) return;
        }
        if (!state.get("saved").getAsBoolean()) return;
        String bot = state.get("bot").getAsString();
        if (!spawnNow && !FOLKS.containsKey(bot)) return;
        ONBOARDING.remove(uuid);
        ONBOARDED.add(uuid);
        if (FOLKS.containsKey(bot)) return;
        try {
            if (spawn(server, bot)) DevLog.info("onboarding: " + bot + " joined for " + ownerName);
            else DevLog.info("onboarding: " + bot + " for " + ownerName + " could not join; its name is in use");
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: could not spawn {} for {}", bot, ownerName, e);
        }
    }

    /** Assigns the first free default name; the bot joins once the assignment is saved. */
    private static JsonObject assignNewBot(MinecraftServer server, UUID owner, String ownerName) {
        for (String candidate : dev.monofuel.wayfolk.nim.Wayfolk.botNameCandidates(ownerName).split("\n")) {
            if (!botNameFree(server, candidate)) continue;
            JsonObject state = provision(owner, ownerName, candidate);
            if (state.get("taken").getAsBoolean()) continue;
            if (state.get("bot").getAsString().isEmpty()) {
                DevLog.info("onboarding: no bot for " + ownerName + ": " + state.get("message").getAsString());
                return null;
            }
            DevLog.info("onboarding: assigning " + candidate + " to " + ownerName + " (" + owner + ")");
            return state;
        }
        DevLog.info("onboarding: no free bot name for " + ownerName);
        return null;
    }

    /**
     * True when no player, bot, saved player data or bot memory uses the name,
     * so a new bot never inherits another bot's inventory, memory or jobs.
     */
    private static boolean botNameFree(MinecraftServer server, String name) {
        if (KNOWN_IDENTITIES.containsKey(name.toLowerCase(Locale.ROOT)) || get(name) != null) return false;
        for (ServerPlayer player : server.getPlayerList().getPlayers()) {
            if (player.getGameProfile().getName().equalsIgnoreCase(name)
                    || player instanceof FolkPlayer folk && folk.identityName().equalsIgnoreCase(name)) return false;
        }
        for (String[] reserved : new String[][]{server.getPlayerList().getWhiteListNames(), server.getPlayerList().getOpNames()}) {
            for (String taken : reserved) if (taken.equalsIgnoreCase(name)) return false;
        }
        if (Files.exists(server.getWorldPath(LevelResource.PLAYER_DATA_DIR).resolve(uuidFor(name) + ".dat"))) return false;
        Path memory = Path.of(Wayfolk.luaDir()).getParent().resolve("memory");
        if (!Files.isDirectory(memory)) return true;
        try (var files = Files.list(memory)) {
            return files.noneMatch(file -> file.getFileName().toString().equalsIgnoreCase(name + ".json"));
        } catch (IOException e) {
            return false;
        }
    }

    /** Runs the Nim brain and delivers finished LLM replies. Called every server tick. */
    public static void tick(MinecraftServer server) {
        if (ReloadCoordinator.detached()) { pause(); return; }
        if (server.getTickCount() % ONBOARD_SCAN_TICKS == 0) reconcileOwnerPresence(server);
        respawnDead(server);
        onboardPlayers(server);
        Bridge.tick(server, FOLKS.values());
        tickThinking(server);
        Queries.answerPending();
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingLogs() > 0) {
            DevLog.info("lua: " + dev.monofuel.wayfolk.nim.Wayfolk.takeLog());
        }
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingSpeechChunks() > 0) {
            String chunkJson = dev.monofuel.wayfolk.nim.Wayfolk.takeSpeechChunk();
            if (!chunkJson.isEmpty()) {
                JsonObject chunk = JsonParser.parseString(chunkJson).getAsJsonObject();
                Voice.speakChunk(chunk.get("speaker").getAsString(),
                    chunk.get("recipient").getAsString(), chunk.get("text").getAsString());
            }
        }
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingReplies() > 0) {
            try (Reply reply = dev.monofuel.wayfolk.nim.Wayfolk.takeReply()) {
                clearThinking(server, reply.getSpeaker(), reply.getRecipient());
                for (ReplyObserver obs : REPLY_OBSERVERS) {
                    obs.onReply(reply.getSpeaker(), reply.getRecipient(), reply.getText(), reply.getIsError());
                }
                if (reply.getIsError()) {
                    DevMcp.failure("chat for " + reply.getSpeaker(), reply.getText());
                    DevLog.info("LLM request for " + reply.getSpeaker() + " failed: " + reply.getText());
                    if (!reply.getRecipient().isEmpty()) {
                        try {
                            ServerPlayer target = server.getPlayerList().getPlayer(UUID.fromString(reply.getRecipient()));
                            playCue(target, CueKind.ALERT);
                        } catch (IllegalArgumentException ignored) {}
                    }
                    continue;
                }
                FolkPlayer player = FOLKS.get(reply.getSpeaker());
                if (player == null) {
                    continue;
                }
                String display = player.getGameProfile().getName();
                if (reply.getRecipient().isEmpty()) {
                    DevLog.info("chat <" + reply.getSpeaker() + "> " + reply.getText());
                    broadcastChat(server, player, reply.getText());
                    for (ServerPlayer human : server.getPlayerList().getPlayers()) {
                        if (human instanceof FolkPlayer) continue;
                        if (human.serverLevel() == player.serverLevel() && human.distanceToSqr(player) <= 32.0 * 32.0) {
                            flashHud(human, display, reply.getText(), ChatFormatting.GREEN);
                            playCue(human, CueKind.REPLY_READY);
                        }
                    }
                } else {
                    boolean delivered = privateReply(server, player, reply.getRecipient(), reply.getText());
                    if (delivered) {
                        try {
                            ServerPlayer target = server.getPlayerList().getPlayer(UUID.fromString(reply.getRecipient()));
                            flashHud(target, display, reply.getText(), ChatFormatting.GREEN);
                            playCue(target, CueKind.REPLY_READY);
                        } catch (IllegalArgumentException ignored) {}
                    }
                    Voice.reply(reply.getSpeaker(), reply.getRecipient(), reply.getText(), !reply.getAlreadySpoken());
                    DevLog.info("private reply from " + reply.getSpeaker() + " to " + reply.getRecipient()
                        + (delivered ? " delivered" : " not delivered: recipient offline"));
                }
                DevMcp.reply(reply.getSpeaker(), reply.getText(), reply.getTrace());
            }
        }
    }
}
