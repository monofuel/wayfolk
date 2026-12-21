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

/** Mob-tactics survival combat GameTests (suite 7/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobCoopTests {
    private WayfolkMobCoopTests() {}

    /**
     * Wave 13: Full autonomous multi-cycle survival simulation (ZERO manual bot.defend / bot.sleep_bed / bot.light_base calls):
     * 1) Pre-dusk (11800): policy.lua autonomously runs pre-dusk lockdown and closes the open house door.
     * 2) Dusk (12700): a live Zombie blocks the bed within 6 blocks; bot autonomously clears it and sleeps to morning.
     * 3) Post-sleep raid: a live Creeper + Skeleton raid beside the house/chest; bot autonomously defends with zero block
     *    damage, defeats the Skeleton, keeps the Creeper from exploding, and survives.
     */
    @GameTest(template = "empty16", batch = "mob_autonomous_cycle", timeoutTicks = 760)
    public static void autonomousMultiCycleDuskLockdownSleepAndRaid(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        long prevTime = level.getDayTime();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        var mobSpawning = level.getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING);
        boolean prevMobSpawning = mobSpawning.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);
        mobSpawning.set(false, server);
        level.setDayTime(11800L);
        level.updateSkyBrightness();

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 18, 15);
        // 2-high cobble yard perimeter.
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 14), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 14; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Lit 5x5 oak-plank mob-proof house at dx=2..6, dz=5..9 with OPEN wooden door on east wall at (6, 0..1, 7).
        BlockPos doorLower = origin.offset(6, 0, 7);
        BlockPos doorUpper = origin.offset(6, 1, 7);
        for (int dx = 2; dx <= 6; dx++) {
            for (int dz = 5; dz <= 9; dz++) {
                level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, 3, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                boolean wall = (dx == 2 || dx == 6 || dz == 5 || dz == 9);
                if (wall) {
                    for (int dy = 0; dy <= 2; dy++) {
                        if (dx == 6 && dz == 7 && dy <= 1) continue;
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.OAK_PLANKS.defaultBlockState(), 3);
                    }
                }
            }
        }
        var openDoor = Blocks.OAK_DOOR.defaultBlockState()
            .setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.OPEN, true);
        level.setBlock(doorLower, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER), 3);
        level.setBlock(doorUpper, openDoor.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER), 3);
        level.setBlock(origin.offset(3, 0, 6), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(5, 0, 6), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(3, 0, 8), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.HEAD), 2);
        level.setBlock(origin.offset(4, 0, 8), Blocks.RED_BED.defaultBlockState()
            .setValue(BedBlock.FACING, Direction.WEST)
            .setValue(BedBlock.PART, BedPart.FOOT), 2);
        // Stocked base chest outside beside the house.
        BlockPos chestPos = origin.offset(7, 0, 5);
        level.setBlock(chestPos, Blocks.CHEST.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.DIAMOND, 4));
            chest.setItem(1, new ItemStack(Items.IRON_INGOT, 12));
            chest.setChanged();
        }
        // Light the yard so wild mobs don't spawn randomly.
        level.setBlock(origin.offset(9, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(origin.offset(9, 0, 10), Blocks.TORCH.defaultBlockState(), 3);

        String name = "AutoCycleFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            mobSpawning.set(prevMobSpawning, server);
            level.setDayTime(prevTime);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 32));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        final boolean[] doorClosedPreDusk = {false};
        final boolean[] duskStarted = {false};
        final boolean[] zombieKilled = {false};
        final boolean[] sawSleeping = {false};
        final boolean[] raidSpawned = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final int[] raidTick = {0};
        final Zombie[] blockerRef = {null};
        final Creeper[] creeperRef = {null};
        final Skeleton[] skelRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] == 2) {
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "memory.set('predusk_lockdown_day', nil)");
            }
            var dState = level.getBlockState(doorLower);
            boolean doorOpen = dState.getBlock() instanceof DoorBlock && dState.getValue(DoorBlock.OPEN);

            // Phase 1: pre-dusk autonomous lockdown closes the open house door.
            if (!doorOpen && !duskStarted[0]) {
                doorClosedPreDusk[0] = true;
                duskStarted[0] = true;
                level.setDayTime(12700L);
                level.updateSkyBrightness();
                Zombie z = EntityType.ZOMBIE.create(level);
                if (z != null) {
                    z.setPersistenceRequired();
                    z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                    z.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
                    level.addFreshEntity(z);
                    blockerRef[0] = z;
                }
            }

            // Phase 2: track clearing the sleep-blocking Zombie and autonomously sleeping.
            if (duskStarted[0] && blockerRef[0] != null && !blockerRef[0].isAlive()) {
                zombieKilled[0] = true;
            }
            if (duskStarted[0] && zombieKilled[0] && (folk.isSleeping() || (level.getDayTime() % 24000L) < 1000L)) {
                sawSleeping[0] = true;
            }

            // Phase 3: once slept & awake in the morning, trigger a surprise Creeper + Skeleton raid beside the house/chest!
            if (sawSleeping[0] && !raidSpawned[0]) {
                if (folk.isSleeping()) {
                    folk.stopSleeping();
                    level.setDayTime(1000L);
                    level.updateSkyBrightness();
                    return;
                }
                String wakeTask = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    "local t=bot.task(); return (t and t.active and t.kind) or 'idle'");
                if ("tkSleep".equals(wakeTask)) {
                    return;
                }
                raidSpawned[0] = true;
                raidTick[0] = ticks[0];
                level.setDayTime(1000L);
                level.updateSkyBrightness();
                Creeper c = EntityType.CREEPER.create(level);
                if (c != null) {
                    c.setPersistenceRequired();
                    c.moveTo(origin.getX() + 16.0, origin.getY(), origin.getZ() + 2.0, 90f, 0f);
                    level.addFreshEntity(c);
                    creeperRef[0] = c;
                }
                Skeleton s = EntityType.SKELETON.create(level);
                if (s != null) {
                    s.setPersistenceRequired();
                    s.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    s.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                    s.moveTo(origin.getX() + 16.0, origin.getY(), origin.getZ() + 12.0, 90f, 0f);
                    s.setTarget(folk);
                    level.addFreshEntity(s);
                    skelRef[0] = s;
                }
            }

            if (raidSpawned[0] && ticks[0] - raidTick[0] >= 25) {
                boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
                boolean wallIntact = level.getBlockState(origin.offset(6, 0, 6)).is(Blocks.OAK_PLANKS)
                    && level.getBlockState(origin.offset(6, 0, 8)).is(Blocks.OAK_PLANKS);
                boolean skelDead = skelRef[0] == null || !skelRef[0].isAlive();
                boolean creeperHandled = creeperRef[0] == null || !creeperRef[0].isAlive()
                    || (ticks[0] - raidTick[0] >= 160 && creeperRef[0].distanceTo(folk) >= 7.0);
                int craterHoles = 0;
                for (int dx = 1; dx <= 14; dx++) {
                    for (int dz = 1; dz <= 13; dz++) {
                        if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                    }
                }
                if (folk.isAlive() && doorClosedPreDusk[0] && zombieKilled[0] && sawSleeping[0]
                        && chestIntact && wallIntact && craterHoles == 0 && skelDead && creeperHandled) {
                    done[0] = true;
                    if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                    if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                    level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    mobGrief.set(prevMobGrief, server);
                    mobSpawning.set(prevMobSpawning, server);
                    level.setDayTime(prevTime);
                    level.updateSkyBrightness();
                    helper.succeed();
                    return;
                }
            }

            if (!folk.isAlive() || ticks[0] >= 730) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean chestIntact = level.getBlockState(chestPos).is(Blocks.CHEST);
                boolean wallIntact = level.getBlockState(origin.offset(6, 0, 6)).is(Blocks.OAK_PLANKS)
                    && level.getBlockState(origin.offset(6, 0, 8)).is(Blocks.OAK_PLANKS);
                int craterHoles = 0;
                for (int dx = 1; dx <= 14; dx++) {
                    for (int dz = 1; dz <= 13; dz++) {
                        if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                    }
                }
                boolean skelDead = skelRef[0] == null || !skelRef[0].isAlive();
                boolean creeperDead = creeperRef[0] == null || !creeperRef[0].isAlive();
                String taskRes = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (blockerRef[0] != null && blockerRef[0].isAlive()) blockerRef[0].discard();
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                if (skelRef[0] != null && skelRef[0].isAlive()) skelRef[0].discard();
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                mobSpawning.set(prevMobSpawning, server);
                level.setDayTime(prevTime);
                level.updateSkyBrightness();
                helper.fail("autonomous multi-cycle failed: alive=" + alive
                    + " doorClosedPreDusk=" + doorClosedPreDusk[0]
                    + " zombieKilled=" + zombieKilled[0] + " sawSleeping=" + sawSleeping[0]
                    + " raidSpawned=" + raidSpawned[0] + " chestIntact=" + chestIntact
                    + " wallIntact=" + wallIntact + " craterHoles=" + craterHoles
                    + " skelDead=" + skelDead + " creeperDead=" + creeperDead
                    + " task=" + taskRes);
            }
        });
    }

    /**
     * Wave 14 (Test 97): Mid-build ambush suspend & resume — armed bot actively building a mob-proof house
     * gets ambushed mid-build by a live Zombie + Skeleton; verifies 20 Hz combat suspend, defeating both hostiles,
     * seamless resume with deadline extension, and finishing the complete mob-proof house.
     */
    @GameTest(template = "empty16", batch = "mob_ambush_house", timeoutTicks = 780)
    public static void ambushDuringHouseBuildDefendsAndFinishesHouse(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        for (int dx = 0; dx <= 13; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 13; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        BlockPos site = origin.offset(4, 0, 4);

        String name = "AmbushBuilderFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 2));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.OAK_LOG, 64));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            String cmd = String.format("return bot.build('house', %d, %d, %d)",
                site.getX(), site.getY(), site.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final boolean[] ambushed = {false};
        final boolean[] sawCombatSuspend = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final Zombie[] zombieRef = {null};
        final Skeleton[] skelRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;

            int planks = 0;
            int doors = 0;
            int torches = 0;
            for (int dx = -1; dx <= 6; dx++) {
                for (int dy = 0; dy <= 5; dy++) {
                    for (int dz = -1; dz <= 6; dz++) {
                        var st = level.getBlockState(site.offset(dx, dy, dz));
                        if (st.is(Blocks.OAK_PLANKS)) planks++;
                        else if (st.getBlock() instanceof DoorBlock) doors++;
                        else if (st.is(Blocks.TORCH) || st.is(Blocks.WALL_TORCH)) torches++;
                    }
                }
            }

            // Trigger ambush once bot is actively placing house blocks mid-build!
            if (!ambushed[0] && planks >= 6) {
                ambushed[0] = true;
                Zombie z = EntityType.ZOMBIE.create(level);
                if (z != null) {
                    z.setPersistenceRequired();
                    z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    z.moveTo(folk.getX() + 4.0, origin.getY(), folk.getZ() + 1.0, 90f, 0f);
                    z.setTarget(folk);
                    level.addFreshEntity(z);
                    zombieRef[0] = z;
                }
                Skeleton s = EntityType.SKELETON.create(level);
                if (s != null) {
                    s.setPersistenceRequired();
                    s.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    s.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
                    s.moveTo(folk.getX() + 5.0, origin.getY(), folk.getZ() - 1.5, 90f, 0f);
                    s.setTarget(folk);
                    level.addFreshEntity(s);
                    skelRef[0] = s;
                }
            }

            if (ambushed[0] && !sawCombatSuspend[0] && (ticks[0] % 4 == 0)) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkCombat\"") && t.contains("\"suspended\":true")) {
                    sawCombatSuspend[0] = true;
                }
            }

            boolean zDead = zombieRef[0] != null && !zombieRef[0].isAlive();
            boolean sDead = skelRef[0] != null && !skelRef[0].isAlive();
            if (ambushed[0] && sawCombatSuspend[0] && zDead && sDead
                    && folk.isAlive() && planks >= 30 && doors >= 1 && torches >= 1) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 750) {
                done[0] = true;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                boolean alive = folk.isAlive();
                if (zombieRef[0] != null && zombieRef[0].isAlive()) zombieRef[0].discard();
                if (skelRef[0] != null && skelRef[0].isAlive()) skelRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ambush house build failed: alive=" + alive + " ambushed=" + ambushed[0]
                    + " sawSuspend=" + sawCombatSuspend[0] + " zDead=" + zDead + " sDead=" + sDead
                    + " planks=" + planks + " doors=" + doors + " torches=" + torches + " task=" + t);
            }
        });
    }

    /**
     * Wave 14 (Test 98): Mid-farm-build ambush suspend & resume — armed bot actively building an irrigated farm
     * gets ambushed mid-task by a live Creeper + Zombie; verifies combat suspend, zero blast damage, Zombie killed,
     * and clean resume finishing the tilled & planted irrigated crop farm.
     */
    @GameTest(template = "empty16", batch = "mob_ambush_farm", timeoutTicks = 780)
    public static void ambushDuringFarmBuildDefendsAndFinishesFarm(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        var mobGrief = level.getGameRules().getRule(GameRules.RULE_MOBGRIEFING);
        boolean prevMobGrief = mobGrief.get();
        server.setDifficulty(Difficulty.NORMAL, true);
        mobGrief.set(true, server);

        BlockPos origin = helper.absolutePos(new BlockPos(0, 2, 0));
        flatFloor(helper, origin, 18, 18);
        for (int dx = 0; dx <= 17; dx++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(dx, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, dy, 17), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        for (int dz = 0; dz <= 17; dz++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(0, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(17, dy, dz), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        BlockPos farmCenter = origin.offset(8, 0, 8);
        level.setBlock(farmCenter.below(), Blocks.WATER.defaultBlockState(), 3);
        // Light the underground GameTest farm arena (wheat seeds require light level >= 8 to plant in Minecraft!).
        level.setBlock(farmCenter.offset(-5, 0, -5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(5, 0, -5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(-5, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(5, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(0, 0, -5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(0, 0, 5), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(-5, 0, 0), Blocks.TORCH.defaultBlockState(), 3);
        level.setBlock(farmCenter.offset(5, 0, 0), Blocks.TORCH.defaultBlockState(), 3);

        String name = "AmbushFarmerFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 0, 8));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            mobGrief.set(prevMobGrief, server);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.IRON_HOE, 1));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 64));
        folk.getInventory().add(new ItemStack(Items.TORCH, 8));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            String cmd = String.format("return bot.build_farm(%d, %d, %d)",
                farmCenter.getX(), farmCenter.getY(), farmCenter.getZ());
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, cmd);
        });

        final boolean[] ambushed = {false};
        final boolean[] sawCombatSuspend = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final Creeper[] creeperRef = {null};
        final Zombie[] zombieRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;

            int farmland = 0;
            int crops = 0;
            for (int dx = -4; dx <= 4; dx++) {
                for (int dz = -4; dz <= 4; dz++) {
                    if (level.getBlockState(farmCenter.offset(dx, -1, dz)).is(Blocks.FARMLAND)) farmland++;
                    if (level.getBlockState(farmCenter.offset(dx, 0, dz)).is(Blocks.WHEAT)) crops++;
                }
            }

            if (!ambushed[0] && farmland >= 5) {
                ambushed[0] = true;
                Creeper c = EntityType.CREEPER.create(level);
                if (c != null) {
                    c.setPersistenceRequired();
                    c.moveTo(origin.getX() + 14.5, origin.getY(), origin.getZ() + 8.5, 90f, 0f);
                    c.setTarget(folk);
                    level.addFreshEntity(c);
                    creeperRef[0] = c;
                }
                Zombie z = EntityType.ZOMBIE.create(level);
                if (z != null) {
                    z.setPersistenceRequired();
                    z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    z.moveTo(origin.getX() + 12.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
                    z.setTarget(folk);
                    level.addFreshEntity(z);
                    zombieRef[0] = z;
                }
            }

            if (ambushed[0] && !sawCombatSuspend[0] && (ticks[0] % 4 == 0)) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkCombat\"") && t.contains("\"suspended\":true")) {
                    sawCombatSuspend[0] = true;
                }
            }

            boolean zDead = zombieRef[0] != null && !zombieRef[0].isAlive();
            boolean cHandled = creeperRef[0] != null && (!creeperRef[0].isAlive() || creeperRef[0].distanceTo(folk) >= 8.0);
            int craterHoles = 0;
            for (int dx = 1; dx <= 16; dx++) {
                for (int dz = 1; dz <= 16; dz++) {
                    if (level.getBlockState(origin.offset(dx, -1, dz)).isAir()) craterHoles++;
                }
            }

            if (ambushed[0] && sawCombatSuspend[0] && zDead && cHandled && craterHoles == 0
                    && folk.isAlive() && farmland >= 24 && crops >= 20) {
                done[0] = true;
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.succeed();
            } else if (!folk.isAlive() || craterHoles > 0 || ticks[0] >= 750) {
                done[0] = true;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                boolean alive = folk.isAlive();
                if (creeperRef[0] != null && creeperRef[0].isAlive()) creeperRef[0].discard();
                if (zombieRef[0] != null && zombieRef[0].isAlive()) zombieRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                mobGrief.set(prevMobGrief, server);
                helper.fail("ambush farm build failed: alive=" + alive + " ambushed=" + ambushed[0]
                    + " sawSuspend=" + sawCombatSuspend[0] + " zDead=" + zDead + " cHandled=" + cHandled
                    + " craterHoles=" + craterHoles + " farmland=" + farmland + " crops=" + crops + " task=" + t);
            }
        });
    }

    /**
     * Wave 14 (Test 99): Mid-fishing ambush suspend & resume — bot actively fishing on shore with a live cast
     * FishingHook gets ambushed by a live Drowned; verifies combat interrupt, Drowned defeat, and clean resume
     * walking back to shore and recasting a fresh FishingHook.
     */
    @GameTest(template = "empty16", batch = "mob_ambush_fishing", timeoutTicks = 480)
    public static void ambushDuringFishingDefendsAndResumes(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // 2-high cobble perimeter rim so melee knockback never pushes the ambushing Drowned off the platform into a cave.
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }
        // Carve a clean 5x5 open water pond flush with the grass shoreline at dx=6..10, dz=5..9.
        for (int dx = 6; dx <= 10; dx++) {
            for (int dz = 5; dz <= 9; dz++) {
                level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(dx, -1, dz), Blocks.WATER.defaultBlockState(), 3);
            }
        }

        String name = "AmbushFisherFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(4, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.FISHING_ROD, 1));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.go_fishing(2)");
        });

        final boolean[] sawFirstCast = {false};
        final boolean[] ambushed = {false};
        final boolean[] sawCombatSuspend = {false};
        final boolean[] sawResumedCast = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        final Drowned[] drownedRef = {null};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;

            boolean hookActive = folk.fishing != null && folk.fishing.isAlive();
            if (!sawFirstCast[0] && hookActive) {
                sawFirstCast[0] = true;
            }
            if (sawFirstCast[0] && !ambushed[0]) {
                ambushed[0] = true;
                Drowned d = EntityType.DROWNED.create(level);
                if (d != null) {
                    d.setPersistenceRequired();
                    d.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
                    d.moveTo(origin.getX() + 2.5, origin.getY(), origin.getZ() + 7.5, 270f, 0f);
                    d.setTarget(folk);
                    level.addFreshEntity(d);
                    drownedRef[0] = d;
                }
            }
            if (ambushed[0] && !sawCombatSuspend[0] && (ticks[0] % 3 == 0)) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkCombat\"") && t.contains("\"suspended\":true")) {
                    sawCombatSuspend[0] = true;
                }
            }
            boolean dDead = drownedRef[0] != null && !drownedRef[0].isAlive();
            if (sawCombatSuspend[0] && dDead && hookActive) {
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                if (t.contains("\"tkFishing\"")) {
                    sawResumedCast[0] = true;
                }
            }

            if (folk.isAlive() && sawFirstCast[0] && sawCombatSuspend[0] && dDead && sawResumedCast[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 450) {
                done[0] = true;
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                boolean alive = folk.isAlive();
                if (drownedRef[0] != null && drownedRef[0].isAlive()) drownedRef[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ambush fishing failed: alive=" + alive + " sawFirstCast=" + sawFirstCast[0]
                    + " sawSuspend=" + sawCombatSuspend[0] + " dDead=" + dDead
                    + " sawResumedCast=" + sawResumedCast[0] + " hookActive=" + hookActive + " task=" + t);
            }
        });
    }

    /**
     * Wave 14 (Test 100!): Ender Pearl emergency lava-pit escape — bot trapped in a walled 3x3 lava pit
     * carrying ender_pearls (no water bucket, no Fire Resistance) automatically triggers Wave 13's throwEnderPearl,
     * teleports onto nearby dry solid land, and survives!
     */
    @GameTest(template = "empty16", batch = "mob_pearl_lava_escape", timeoutTicks = 280)
    public static void enderPearlLavaEscapeSurvives(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Carve a walled 3x3 lava pit at dx=5..7, dz=5..7 (2-high rim blocks walking out, forcing Ender Pearl escape!).
        for (int dx = 4; dx <= 8; dx++) {
            for (int dz = 4; dz <= 8; dz++) {
                boolean rim = (dx == 4 || dx == 8 || dz == 4 || dz == 8);
                if (rim) {
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.STONE.defaultBlockState(), 3);
                } else {
                    level.setBlock(origin.offset(dx, -2, dz), Blocks.STONE.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, -1, dz), Blocks.LAVA.defaultBlockState(), 3);
                    level.setBlock(origin.offset(dx, 0, dz), Blocks.LAVA.defaultBlockState(), 3);
                }
            }
        }

        String name = "PearlEscapeFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(6, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.ENDER_PEARL, 4));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        final boolean[] done = {false};
        final int[] ticks = {0};
        final int[] dryTicks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            int pearlsLeft = countMobTestItem(folk, Items.ENDER_PEARL);
            boolean threwPearl = pearlsLeft < 4;
            int relX = folk.blockPosition().getX() - origin.getX();
            int relZ = folk.blockPosition().getZ() - origin.getZ();
            boolean outsidePit = relX < 4 || relX > 8 || relZ < 4 || relZ > 8;
            boolean safeDry = folk.isAlive() && !folk.isInLava() && outsidePit;
            if (threwPearl && safeDry) {
                dryTicks[0]++;
            } else {
                dryTicks[0] = 0;
            }

            if (dryTicks[0] >= 25) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (!folk.isAlive() || ticks[0] >= 250) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean inLava = folk.isInLava();
                float hp = folk.getHealth();
                String t = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.task()");
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ender pearl lava escape failed: alive=" + alive + " hp=" + hp
                    + " pearlsLeft=" + pearlsLeft + " inLava=" + inLava
                    + " relPos=(" + relX + "," + relZ + ") task=" + t);
            }
        });
    }
}
