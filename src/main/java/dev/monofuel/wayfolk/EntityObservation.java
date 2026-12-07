package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.function.Predicate;
import net.minecraft.util.AbortableIterationConsumer.Continuation;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.level.entity.EntityTypeTest;

/** A passive read of the entities currently accessible to Minecraft's server entity manager. */
final class EntityObservation {
    // LivingEntity.hasLineOfSight cannot return true beyond this distance.
    private static final int SIGHT_DISTANCE = 128;
    private static final int MAX_ENTITIES = 8192;
    private static final int MAX_SIGHT_CHECKS = 96;
    private static final int MAX_ROWS = 16;

    record Seen<T extends LivingEntity>(T entity, boolean visible) {}
    record View<T extends LivingEntity>(List<Seen<T>> rows, boolean truncated, boolean unavailable) {
        void describe(JsonObject out, int radius, boolean visibleOnly) {
            if (radius > 0) out.addProperty("radius", radius);
            out.addProperty("scope", visibleOnly
                ? "Visible tracked entities from the current position. Terrain and unloaded chunks can hide others."
                : "Tracked entities near the current position. Check each entity's visibility before interacting.");
            out.addProperty("truncated", truncated);
            out.addProperty("complete", !truncated && !unavailable);
        }
    }

    private EntityObservation() {}

    static <T extends LivingEntity> View<T> inspect(FolkPlayer folk, Class<T> type, int radius,
                                                     boolean visibleOnly, Predicate<T> wanted) {
        double range = radius > 0 ? radius : SIGHT_DISTANCE;
        var candidates = new ArrayList<T>();
        int[] visited = {0};
        folk.serverLevel().getEntities().get(EntityTypeTest.forClass(type), folk.getBoundingBox().inflate(range), candidate -> {
            if (++visited[0] > MAX_ENTITIES) return Continuation.ABORT;
            if (candidate.isAlive() && folk.distanceToSqr(candidate) <= range * range && wanted.test(candidate)) {
                candidates.add(candidate);
            }
            return Continuation.CONTINUE;
        });
        boolean truncated = visited[0] > MAX_ENTITIES;
        candidates.sort(Comparator.comparingDouble(folk::distanceToSqr));
        var rows = new ArrayList<Seen<T>>(MAX_ROWS);
        boolean unavailable = false;
        for (int i = 0; i < candidates.size(); i++) {
            if (i == MAX_SIGHT_CHECKS) {
                truncated = true;
                break;
            }
            T candidate = candidates.get(i);
            boolean known = Queries.loadedSightPath(folk.serverLevel(), folk.getEyePosition(), candidate.getEyePosition());
            if (!known) unavailable = true;
            boolean visible = known && folk.hasLineOfSight(candidate);
            if (visibleOnly && !visible) continue;
            if (rows.size() == MAX_ROWS) {
                truncated = true;
                break;
            }
            rows.add(new Seen<>(candidate, visible));
        }
        return new View<>(rows, truncated, unavailable);
    }

}
