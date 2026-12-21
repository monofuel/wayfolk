package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.HostileSpawns;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.List;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.Mob;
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
        var witch = EntityType.WITCH.create(level);
        var namedWitch = EntityType.WITCH.create(level);
        var savedZombie = EntityType.ZOMBIE.create(level);
        var tamedWolf = EntityType.WOLF.create(level);
        if (zombie == null || witch == null || namedWitch == null || savedZombie == null || tamedWolf == null) {
            helper.fail("Could not create hostile allowlist fixtures");
            return;
        }
        namedWitch.setCustomName(Component.literal("Keeper"));
        var owner = UUID.randomUUID();
        tamedWolf.setOwnerUUID(owner);
        tamedWolf.setTame(true);
        var fromDisk = List.<Entity>of(savedEntity(level, cell, witch), savedEntity(level, cell, namedWitch),
            savedEntity(level, cell, savedZombie), savedEntity(level, cell, tamedWolf));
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
            level.addLegacyChunkEntities(fromDisk.stream());
            if (level.getEntity(witch.getUUID()) != null)
                helper.fail("Unnamed persistent witch loaded despite restriction");
        } catch (RuntimeException e) {
            zombie.discard();
            fromDisk.forEach(Entity::discard);
            rule.set(previouslyRestricted, server);
            server.setDifficulty(previousDifficulty, true);
            throw e;
        }
        helper.runAfterDelay(20, () -> {
            boolean survived = zombie.isAlive() && level.getEntity(zombie.getUUID()) == zombie;
            boolean savedFixturesIntact = level.getEntity(witch.getUUID()) == null
                && level.getEntity(namedWitch.getUUID()) == fromDisk.get(1) && fromDisk.get(1).hasCustomName()
                && level.getEntity(savedZombie.getUUID()) == fromDisk.get(2) && fromDisk.get(2).isAlive()
                && level.getEntity(tamedWolf.getUUID()) instanceof net.minecraft.world.entity.animal.Wolf wolf
                && wolf.isTame() && owner.equals(wolf.getOwnerUUID());
            zombie.discard();
            fromDisk.forEach(Entity::discard);
            rule.set(previouslyRestricted, server);
            server.setDifficulty(previousDifficulty, true);
            if (survived && savedFixturesIntact) helper.succeed();
            else helper.fail("Allowed live zombie or saved named, tamed, or zombie fixture was lost");
        });
    }

    private static Mob savedEntity(ServerLevel level, BlockPos cell, Mob entity) {
        entity.setPersistenceRequired();
        entity.setNoAi(true);
        entity.moveTo(cell.getX() + 0.5, cell.getY(), cell.getZ() + 0.5);
        var tag = new CompoundTag();
        entity.save(tag);
        return (Mob) EntityType.create(tag, level).orElseThrow();
    }
}
