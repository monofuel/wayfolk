package dev.monofuel.wayfolk;

import io.netty.channel.ChannelFutureListener;
import io.netty.channel.embedded.EmbeddedChannel;
import java.net.InetSocketAddress;
import net.minecraft.network.Connection;
import net.minecraft.network.DisconnectionDetails;
import net.minecraft.network.chat.Component;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.PacketFlow;

/**
 * A connection with no network behind it. Packets sent to a folk are dropped.
 * An in-memory Netty pipeline satisfies Minecraft's and Paper's protocol hooks.
 */
public class FolkConnection extends Connection {
    public FolkConnection() {
        super(PacketFlow.SERVERBOUND);
        EmbeddedChannel channel = new EmbeddedChannel();
        Connection.configureInMemoryPipeline(channel.pipeline(), PacketFlow.SERVERBOUND);
        configurePacketHandler(channel.pipeline());
        channel.pipeline().fireChannelActive();
        this.address = new InetSocketAddress("127.0.0.1", 0);
    }

    @Override
    public void send(Packet<?> packet) {}

    @Override
    public void send(Packet<?> packet, ChannelFutureListener listener) {}

    @Override
    public void send(Packet<?> packet, ChannelFutureListener listener, boolean flush) {}

    @Override
    public void flushChannel() {}

    @Override
    public boolean isConnected() {
        return true;
    }

    @Override
    public void disconnect(Component reason) {}

    @Override
    public void disconnect(DisconnectionDetails details) {}
}
