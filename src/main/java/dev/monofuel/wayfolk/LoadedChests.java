package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.List;
import java.util.Locale;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.Container;
import net.minecraft.world.LockCode;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.BaseContainerBlockEntity;
import net.minecraft.world.level.block.entity.RandomizableContainerBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.NonNullList;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.ContainerHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.PickaxeItem;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.chunk.LevelChunk;

/** Observes chests already loaded by Minecraft. */
public final class LoadedChests {
    private LoadedChests() {}

    private static LevelChunk loadedChunk(ServerLevel level, BlockPos pos) {
        return level.hasChunkAt(pos) ? level.getChunkSource().getChunkNow(pos.getX() >> 4, pos.getZ() >> 4) : null;
    }

    private static boolean protectedStorage(BaseContainerBlockEntity chest) {
        // getItem() would generate unopened loot. Read the saved markers first,
        // without opening a menu, emitting a lock error, or disclosing any NBT.
        CompoundTag data = chest.saveWithoutMetadata();
        return data.contains(RandomizableContainerBlockEntity.LOOT_TABLE_TAG) || !data.getString(LockCode.TAG_LOCK).isEmpty();
    }

    /** Keep unlabelled ordinary storage usable. Unknown, conflicting and personal
     * signs on either physical half exclude the whole inventory, even via its peer. */
    private static boolean shared(ServerLevel level, BlockPos pos, BlockState state) {
        if (!state.is(Blocks.CHEST)) return false;
        var peer = state.getValue(ChestBlock.TYPE) == ChestType.SINGLE ? pos
            : pos.relative(ChestBlock.getConnectedDirection(state));
        String category = "";
        for (var half : peer.equals(pos) ? List.of(pos) : List.of(pos, peer)) {
            var chunk = loadedChunk(level, half);
            if (chunk == null) return false;
            var other = chunk.getBlockState(half);
            if (!other.is(Blocks.CHEST)) return false;
            if (!half.equals(pos) && (other.getValue(ChestBlock.TYPE) == ChestType.SINGLE
                    || !half.relative(ChestBlock.getConnectedDirection(other)).equals(pos))) return false;
            if (!(chunk.getBlockEntity(half) instanceof ChestBlockEntity chest)
                    || chest.isRemoved() || chest.hasCustomName() || protectedStorage(chest)) return false;
            for (var side : Direction.Plane.HORIZONTAL) {
                var at = half.relative(side);
                var adjacent = loadedChunk(level, at);
                if (adjacent == null) return false;
                var label = adjacent.getBlockState(at);
                if (!(label.getBlock() instanceof WallSignBlock) || label.getValue(WallSignBlock.FACING) != side) continue;
                if (!(adjacent.getBlockEntity(at) instanceof SignBlockEntity sign)) return false;
                for (var face : List.of(sign.getFrontText(), sign.getBackText())) {
                    var title = new StringBuilder();
                    for (int i = 0; i < 4; i++) {
                        String line = face.getMessage(i, false).getString().strip();
                        if (!line.isEmpty()) title.append(' ').append(line);
                    }
                    String name = title.toString().strip().toLowerCase(Locale.ROOT);
                    if (name.isEmpty()) continue;
                    switch (name) {
                        case "wood", "food & crops", "food & seeds", "ore & stone", "stone & building",
                            "stone & soil", "ores & metals", "tools", "tools & gear", "misc", "supplies",
                            "dropoff", "vault", "vault valuables" -> {
                            if (!category.isEmpty() && !category.equals(name)) return false;
                            category = name;
                        }
                        default -> { return false; }
                    }
                }
            }
        }
        return true;
    }

    static boolean reserved(ServerLevel level, BlockPos pos) {
        var chunk = loadedChunk(level, pos);
        if (chunk == null) return true;
        var state = chunk.getBlockState(pos);
        if (state.getBlock() instanceof WallSignBlock) {
            pos = pos.relative(state.getValue(WallSignBlock.FACING).getOpposite());
            chunk = loadedChunk(level, pos);
            if (chunk == null) return true;
            state = chunk.getBlockState(pos);
        }
        return state.getBlock() instanceof ChestBlock && !shared(level, pos, state);
    }

