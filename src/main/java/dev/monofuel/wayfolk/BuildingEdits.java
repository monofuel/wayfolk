package dev.monofuel.wayfolk;

import com.mojang.logging.LogUtils;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.level.LevelAccessor;
import net.minecraftforge.common.util.BlockSnapshot;
import net.minecraftforge.common.util.FakePlayer;
import net.minecraftforge.event.TickEvent;
import net.minecraftforge.event.level.BlockEvent;
import net.minecraftforge.eventbus.api.EventPriority;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import org.slf4j.Logger;

/**
 * Forwards block breaks and placements made by human players to every bot in
 * the same level. Native code decides whether a cell belongs to one of that
 * bot's managed buildings and records it; bots and other fake players are
 * ignored. Events that arrive while a reload has detached the native side
 * wait in a bounded queue; if it fills, each affected bot receives a single
 * "overflow" edit so its buildings are reviewed instead of repaired.
 */
public final class BuildingEdits {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final int MAX_QUEUED = 4096;
    private static final ArrayDeque<Edit> QUEUED = new ArrayDeque<>();
    private static final Set<String> OVERFLOWED = new LinkedHashSet<>();

    private record Edit(String folk, String actor, int x, int y, int z, String action) {}

    private BuildingEdits() {}

    @SubscribeEvent(priority = EventPriority.LOWEST)
    public static void onBreak(BlockEvent.BreakEvent event) {
        forward(event.getLevel(), event.getPlayer(), List.of(event.getPos()), "break");
    }

    /** Multi-block placements (doors, beds) report every placed cell. */
    @SubscribeEvent(priority = EventPriority.LOWEST)
    public static void onPlace(BlockEvent.EntityPlaceEvent event) {
        List<BlockPos> cells = new ArrayList<>();
        if (event instanceof BlockEvent.EntityMultiPlaceEvent multi) {
            for (BlockSnapshot snapshot : multi.getReplacedBlockSnapshots()) cells.add(snapshot.getPos());
        } else {
            cells.add(event.getPos());
        }
        forward(event.getLevel(), event.getEntity(), cells, "place");
    }

    /** Queued edits are delivered at both tick phases, before world updates observe a finished reload. */
    @SubscribeEvent
    public static void onServerTick(TickEvent.ServerTickEvent event) {
        flush();
    }

    private static void forward(LevelAccessor accessor, Entity entity, List<BlockPos> cells, String action) {
        if (!(accessor instanceof ServerLevel level) || !(entity instanceof ServerPlayer player)
                || player instanceof FolkPlayer || player instanceof FakePlayer) {
            return;
        }
        String actor = player.getUUID().toString();
        for (String identity : Folks.buildingEditRecipients(level)) {
            for (BlockPos pos : cells) {
                Edit edit = new Edit(identity, actor, pos.getX(), pos.getY(), pos.getZ(), action);
                if (QUEUED.size() < MAX_QUEUED) QUEUED.add(edit);
                else OVERFLOWED.add(edit.folk());
            }
        }
        flush();
    }

    private static void flush() {
        if (ReloadCoordinator.detached()) return;
        while (!QUEUED.isEmpty()) send(QUEUED.remove());
        for (String folk : List.copyOf(OVERFLOWED)) send(new Edit(folk, "", 0, 0, 0, "overflow"));
        OVERFLOWED.clear();
    }

    private static void send(Edit edit) {
        try {
            dev.monofuel.wayfolk.nim.Wayfolk.onBuildingEdit(edit.folk(), edit.actor(), edit.x(), edit.y(), edit.z(), edit.action());
        } catch (RuntimeException e) {
            LOGGER.error("wayfolk: building edit forwarding failed", e);
        }
    }
}
