package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundPlayerChatPacket;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class PrivateChatTests {
    private static final class Witness extends FolkConnection {
        final List<Packet<?>> packets = new ArrayList<>();
        @Override public void send(Packet<?> packet) { packets.add(packet); }
        @Override public void send(Packet<?> packet, PacketSendListener listener) { packets.add(packet); }
        boolean contains(String text) {
            return packets.stream().anyMatch(p -> p instanceof ClientboundSystemChatPacket s && s.content().getString().contains(text)
                || p instanceof ClientboundPlayerChatPacket c && c.body().content().contains(text));
        }
    }

    private static ServerPlayer human(MinecraftServer server, String name, Witness connection) {
        var player = new ServerPlayer(server, server.overworld(), new GameProfile(UUID.randomUUID(), name));
        server.getPlayerList().placeNewPlayer(connection, player);
        return player;
    }

    @GameTest(template = "empty16", timeoutTicks = 100, batch = "private_chat")
    public static void vanillaWhisperAliasesRemainPrivate(GameTestHelper h) {
        var server = h.getLevel().getServer();
        String suffix = Long.toString(System.nanoTime() % 1_000_000, 36);
        String name = "Whisper" + suffix;
        h.assertTrue(Folks.spawn(server, name), "could not spawn whisper target");
        var bot = Folks.get(name);
        var alicePackets = new Witness();
        var bobPackets = new Witness();
        var alice = human(server, "Alice" + suffix, alicePackets);
        var bob = human(server, "Bob" + suffix, bobPackets);
        String error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,
            "function on_chat(id,sender,text,key,recipient) local rows=memory.get('whispers') or {}; "
            + "rows[#rows+1]={sender=sender,text=text,recipient=recipient}; memory.set('whispers',rows) end; function update() end");
        h.assertTrue(error.isEmpty(), error);
        h.startSequence().thenExecuteAfter(2, () -> {
            alicePackets.packets.clear(); bobPackets.packets.clear();
            for (String alias : new String[]{"tell", "msg", "w"}) {
                int result = server.getCommands().performPrefixedCommand(alice.createCommandSourceStack(), alias + " " + name + " secret-" + alias);
                h.assertTrue(result == 1, alias + " did not execute normally");
            }
            int result = server.getCommands().performPrefixedCommand(alice.createCommandSourceStack(), "tell NobodyHere_ secret-missing");
            h.assertTrue(result == 0, "missing target unexpectedly succeeded");
        }).thenExecuteAfter(3, () -> {
            try {
                h.assertTrue("3".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "#memory.get('whispers')")), "whisper aliases did not all reach the bot");
                h.assertTrue("true".equals(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "for _,v in ipairs(memory.get('whispers')) do if v.recipient~='" + alice.getUUID() + "' or v.sender~='" + alice.getGameProfile().getName() + "' then return false end end; return true")),
                    "private sender identity was not retained");
                h.assertTrue(!bobPackets.contains("secret-"), "another player received a private request");
                h.assertTrue(Folks.privateReply(server, bot, alice.getUUID().toString(), "PRIVATE-ANSWER"), "private answer was not delivered");
                h.assertTrue(alicePackets.contains("PRIVATE-ANSWER"), "sender did not receive the private answer");
                h.assertTrue(!bobPackets.contains("PRIVATE-ANSWER"), "private answer was broadcast");
                h.assertTrue(alicePackets.packets.stream().noneMatch(p -> p instanceof ClientboundPlayerChatPacket c && c.body().content().contains("PRIVATE-ANSWER")),
                    "bot reply used signed player chat");
                server.getPlayerList().remove(alice);
                h.assertTrue(!Folks.privateReply(server, bot, alice.getUUID().toString(), "OFFLINE-ANSWER"), "offline delivery reported success");
                h.assertTrue(!bobPackets.contains("OFFLINE-ANSWER"), "offline answer became public");
            } finally {
                if (server.getPlayerList().getPlayer(alice.getUUID()) != null) server.getPlayerList().remove(alice);
                server.getPlayerList().remove(bob);
                Folks.despawn(server, name);
            }
        }).thenSucceed();
    }
}
