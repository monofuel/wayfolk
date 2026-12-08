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
import net.minecraft.core.BlockPos;
import net.minecraft.network.DisconnectionDetails;
import net.minecraft.network.chat.ChatType;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ClientInformation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.server.network.CommonListenerCookie;
import net.minecraft.world.level.levelgen.Heightmap;
import net.minecraft.world.level.storage.LevelResource;
import org.slf4j.Logger;

/** The fake players in the world. Called on the server thread. */
public final class Folks {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final Map<String, FolkPlayer> FOLKS = new LinkedHashMap<>();
    private static final Map<String, String> KNOWN_IDENTITIES = new LinkedHashMap<>();
    private static final Map<String, ServerLevel> KNOWN_LEVELS = new LinkedHashMap<>();
    private static MinecraftServer attachedServer;
    private static final int RESPAWN_AFTER_TICKS = 20;
    private static final Map<UUID, Integer> ONBOARDING = new LinkedHashMap<>();
    private static final Set<UUID> ONBOARDED = new java.util.HashSet<>();
    private static final int ONBOARD_SCAN_TICKS = 20;
    private static final int ONBOARD_RETRY_TICKS = 600;

    static boolean isExternalFakePlayer(ServerPlayer player) {
        return false;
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
            if (!(player instanceof FolkPlayer) && !isExternalFakePlayer(player)
                    && "owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(identity, player.getUUID().toString()))) {
                return true;
            }
        }
        return false;
    }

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

    static void rememberName(FolkPlayer player) {
        KNOWN_LEVELS.put(player.identityName(), player.level());
        KNOWN_IDENTITIES.put(player.identityName().toLowerCase(Locale.ROOT), player.identityName());
        KNOWN_IDENTITIES.put(player.getGameProfile().getName().toLowerCase(Locale.ROOT), player.identityName());
    }

    static Set<String> buildingEditRecipients(ServerLevel level) {
        for (FolkPlayer folk : FOLKS.values()) rememberName(folk);
        Set<String> result = new java.util.LinkedHashSet<>();
        KNOWN_LEVELS.forEach((identity, knownLevel) -> { if (knownLevel == level) result.add(identity); });
        return result;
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
        ServerLevel overworld = server.overworld();
        FolkPlayer player = new FolkPlayer(server, overworld, profile);
        BlockPos sharedSpawn = overworld.getSharedSpawnPos();
        BlockPos spawnPos = player.adjustSpawnLocation(overworld, sharedSpawn);
        player.setPos(spawnPos.getX() + 0.5, spawnPos.getY(), spawnPos.getZ() + 0.5);
        player.setYRot(overworld.getSharedSpawnAngle());
        player.setXRot(0.0F);
        CommonListenerCookie cookie = CommonListenerCookie.createInitial(profile, false);
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player, cookie);
        if (player.isDeadOrDying()) {
            player.setHealth(player.getMaxHealth());
            player.deathTime = 0;
        }
        FOLKS.put(identity, player);
        rememberName(player);
        dev.monofuel.wayfolk.nim.Wayfolk.addFolkNamed(identity, player.getId(), player.getGameProfile().getName());
        return true;
    }

    public static void restore(MinecraftServer server, String defaultName) {
        Set<String> wanted = new java.util.LinkedHashSet<>();
        Set<String> owned = new java.util.HashSet<>();
        wanted.add(defaultName);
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
        player.connection.onDisconnect(new DisconnectionDetails(Component.literal("Despawned")));
        DevLog.info("despawned " + name);
        return true;
    }

    public static void attach(MinecraftServer server) {
        if (attachedServer != server) {
            KNOWN_IDENTITIES.clear();
            KNOWN_LEVELS.clear();
            ONBOARDING.clear();
            attachedServer = server;
        }
        ONBOARDED.clear();
        dev.monofuel.wayfolk.nim.Wayfolk.setMinecraftVersion(net.minecraft.SharedConstants.getCurrentVersion().name());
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

    public static void broadcastChat(MinecraftServer server, ServerPlayer speaker, String text) {
        server.getPlayerList().broadcastSystemMessage(
            ChatType.bind(ChatType.CHAT, speaker).decorate(Component.literal(text)), false);
    }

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

    private static void respawnDead(MinecraftServer server) {
        for (Map.Entry<String, FolkPlayer> e : FOLKS.entrySet().toArray(new Map.Entry[0])) {
            FolkPlayer folk = e.getValue();
            if (folk.isDeadOrDying() && folk.deathTime >= RESPAWN_AFTER_TICKS) {
                String name = e.getKey();
                DevLog.info(name + " died (" + folk.getCombatTracker().getDeathMessage().getString()
                    + ") at " + folk.blockPosition().toShortString() + ", respawning");
                despawn(server, name);
                spawn(server, name);
                FolkPlayer fresh = FOLKS.get(name);
                if (fresh != null) {
                    BlockPos spawnPos = server.overworld().getSharedSpawnPos();
                    BlockPos top = server.overworld().getHeightmapPos(Heightmap.Types.MOTION_BLOCKING_NO_LEAVES, spawnPos);
                    fresh.teleportTo(server.overworld(), top.getX() + 0.5, top.getY(), top.getZ() + 0.5, Set.of(), 0, 0, true);
                }
            }
        }
    }

    public static boolean authenticatedHuman(MinecraftServer server, ServerPlayer player) {
        return !(player instanceof FolkPlayer) && !isExternalFakePlayer(player)
            && player.connection != null && !(player.connection.connection instanceof FolkConnection)
            && player.getUUID().version() == 4 && server.usesAuthentication()
            && !(server instanceof net.minecraft.gametest.framework.GameTestServer);
    }

    public static void onboard(MinecraftServer server, ServerPlayer player) {
        ONBOARDED.remove(player.getUUID());
        ONBOARDING.put(player.getUUID(), 0);
        if (!ReloadCoordinator.detached()) onboardStep(server, player.getUUID(), false);
    }

    private static void onboardPlayers(MinecraftServer server) {
        if (server.getTickCount() % ONBOARD_SCAN_TICKS == 0) {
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

    public static void tick(MinecraftServer server) {
        if (ReloadCoordinator.detached()) { pause(); return; }
        if (server.getTickCount() % ONBOARD_SCAN_TICKS == 0) reconcileOwnerPresence(server);
        respawnDead(server);
        onboardPlayers(server);
        Bridge.tick(server, FOLKS.values());
        Queries.answerPending();
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingLogs() > 0) {
            DevLog.info("lua: " + dev.monofuel.wayfolk.nim.Wayfolk.takeLog());
        }
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingReplies() > 0) {
            try (Reply reply = dev.monofuel.wayfolk.nim.Wayfolk.takeReply()) {
                if (reply.getIsError()) {
                    DevMcp.failure("chat for " + reply.getSpeaker(), reply.getText());
                    DevLog.info("LLM request for " + reply.getSpeaker() + " failed: " + reply.getText());
                    continue;
                }
                FolkPlayer player = FOLKS.get(reply.getSpeaker());
                if (player == null) {
                    continue;
                }
                if (reply.getRecipient().isEmpty()) {
                    DevLog.info("chat <" + reply.getSpeaker() + "> " + reply.getText());
                    broadcastChat(server, player, reply.getText());
                } else {
                    boolean delivered = privateReply(server, player, reply.getRecipient(), reply.getText());
                    Voice.reply(reply.getSpeaker(), reply.getRecipient(), reply.getText());
                    DevLog.info("private reply from " + reply.getSpeaker() + " to " + reply.getRecipient()
                        + (delivered ? " delivered" : " not delivered: recipient offline"));
                }
                DevMcp.reply(reply.getSpeaker(), reply.getText(), reply.getTrace());
            }
        }
    }
}
