package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Wayfolk;
import java.lang.reflect.Method;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Collection;
import java.util.Comparator;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.ClipContext;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.HitResult;
import net.minecraft.world.phys.Vec3;

/**
 * The per-tick world snapshot and action buffers shared with Nim. The layout
 * is defined in native/bridge.nim and read here from the generated constants.
 */
public final class Bridge {
    static final int MAX_FOLKS = (int) Wayfolk.MAX_FOLKS;
    static final int MAX_PLAYERS = (int) Wayfolk.MAX_PLAYERS;
    static final int INVENTORY_SIZE = (int) Wayfolk.INVENTORY_SIZE;
    static final int MAX_DROPS = (int) Wayfolk.MAX_DROPS;
    static final int MAX_CONTAINER_SLOTS = (int) Wayfolk.MAX_CONTAINER_SLOTS;
    static final int FOLK_CONTAINER_COUNT = (int) Wayfolk.FOLK_CONTAINER_COUNT;
    static final int FOLK_CONTAINER = (int) Wayfolk.FOLK_CONTAINER;
    static final int ACTION_WITHDRAW = (int) Wayfolk.ACTION_WITHDRAW;
    static final int ACTION_WITHDRAW_ITEM = (int) Wayfolk.ACTION_WITHDRAW_ITEM;
    static final int ACTION_CRAFT = (int) Wayfolk.ACTION_CRAFT;
    static final int ACTION_CRAFT_ITEM = (int) Wayfolk.ACTION_CRAFT_ITEM;
    static final int ACTION_SWAP_FROM = (int) Wayfolk.ACTION_SWAP_FROM;
    static final int ACTION_SWAP_TO = (int) Wayfolk.ACTION_SWAP_TO;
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
    static final int FOLK_LOOK_HIT = (int) Wayfolk.FOLK_LOOK_HIT;
    static final int FOLK_LOOK_FACE = (int) Wayfolk.FOLK_LOOK_FACE;
    static final int FOLK_HEALTH = (int) Wayfolk.FOLK_HEALTH;
    static final int FOLK_LOOK_X = (int) Wayfolk.FOLK_LOOK_X;
    static final int FOLK_LOOK_Y = (int) Wayfolk.FOLK_LOOK_Y;
    static final int FOLK_LOOK_Z = (int) Wayfolk.FOLK_LOOK_Z;
    static final int FOLK_LOOK_BLOCK = (int) Wayfolk.FOLK_LOOK_BLOCK;
    static final int FOLK_SELECTED_SLOT = (int) Wayfolk.FOLK_SELECTED_SLOT;
    static final int FOLK_MINING = (int) Wayfolk.FOLK_MINING;
    static final int FOLK_DROP_COUNT = (int) Wayfolk.FOLK_DROP_COUNT;
    static final int FOLK_INVENTORY = (int) Wayfolk.FOLK_INVENTORY;
    static final int FOLK_DROPS = (int) Wayfolk.FOLK_DROPS;
    static final int FOLK_GRID = (int) Wayfolk.FOLK_GRID;
    static final int FOLK_THREAT_DIST = (int) Wayfolk.FOLK_THREAT_DIST;
    static final int FOLK_THREAT_DX = (int) Wayfolk.FOLK_THREAT_DX;
    static final int FOLK_THREAT_DZ = (int) Wayfolk.FOLK_THREAT_DZ;
    static final int FOLK_HOSTILE_ID = (int) Wayfolk.FOLK_HOSTILE_ID;
    static final int FOLK_THREAT_FLAGS = (int) Wayfolk.FOLK_THREAT_FLAGS;
    static final int FOLK_THREAT_COUNT = (int) Wayfolk.FOLK_THREAT_COUNT;
    static final int FOLK_SLOT_SIZE = (int) Wayfolk.FOLK_SLOT_SIZE;
    static final int DROP_POS_X = (int) Wayfolk.DROP_POS_X;
    static final int DROP_POS_Y = (int) Wayfolk.DROP_POS_Y;
    static final int DROP_POS_Z = (int) Wayfolk.DROP_POS_Z;
    static final int DROP_ITEM = (int) Wayfolk.DROP_ITEM;
    static final int DROP_COUNT = (int) Wayfolk.DROP_COUNT;
    static final int DROP_SIZE = (int) Wayfolk.DROP_SIZE;
    static final int PLAYER_ENTITY_ID = (int) Wayfolk.PLAYER_ENTITY_ID;
    static final int PLAYER_LOOK_HIT = (int) Wayfolk.PLAYER_LOOK_HIT;
    static final int PLAYER_POS_X = (int) Wayfolk.PLAYER_POS_X;
    static final int PLAYER_POS_Y = (int) Wayfolk.PLAYER_POS_Y;
    static final int PLAYER_POS_Z = (int) Wayfolk.PLAYER_POS_Z;
    static final int PLAYER_LOOK_X = (int) Wayfolk.PLAYER_LOOK_X;
    static final int PLAYER_LOOK_Y = (int) Wayfolk.PLAYER_LOOK_Y;
    static final int PLAYER_LOOK_Z = (int) Wayfolk.PLAYER_LOOK_Z;
    static final int PLAYER_LOOK_BLOCK = (int) Wayfolk.PLAYER_LOOK_BLOCK;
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
    static final int ACTION_MINE = (int) Wayfolk.ACTION_MINE;
    static final int ACTION_USE = (int) Wayfolk.ACTION_USE;
    static final int ACTION_DEPOSIT = (int) Wayfolk.ACTION_DEPOSIT;
    static final int ACTION_SELECT_SLOT = (int) Wayfolk.ACTION_SELECT_SLOT;
    static final int ACTION_DEPOSIT_ITEM = (int) Wayfolk.ACTION_DEPOSIT_ITEM;
    static final int ACTION_SLOT_SIZE = (int) Wayfolk.ACTION_SLOT_SIZE;
    static final int ACTION_BUFFER_SIZE = (int) Wayfolk.ACTION_BUFFER_SIZE;

