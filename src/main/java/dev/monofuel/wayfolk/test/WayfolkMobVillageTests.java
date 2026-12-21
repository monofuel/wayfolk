package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.Difficulty;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.AreaEffectCloud;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.animal.IronGolem;
import net.minecraft.world.entity.boss.enderdragon.EndCrystal;
import net.minecraft.world.entity.boss.enderdragon.EnderDragon;
import net.minecraft.world.entity.boss.enderdragon.phases.EnderDragonPhase;
import net.minecraft.world.entity.boss.wither.WitherBoss;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.CaveSpider;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.Drowned;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Evoker;
import net.minecraft.world.entity.monster.Ghast;
import net.minecraft.world.entity.monster.Guardian;
import net.minecraft.world.entity.monster.Husk;
import net.minecraft.world.entity.monster.Pillager;
import net.minecraft.world.entity.monster.Ravager;
import net.minecraft.world.entity.monster.Shulker;
import net.minecraft.world.entity.monster.Silverfish;
import net.minecraft.world.entity.monster.Skeleton;
import net.minecraft.world.entity.monster.Slime;
import net.minecraft.world.entity.monster.Spider;
import net.minecraft.world.entity.monster.Stray;
import net.minecraft.world.entity.monster.Vex;
import net.minecraft.world.entity.monster.Vindicator;
import net.minecraft.world.entity.monster.Witch;
import net.minecraft.world.entity.monster.WitherSkeleton;
import net.minecraft.world.entity.monster.Zoglin;
import net.minecraft.world.entity.monster.Zombie;
import net.minecraft.world.entity.monster.ZombifiedPiglin;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.entity.monster.piglin.PiglinBrute;
import net.minecraft.world.entity.monster.warden.Warden;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.entity.projectile.LargeFireball;
import net.minecraft.world.entity.projectile.ShulkerBullet;
import net.minecraft.world.entity.projectile.ThrownTrident;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.alchemy.PotionUtils;
import net.minecraft.world.item.alchemy.Potions;
import net.minecraft.world.item.enchantment.Enchantments;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.BedBlock;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.BedPart;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;
import static dev.monofuel.wayfolk.test.WayfolkMobTacticsTests.countMobTestItem;
import static dev.monofuel.wayfolk.test.WayfolkMobTacticsTests.flatFloor;
import static dev.monofuel.wayfolk.test.WayfolkMobTacticsTests.spawnAt;

