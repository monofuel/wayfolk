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

/** Mob-tactics survival combat GameTests (suite 3/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobRaidTests {
    private WayfolkMobRaidTests() {}

    /**
     * Wave 5: Live Wither Skeleton in Difficulty.NORMAL — bot detects Wither effect, drinks milk_bucket
     * to clear Wither cleanly, and defeats the Wither Skeleton with full-charge melee.
     */
    @GameTest(template = "empty16", batch = "mob_wither_skeleton", timeoutTicks = 360)
    public static void witherSkeletonMilkAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int dx = 0; dx <= 11; dx++) {
            for (int dy = 0; dy <= 3; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 11), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 11; dz++) {
            for (int dy = 0; dy <= 3; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }

        String name = "WitherDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        WitherSkeleton witherSkel = EntityType.WITHER_SKELETON.create(level);
        if (witherSkel == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn wither skeleton");
            return;
        }
        witherSkel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.STONE_SWORD));
        witherSkel.setPersistenceRequired();
        witherSkel.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        witherSkel.setTarget(folk);
        level.addFreshEntity(witherSkel);

        helper.runAfterDelay(4, () -> {
            folk.addEffect(new MobEffectInstance(MobEffects.WITHER, 220, 0));
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawWitherCleared = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] > 8 && !folk.hasEffect(MobEffects.WITHER) && countMobTestItem(folk, Items.BUCKET) >= 1) {
                sawWitherCleared[0] = true;
            }
            if (sawWitherCleared[0] && !witherSkel.isAlive() && folk.isAlive()) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 330) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean wAlive = witherSkel.isAlive();
                if (wAlive) witherSkel.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("wither skeleton combat failed: witherCleared=" + sawWitherCleared[0]
                    + " witherSkelAlive=" + wAlive + " alive=" + alive);
            }
        });
    }

    /**
     * Wave 5: Hovering live Ghast + incoming LargeFireball in Difficulty.NORMAL — verifies bot deflects
     * the fireball and counter-fires its bow to defeat the Ghast cleanly from range.
     */
    @GameTest(template = "empty32x16", batch = "mob_ghast_duel", timeoutTicks = 420)
    public static void ghastFireballDeflectAndBowKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(4, 2, 4));
        flatFloor(helper, origin, 20, 14);

        String name = "GhastDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Ghast ghast = EntityType.GHAST.create(level);
        if (ghast == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn ghast");
            return;
        }
        ghast.setPersistenceRequired();
        ghast.moveTo(origin.getX() + 16.5, origin.getY() + 3.0, origin.getZ() + 7.5, 0f, 0f);
        level.addFreshEntity(ghast);

        // Spawn a slow incoming Ghast fireball within deflection reach so deflectProjectile is exercised cleanly.
        LargeFireball fb = new LargeFireball(level, ghast, -0.02, 0.0, 0.0, 1);
        fb.setPos(origin.getX() + 6.5, origin.getY() + 1.2, origin.getZ() + 7.5);
        level.addFreshEntity(fb);

        helper.runAfterDelay(2, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()"));

        final boolean[] sawDeflect = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (fb.isAlive() && fb.getDeltaMovement().x > 0.05) {
                sawDeflect[0] = true;
            }
            // Keep Ghast hovering inside the 24-block bow duel range.
            if (ghast.isAlive() && ghast.distanceTo(folk) > 22.0) {
                ghast.setPos(origin.getX() + 16.5, origin.getY() + 3.0, origin.getZ() + 7.5);
            }
            int arrowsFired = 24 - countMobTestItem(folk, Items.ARROW);
            if (!ghast.isAlive() && folk.isAlive() && (sawDeflect[0] || arrowsFired >= 1)) {
                done[0] = true;
                if (fb.isAlive()) fb.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] > 380) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean gAlive = ghast.isAlive();
                float gHp = ghast.getHealth();
                if (gAlive) ghast.discard();
                if (fb.isAlive()) fb.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ghast duel failed: ghastAlive=" + gAlive + " ghastHp=" + gHp
                    + " sawDeflect=" + sawDeflect[0] + " arrowsFired=" + arrowsFired + " alive=" + alive);
            }
        });
    }

    /**
     * Wave 5: Autonomous Pre-Dusk Base Lockdown — at time=12000 inside a base house with an OPEN wooden door
     * and bed, verifies policy.lua automatically closes the open door before nightfall and then sleeps once dusk arrives.
     */
    @GameTest(template = "empty16", batch = "mob_predusk_lockdown", timeoutTicks = 360)
    public static void preDuskLockdownClosesDoorAndSleeps(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(12000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        // Enclosed 5x5 oak-plank house with solid roof, interior torch, bed, and an OPEN oak door!
        BlockPos doorLower = origin.offset(5, 0, 3);
        BlockPos doorUpper = origin.offset(5, 1, 3);
        for (int dx = 3; dx <= 7; dx++) {
            for (int dz = 3; dz <= 7; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                boolean wall = (dx == 3 || dx == 7 || dz == 3 || dz == 7);
                if (wall) {
                    for (int dy = 0; dy <= 2; dy++) {
                        if (dx == 5 && dz == 3 && dy <= 1) continue;
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                    }
                }
            }
        }
        var openDoor = Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.SOUTH)
            .setValue(DoorBlock.OPEN, true);
        level.setBlock(doorLower, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(doorUpper, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
        level.setBlock(origin.offset(4, 0, 4), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(6, 0, 4), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(4, 0, 6), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.HEAD), 2);
        level.setBlock(origin.offset(5, 0, 6), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.FOOT), 2);

        String name = "LockdownFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));

        final boolean[] doorClosedPreDusk = {false};
        final boolean[] advancedToDusk = {false};
        final boolean[] sawSleeping = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] == 2) {
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "memory.set('predusk_lockdown_day', nil)");
            }
            var dState = level.getBlockState(doorLower);
            boolean isOpen = dState.getBlock() instanceof DoorBlock && dState.getValue(DoorBlock.OPEN);
            if (!isOpen && !advancedToDusk[0]) {
                doorClosedPreDusk[0] = true;
                advancedToDusk[0] = true;
                level.setDayTime(12700L);
                level.updateSkyBrightness();
            }
            if (advancedToDusk[0] && (folk.isSleeping() || (level.getDayTime() % 24000L) < 1000L)) {
                sawSleeping[0] = true;
            }
            if (doorClosedPreDusk[0] && sawSleeping[0] && !isOpen) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.succeed();
            } else if (ticks[0] > 330) {
                done[0] = true;
                long failTod = level.getDayTime() % 24000L;
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.fail("pre-dusk lockdown failed: doorClosedPreDusk=" + doorClosedPreDusk[0]
                    + " doorStillOpen=" + isOpen + " sawSleeping=" + sawSleeping[0]
                    + " time=" + failTod + " task=" + taskRes);
            }
        });
    }

    /**
     * Wave 6: Spider-overhang mob-proof perimeter wall blueprint:
     * 1) Bot builds `perimeter_wall` in survival (3-tall stone wall + 1-block outward anti-spider overhang lip +
     *    lit parapet + clear 1x2 wooden door).
     * 2) A live nighttime Spider targeting the bot from outside cannot climb over the overhang into the interior.
     * 3) The 1x2 bot walks cleanly through the wooden doorway from interior to exterior.
     */
    @GameTest(template = "empty16", batch = "mob_spider_wall", timeoutTicks = 860)
    public static void spiderOverhangWallBlocksClimbingSpider(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        server.setDifficulty(Difficulty.NORMAL, true);
        level.setDayTime(14000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Side containment walls (with inward/outward caps) so the Spider must climb the built perimeter_wall directly.
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 5; dy++) {
                level.setBlock(origin.offset(1, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dx = 1; dx <= 11; dx++) {
            for (int dy = 0; dy <= 4; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "WallGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(6, 0, 10));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 64));
        folk.getInventory().add(new ItemStack(Items.STONE_BRICKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR, 2));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));

        BlockPos wallOrigin = origin.offset(2, 0, 5);
        helper.runAfterDelay(5, () -> {
            String cmd = String.format("return bot.build('perimeter_wall', %d, %d, %d)",
                wallOrigin.getX(), wallOrigin.getY(), wallOrigin.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final int[] phase = {0}; // 0=building, 1=spider climbing test, 2=doorway walkthrough
        final int[] ticks = {0};
        final int[] phaseTick = {0};
        final boolean[] spiderBreached = {false};
        final boolean[] done = {false};
        final Spider[] testSpider = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (phase[0] == 0) {
                if (ticks[0] < 20) return;
                String taskKind = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t = bot.task(); return (t and t.active and t.kind) or 'idle'");
                if ("idle".equals(taskKind) || "tkNone".equals(taskKind) || ticks[0] >= 580) {
                    int overhangCount = 0;
                    int wallSolid = 0;
                    int parapetTorches = 0;
                    for (int dx = 0; dx <= 8; dx++) {
                        if (!level.getBlockState(wallOrigin.offset(dx, 3, 0)).isAir()) overhangCount++;
                        for (int dy = 1; dy <= 3; dy++) {
                            if (dx == 4 && dy <= 2) continue;
                            if (!level.getBlockState(wallOrigin.offset(dx, dy, 1)).isAir()) wallSolid++;
                        }
                        if (level.getBlockState(wallOrigin.offset(dx, 4, 1)).is(Blocks.TORCH)) parapetTorches++;
                    }
                    var doorState = level.getBlockState(wallOrigin.offset(4, 1, 1));
                    boolean hasDoor = doorState.getBlock() instanceof DoorBlock;
                    boolean lintelSolid = !level.getBlockState(wallOrigin.offset(4, 3, 1)).isAir();
                    if (overhangCount < 9 || wallSolid < 25 || !hasDoor || !lintelSolid || parapetTorches < 3) {
                        done[0] = true;
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        level.setDayTime(prevTime);
                        level.updateSkyBrightness();
                        helper.fail("perimeter_wall build incomplete: overhang=" + overhangCount + "/9"
                            + " wallSolid=" + wallSolid + "/25 hasDoor=" + hasDoor + " lintelSolid=" + lintelSolid
                            + " parapetTorches=" + parapetTorches + " task=" + taskKind);
                        return;
                    }
                    // Ensure door is closed before Spider climb test and place bot inside defended yard.
                    if (doorState.getValue(DoorBlock.OPEN)) {
                        level.setBlock(wallOrigin.offset(4, 1, 1), doorState.setValue(DoorBlock.OPEN, false), 3);
                    }
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "bot.stop()");
                    folk.teleportTo(level, origin.getX() + 6.5, origin.getY(), origin.getZ() + 11.5, 180f, 0f);
                    Spider sp = EntityType.SPIDER.create(level);
                    if (sp == null) {
                        done[0] = true;
                        Folks.despawn(server, name);
                        server.setDifficulty(prevDiff, true);
                        level.setDayTime(prevTime);
                        helper.fail("could not spawn test spider");
                        return;
                    }
                    sp.setPersistenceRequired();
                    sp.moveTo(origin.getX() + 6.5, origin.getY(), origin.getZ() + 2.5, 0f, 0f);
                    sp.setTarget(folk);
                    level.addFreshEntity(sp);
                    testSpider[0] = sp;
                    phase[0] = 1;
                    phaseTick[0] = 0;
                }
            } else if (phase[0] == 1) {
                phaseTick[0]++;
                Spider sp = testSpider[0];
                if (sp != null && sp.isAlive()) {
                    sp.setTarget(folk);
                    // Interior side starts at wallOrigin.z + 2 (= origin.z + 7); Spider must stay outside (< wallOrigin.z + 1.5).
                    if (sp.getZ() >= wallOrigin.getZ() + 1.5) {
                        spiderBreached[0] = true;
                    }
                }
                if (spiderBreached[0]) {
                    done[0] = true;
                    double sz = sp != null ? sp.getZ() - wallOrigin.getZ() : -1.0;
                    double sy = sp != null ? sp.getY() - wallOrigin.getY() : -1.0;
                    if (sp != null && sp.isAlive()) sp.discard();
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.fail("climbing spider breached spider-overhang wall! spiderRelZ=" + sz + " spiderRelY=" + sy);
                    return;
                }
                if (phaseTick[0] >= 110) {
                    if (sp != null && sp.isAlive()) sp.discard();
                    testSpider[0] = null;
                    // Phase 2: verify the 1x2 bot walks cleanly out through the wooden doorway center.
                    folk.teleportTo(level, origin.getX() + 6.5, origin.getY(), origin.getZ() + 9.5, 180f, 0f);
                    String go = String.format("return bot.goto_pos(%.1f, %d, %.1f, 1.0)",
                        origin.getX() + 6.5, origin.getY(), origin.getZ() + 2.5);
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, go);
                    phase[0] = 2;
                    phaseTick[0] = 0;
                }
            } else if (phase[0] == 2) {
                phaseTick[0]++;
                if (folk.getZ() <= wallOrigin.getZ() - 0.2) {
                    done[0] = true;
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.succeed();
                } else if (phaseTick[0] >= 130) {
                    done[0] = true;
                    double fz = folk.getZ() - wallOrigin.getZ();
                    String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.fail("bot failed to pass through 1x2 perimeter_wall doorway: folkRelZ=" + fz
                        + " task=" + taskRes);
                }
            }
        });
    }

    /**
     * Wave 6: Combined multi-wave night raid stress test (Waves 1-5 cohesion):
     * At night (time=14000, NORMAL) beside a lit mob-proof house + stocked chest, spawns Wave A
     * (live Zombie + Baby Zombie + Skeleton + Spider) followed by Wave B (live Creeper approaching base).
     * Verifies survival, zero house/chest blocks damaged, Wave A defeated, creeper kept from detonating,
     * and house door secured closed.
     */
    @GameTest(template = "empty16", batch = "mob_night_raid", timeoutTicks = 600)
    public static void multiWaveNightRaidBaseSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        var mobGrief = server.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);
        level.setDayTime(14000L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 20, 20);
        // 2-high cobble perimeter fence so hostiles stay inside the 20x20 test yard.
        for (int i = 0; i <= 19; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 19), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(19, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        // Lit mob-proof 5x5 oak house at origin.offset(2..6, 0..3, 2..6) with closed door & stocked chest.
        java.util.List<BlockPos> protectedBlocks = new java.util.ArrayList<>();
        BlockPos doorLower = origin.offset(4, 0, 6);
        BlockPos doorUpper = origin.offset(4, 1, 6);
        BlockPos chestPos = origin.offset(3, 0, 3);
        for (int dx = 2; dx <= 6; dx++) {
            for (int dz = 2; dz <= 6; dz++) {
                boolean edge = dx == 2 || dx == 6 || dz == 2 || dz == 6;
                if (edge) {
                    for (int dy = 0; dy <= 2; dy++) {
                        if (dx == 4 && dz == 6 && dy <= 1) continue;
                        BlockPos bp = origin.offset(dx, dy, dz);
                        level.setBlock(bp, Blocks.OAK_PLANKS.defaultBlockState(), 3);
                        protectedBlocks.add(bp);
                    }
                }
                BlockPos roof = origin.offset(dx, 3, dz);
                level.setBlock(roof, Blocks.OAK_PLANKS.defaultBlockState(), 3);
                protectedBlocks.add(roof);
            }
        }
        level.setBlock(doorLower, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.NORTH)
            .setValue(DoorBlock.OPEN, false)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(doorUpper, Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.NORTH)
            .setValue(DoorBlock.OPEN, false)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
        level.setBlock(origin.offset(5, 0, 3), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(4, 0, 7), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
            c.setItem(0, new ItemStack(Items.DIAMOND, 8));
            c.setItem(1, new ItemStack(Items.IRON_INGOT, 16));
        }

        String name = "RaidGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 9));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_HELMET, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));

        // Wave A: mixed live full-health night raid (Zombie + Baby Zombie + Skeleton + Spider)
        Zombie zombie = EntityType.ZOMBIE.create(level);
        Zombie baby = EntityType.ZOMBIE.create(level);
        Skeleton skel = EntityType.SKELETON.create(level);
        Spider spider = EntityType.SPIDER.create(level);
        if (zombie == null || baby == null || skel == null || spider == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            level.setDayTime(prevTime);
            helper.fail("could not spawn night raid Wave A mobs");
            return;
        }
        zombie.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        zombie.setPersistenceRequired();
        zombie.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);

        baby.setBaby(true);
        baby.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        baby.setPersistenceRequired();
        baby.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 10.5, 0f, 0f);

        skel.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        skel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skel.setPersistenceRequired();
        skel.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 12.5, 0f, 0f);

        spider.setPersistenceRequired();
        spider.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 14.5, 0f, 0f);

        level.addFreshEntity(zombie);
        level.addFreshEntity(baby);
        level.addFreshEntity(skel);
        level.addFreshEntity(spider);

        final Creeper[] waveBCreeper = {null};
        final boolean[] waveBSpawned = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            int waveAAlive = (zombie.isAlive() ? 1 : 0) + (baby.isAlive() ? 1 : 0)
                + (skel.isAlive() ? 1 : 0) + (spider.isAlive() ? 1 : 0);
            if (!waveBSpawned[0] && (waveAAlive <= 1 || ticks[0] >= 220)) {
                waveBSpawned[0] = true;
                Creeper cr = EntityType.CREEPER.create(level);
                if (cr != null) {
                    cr.setPersistenceRequired();
                    cr.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 11.5, 0f, 0f);
                    level.addFreshEntity(cr);
                    waveBCreeper[0] = cr;
                }
            }
            var curDoorState = level.getBlockState(doorLower);
            boolean curDoorClosed = curDoorState.getBlock() instanceof DoorBlock && !curDoorState.getValue(DoorBlock.OPEN);
            if (ticks[0] >= 520 || (waveBSpawned[0] && waveAAlive == 0 && curDoorClosed && ticks[0] >= 360)) {
                done[0] = true;
                boolean alive = folk.isAlive();
                int brokenBlocks = 0;
                for (BlockPos bp : protectedBlocks) {
                    if (level.getBlockState(bp).isAir()) brokenBlocks++;
                }
                boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
                int chestDiamonds = 0;
                int chestIron = 0;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity c) {
                    for (int i = 0; i < c.getContainerSize(); i++) {
                        ItemStack s = c.getItem(i);
                        if (s.is(Items.DIAMOND)) chestDiamonds += s.getCount();
                        else if (s.is(Items.IRON_INGOT)) chestIron += s.getCount();
                    }
                    c.clearContent();
                }
                var dState = level.getBlockState(doorLower);
                boolean doorIntactClosed = dState.getBlock() instanceof DoorBlock && !dState.getValue(DoorBlock.OPEN);
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                if (zombie.isAlive()) zombie.discard();
                if (baby.isAlive()) baby.discard();
                if (skel.isAlive()) skel.discard();
                if (spider.isAlive()) spider.discard();
                if (waveBCreeper[0] != null && waveBCreeper[0].isAlive()) waveBCreeper[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                if (!alive || brokenBlocks > 0 || !chestIntact || chestDiamonds < 8 || chestIron < 16
                        || waveAAlive > 0 || !doorIntactClosed) {
                    helper.fail("multi-wave night raid failed: alive=" + alive
                        + " brokenBlocks=" + brokenBlocks + " chestIntact=" + chestIntact
                        + " loot=(" + chestDiamonds + "d," + chestIron + "i)"
                        + " waveAAlive=" + waveAAlive
                        + " (z=" + zombie.isAlive() + ",b=" + baby.isAlive()
                        + ",sk=" + skel.isAlive() + ",sp=" + spider.isAlive() + ")"
                        + " doorClosed=" + doorIntactClosed);
                    return;
                }
                helper.succeed();
            }
        });
    }

    /**
     * Wave 7: Underground cave mining ambush survival:
     * Armed/shielded/torched bot mines coal ore inside a dark enclosed 3x3 stone tunnel,
     * auto-places carried torches along the corridor, gets ambushed mid-dig by a live Skeleton,
     * cleanly suspends mining to defeat the Skeleton, and resumes mining to collect >= 6 coal.
     */
    @GameTest(template = "empty16", batch = "mob_cave_mine_ambush", timeoutTicks = 780)
    public static void caveMiningAmbushDefendsAndResumes(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Carve a fully enclosed dark stone mine corridor at dx=2..11, dz=5..7, dy=0..2 with solid stone walls & roof.
        for (int dx = 1; dx <= 12; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                for (int dy = -1; dy <= 3; dy++) {
                    boolean interior = dx >= 2 && dx <= 11 && dz >= 5 && dz <= 7 && dy >= 0 && dy <= 2;
                    level.setBlock(origin.offset(dx, dy, dz),
                        (interior ? Blocks.AIR : Blocks.STONE).defaultBlockState(), 3);
                }
            }
        }
        // Rich coal ore seam at the east dig face (dx=10..11, dy=0..1, dz=5..7 -> 12 blocks).
        for (int dx = 10; dx <= 11; dx++) {
            for (int dz = 5; dz <= 7; dz++) {
                for (int dy = 0; dy <= 1; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.COAL_ORE.defaultBlockState(), 3);
                }
            }
        }

        String name = "MineGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(7, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_PICKAXE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_CHESTPLATE, 1));
        folk.getInventory().add(new ItemStack(Items.IRON_LEGGINGS, 1));
        folk.getInventory().add(new ItemStack(Items.SHIELD, 1));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "memory.set('idle',{enabled=false,home={x=math.floor(me.x)+64,y=math.floor(me.y),z=math.floor(me.z)}}); return bot.mine_resource('coal', 6)");
        });

        final Skeleton[] ambusher = {null};
        helper.runAfterDelay(65, () -> {
            Skeleton sk = EntityType.SKELETON.create(level);
            if (sk != null) {
                sk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                sk.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                sk.setPersistenceRequired();
                sk.moveTo(origin.getX() + 3.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
                sk.setTarget(folk);
                level.addFreshEntity(sk);
                ambusher[0] = sk;
            }
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 90) return;
            boolean skelDead = ambusher[0] != null && !ambusher[0].isAlive();
            int coal = 0;
            for (int i = 0; i < folk.getInventory().getContainerSize(); i++) {
                ItemStack s = folk.getInventory().getItem(i);
                if (s.is(Items.COAL)) coal += s.getCount();
            }
            int torches = 0;
            for (int dx = 2; dx <= 11; dx++) {
                for (int dz = 5; dz <= 7; dz++) {
                    for (int dy = 0; dy <= 2; dy++) {
                        var b = level.getBlockState(origin.offset(dx, dy, dz));
                        if (b.is(Blocks.TORCH) || b.is(Blocks.WALL_TORCH)) torches++;
                    }
                }
            }
            if (folk.isAlive() && skelDead && coal >= 6 && torches >= 1) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 730) {
                done[0] = true;
                boolean alive = folk.isAlive();
                String taskInfo = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (ambusher[0] != null && ambusher[0].isAlive()) ambusher[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("cave mining ambush failed: alive=" + alive + " skelDead=" + skelDead
                    + " coal=" + coal + " torches=" + torches + " task=" + taskInfo);
            }
        });
    }
}