    /** Survival block reach. */
    static final double FOLK_REACH = 4.5;
    private static final double PLAYER_LOOK_RANGE = 18.0;
    static final double DROP_RANGE = 16.0;
    private static final int STATS_WINDOW = 1200;

    // Optional Vivecraft VRAPI reflection cache (zero compile-time or runtime dependency on Vivecraft).
    private static boolean vrApiChecked;
    private static Object vrApiInstance;
    private static Method vrIsPlayerMethod;
    private static Method vrGetPoseMethod;
    private static Method vrMainHandMethod;
    private static Method vrPartPosMethod;
    private static Method vrPartDirMethod;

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

    static int blockId(BlockState state) {
        return state.isAir() ? 0 : BuiltInRegistries.BLOCK.getId(state.getBlock());
    }

    static int itemId(ItemStack stack) {
        return BuiltInRegistries.ITEM.getId(stack.getItem());
    }

    /** The block a player is looking at within range, or null. */
    static BlockHitResult lookTarget(Player player, double range) {
        HitResult hit = player.pick(range, 1f, false);
        return hit.getType() == HitResult.Type.BLOCK ? (BlockHitResult) hit : null;
    }

    /**
     * Resolve the block a human player is pointing at: uses Vivecraft's main-hand VR controller ray
     * when the player is in VR (via optional reflection), falling back to standard head look otherwise.
     */
    static BlockHitResult playerLookTarget(Player player, double range) {
        if (!vrApiChecked) {
            vrApiChecked = true;
            try {
                Class<?> apiCls = Class.forName("org.vivecraft.api.VRAPI");
                vrApiInstance = apiCls.getMethod("instance").invoke(null);
                vrIsPlayerMethod = apiCls.getMethod("isVRPlayer", Player.class);
                vrGetPoseMethod = apiCls.getMethod("getVRPose", Player.class);
                Class<?> poseCls = Class.forName("org.vivecraft.api.data.VRPose");
                vrMainHandMethod = poseCls.getMethod("getMainHand");
                Class<?> partCls = Class.forName("org.vivecraft.api.data.VRBodyPartData");
                vrPartPosMethod = partCls.getMethod("getPos");
                vrPartDirMethod = partCls.getMethod("getDir");
            } catch (Throwable ignored) {
                vrApiInstance = null;
            }
        }
        if (vrApiInstance != null) {
            try {
                if (Boolean.TRUE.equals(vrIsPlayerMethod.invoke(vrApiInstance, player))) {
                    Object pose = vrGetPoseMethod.invoke(vrApiInstance, player);
                    if (pose != null) {
                        Object hand = vrMainHandMethod.invoke(pose);
                        if (hand != null) {
                            Vec3 start = (Vec3) vrPartPosMethod.invoke(hand);
                            Vec3 dir = (Vec3) vrPartDirMethod.invoke(hand);
                            if (start != null && dir != null && dir.lengthSqr() > 1e-6) {
                                Vec3 end = start.add(dir.normalize().scale(range));
                                BlockHitResult vrHit = player.level().clip(new ClipContext(
                                    start, end, ClipContext.Block.OUTLINE, ClipContext.Fluid.NONE, player));
                                if (vrHit.getType() == HitResult.Type.BLOCK) {
                                    return vrHit;
                                }
                            }
                        }
                    }
                }
            } catch (Throwable ignored) {}
        }
        return lookTarget(player, range);
    }

