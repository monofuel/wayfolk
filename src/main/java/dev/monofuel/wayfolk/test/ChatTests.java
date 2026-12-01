package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.ArrayList;
import java.util.List;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.chat.PlayerChatMessage;
import net.minecraft.network.chat.SignedMessageValidator;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientboundPlayerChatPacket;
import net.minecraft.network.protocol.game.ClientboundSystemChatPacket;
import net.minecraft.server.network.ServerGamePacketListenerImpl;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class ChatTests {
    @GameTest(template = "empty16", batch = "chat_transport")
    public static void fakePlayerSpeechUsesSystemPackets(GameTestHelper h) {
        var server = h.getLevel().getServer();
        String suffix = Long.toString(System.nanoTime() % 1_000_000, 36);
        String speakerName = "ChatS" + suffix, observerName = "ChatO" + suffix;
        h.assertTrue(Folks.spawn(server, speakerName), "could not create speaker");
        h.assertTrue(Folks.spawn(server, observerName), "could not create observer");
        var speaker = Folks.get(speakerName);
        var observer = Folks.get(observerName);
        List<Packet<?>> sent = new ArrayList<>();
        var connection = new FolkConnection() {
            @Override public void send(Packet<?> packet) { sent.add(packet); }
            @Override public void send(Packet<?> packet, PacketSendListener listener) { sent.add(packet); }
        };
        observer.connection = new ServerGamePacketListenerImpl(server, connection, observer);
        try {
            h.assertTrue(!SignedMessageValidator.REJECT_ALL.updateAndValidate(
                PlayerChatMessage.unsigned(speaker.getUUID(), "hello")),
                "secure chat unexpectedly accepts a fake player's unsigned player message");
            Folks.broadcastChat(server, speaker, "Hello world!");
            Folks.broadcastChat(server, speaker, "Your compass is in Tools.");
            h.assertTrue(sent.stream().noneMatch(p -> p instanceof ClientboundPlayerChatPacket),
                "server-generated speech entered the signed player-chat stream");
            var messages = sent.stream().filter(p -> p instanceof ClientboundSystemChatPacket)
                .map(p -> (ClientboundSystemChatPacket) p).toList();
            h.assertTrue(messages.size() == 2, "observer did not receive both replies");
            h.assertTrue(messages.stream().noneMatch(ClientboundSystemChatPacket::overlay), "speech used the action bar");
            h.assertTrue(messages.get(0).content().getString().equals("<" + speakerName + "> Hello world!"),
                "speaker formatting changed");
            h.assertTrue(messages.get(1).content().getString().equals("<" + speakerName + "> Your compass is in Tools."),
                "task reply was not delivered");
            h.succeed();
        } finally {
            Folks.despawn(server, observerName);
            Folks.despawn(server, speakerName);
        }
    }
}
