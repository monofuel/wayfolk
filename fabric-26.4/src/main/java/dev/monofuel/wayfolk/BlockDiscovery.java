package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.BitSet;
import java.util.Comparator;
import java.util.PriorityQueue;
import java.util.Objects;
import java.util.function.Function;
import java.util.stream.StreamSupport;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.chunk.LevelChunk;
import net.minecraft.world.level.chunk.LevelChunkSection;

/** Searches resident chunk sections without requesting any missing terrain. */
public final class BlockDiscovery {
    private static final int PAGE_SIZE = 16;
    private static final int MAX_SECTIONS = 4096;
    private static final int MAX_CELLS = 196608;
    private static final int MAX_SIGHT_CHECKS = 128;

    public enum Sight { VISIBLE, OCCLUDED, UNKNOWN }

    private record Section(LevelChunkSection blocks, int x, int y, int z, double distance) {}

    private BlockDiscovery() {}

    static String find(FolkPlayer folk, String pattern, int radius) {
        var level = folk.level();
        Iterable<LevelChunk> chunks = level.getChunkSource().chunkMap
            .allChunksWithAtLeastStatus(net.minecraft.world.level.chunk.status.ChunkStatus.FULL)
            .map(holder -> holder.getTickingChunk()).filter(Objects::nonNull).toList();
        return search(level, folk.blockPosition(), chunks, pattern, radius, null);
    }

    public static String findReceived(Level level, BlockPos origin, Iterable<LevelChunk> chunks,
                                      String pattern, int radius, Function<BlockPos, Sight> sight) {
        return search(level, origin, chunks, pattern, radius, sight);
    }

