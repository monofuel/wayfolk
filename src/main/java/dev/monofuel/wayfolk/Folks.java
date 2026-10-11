package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import com.mojang.logging.LogUtils;
import dev.monofuel.wayfolk.nim.Reply;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import net.minecraft.network.chat.ChatType;
import net.minecraft.network.chat.Component;
import net.minecraft.network.chat.PlayerChatMessage;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import org.slf4j.Logger;

/** The fake players in the world. Called on the server thread. */
public final class Folks {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final Map<String, FolkPlayer> FOLKS = new LinkedHashMap<>();

    private Folks() {}

    public static UUID uuidFor(String name) {
        return UUID.nameUUIDFromBytes(("wayfolk:" + name).getBytes(StandardCharsets.UTF_8));
    }

    public static boolean isFolk(ServerPlayer player) {
        return FOLKS.get(player.getGameProfile().getName()) == player;
    }

    public static Set<String> names() {
        return FOLKS.keySet();
    }

    /** Returns false if the name is taken. */
    public static boolean spawn(MinecraftServer server, String name) {
        if (FOLKS.containsKey(name) || server.getPlayerList().getPlayerByName(name) != null) {
            return false;
        }
        GameProfile profile = new GameProfile(uuidFor(name), name);
        FolkPlayer player = new FolkPlayer(server, server.overworld(), profile);
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player);
        FOLKS.put(name, player);
        dev.monofuel.wayfolk.nim.Wayfolk.addFolk(name, player.getId());
        return true;
    }

    /** Returns false if there is no folk with that name. */
    public static boolean despawn(MinecraftServer server, String name) {
        FolkPlayer player = FOLKS.remove(name);
        if (player == null) {
            return false;
        }
        dev.monofuel.wayfolk.nim.Wayfolk.removeFolk(name);
        player.connection.onDisconnect(Component.literal("Despawned"));
        LOGGER.info("wayfolk: despawned {}", name);
        return true;
    }

    public static void despawnAll(MinecraftServer server) {
        for (String name : names().toArray(new String[0])) {
            despawn(server, name);
        }
    }

    /** Runs the Nim brain and delivers finished LLM replies. Called every server tick. */
    public static void tick(MinecraftServer server) {
        Bridge.tick(server, FOLKS.values());
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingLogs() > 0) {
            LOGGER.info("wayfolk lua: {}", dev.monofuel.wayfolk.nim.Wayfolk.takeLog());
        }
        while (dev.monofuel.wayfolk.nim.Wayfolk.pendingReplies() > 0) {
            try (Reply reply = dev.monofuel.wayfolk.nim.Wayfolk.takeReply()) {
                if (reply.getIsError()) {
                    LOGGER.warn("wayfolk: LLM request for {} failed: {}", reply.getSpeaker(), reply.getText());
                    continue;
                }
                FolkPlayer player = FOLKS.get(reply.getSpeaker());
                if (player == null) {
                    continue;
                }
                server.getPlayerList().broadcastChatMessage(
                    PlayerChatMessage.unsigned(player.getUUID(), reply.getText()),
                    player,
                    ChatType.bind(ChatType.CHAT, player));
            }
        }
    }
}
