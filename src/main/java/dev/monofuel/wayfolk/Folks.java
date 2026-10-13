package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import com.mojang.logging.LogUtils;
import dev.monofuel.wayfolk.nim.Reply;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.network.chat.ChatType;
import net.minecraft.network.chat.Component;
import net.minecraft.network.chat.PlayerChatMessage;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.levelgen.Heightmap;
import org.slf4j.Logger;

/** The fake players in the world. Called on the server thread. */
public final class Folks {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final Map<String, FolkPlayer> FOLKS = new LinkedHashMap<>();
    private static final int RESPAWN_AFTER_TICKS = 20;

    private Folks() {}

    public static UUID uuidFor(String name) {
        return UUID.nameUUIDFromBytes(("wayfolk:" + name).getBytes(StandardCharsets.UTF_8));
    }

    public static boolean isFolk(ServerPlayer player) {
        return FOLKS.get(player.getGameProfile().getName()) == player;
    }

    public static FolkPlayer get(String name) {
        return FOLKS.get(name);
    }

    public static Set<String> names() {
        return FOLKS.keySet();
    }

    /** Returns false if the name is taken. */
    public static boolean spawn(MinecraftServer server, String name) {
        if (ReloadCoordinator.detached()) throw new IllegalStateException("Wayfolk reload in progress; spawn after it finishes");
        if (FOLKS.containsKey(name) || server.getPlayerList().getPlayerByName(name) != null) {
            return false;
        }
        GameProfile profile = new GameProfile(uuidFor(name), name);
        FolkPlayer player = new FolkPlayer(server, server.overworld(), profile);
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player);
        if (player.isDeadOrDying()) {
            // Saved dead: a fake player has no client to press "Respawn".
            player.setHealth(player.getMaxHealth());
            player.deathTime = 0;
        }
        FOLKS.put(name, player);
        dev.monofuel.wayfolk.nim.Wayfolk.addFolk(name, player.getId());
        return true;
    }

    /** Returns false if there is no folk with that name. */
    public static boolean despawn(MinecraftServer server, String name) {
        if (ReloadCoordinator.detached()) throw new IllegalStateException("Wayfolk reload in progress; despawn after it finishes");
        FolkPlayer player = FOLKS.remove(name);
        if (player == null) {
            return false;
        }
        dev.monofuel.wayfolk.nim.Wayfolk.removeFolk(name);
        player.connection.onDisconnect(Component.literal("Despawned"));
        DevLog.info("despawned " + name);
        return true;
    }

    /** Starts the native side and hands it every live folk and player. */
    public static void attach(MinecraftServer server) {
        dev.monofuel.wayfolk.nim.Wayfolk.start(Wayfolk.luaDir());
        Bridge.bind();
        for (Map.Entry<String, FolkPlayer> e : FOLKS.entrySet()) {
            dev.monofuel.wayfolk.nim.Wayfolk.addFolk(e.getKey(), e.getValue().getId());
        }
        for (ServerPlayer player : server.getPlayerList().getPlayers()) {
            if (!(player instanceof FolkPlayer)) {
                dev.monofuel.wayfolk.nim.Wayfolk.playerJoined(player.getId(), player.getGameProfile().getName());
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

    public static void despawnAll(MinecraftServer server) {
        for (String name : names().toArray(new String[0])) {
            despawn(server, name);
        }
    }

    /** Respawns folks that died; nobody is there to press "Respawn" for them. */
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
                    BlockPos top = server.overworld().getHeightmapPos(
                        Heightmap.Types.MOTION_BLOCKING_NO_LEAVES, server.overworld().getSharedSpawnPos());
                    fresh.teleportTo(server.overworld(), top.getX() + 0.5, top.getY(), top.getZ() + 0.5, 0, 0);
                }
            }
        }
    }

    /** Runs the Nim brain and delivers finished LLM replies. Called every server tick. */
    public static void tick(MinecraftServer server) {
        if (ReloadCoordinator.detached()) { pause(); return; }
        respawnDead(server);
        Bridge.tick(server, FOLKS.values());
        Queries.answerPending();
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingLogs() > 0) {
            DevLog.info("lua: " + dev.monofuel.wayfolk.nim.Wayfolk.takeLog());
        }
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingReplies() > 0) {
            try (Reply reply = dev.monofuel.wayfolk.nim.Wayfolk.takeReply()) {
                if (reply.getIsError()) {
                    DevLog.info("LLM request for " + reply.getSpeaker() + " failed: " + reply.getText());
                    continue;
                }
                FolkPlayer player = FOLKS.get(reply.getSpeaker());
                if (player == null) {
                    continue;
                }
                DevLog.info("chat <" + reply.getSpeaker() + "> " + reply.getText());
                server.getPlayerList().broadcastChatMessage(
                    PlayerChatMessage.unsigned(player.getUUID(), reply.getText()),
                    player,
                    ChatType.bind(ChatType.CHAT, player));
            }
        }
    }
}