    /** Inspection can audit custody but never grants access to a transfer. */
    static Container container(ServerLevel level, BlockPos pos, boolean audit) {
        LevelChunk chunk = loadedChunk(level, pos);
        if (chunk == null) return null;
        var entity = chunk.getBlockEntity(pos);
        if (!(entity instanceof Container container) || entity.isRemoved()
            || entity instanceof BaseContainerBlockEntity base && protectedStorage(base)) return null;
        BlockState state = chunk.getBlockState(pos);
        if (state.getBlock() instanceof ChestBlock chest) {
            if (!audit && !shared(level, pos, state)) return null;
            if (state.getValue(ChestBlock.TYPE) != ChestType.SINGLE) {
                BlockPos peer = pos.relative(ChestBlock.getConnectedDirection(state));
                LevelChunk other = loadedChunk(level, peer);
                if (other == null || !(other.getBlockEntity(peer) instanceof ChestBlockEntity half)
                    || half.isRemoved() || protectedStorage(half)) return null;
            }
            return ChestBlock.getContainer(chest, state, level, pos, false);
        }
        return container;
    }

    /** Read resident or packed slot contents without opening the chest or rolling loot. */
    private static List<ItemStack> items(LevelChunk chunk, BlockPos pos) {
        var entity = chunk.getBlockEntities().get(pos);
        if (entity instanceof ChestBlockEntity chest && !chest.isRemoved()) return chest.getItems();
        if (entity != null || !(chunk.getBlockState(pos).getBlock() instanceof ChestBlock)) return List.of();
        var packed = chunk.getBlockEntityNbt(pos);
        if (packed == null) return List.of();
        var slots = NonNullList.withSize(27, ItemStack.EMPTY);
        ContainerHelper.loadAllItems(packed, slots);
        return slots;
    }

    /** Observe ordinary ingredients per physical chest in the actor's level. */
    static JsonObject ingredients(FolkPlayer folk) {
        JsonArray chests = new JsonArray();
        for (var holder : folk.serverLevel().getChunkSource().chunkMap.getChunks()) {
            var chunk = holder.getFullChunk();
            if (chunk == null) continue;
            for (var pos : chunk.getBlockEntitiesPos()) {
                if (!shared(folk.serverLevel(), pos, chunk.getBlockState(pos))) continue;
                var contents = items(chunk, pos);
                if (contents.isEmpty()) continue;
                var counts = new java.util.TreeMap<String, Integer>();
                for (var stack : contents) {
                    if (stack.isEmpty() || Survival.custom(stack)) continue;
                    var key = BuiltInRegistries.ITEM.getKey(stack.getItem());
                    if (key.getNamespace().equals("minecraft")) counts.merge(key.getPath(), stack.getCount(), Integer::sum);
                }
                if (counts.isEmpty()) continue;
                var chest = new JsonObject();
                chest.addProperty("x", pos.getX());
                chest.addProperty("y", pos.getY());
                chest.addProperty("z", pos.getZ());
                var items = new JsonObject();
                counts.forEach(items::addProperty);
                chest.add("items", items);
                chests.add(chest);
            }
        }
        var result = new JsonObject();
        result.addProperty("ok", true);
        result.add("chests", chests);
        return result;
    }