    private static <T> String registryNames(net.minecraft.core.Registry<T> registry) {
        StringBuilder names = new StringBuilder();
        for (int id = 0; id < registry.size(); id++) {
            if (id > 0) {
                names.append('\n');
            }
            T value = registry.byId(id);
            names.append(value == null ? "" : String.valueOf(registry.getKey(value)));
        }
        return names.toString();
    }

    /** Allocates the shared buffers and hands them, plus registry names, to Nim. */
    public static void bind() {
        world = ByteBuffer.allocateDirect(WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        actions = ByteBuffer.allocateDirect(ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        Wayfolk.bindBuffers(world, WORLD_BUFFER_SIZE, actions, ACTION_BUFFER_SIZE);
        Wayfolk.setNames(0, registryNames(BuiltInRegistries.BLOCK));
        Wayfolk.setNames(1, registryNames(BuiltInRegistries.ITEM));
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
            var target = playerLookTarget(player, PLAYER_LOOK_RANGE);
            var level = player.serverLevel();
            writeLook(p + PLAYER_LOOK_HIT, p + PLAYER_LOOK_X, p + PLAYER_LOOK_BLOCK, level, target);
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

    /** Look target as hit flag, x/y/z (consecutive int32s) and block id. */
    private static void writeLook(int hitAt, int xAt, int blockAt, ServerLevel level, BlockHitResult hit) {
        if (hit == null) {
            world.put(hitAt, (byte) 0);
            return;
        }
        BlockPos pos = hit.getBlockPos();
        world.put(hitAt, (byte) 1);
        world.putInt(xAt, pos.getX());
        world.putInt(xAt + 4, pos.getY());
        world.putInt(xAt + 8, pos.getZ());
        world.putInt(blockAt, blockId(level.getBlockState(pos)));
    }

    private static void writeFolk(int f, FolkPlayer folk) {
        ServerLevel level = folk.serverLevel();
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
        BlockHitResult look = lookTarget(folk, FOLK_REACH);
        writeLook(f + FOLK_LOOK_HIT, f + FOLK_LOOK_X, f + FOLK_LOOK_BLOCK, level, look);
        world.put(f + FOLK_LOOK_FACE, (byte) (look == null ? 0 : look.getDirection().get3DDataValue()));
        Container container = look == null ? null : FolkPlayer.containerAt(level, look.getBlockPos());
        if (container == null) {
            world.putInt(f + FOLK_CONTAINER_COUNT, -1);
        } else {
            int size = Math.min(container.getContainerSize(), MAX_CONTAINER_SLOTS);
            world.putInt(f + FOLK_CONTAINER_COUNT, size);
            for (int i = 0; i < size; i++) {
                ItemStack stack = container.getItem(i);
                world.putInt(f + FOLK_CONTAINER + i * 8, stack.isEmpty() ? 0 : itemId(stack));
                world.putInt(f + FOLK_CONTAINER + i * 8 + 4, stack.getCount());
            }
        }
        Inventory inventory = folk.getInventory();
        world.putInt(f + FOLK_SELECTED_SLOT, inventory.selected);
        world.putFloat(f + FOLK_MINING, folk.miningProgress());

        for (int i = 0; i < INVENTORY_SIZE; i++) {
            ItemStack stack = inventory.items.get(i);
            int at = f + FOLK_INVENTORY + i * 8;
            world.putInt(at, stack.isEmpty() ? 0 : itemId(stack));
            world.putInt(at + 4, stack.getCount());
        }

        List<ItemEntity> nearby = level.getEntitiesOfClass(ItemEntity.class,
            folk.getBoundingBox().inflate(DROP_RANGE), ItemEntity::isAlive);
        nearby.sort(Comparator.comparingDouble(folk::distanceToSqr));
        int dropCount = Math.min(nearby.size(), MAX_DROPS);
        world.putInt(f + FOLK_DROP_COUNT, dropCount);
        for (int i = 0; i < dropCount; i++) {
            ItemEntity drop = nearby.get(i);
            int d = f + FOLK_DROPS + i * DROP_SIZE;
            world.putDouble(d + DROP_POS_X, drop.getX());
            world.putDouble(d + DROP_POS_Y, drop.getY());
            world.putDouble(d + DROP_POS_Z, drop.getZ());
            world.putInt(d + DROP_ITEM, itemId(drop.getItem()));
            world.putInt(d + DROP_COUNT, drop.getItem().getCount());
        }

        int baseX = folk.getBlockX() - GRID_WIDTH / 2;
        int baseY = folk.getBlockY() - 2;
        int baseZ = folk.getBlockZ() - GRID_DEPTH / 2;
        int g = f + FOLK_GRID;
        for (int y = 0; y < GRID_HEIGHT; y++) {
            for (int z = 0; z < GRID_DEPTH; z++) {
                for (int x = 0; x < GRID_WIDTH; x++) {
                    CURSOR.set(baseX + x, baseY + y, baseZ + z);
                    world.putInt(g, blockId(level.getBlockState(CURSOR)));
                    g += 4;
                }
            }
        }

        // Fast 20 Hz hostile & night/shield summary so Nim/Lua reacts within 1 tick (50 ms).
        float threatDist = 999f;
        float threatDx = 0f;
        float threatDz = 0f;
        int hostileId = 0;
        int threatFlags = 0;
        int closeCount = 0;
        if (Survival.canSleepNow(level)) threatFlags |= 16;
        if (folk.getOffhandItem().getItem() instanceof net.minecraft.world.item.ShieldItem) threatFlags |= 32;
        if (folk.isBlocking() || folk.isUsingItem()) threatFlags |= 64;
        if (level.dimension() != net.minecraft.world.level.Level.OVERWORLD) threatFlags |= 128;

        var hostiles = level.getEntitiesOfClass(net.minecraft.world.entity.LivingEntity.class,
            folk.getBoundingBox().inflate(16),
            entity -> entity instanceof net.minecraft.world.entity.monster.Enemy && entity.isAlive());
        net.minecraft.world.entity.LivingEntity nearest = null;
        double nearestSqr = Double.MAX_VALUE;
        for (var h : hostiles) {
            if (!Survival.isAttackable(folk, h)) continue;
            double d2 = folk.distanceToSqr(h);
            if (d2 <= 100.0) closeCount++;
            if (Survival.isCreeperSwelling(h)) threatFlags |= 4;
            if (d2 < nearestSqr) {
                nearestSqr = d2;
                nearest = h;
            }
        }
        if (nearest != null) {
            threatDist = (float) Math.sqrt(nearestSqr);
            threatDx = (float) (nearest.getX() - folk.getX());
            threatDz = (float) (nearest.getZ() - folk.getZ());
            hostileId = nearest.getId();
            threatFlags |= 1;
            if (nearest instanceof net.minecraft.world.entity.monster.Creeper) threatFlags |= 2;
            if (Survival.isRangedHostile(nearest)) threatFlags |= 8;
        }
        world.putFloat(f + FOLK_THREAT_DIST, threatDist);
        world.putFloat(f + FOLK_THREAT_DX, threatDx);
        world.putFloat(f + FOLK_THREAT_DZ, threatDz);
        world.putInt(f + FOLK_HOSTILE_ID, hostileId);
        world.put(f + FOLK_THREAT_FLAGS, (byte) threatFlags);
        world.put(f + FOLK_THREAT_COUNT, (byte) Math.min(255, closeCount));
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
