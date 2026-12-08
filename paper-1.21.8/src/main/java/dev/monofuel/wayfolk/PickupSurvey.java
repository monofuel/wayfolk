package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParseException;
import com.google.gson.JsonParser;
import java.util.Comparator;
import java.util.HashSet;
import java.util.Set;
import net.minecraft.core.SectionPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.chunk.status.ChunkStatus;
import net.minecraft.world.phys.AABB;

/** Read the requested item entities from the actor's existing observation area. */
public final class PickupSurvey {
    private PickupSurvey() {}

    public static String observe(Level level, Player actor, double range, String payload) {
        var reply = new JsonObject();
        try {
            var request = JsonParser.parseString(payload).getAsJsonObject();
            double radius = request.get("radius").getAsDouble();
            var source = request.get("source");
            double x = source == null || source.isJsonNull() ? actor.getX() : source.getAsJsonObject().get("x").getAsDouble();
            double z = source == null || source.isJsonNull() ? actor.getZ() : source.getAsJsonObject().get("z").getAsDouble();
            if (!Double.isFinite(radius) || radius < 0 || !Double.isFinite(x) || !Double.isFinite(z)) {
                throw new IllegalArgumentException("Invalid drop survey area");
            }
            Set<String> items = new HashSet<>();
            for (var item : request.getAsJsonArray("items")) items.add(item.getAsString());
            AABB area = actor.getBoundingBox().inflate(range);
            var matching = level.getEntitiesOfClass(ItemEntity.class, area, drop -> {
                if (!drop.isAlive() || (!items.isEmpty() && !items.contains(itemName(drop)))) return false;
                double dx = x - drop.getX(), dz = z - drop.getZ();
                return dx * dx + dz * dz <= radius * radius;
            });
            matching.sort(Comparator.comparingDouble(actor::distanceToSqr));
            var rows = new JsonArray();
            for (int i = 0; i < Math.min(Bridge.MAX_DROPS, matching.size()); i++) {
                var drop = matching.get(i);
                var row = new JsonObject();
                row.addProperty("item", itemName(drop));
                row.addProperty("count", drop.getItem().getCount());
                row.addProperty("x", drop.getX());
                row.addProperty("y", drop.getY());
                row.addProperty("z", drop.getZ());
                rows.add(row);
            }
            reply.addProperty("ok", true);
            reply.addProperty("complete", matching.size() <= Bridge.MAX_DROPS && covered(level, area, x, z, radius));
            reply.add("drops", rows);
        } catch (JsonParseException | IllegalArgumentException | IllegalStateException | NullPointerException error) {
            reply.addProperty("ok", false);
            reply.addProperty("error", "Invalid drop survey");
        }
        return reply.toString();
    }

    private static String itemName(ItemEntity drop) {
        var name = BuiltInRegistries.ITEM.getKey(drop.getItem().getItem());
        return name.getNamespace().equals("minecraft") ? name.getPath() : name.toString();
    }

    private static boolean covered(Level level, AABB area, double x, double z, double radius) {
        if (x - radius < area.minX || x + radius > area.maxX
            || z - radius < area.minZ || z + radius > area.maxZ) return false;
        for (int cx = SectionPos.posToSectionCoord(x - radius); cx <= SectionPos.posToSectionCoord(x + radius); cx++) {
            for (int cz = SectionPos.posToSectionCoord(z - radius); cz <= SectionPos.posToSectionCoord(z + radius); cz++) {
                var chunk = level instanceof ServerLevel server ? server.getChunkSource().getChunkNow(cx, cz)
                    : level.getChunkSource().getChunk(cx, cz, ChunkStatus.FULL, false);
                if (chunk == null) return false;
            }
        }
        return true;
    }
}