    private static String search(Level level, BlockPos center, Iterable<LevelChunk> chunks,
                                 String pattern, int radius, Function<BlockPos, Sight> sight) {
        BlockPos after = null;
        if (pattern.startsWith("{")) {
            var request = JsonParser.parseString(pattern).getAsJsonObject();
            pattern = request.get("pattern").getAsString();
            String[] point = request.get("after").getAsString().split(",", -1);
            after = new BlockPos(Integer.parseInt(point[0]), Integer.parseInt(point[1]), Integer.parseInt(point[2]));
        }
        BitSet ids = new BitSet();
        String glob = pattern.contains(":") ? pattern : "minecraft:" + pattern;
        for (var entry : BuiltInRegistries.BLOCK.entrySet()) {
            if (Queries.globMatches(glob, entry.getKey().identifier().toString())) {
                ids.set(BuiltInRegistries.BLOCK.getId(entry.getValue()));
            }
        }

        // Minecraft's horizontal world bounds also keep requested-coordinate arithmetic safe.
        int minX = low(center.getX(), radius, -30_000_000);
        int maxX = high(center.getX(), radius, 29_999_999);
        int minZ = low(center.getZ(), radius, -30_000_000);
        int maxZ = high(center.getZ(), radius, 29_999_999);
        int minY = low(center.getY(), radius, level.getMinY());
        int maxY = high(center.getY(), radius, level.getMaxY());
        Comparator<Section> nearest = Comparator.comparingDouble(Section::distance)
            .thenComparingInt(Section::x).thenComparingInt(Section::z).thenComparingInt(Section::y);
        var sections = new PriorityQueue<Section>(MAX_SECTIONS + 1, nearest.reversed());
        long loaded = 0;
        for (var chunk : chunks) {
            var pos = chunk.getPos();
            if (pos.x() < (minX >> 4) || pos.x() > (maxX >> 4) || pos.z() < (minZ >> 4) || pos.z() > (maxZ >> 4)) continue;
            loaded++;
            if (ids.isEmpty()) continue;
            for (int y = minY >> 4; y <= maxY >> 4; y++) {
                int x0 = pos.x() << 4, y0 = y << 4, z0 = pos.z() << 4;
                double distance = distanceTo(x0, y0, z0, center);
                if (sections.size() > MAX_SECTIONS && distance > sections.element().distance) continue;
                sections.add(new Section(chunk.getSection(y - level.getMinSectionY()), x0, y0, z0, distance));
                if (sections.size() > MAX_SECTIONS + 1) sections.remove();
            }
        }
        Comparator<BlockPos> order = Comparator.comparingDouble((BlockPos pos) -> pos.distSqr(center))
            .thenComparingInt(BlockPos::getX).thenComparingInt(BlockPos::getZ).thenComparingInt(BlockPos::getY);
        var following = new PriorityQueue<BlockPos>(PAGE_SIZE + 1, order.reversed());
        var previous = new PriorityQueue<BlockPos>(PAGE_SIZE + 1, order.reversed());
        int checked = 0;
        int cells = 0;
        int sightChecks = 0;
        boolean limited = false;
        boolean unavailable = false;
        var cell = new BlockPos.MutableBlockPos();
        scan:
        for (var section : sections.stream().sorted(nearest).toList()) {
            if (following.size() > PAGE_SIZE && section.distance > following.element().distSqr(center)) break;
            if (++checked > MAX_SECTIONS) {
                limited = true;
                break;
            }
            if (!section.blocks.maybeHas(state -> ids.get(Bridge.blockId(state)))) continue;
            for (int x = Math.max(minX, section.x); x <= Math.min(maxX, section.x + 15); x++) {
                for (int z = Math.max(minZ, section.z); z <= Math.min(maxZ, section.z + 15); z++) {
                    for (int y = Math.max(minY, section.y); y <= Math.min(maxY, section.y + 15); y++) {
                        if (++cells > MAX_CELLS) {
                            limited = true;
                            break scan;
                        }
                        if (!ids.get(Bridge.blockId(section.blocks.getBlockState(x & 15, y & 15, z & 15)))) continue;
                        cell.set(x, y, z);
                        if (sight != null) {
                            if (++sightChecks > MAX_SIGHT_CHECKS) {
                                limited = true;
                                break scan;
                            }
                            var view = sight.apply(cell);
                            if (view == Sight.UNKNOWN) unavailable = true;
                            if (view != Sight.VISIBLE) continue;
                        }
                        var page = after == null || order.compare(cell, after) > 0 ? following : previous;
                        if (page.size() <= PAGE_SIZE || order.compare(cell, page.element()) < 0) {
                            page.add(cell.immutable());
                            if (page.size() > PAGE_SIZE + 1) page.remove();
                        }
                    }
                }
            }
        }

        long requested = ((maxX >> 4) - (minX >> 4) + 1L) * ((maxZ >> 4) - (minZ >> 4) + 1L);
        var out = new JsonObject();
        out.addProperty("complete", !limited && !unavailable && (radius == 0 || requested == loaded));
        out.addProperty("truncated", limited || following.size() + previous.size() > PAGE_SIZE);
        out.addProperty("scope", sight != null ? "visible blocks in received chunks"
            : radius == 0 ? "loaded chunks in this dimension" : "loaded chunks within the requested area");
        var rows = new JsonArray();
        addRows(rows, following, order);
        // Preserve the rotation used by Lua's paginated local lookups.
        addRows(rows, previous, order);
        out.add("rows", rows);
        return out.toString();
    }

    private static int low(int center, int radius, int limit) {
        return radius == 0 ? limit : (int) Math.max(limit, (long) center - radius);
    }

    private static int high(int center, int radius, int limit) {
        return radius == 0 ? limit : (int) Math.min(limit, (long) center + radius);
    }

    private static double distanceTo(int x, int y, int z, BlockPos p) {
        double dx = p.getX() - Math.max(x, Math.min(x + 15, p.getX()));
        double dy = p.getY() - Math.max(y, Math.min(y + 15, p.getY()));
        double dz = p.getZ() - Math.max(z, Math.min(z + 15, p.getZ()));
        return dx * dx + dy * dy + dz * dz;
    }

    private static void addRows(JsonArray rows, PriorityQueue<BlockPos> page, Comparator<BlockPos> order) {
        for (BlockPos pos : page.stream().sorted(order).toList()) {
            if (rows.size() == PAGE_SIZE) break;
            var row = new JsonObject();
            row.addProperty("x", pos.getX());
            row.addProperty("y", pos.getY());
            row.addProperty("z", pos.getZ());
            rows.add(row);
        }
    }
}
