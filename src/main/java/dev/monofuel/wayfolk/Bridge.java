package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Wayfolk;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Collection;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.Vec3;

/**
 * The per-tick world snapshot and action buffers shared with Nim. The layout
 * is defined in native/bridge.nim and read here from the generated constants.
 */
public final class Bridge {
    static final int MAX_FOLKS = (int) Wayfolk.MAX_FOLKS;
    static final int MAX_PLAYERS = (int) Wayfolk.MAX_PLAYERS;
    static final int GRID_WIDTH = (int) Wayfolk.GRID_WIDTH;
    static final int GRID_HEIGHT = (int) Wayfolk.GRID_HEIGHT;
    static final int GRID_DEPTH = (int) Wayfolk.GRID_DEPTH;
    static final int HEADER_TICK = (int) Wayfolk.HEADER_TICK;
    static final int HEADER_FOLK_COUNT = (int) Wayfolk.HEADER_FOLK_COUNT;
    static final int HEADER_PLAYER_COUNT = (int) Wayfolk.HEADER_PLAYER_COUNT;
    static final int FOLK_ENTITY_ID = (int) Wayfolk.FOLK_ENTITY_ID;
    static final int FOLK_POS_X = (int) Wayfolk.FOLK_POS_X;
    static final int FOLK_POS_Y = (int) Wayfolk.FOLK_POS_Y;
    static final int FOLK_POS_Z = (int) Wayfolk.FOLK_POS_Z;
    static final int FOLK_VEL_X = (int) Wayfolk.FOLK_VEL_X;
    static final int FOLK_VEL_Y = (int) Wayfolk.FOLK_VEL_Y;
    static final int FOLK_VEL_Z = (int) Wayfolk.FOLK_VEL_Z;
    static final int FOLK_YAW = (int) Wayfolk.FOLK_YAW;
    static final int FOLK_PITCH = (int) Wayfolk.FOLK_PITCH;
    static final int FOLK_ON_GROUND = (int) Wayfolk.FOLK_ON_GROUND;
    static final int FOLK_HORIZONTAL_COLLISION = (int) Wayfolk.FOLK_HORIZONTAL_COLLISION;
    static final int FOLK_HEALTH = (int) Wayfolk.FOLK_HEALTH;
    static final int FOLK_GRID = (int) Wayfolk.FOLK_GRID;
    static final int FOLK_SLOT_SIZE = (int) Wayfolk.FOLK_SLOT_SIZE;
    static final int PLAYER_ENTITY_ID = (int) Wayfolk.PLAYER_ENTITY_ID;
    static final int PLAYER_POS_X = (int) Wayfolk.PLAYER_POS_X;
    static final int PLAYER_POS_Y = (int) Wayfolk.PLAYER_POS_Y;
    static final int PLAYER_POS_Z = (int) Wayfolk.PLAYER_POS_Z;
    static final int PLAYER_SLOT_SIZE = (int) Wayfolk.PLAYER_SLOT_SIZE;
    static final int FOLKS_OFFSET = (int) Wayfolk.FOLKS_OFFSET;
    static final int PLAYERS_OFFSET = (int) Wayfolk.PLAYERS_OFFSET;
    static final int WORLD_BUFFER_SIZE = (int) Wayfolk.WORLD_BUFFER_SIZE;
    static final int ACTION_FORWARD = (int) Wayfolk.ACTION_FORWARD;
    static final int ACTION_STRAFE = (int) Wayfolk.ACTION_STRAFE;
    static final int ACTION_YAW = (int) Wayfolk.ACTION_YAW;
    static final int ACTION_PITCH = (int) Wayfolk.ACTION_PITCH;
    static final int ACTION_JUMP = (int) Wayfolk.ACTION_JUMP;
    static final int ACTION_SPRINT = (int) Wayfolk.ACTION_SPRINT;
    static final int ACTION_SNEAK = (int) Wayfolk.ACTION_SNEAK;
    static final int ACTION_SLOT_SIZE = (int) Wayfolk.ACTION_SLOT_SIZE;
    static final int ACTION_BUFFER_SIZE = (int) Wayfolk.ACTION_BUFFER_SIZE;

    private static final int STATS_WINDOW = 1200;

    private static ByteBuffer world;
    private static ByteBuffer actions;
    private static final BlockPos.MutableBlockPos CURSOR = new BlockPos.MutableBlockPos();
    private static final long[] fillNanos = new long[STATS_WINDOW];
    private static final long[] nimNanos = new long[STATS_WINDOW];
    private static int statsIndex;
    private static int statsCount;

    private Bridge() {}

