package dev.monofuel.wayfolk;

import java.util.List;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.MobCategory;
import net.minecraft.world.level.GameRules;
import net.minecraftforge.common.ForgeConfigSpec;
import net.minecraftforge.common.MinecraftForge;
import net.minecraftforge.event.entity.EntityJoinLevelEvent;
import net.minecraftforge.event.entity.living.MobSpawnEvent;
import net.minecraftforge.eventbus.api.Event;
import net.minecraftforge.eventbus.api.EventPriority;
import net.minecraftforge.fml.ModLoadingContext;
import net.minecraftforge.fml.config.ModConfig;
import net.minecraftforge.registries.ForgeRegistries;

/** An optional per-world hostile spawn allowlist. Vanilla decides where allowed mobs can spawn. */
public final class HostileSpawns {
    public static final GameRules.Key<GameRules.BooleanValue> RESTRICT_HOSTILES = GameRules.register(
        "wayfolkRestrictHostiles", GameRules.Category.SPAWNING, GameRules.BooleanValue.create(false));
    private static final ForgeConfigSpec SPEC;
    private static final ForgeConfigSpec.ConfigValue<List<? extends String>> ALLOWED;

    static {
        var config = new ForgeConfigSpec.Builder();
        ALLOWED = config.comment("Hostile entity IDs allowed while wayfolkRestrictHostiles is true.")
            .defineListAllowEmpty("allowedHostiles", List.of("minecraft:zombie"),
                value -> value instanceof String id && ResourceLocation.tryParse(id) != null);
        SPEC = config.build();
    }

    private HostileSpawns() {}

    static void register() {
        ModLoadingContext.get().registerConfig(ModConfig.Type.SERVER, SPEC, "wayfolk-hostiles.toml");
        MinecraftForge.EVENT_BUS.addListener(EventPriority.LOWEST, HostileSpawns::checkPlacement);
        MinecraftForge.EVENT_BUS.addListener(EventPriority.LOWEST, HostileSpawns::checkJoin);
    }

    private static boolean denied(ServerLevel level, EntityType<?> type) {
        if (type.getCategory() != MobCategory.MONSTER || level.getDifficulty() == Difficulty.PEACEFUL
            || !level.getGameRules().getBoolean(RESTRICT_HOSTILES)) return false;
        var id = ForgeRegistries.ENTITY_TYPES.getKey(type);
        return id == null || !ALLOWED.get().contains(id.toString());
    }

    private static void checkPlacement(MobSpawnEvent.SpawnPlacementCheck event) {
        if (denied(event.getLevel().getLevel(), event.getEntityType())) event.setResult(Event.Result.DENY);
    }

    private static void checkJoin(EntityJoinLevelEvent event) {
        // Also cover conversions, commands and spawners with custom spawn rules.
        if (!event.loadedFromDisk() && event.getLevel() instanceof ServerLevel level
            && denied(level, event.getEntity().getType())) event.setCanceled(true);
    }
}
