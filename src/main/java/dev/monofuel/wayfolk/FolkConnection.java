package dev.monofuel.wayfolk;

import io.netty.channel.Channel;
import io.netty.channel.embedded.EmbeddedChannel;
import net.minecraft.network.Connection;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.chat.Component;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.PacketFlow;

/**
 * A connection with no network behind it. Packets sent to a folk are dropped.
 * Forge's network hooks inspect the netty pipeline, so an in-memory channel
 * stands in for a socket.
 */
public class FolkConnection extends Connection {
    private final EmbeddedChannel channel = new EmbeddedChannel();

    public FolkConnection() {
        super(PacketFlow.SERVERBOUND);
    }

    @Override
    public Channel channel() {
        return channel;
    }

    @Override
    public void send(Packet<?> packet) {}

    @Override
    public void send(Packet<?> packet, PacketSendListener listener) {}

    @Override
    public boolean isConnected() {
        return true;
    }

    @Override
    public void disconnect(Component reason) {}
}