    static ByteBuffer actions() {
        return actions;
    }

    /** Allocates the shared buffers and hands them to Nim. */
    public static void bind() {
        world = ByteBuffer.allocateDirect(WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        actions = ByteBuffer.allocateDirect(ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        Wayfolk.bindBuffers(world, WORLD_BUFFER_SIZE, actions, ACTION_BUFFER_SIZE);
        statsIndex = 0;
        statsCount = 0;
    }

    /** Writes this tick's snapshot and lets Nim fill the action buffer. */
    public static void tick(MinecraftServer server, Collection<FolkPlayer> folks) {
        if (world == null) {
            return;
        }
        long start = System.nanoTime();
        world.putLong(HEADER_TICK, server.getTickCount());

        int folkCount = 0;
        for (FolkPlayer folk : folks) {
            if (folkCount == MAX_FOLKS) {
                break;
            }
            folk.slot = folkCount;
            writeFolk(FOLKS_OFFSET + folkCount * FOLK_SLOT_SIZE, folk);
            folkCount++;
        }
        world.putInt(HEADER_FOLK_COUNT, folkCount);

        int playerCount = 0;
        List<ServerPlayer> players = server.getPlayerList().getPlayers();
        for (ServerPlayer player : players) {
            if (playerCount == MAX_PLAYERS) {
                break;
            }
            if (player instanceof FolkPlayer) {
                continue;
            }
            int p = PLAYERS_OFFSET + playerCount * PLAYER_SLOT_SIZE;
            world.putInt(p + PLAYER_ENTITY_ID, player.getId());
            world.putDouble(p + PLAYER_POS_X, player.getX());
            world.putDouble(p + PLAYER_POS_Y, player.getY());
            world.putDouble(p + PLAYER_POS_Z, player.getZ());
            playerCount++;
        }
        world.putInt(HEADER_PLAYER_COUNT, playerCount);

        long filled = System.nanoTime();
        Wayfolk.tick();
        long done = System.nanoTime();

        fillNanos[statsIndex] = filled - start;
        nimNanos[statsIndex] = done - filled;
        statsIndex = (statsIndex + 1) % STATS_WINDOW;
        statsCount = Math.min(statsCount + 1, STATS_WINDOW);
    }

    private static void writeFolk(int f, FolkPlayer folk) {
        Vec3 vel = folk.getDeltaMovement();
        world.putInt(f + FOLK_ENTITY_ID, folk.getId());
        world.putDouble(f + FOLK_POS_X, folk.getX());
        world.putDouble(f + FOLK_POS_Y, folk.getY());
        world.putDouble(f + FOLK_POS_Z, folk.getZ());
        world.putFloat(f + FOLK_VEL_X, (float) vel.x);
        world.putFloat(f + FOLK_VEL_Y, (float) vel.y);
        world.putFloat(f + FOLK_VEL_Z, (float) vel.z);
        world.putFloat(f + FOLK_YAW, folk.getYRot());
        world.putFloat(f + FOLK_PITCH, folk.getXRot());
        world.put(f + FOLK_ON_GROUND, (byte) (folk.onGround() ? 1 : 0));
        world.put(f + FOLK_HORIZONTAL_COLLISION, (byte) (folk.horizontalCollision ? 1 : 0));
        world.putFloat(f + FOLK_HEALTH, folk.getHealth());

        ServerLevel level = folk.serverLevel();
        int baseX = folk.getBlockX() - GRID_WIDTH / 2;
        int baseY = folk.getBlockY() - 2;
        int baseZ = folk.getBlockZ() - GRID_DEPTH / 2;
        int g = f + FOLK_GRID;
        for (int y = 0; y < GRID_HEIGHT; y++) {
            for (int z = 0; z < GRID_DEPTH; z++) {
                for (int x = 0; x < GRID_WIDTH; x++) {
                    CURSOR.set(baseX + x, baseY + y, baseZ + z);
                    BlockState state = level.getBlockState(CURSOR);
                    world.putInt(g, state.isAir() ? 0 : Block.getId(state));
                    g += 4;
                }
            }
        }
    }

    /** Average snapshot fill and Nim tick time over the last minute of ticks. */
    public static String stats() {
        if (statsCount == 0) {
            return "no ticks yet";
        }
        long fill = 0;
        long nim = 0;
        for (int i = 0; i < statsCount; i++) {
            fill += fillNanos[i];
            nim += nimNanos[i];
        }
        return String.format("over %d ticks: snapshot fill %.1f us, Nim tick %.1f us per tick",
            statsCount, fill / 1000.0 / statsCount, nim / 1000.0 / statsCount);
    }
}