    /** Read each physical chest inventory in loaded chunks without opening or changing it. */
    public static JsonObject counts(FolkPlayer folk, String item) {
        var counts = new java.util.TreeMap<String, Long>();
        var items = new JsonObject();
        int checked = 0;
        for (ServerLevel level : folk.getServer().getAllLevels()) {
            for (var holder : level.getChunkSource().chunkMap.getChunks()) {
                LevelChunk chunk = holder.getFullChunk();
                if (chunk == null) continue;
                for (BlockPos pos : chunk.getBlockEntitiesPos()) {
                    if (!shared(level, pos, chunk.getBlockState(pos))) continue;
                    var contents = items(chunk, pos);
                    if (contents.isEmpty()) continue;
                    checked++;
                    for (ItemStack stack : contents) {
                        if (stack.isEmpty()) continue;
                        var key = BuiltInRegistries.ITEM.getKey(stack.getItem());
                        String id = key.getNamespace().equals("minecraft") ? key.getPath() : key.toString();
                        String path = key.getPath();
                        boolean categoryMatch = switch (item) {
                            case "pickaxes" -> stack.getItem() instanceof PickaxeItem;
                            case "seeds" -> path.endsWith("_seeds");
                            case "logs" -> path.endsWith("_log") || path.endsWith("_stem");
                            case "planks" -> path.endsWith("_planks");
                            case "wood" -> path.endsWith("_log") || path.endsWith("_planks") || path.endsWith("_stem");
                            case "fuel" -> path.equals("coal") || path.equals("charcoal") || path.equals("coal_block") || path.equals("blaze_rod");
                            case "axes" -> path.endsWith("_axe");
                            case "shovels" -> path.endsWith("_shovel");
                            case "swords" -> path.endsWith("_sword");
                            default -> false;
                        };
                        if (!item.isEmpty() && !id.equals(item) && !categoryMatch) continue;
                        counts.merge(id, (long) stack.getCount(), Long::sum);
                    }
                }
            }
        }
        counts.forEach(items::addProperty);
        var result = new JsonObject();
        result.addProperty("ok", true);
        result.addProperty("observed_containers", checked);
        result.addProperty("complete", true);
        result.add("items", items);
        return result;
    }

    static JsonObject destinations(FolkPlayer folk) {
        ServerLevel level = folk.serverLevel();
        JsonArray chests = new JsonArray();
        for (var holder : level.getChunkSource().chunkMap.getChunks()) {
            LevelChunk chunk = holder.getFullChunk();
            if (chunk == null) continue;
            for (BlockPos pos : chunk.getBlockEntitiesPos()) {
                if (!shared(level, pos, chunk.getBlockState(pos))) continue;
                var chest = new JsonObject();
                chest.addProperty("x", pos.getX());
                chest.addProperty("y", pos.getY());
                chest.addProperty("z", pos.getZ());
                var labels = new JsonArray();
                for (Direction side : Direction.Plane.HORIZONTAL) {
                    var view = new JsonObject();
                    addLabel(view, level, pos, side);
                    if (view.has("chestLabel")) labels.add(view.get("chestLabel"));
                }
                chest.add("labels", labels);
                chests.add(chest);
            }
        }
        var result = new JsonObject();
        result.addProperty("ok", true);
        result.add("chests", chests);
        return result;
    }

    static void addLabel(JsonObject result, ServerLevel level, BlockPos chest, Direction side) {
        if (side == null || side.getAxis() == Direction.Axis.Y) return;
        BlockPos pos = chest.relative(side);
        LevelChunk chunk = level.getChunkSource().getChunkNow(pos.getX() >> 4, pos.getZ() >> 4);
        if (chunk == null) return;
        BlockState state = chunk.getBlockState(pos);
        if (state.getBlock() instanceof WallSignBlock && state.getValue(WallSignBlock.FACING) == side
            && chunk.getBlockEntities().get(pos) instanceof SignBlockEntity sign) {
            StringBuilder title = new StringBuilder();
            for (int i = 0; i < 4; i++) {
                String line = sign.getFrontText().getMessage(i, false).getString().strip();
                if (line.isEmpty()) continue;
                if (title.length() > 0) title.append(' ');
                if (line.length() > 160 - title.length()) return;
                title.append(line);
            }
            if (title.length() > 0) result.addProperty("chestLabel", title.toString());
        }
        result.addProperty("chestLabelObserved", true);
    }
}