/** Mob-tactics survival combat GameTests (suite 4/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobVillageTests {
    private WayfolkMobVillageTests() {}

    /**
     * Wave 7: Narrow cave tunnel Creeper escape:
     * Bot near a dead-end mine face with an open L-turn escape corridor to the North faces a live
     * Creeper approaching from the East. Verifies bot peels down the open corridor (instead of
     * faceplanting into the dead-end wall) or raises shield if cornered, and survives cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_cave_creeper_tunnel", timeoutTicks = 360)
    public static void caveCreeperTunnelEscapeSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = server.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Solid stone mass enclosing an L-shaped 2-wide x 3-tall mine tunnel:
        // East-West branch: dx=2..11, dz=8..9 (dead-end stone wall at dx=1)
        // North escape corridor: dx=2..3, dz=1..9
        for (int dx = 1; dx <= 12; dx++) {
            for (int dz = 0; dz <= 11; dz++) {
                for (int dy = -1; dy <= 3; dy++) {
                    boolean ew = dx >= 2 && dx <= 11 && dz >= 8 && dz <= 9 && dy >= 0 && dy <= 2;
                    boolean north = dx >= 2 && dx <= 3 && dz >= 1 && dz <= 9 && dy >= 0 && dy <= 2;
                    level.setBlock(origin.offset(dx, dy, dz),
                        ((ew || north) ? Blocks.AIR : Blocks.STONE).defaultBlockState(), 3);
                }
            }
        }
        level.setBlock(origin.offset(2, 0, 1), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(11, 0, 8), Blocks.TORCH.defaultBlockState(), 3);

        String name = "TunnelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 8));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Creeper creeper = EntityType.CREEPER.create(level);
        if (creeper == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            helper.fail("could not spawn tunnel creeper");
            return;
        }
        creeper.setPersistenceRequired();
        creeper.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 8.5, 0f, 0f);
        creeper.setTarget(folk);
        level.addFreshEntity(creeper);

        final double[] minRelZ = {99.0};
        final boolean[] sawShieldBlock = {false};
        final int[] ticks = {0};
        final boolean[] done = {false};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            double relZ = folk.getZ() - origin.getZ();
            if (relZ < minRelZ[0]) minRelZ[0] = relZ;
            if (folk.isBlocking() || folk.isUsingItem()) sawShieldBlock[0] = true;
            if (ticks[0] >= 220) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean escapedCorridor = minRelZ[0] <= 5.5;
                boolean creeperAlive = creeper.isAlive();
                if (creeper.isAlive()) creeper.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                if (!alive || (!escapedCorridor && !sawShieldBlock[0])) {
                    helper.fail("cave creeper tunnel escape failed: alive=" + alive
                        + " minRelZ=" + minRelZ[0] + " sawShield=" + sawShieldBlock[0]
                        + " creeperAlive=" + creeperAlive);
                    return;
                }
                helper.succeed();
            }
        });
    }

    /**
     * Wave 7: Combat readiness equips bow + crafted arrows and snipes an open-ground Creeper:
     * Unarmed bot next to a base chest with iron, planks, sticks, string, flint, feathers, food, and torches
     * runs `base_upkeep` -> equips sword + offhand shield + crafted bow + arrows -> then snipes a live
     * open-ground Creeper to death from safe range with zero explosion damage!
     */
    @GameTest(template = "empty16", batch = "mob_upkeep_bow_creeper", timeoutTicks = 580)
    public static void combatReadinessEquipsBowAndSnipesCreeper(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = server.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 18, 16);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 15), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 15; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        BlockPos chestPos = origin.offset(2, 0, 2);
        BlockPos tablePos = origin.offset(4, 0, 2);
        WayfolkTownUpkeepTests.sharedSupplies(helper, chestPos);
        level.setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        level.setBlock(origin.offset(3, 0, 2), Blocks.TORCH.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.IRON_INGOT, 16));
            c.setItem(1, new ItemStack(Items.OAK_PLANKS, 24));
            c.setItem(2, new ItemStack(Items.STICK, 12));
            c.setItem(3, new ItemStack(Items.STRING, 4));
            c.setItem(4, new ItemStack(Items.FLINT, 6));
            c.setItem(5, new ItemStack(Items.FEATHER, 6));
            c.setItem(6, new ItemStack(Items.COOKED_BEEF, 16));
            c.setItem(7, new ItemStack(Items.TORCH, 16));
        }

        String name = "ArcherPrepFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 4));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
        });

        final int[] phase = {0}; // 0=upkeep prep, 1=open-ground creeper snipe
        final int[] ticks = {0};
        final int[] arrowsBeforeFight = {0};
        final boolean[] done = {false};
        final Creeper[] targetCreeper = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (phase[0] == 0) {
                if (ticks[0] < 20) return;
                String taskKind = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t = bot.task(); return (t and t.active and t.kind) or 'idle'");
                if ("idle".equals(taskKind) || "tkNone".equals(taskKind) || ticks[0] >= 250) {
                    boolean hasSword = false;
                    boolean hasBow = false;
                    int arrows = 0;
                    for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                        ItemStack s = folk.getInventory().getItem(i);
                        if (s.is(Items.IRON_SWORD) || s.is(Items.STONE_SWORD)) hasSword = true;
                        else if (s.is(Items.BOW)) hasBow = true;
                        else if (s.is(Items.ARROW)) arrows += s.getCount();
                    }
                    boolean hasShield = folk.getOffhandItem().is(Items.SHIELD);
                    if (!hasSword || !hasShield || !hasBow || arrows < 8) {
                        done[0] = true;
                        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                        level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        mobGrief.set(prevMobGrief, server);
                        helper.fail("bow combat readiness failed: sword=" + hasSword
                            + " shield=" + hasShield + " bow=" + hasBow + " arrows=" + arrows);
                        return;
                    }
                    arrowsBeforeFight[0] = arrows;
                    // Phase 1: move to open yard away from structures and snipe a live Creeper!
                    folk.teleportTo(level, origin.getX() + 3.5, origin.getY(), origin.getZ() + 12.5, -90f, 0f);
                    Creeper cr = EntityType.CREEPER.create(level);
                    if (cr == null) {
                        done[0] = true;
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        mobGrief.set(prevMobGrief, server);
                        helper.fail("could not spawn target creeper");
                        return;
                    }
                    cr.setPersistenceRequired();
                    cr.moveTo(origin.getX() + 13.5, origin.getY(), origin.getZ() + 12.5, 90f, 0f);
                    level.addFreshEntity(cr);
                    targetCreeper[0] = cr;
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
                    phase[0] = 1;
                }
            } else if (phase[0] == 1) {
                Creeper cr = targetCreeper[0];
                int arrowsNow = 0;
                for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                    ItemStack s = folk.getInventory().getItem(i);
                    if (s.is(Items.ARROW)) arrowsNow += s.getCount();
                }
                boolean firedArrows = arrowsNow < arrowsBeforeFight[0];
                boolean creeperDead = cr != null && !cr.isAlive();
                boolean floorIntact = !level.getBlockState(origin.offset(13, -1, 12)).isAir()
                    && !level.getBlockState(origin.offset(10, -1, 12)).isAir();
                if (folk.isAlive() && creeperDead && firedArrows && floorIntact) {
                    done[0] = true;
                    if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                    level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    mobGrief.set(prevMobGrief, server);
                    helper.succeed();
                } else if (ticks[0] >= 540) {
                    done[0] = true;
                    boolean alive = folk.isAlive();
                    float crHp = cr != null ? cr.getHealth() : -1f;
                    if (cr != null && cr.isAlive()) cr.discard();
                    if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) c.clearContent();
                    level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    mobGrief.set(prevMobGrief, server);
                    helper.fail("bow creeper snipe failed: alive=" + alive + " creeperDead=" + creeperDead
                        + " crHp=" + crHp + " arrowsBefore=" + arrowsBeforeFight[0]
                        + " arrowsNow=" + arrowsNow + " floorIntact=" + floorIntact);
                }
            }
        });
    }

    /**
     * Wave 8: Village siege friendly-fire protection:
     * Live Villager + live village Iron Golem (non-player-created, will aggro if hit!) sit right inside
     * sword-sweep distance of 2 live Zombies attacking the Villager. Verifies armed sword bot suppresses
     * horizontal sword sweep cleave, kills both Zombies cleanly, keeps the Villager alive and unhurt by the bot,
     * and leaves the Iron Golem at full health & neutral (getTarget() == null).
     */
    @GameTest(template = "empty16", batch = "mob_village_friendly", timeoutTicks = 420)
    public static void villageDefenseProtectsVillagerWithoutAggroingIronGolem(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Keep Villager & neutral Iron Golem penned right at sword-sweep range (<= 1.25 blocks from Zombies)
        // using 1-high wooden fences so they remain directly sweepable without wandering away.
        BlockPos villPos = origin.offset(9, 0, 5);
        BlockPos golemPos = origin.offset(8, 0, 8);
        for (int dx = -1; dx <= 1; dx++) {
            for (int dz = -1; dz <= 1; dz++) {
                if (dx == 0 && dz == 0) continue;
                level.setBlock(villPos.offset(dx, 0, dz), Blocks.OAK_FENCE.defaultBlockState(), 3);
            }
        }
        for (int dx = -1; dx <= 1; dx++) {
            for (int dz = -1; dz <= 1; dz++) {
                if (dx == 0 && dz == 0) continue;
                level.setBlock(golemPos.offset(dx, 0, dz), Blocks.OAK_FENCE.defaultBlockState(), 3);
            }
        }

        String name = "VillageGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Villager villager = EntityType.VILLAGER.create(level);
        IronGolem golem = EntityType.IRON_GOLEM.create(level);
        Zombie z1 = EntityType.ZOMBIE.create(level);
        Zombie z2 = EntityType.ZOMBIE.create(level);
        if (villager == null || golem == null || z1 == null || z2 == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn village defense test entities");
            return;
        }
        villager.setPersistenceRequired();
        villager.moveTo(villPos.getX() + 0.5, villPos.getY(), villPos.getZ() + 0.5, 0f, 0f);
        golem.setPlayerCreated(false);
        golem.setPersistenceRequired();
        golem.moveTo(golemPos.getX() + 0.5, golemPos.getY(), golemPos.getZ() + 0.5, 0f, 0f);

        z1.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z1.setPersistenceRequired();
        z1.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        z1.setTarget(villager);

        z2.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        z2.setPersistenceRequired();
        z2.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.0, 0f, 0f);
        z2.setTarget(villager);

        level.addFreshEntity(villager);
        level.addFreshEntity(golem);
        level.addFreshEntity(z1);
        level.addFreshEntity(z2);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final boolean[] botHurtGolem = {false};
        final boolean[] botHurtVillager = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (golem.getLastHurtByMob() == folk || golem.getTarget() == folk) {
                botHurtGolem[0] = true;
            }
            if (villager.getLastHurtByMob() == folk) {
                botHurtVillager[0] = true;
            }
            if (ticks[0] < 30) return;
            boolean zombiesDead = !z1.isAlive() && !z2.isAlive();
            boolean villSafe = villager.isAlive() && !botHurtVillager[0]
                && villager.getHealth() >= villager.getMaxHealth();
            boolean golemSafe = golem.isAlive() && !botHurtGolem[0]
                && golem.getTarget() != folk && golem.getLastHurtByMob() != folk;
            if (folk.isAlive() && zombiesDead && villSafe && golemSafe) {
                done[0] = true;
                villager.discard();
                golem.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 360) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float vHp = villager.getHealth();
                float gHp = golem.getHealth();
                boolean gAggro = golem.getTarget() == folk;
                if (z1.isAlive()) z1.discard();
                if (z2.isAlive()) z2.discard();
                if (villager.isAlive()) villager.discard();
                if (golem.isAlive()) golem.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("village defense failed: alive=" + alive + " zombiesDead=" + zombiesDead
                    + " villSafe=" + villSafe + " (vHp=" + vHp + ", botHurtVill=" + botHurtVillager[0] + ")"
                    + " golemSafe=" + golemSafe + " (gHp=" + gHp + ", gAggro=" + gAggro
                    + ", botHurtGolem=" + botHurtGolem[0] + ")");
            }
        });
    }

    /**
     * Wave 8: Bow line-of-fire friendly-fire safety:
     * A live Villager stands directly between a bow+sword bot and a live hostile Zombie at bow range.
     * Verifies the bot detects bowBlockedByAlly, refuses to shoot through the Villager, repositions/switches
     * cleanly, and kills the Zombie with zero damage to the Villager.
     */
    @GameTest(template = "empty16", batch = "mob_bow_friendly_fire", timeoutTicks = 400)
    public static void bowFriendlyFireAvoidsAllyInLineOfFire(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 12);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        // Pin Villager right on the direct sightline (x=6, z=6) between bot (x=2, z=6) and hostile (x=11, z=6).
        BlockPos villPos = origin.offset(6, 0, 6);
        level.setBlock(villPos.north(), Blocks.OAK_FENCE.defaultBlockState(), 3);
        level.setBlock(villPos.south(), Blocks.OAK_FENCE.defaultBlockState(), 3);
        level.setBlock(villPos.east(), Blocks.OAK_FENCE.defaultBlockState(), 3);
        level.setBlock(villPos.west(), Blocks.OAK_FENCE.defaultBlockState(), 3);

        String name = "SafeArcherFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        Villager villager = EntityType.VILLAGER.create(level);
        Zombie zombie = EntityType.ZOMBIE.create(level);
        if (villager == null || zombie == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn bow friendly-fire entities");
            return;
        }
        villager.setPersistenceRequired();
        villager.moveTo(villPos.getX() + 0.5, villPos.getY(), villPos.getZ() + 0.5, 0f, 0f);

        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setPersistenceRequired();
        zombie.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        zombie.setTarget(folk);

        level.addFreshEntity(villager);
        level.addFreshEntity(zombie);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 20) return;
            boolean zombieDead = !zombie.isAlive();
            boolean villUnharmed = villager.isAlive() && villager.getHealth() >= villager.getMaxHealth()
                && villager.getLastHurtByMob() != folk;
            if (folk.isAlive() && zombieDead && villUnharmed) {
                done[0] = true;
                villager.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 350) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float vHp = villager.getHealth();
                float zHp = zombie.getHealth();
                if (zombie.isAlive()) zombie.discard();
                if (villager.isAlive()) villager.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("bow friendly-fire safety failed: alive=" + alive + " zombieDead=" + zombieDead
                    + " (zHp=" + zHp + ") villUnharmed=" + villUnharmed + " (vHp=" + vHp + ")");
            }
        });
    }

    /**
     * Wave 8: Pillager Patrol & Ravager Defense:
     * Live crossbow-wielding Pillager + live full-health Ravager (100 HP) vs bow+sword+shield+armor bot.
     * Verifies ranged crossbow shield/bow counter-fire, Ravager bow-kiting + shield-aware wide-hitbox
     * combat, bot survival, and genuine kills of both raid threats.
     */
    @GameTest(template = "empty16", batch = "mob_pillager_ravager", timeoutTicks = 780)
    public static void pillagerPatrolAndRavagerDefense(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 18, 16);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 15), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 15; dz++) {
            for (int dy = 0; dy <= 2; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "RaidVanguardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 8));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_HELMET, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 32));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 3));

        Pillager pillager = EntityType.PILLAGER.create(level);
        Ravager ravager = EntityType.RAVAGER.create(level);
        if (pillager == null || ravager == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn pillager/ravager");
            return;
        }
        pillager.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.CROSSBOW));
        pillager.setPersistenceRequired();
        pillager.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        pillager.setTarget(folk);

        ravager.setPersistenceRequired();
        ravager.moveTo(origin.getX() + 13.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
        ravager.setTarget(folk);

        level.addFreshEntity(pillager);
        level.addFreshEntity(ravager);

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 30) return;
            boolean pillagerDead = !pillager.isAlive();
            boolean ravagerDead = !ravager.isAlive();
            if (folk.isAlive() && pillagerDead && ravagerDead) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 730) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float pHp = pillager.getHealth();
                float rHp = ravager.getHealth();
                if (pillager.isAlive()) pillager.discard();
                if (ravager.isAlive()) ravager.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("pillager/ravager defense failed: alive=" + alive
                    + " pillagerDead=" + pillagerDead + " (pHp=" + pHp + ")"
                    + " ravagerDead=" + ravagerDead + " (rHp=" + rHp + ")");
            }
        });
    }

    /**
     * Wave 9: Strict Warden Stealth Avoidance:
     * Live Warden nearby while an armed bow+sword+armor bot activates defense.
     * Verifies the bot immediately crouches/sneaks, does NOT swing or shoot arrows at the Warden,
     * silently retreats away along safe walkable terrain, and survives cleanly.
     */
    @GameTest(template = "empty32x16", batch = "mob_warden_stealth", timeoutTicks = 300)
    public static void wardenSneakAvoidanceWithoutAggro(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 28, 12);

        String name = "WardenStealthFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(10, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 16));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Warden warden = EntityType.WARDEN.create(level);
        if (warden == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn warden");
            return;
        }
        warden.setPersistenceRequired();
        warden.moveTo(origin.getX() + 3.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        level.addFreshEntity(warden);
        double startDist = folk.distanceTo(warden);

        helper.runAfterDelay(4, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawCrouch = {false};
        final double[] maxDist = {startDist};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.isCrouching() || folk.isShiftKeyDown()) {
                sawCrouch[0] = true;
            }
            double dist = folk.distanceTo(warden);
            if (dist > maxDist[0]) maxDist[0] = dist;

            boolean wardenUnharmed = warden.isAlive() && warden.getHealth() >= warden.getMaxHealth();
            boolean zeroArrowsFired = countMobTestItem(folk, Items.ARROW) == 16;
            if (!wardenUnharmed || !zeroArrowsFired) {
                done[0] = true;
                if (warden.isAlive()) warden.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("bot provoked Warden! wardenHp=" + warden.getHealth()
                    + "/" + warden.getMaxHealth() + " arrowsLeft=" + countMobTestItem(folk, Items.ARROW));
                return;
            }
            if (ticks[0] >= 40 && folk.isAlive() && sawCrouch[0] && maxDist[0] >= startDist + 6.0) {
                done[0] = true;
                warden.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 250) {
                done[0] = true;
                boolean alive = folk.isAlive();
                if (warden.isAlive()) warden.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("warden stealth avoidance failed: alive=" + alive
                    + " sawCrouch=" + sawCrouch[0]
                    + " startDist=" + String.format("%.1f", startDist)
                    + " maxDist=" + String.format("%.1f", maxDist[0]));
            }
        });
    }
}
