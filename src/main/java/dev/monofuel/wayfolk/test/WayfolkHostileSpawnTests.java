package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.HostileSpawns;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.MobSpawnType;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.event.ForgeEventFactory;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkHostileSpawnTests {
    private WayfolkHostileSpawnTests() {}

    @GameTest(template = "empty16", batch = "hostile_allowlist", timeoutTicks = 80)
    public static void zombiesOnly(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var rule = level.getGameRules().getRule(HostileSpawns.RESTRICT_HOSTILES);
        var previousDifficulty = level.getDifficulty();
        boolean previouslyRestricted = rule.get();
        var cell = helper.absolutePos(new BlockPos(4, 2, 4));
        level.setBlockAndUpdate(cell.below(), Blocks.STONE.defaultBlockState());
        level.setBlockAndUpdate(cell.above(3), Blocks.STONE.defaultBlockState());
        var zombie = EntityType.ZOMBIE.create(level);
        if (zombie == null) {
            helper.fail("Could not create test zombie");
            return;
        }
        try {
            rule.set(true, server);
            server.setDifficulty(Difficulty.EASY, true);
            for (var type : List.of(EntityType.CREEPER, EntityType.SKELETON, EntityType.SPIDER,
                    EntityType.ENDERMAN, EntityType.WITCH, EntityType.PHANTOM, EntityType.SLIME, EntityType.DROWNED)) {
                if (ForgeEventFactory.checkSpawnPlacements(type, level, MobSpawnType.NATURAL, cell,
                        level.getRandom(), true)) helper.fail("Natural spawn allowed for " + EntityType.getKey(type));
                var entity = type.create(level);
                if (entity == null) {
                    helper.fail("Could not create fixture for " + EntityType.getKey(type));
                    continue;
                }
                entity.moveTo(cell.getX() + 0.5, cell.getY(), cell.getZ() + 0.5);
                if (level.addFreshEntity(entity)) {
                    entity.discard();
                    helper.fail("Direct spawn allowed for " + EntityType.getKey(type));
                }
            }
            if (!ForgeEventFactory.checkSpawnPlacements(EntityType.ZOMBIE, level, MobSpawnType.NATURAL,
                    cell, level.getRandom(), true)) helper.fail("Valid zombie spawn was rejected");
            if (ForgeEventFactory.checkSpawnPlacements(EntityType.ZOMBIE, level, MobSpawnType.NATURAL,
                    cell, level.getRandom(), false)) helper.fail("Zombie bypassed vanilla spawn rules");
            if (!ForgeEventFactory.checkSpawnPlacements(EntityType.COW, level, MobSpawnType.NATURAL,
                    cell, level.getRandom(), true)) helper.fail("Passive mob was rejected");
            zombie.setNoAi(true);
            zombie.moveTo(cell.getX() + 0.5, cell.getY(), cell.getZ() + 0.5);
            if (!level.addFreshEntity(zombie)) helper.fail("Zombie failed to enter the world");
        } catch (RuntimeException e) {
            zombie.discard();
            rule.set(previouslyRestricted, server);
            server.setDifficulty(previousDifficulty, true);
            throw e;
        }
        helper.runAfterDelay(20, () -> {
            boolean survived = zombie.isAlive() && level.getEntity(zombie.getUUID()) == zombie;
            zombie.discard();
            rule.set(previouslyRestricted, server);
            server.setDifficulty(previousDifficulty, true);
            if (survived) helper.succeed();
            else helper.fail("Allowed zombie did not survive under its shelter");
        });
    }
}
