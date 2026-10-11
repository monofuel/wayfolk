package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import java.nio.ByteBuffer;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;

/**
 * A server-side player with no client. The server simulates its movement:
 * it is ticked like a connected player would be, and its inputs come from
 * the Nim action buffer instead of movement packets.
 */
public class FolkPlayer extends ServerPlayer {
    /** Action slot written by Nim for this folk, or -1 before the first snapshot. */
    int slot = -1;

    public FolkPlayer(MinecraftServer server, ServerLevel level, GameProfile profile) {
        super(server, level, profile);
    }

    @Override
    public boolean isControlledByLocalInstance() {
        return true;
    }

    @Override
    public void tick() {
        applyActions();
        super.tick();
        doTick();
    }

    private void applyActions() {
        ByteBuffer actions = Bridge.actions();
        if (slot < 0 || actions == null) {
            return;
        }
        int a = slot * Bridge.ACTION_SLOT_SIZE;
        float yaw = actions.getFloat(a + Bridge.ACTION_YAW);
        float pitch = actions.getFloat(a + Bridge.ACTION_PITCH);
        zza = actions.getFloat(a + Bridge.ACTION_FORWARD);
        xxa = actions.getFloat(a + Bridge.ACTION_STRAFE);
        setYRot(yaw);
        setYHeadRot(yaw);
        setYBodyRot(yaw);
        setXRot(pitch);
        setJumping(actions.get(a + Bridge.ACTION_JUMP) != 0);
        setSprinting(actions.get(a + Bridge.ACTION_SPRINT) != 0);
        setShiftKeyDown(actions.get(a + Bridge.ACTION_SNEAK) != 0);
    }
}
