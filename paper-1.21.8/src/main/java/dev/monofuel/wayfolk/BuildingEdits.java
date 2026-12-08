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
import net.minecraft.world.level.Level;
import net.minecraft.world.level.LevelAccessor;
import net.minecraft.world.level.block.BedBlock;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.state.BlockState;
import org.slf4j.Logger;

/**
 * Forwards block breaks and placements made by human players to every bot in
 * the same level. Native code decides whether a cell belongs to one of that
 * bot's managed buildings and records it; bots and other fake players are
 * ignored.
 */
public final class BuildingEdits {
    private static final Logger LOGGER = LogUtils.getLogger();
    private static final int MAX_QUEUED = 4096;
    private static final ArrayDeque<Edit> QUEUED = new ArrayDeque<>();
    private static final Set<String> OVERFLOWED = new LinkedHashSet<>();

    private record Edit(String folk, String actor, int x, int y, int z, String action) {}

    private BuildingEdits() {}

    public static void onBreak(Level level, Entity entity, BlockPos pos) {
        forward(level, entity, List.of(pos), "break");
    }

    /** Multi-block placements (doors, beds) report every placed cell. */
    public static void onPlace(Level level, Entity entity, BlockPos pos) {
        List<BlockPos> cells = new ArrayList<>();
        cells.add(pos);
        BlockState state = level.getBlockState(pos);
        if (state.getBlock() instanceof DoorBlock) {
            cells.add(pos.above());
        } else if (state.getBlock() instanceof BedBlock) {
            cells.add(pos.relative(state.getValue(BedBlock.FACING)));
        }
        forward(level, entity, cells, "place");
    }

    private static void forward(LevelAccessor accessor, Entity entity, List<BlockPos> cells, String action) {
        if (!(accessor instanceof ServerLevel level) || !(entity instanceof ServerPlayer player)
                || player instanceof FolkPlayer || Folks.isExternalFakePlayer(player)) {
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

    public static void flush() {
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
