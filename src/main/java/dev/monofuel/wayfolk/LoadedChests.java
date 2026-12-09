package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.List;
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
                if (!(chunk.getBlockState(pos).getBlock() instanceof ChestBlock)) continue;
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
