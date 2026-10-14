package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Query;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.Comparator;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.level.ServerLevel;

/** Answers world queries that Lua policies send through Nim. */
public final class Queries {
    private static final int MAX_RESULTS = 16;
    private static final int MAX_QUERIES_PER_TICK = 2;

    private Queries() {}

    /** Answers every pending query. Server thread. */
    public static void answerPending() {
        for (int i = 0; i < MAX_QUERIES_PER_TICK && Wayfolk.pendingQueries() > 0; i++) {
            try (Query q = Wayfolk.takeQuery()) {
                FolkPlayer folk = Folks.get(q.getFolk());
                String result = "";
                if (folk != null && q.getKind().equals("findBlocks")) {
                    result = findBlocks(folk, q.getName(), (int) q.getRadius());
                } else if (folk != null && q.getKind().equals("region")) {
                    result = region(folk, q.getName());
                } else if (folk != null && (q.getKind().equals("inspect") || q.getKind().equals("interact"))) {
                    result = folk.worldRequest(q.getKind(), q.getName());
                }
                Wayfolk.queryResult(q.getId(), q.getFolk(), result);
            }
        }
    }

    /** Block ids whose registry path matches a name with `*` wildcards. */
    private static BitSet matchingBlocks(String name) {
        String glob = name.contains(":") ? name : "minecraft:" + name;
        BitSet ids = new BitSet();
        for (var entry : BuiltInRegistries.BLOCK.entrySet()) {
            if (globMatches(glob, entry.getKey().location().toString())) {
                ids.set(BuiltInRegistries.BLOCK.getId(entry.getValue()));
            }
        }
        return ids;
    }

    private static boolean globMatches(String pattern, String value) {
        int p = 0, v = 0, star = -1, matched = 0;
        while (v < value.length()) {
            if (p < pattern.length() && pattern.charAt(p) == value.charAt(v)) { p++; v++; }
            else if (p < pattern.length() && pattern.charAt(p) == '*') { star = p++; matched = v; }
            else if (star >= 0) { p = star + 1; v = ++matched; }
            else return false;
        }
        while (p < pattern.length() && pattern.charAt(p) == '*') p++;
        return p == pattern.length();
    }

    private static final int MAX_REGION_SIDE = 16;

    /**
     * Every non-air block in a box ("x1,y1,z1,x2,y2,z2", at most 16 per side)
     * as "x,y,z,name;...". Only loaded chunks are read.
     */
    static String region(FolkPlayer folk, String box) {
        String[] p = box.split(",");
        if (p.length != 6) {
            return "";
        }
        int[] v = new int[6];
        try {
            for (int i = 0; i < 6; i++) {
                v[i] = Integer.parseInt(p[i].trim());
            }
        } catch (NumberFormatException e) {
            return "";
        }
        int x1 = Math.min(v[0], v[3]), x2 = Math.max(v[0], v[3]);
        int y1 = Math.min(v[1], v[4]), y2 = Math.max(v[1], v[4]);
        int z1 = Math.min(v[2], v[5]), z2 = Math.max(v[2], v[5]);
        if ((long)x2 - x1 >= MAX_REGION_SIDE || (long)y2 - y1 >= MAX_REGION_SIDE
                || (long)z2 - z1 >= MAX_REGION_SIDE || x1 < -30000000 || x2 > 30000000
                || z1 < -30000000 || z2 > 30000000) {
            return "";
        }
        ServerLevel level = folk.serverLevel();
        if (y1 < level.getMinBuildHeight() || y2 >= level.getMaxBuildHeight()) return "";
        StringBuilder out = new StringBuilder();
        BlockPos.MutableBlockPos cursor = new BlockPos.MutableBlockPos();
        for (int x = x1; x <= x2; x++) {
            for (int z = z1; z <= z2; z++) {
                if (!level.hasChunkAt(cursor.set(x, y1, z))) return "error: chunk unavailable";
                for (int y = y1; y <= y2; y++) {
                    var state = level.getBlockState(cursor.set(x, y, z));
                    if (state.isAir()) {
                        continue;
                    }
                    if (out.length() > 0) {
                        out.append(';');
                    }
                    out.append(x).append(',').append(y).append(',').append(z).append(',')
                        .append(BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath());
                }
            }
        }
        return out.toString();
    }

    /** Nearest matching blocks within radius, as "x,y,z;x,y,z". */
    static String findBlocks(FolkPlayer folk, String name, int radius) {
        if (radius < 1 || radius > 24 || name.length() > 256) return "";
        BitSet ids = matchingBlocks(name);
        if (ids.isEmpty()) {
            return "";
        }
        ServerLevel level = folk.serverLevel();
        BlockPos center = folk.blockPosition();
        List<BlockPos> found = new ArrayList<>();
        BlockPos.MutableBlockPos cursor = new BlockPos.MutableBlockPos();
        int minY = Math.max(level.getMinBuildHeight(), center.getY() - radius);
        int maxY = Math.min(level.getMaxBuildHeight() - 1, center.getY() + radius);
        for (int x = -radius; x <= radius; x++) {
            for (int z = -radius; z <= radius; z++) {
                if (!level.hasChunkAt(cursor.set(center.getX() + x, center.getY(), center.getZ() + z))) {
                    continue;
                }
                for (int y = minY; y <= maxY; y++) {
                    cursor.set(center.getX() + x, y, center.getZ() + z);
                    if (ids.get(Bridge.blockId(level.getBlockState(cursor)))) {
                        found.add(cursor.immutable());
                    }
                }
            }
        }
        found.sort(Comparator.comparingDouble(p -> p.distSqr(center)));
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < Math.min(found.size(), MAX_RESULTS); i++) {
            BlockPos p = found.get(i);
            if (i > 0) {
                out.append(';');
            }
            out.append(p.getX()).append(',').append(p.getY()).append(',').append(p.getZ());
        }
        return out.toString();
    }
}
