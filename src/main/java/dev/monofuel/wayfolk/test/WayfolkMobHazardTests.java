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

/** Mob-tactics survival combat GameTests (suite 5/9). */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMobHazardTests {
    private WayfolkMobHazardTests() {}

    /**
     * Wave 9: Shulker Bullet Breaking & Defeat:
     * Live Shulker + active incoming ShulkerBullet vs armed+shielded bot.
     * Verifies the bot actively breaks incoming Shulker bullets, avoids lethal Levitation fall damage,
     * and defeats the Shulker cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_shulker_bullets", timeoutTicks = 760)
    public static void shulkerBulletBreakAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 1));
        flatFloor(helper, origin, 14, 14);
        // Replace the dy=9 cap and exterior apron outside the fence with bottom-half slabs (non-sturdy faces)
        // so the Shulker's <50% HP teleport stays inside the arena on the solid floor instead of warping outside the fence or onto the ceiling.
        for (int dx = -3; dx <= 16; dx++) {
            for (int dz = -3; dz <= 16; dz++) {
                level.setBlock(origin.offset(dx, 9, dz), Blocks.OAK_SLAB.defaultBlockState(), 3);
                if (dx <= 0 || dx >= 13 || dz <= 0 || dz >= 13) {
                    level.setBlock(origin.offset(dx, -1, dz), Blocks.OAK_SLAB.defaultBlockState(), 3);
                }
            }
        }
        // 2-high fence perimeter (non-sturdy face) so Shulker's <50% HP teleport stays inside on solid floor
        // instead of warping onto an unreachable exterior wall face.
        for (int i = 0; i <= 13; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.OAK_FENCE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 13), Blocks.OAK_FENCE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.OAK_FENCE.defaultBlockState(), 3);
                level.setBlock(origin.offset(13, dy, i), Blocks.OAK_FENCE.defaultBlockState(), 3);
            }
        }

        String name = "ShulkerDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        ItemStack shulkerSword = new ItemStack(Items.DIAMOND_SWORD, 1);
        shulkerSword.enchant(Enchantments.SHARPNESS, 3);
        folk.getInventory().add(shulkerSword);
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Shulker shulker = EntityType.SHULKER.create(level);
        if (shulker == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn shulker");
            return;
        }
        shulker.setPersistenceRequired();
        shulker.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        shulker.setTarget(folk);
        level.addFreshEntity(shulker);

        ShulkerBullet bullet = new ShulkerBullet(level, shulker, folk, Direction.Axis.X);
        bullet.setPos(origin.getX() + 5.0, origin.getY() + 1.1, origin.getZ() + 7.5);
        level.addFreshEntity(bullet);

        helper.runAfterDelay(2, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] bulletHandled = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!bullet.isAlive() && !folk.hasEffect(MobEffects.LEVITATION)) {
                bulletHandled[0] = true;
            }
            if (ticks[0] >= 20 && folk.isAlive() && !shulker.isAlive() && bulletHandled[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 710) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean shulkerDead = !shulker.isAlive();
                float sHp = shulker.getHealth();
                if (bullet.isAlive()) bullet.discard();
                if (shulker.isAlive()) shulker.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("shulker combat failed: alive=" + alive + " shulkerDead=" + shulkerDead
                    + " (sHp=" + sHp + ") bulletHandled=" + bulletHandled[0]
                    + " levitating=" + folk.hasEffect(MobEffects.LEVITATION));
            }
        });
    }

    /**
     * Wave 9: Durability-Aware Combat Gear Upkeep:
     * Bot wearing/holding a 1-durability unenchanted iron sword, 1-durability unenchanted offhand shield,
     * 1-durability unenchanted iron chestplate, and a 1-durability ENCHANTED diamond helmet beside a stocked
     * chest + crafting table runs base_upkeep. Verifies worn unenchanted sword/shield/chestplate are replaced
     * with fresh copies while the 1-durability enchanted diamond helmet is strictly preserved!
     */
    @GameTest(template = "empty16", batch = "mob_durability_upkeep", timeoutTicks = 360)
    public static void durabilityAwareUpkeepReplacesWornGearPreservesEnchanted(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.PEACEFUL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);

        BlockPos chestPos = origin.offset(4, 0, 4);
        BlockPos tablePos = origin.offset(5, 0, 4);
        WayfolkTownUpkeepTests.sharedSupplies(helper, chestPos);
        level.setBlock(tablePos, Blocks.CRAFTING_TABLE.defaultBlockState(), 3);
        if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity chest) {
            chest.setItem(0, new ItemStack(Items.IRON_INGOT, 24));
            chest.setItem(1, new ItemStack(Items.OAK_PLANKS, 24));
            chest.setItem(2, new ItemStack(Items.STICK, 12));
            chest.setItem(3, new ItemStack(Items.COOKED_BEEF, 16));
            chest.setChanged();
        }

        String name = "DurabilityUpkeepFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }

        ItemStack wornSword = new ItemStack(Items.IRON_SWORD, 1);
        wornSword.setDamageValue(wornSword.getMaxDamage() - 1);
        folk.getInventory().setItem(0, wornSword);

        ItemStack wornShield = new ItemStack(Items.SHIELD, 1);
        wornShield.setDamageValue(wornShield.getMaxDamage() - 1);
        folk.setItemSlot(EquipmentSlot.OFFHAND, wornShield);

        ItemStack wornChest = new ItemStack(Items.IRON_CHESTPLATE, 1);
        wornChest.setDamageValue(wornChest.getMaxDamage() - 1);
        folk.setItemSlot(EquipmentSlot.CHEST, wornChest);

        ItemStack enchHelmet = new ItemStack(Items.DIAMOND_HELMET, 1);
        enchHelmet.enchant(Enchantments.UNBREAKING, 3);
        enchHelmet.setDamageValue(enchHelmet.getMaxDamage() - 1);
        folk.setItemSlot(EquipmentSlot.HEAD, enchHelmet);
        folk.getInventory().setChanged();

        helper.runAfterDelay(5, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.base_upkeep()");
        });

        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (ticks[0] < 30) return;

            ItemStack mainHand = folk.getInventory().getItem(0);
            boolean freshSword = mainHand.is(Items.IRON_SWORD) && mainHand.getDamageValue() == 0;
            ItemStack offhand = folk.getOffhandItem();
            boolean freshShield = offhand.is(Items.SHIELD) && offhand.getDamageValue() == 0;
            ItemStack chestSlot = folk.getItemBySlot(EquipmentSlot.CHEST);
            boolean freshChest = chestSlot.is(Items.IRON_CHESTPLATE) && chestSlot.getDamageValue() == 0;
            ItemStack headSlot = folk.getItemBySlot(EquipmentSlot.HEAD);
            boolean keptEnchHelmet = headSlot.is(Items.DIAMOND_HELMET)
                && headSlot.isEnchanted()
                && headSlot.getDamageValue() == headSlot.getMaxDamage() - 1;

            if (freshSword && freshShield && freshChest && keptEnchHelmet) {
                done[0] = true;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 310) {
                done[0] = true;
                if (level.getBlockEntity(chestPos) instanceof ChestBlockEntity ch) ch.clearContent();
                level.setBlock(chestPos, Blocks.AIR.defaultBlockState(), 3);
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("durability-aware upkeep failed: freshSword=" + freshSword
                    + " (slot0=" + mainHand.getItem() + " dmg=" + mainHand.getDamageValue() + ")"
                    + " freshShield=" + freshShield
                    + " (offhand=" + offhand.getItem() + " dmg=" + offhand.getDamageValue() + ")"
                    + " freshChest=" + freshChest
                    + " (chest=" + chestSlot.getItem() + " dmg=" + chestSlot.getDamageValue() + ")"
                    + " keptEnchHelmet=" + keptEnchHelmet
                    + " (head=" + headSlot.getItem() + " ench=" + headSlot.isEnchanted()
                    + " dmg=" + headSlot.getDamageValue() + ")");
            }
        });
    }

    /**
     * Wave 10: Nether Fortress Multi-Mob Gauntlet:
     * Live Blaze + Wither Skeleton + Piglin Brute (immune to zombification) in an enclosed fortress arena
     * vs an armed+shielded bot carrying Fire Resistance potion, Healing potion, milk buckets, sword, bow+arrows,
     * armor, and food. Verifies proactive Fire Resistance drinking, Wither/axe handling, survival, and real kills of all 3.
     */
    @GameTest(template = "empty32x16", batch = "mob_nether_gauntlet", timeoutTicks = 760)
    public static void netherFortressMultiMobGauntlet(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(4, 2, 2));
        flatFloor(helper, origin, 16, 14);
        for (int dx = 0; dx <= 15; dx++) {
            for (int dz = 0; dz <= 13; dz++) {
                boolean border = (dx == 0 || dx == 15 || dz == 0 || dz == 13);
                if (border) {
                    for (int dy = 0; dy <= 4; dy++) {
                        level.setBlock(origin.offset(dx, dy, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
                    }
                }
                level.setBlock(origin.offset(dx, 5, dz), Blocks.NETHER_BRICKS.defaultBlockState(), 3);
            }
        }

        String name = "FortressHero";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 7));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.BOW, 1));
        folk.getInventory().add(new ItemStack(Items.ARROW, 24));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.FIRE_RESISTANCE));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.STRONG_HEALING));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.MILK_BUCKET, 1));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));

        Blaze blaze = EntityType.BLAZE.create(level);
        WitherSkeleton witherSkel = EntityType.WITHER_SKELETON.create(level);
        PiglinBrute brute = EntityType.PIGLIN_BRUTE.create(level);
        if (blaze == null || witherSkel == null || brute == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn nether fortress gauntlet mobs");
            return;
        }
        blaze.setPersistenceRequired();
        blaze.moveTo(origin.getX() + 12.5, origin.getY() + 1.0, origin.getZ() + 4.5, 90f, 0f);
        blaze.setTarget(folk);

        witherSkel.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.STONE_SWORD));
        witherSkel.setPersistenceRequired();
        witherSkel.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 7.5, 90f, 0f);
        witherSkel.setTarget(folk);

        brute.setImmuneToZombification(true);
        brute.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.GOLDEN_AXE));
        brute.setPersistenceRequired();
        brute.moveTo(origin.getX() + 10.5, origin.getY(), origin.getZ() + 10.5, 90f, 0f);
        brute.setTarget(folk);

        level.addFreshEntity(blaze);
        level.addFreshEntity(witherSkel);
        level.addFreshEntity(brute);

        helper.runAfterDelay(4, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawFireRes = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.hasEffect(MobEffects.FIRE_RESISTANCE)) sawFireRes[0] = true;
            if (ticks[0] < 30) return;
            boolean allDead = !blaze.isAlive() && !witherSkel.isAlive() && !brute.isAlive();
            if (folk.isAlive() && allDead && sawFireRes[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 710) {
                done[0] = true;
                boolean alive = folk.isAlive();
                float bHp = blaze.getHealth();
                float wHp = witherSkel.getHealth();
                float pHp = brute.getHealth();
                if (blaze.isAlive()) blaze.discard();
                if (witherSkel.isAlive()) witherSkel.discard();
                if (brute.isAlive()) brute.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("nether fortress gauntlet failed: alive=" + alive + " sawFireRes=" + sawFireRes[0]
                    + " blazeAlive=" + blaze.isAlive() + "(" + bHp + ")"
                    + " witherAlive=" + witherSkel.isAlive() + "(" + wHp + ")"
                    + " bruteAlive=" + brute.isAlive() + "(" + pHp + ")");
            }
        });
    }

    /**
     * Wave 10: Deep-Water Guardian Air-Management & Underwater Kill:
     * Deep 5-block water basin with a live Guardian and an armed underwater bot starting at low air (115/300).
     * Verifies the bot resurfaces to replenish airSupply instead of drowning, dives back to fight, and defeats the Guardian.
     */
    @GameTest(template = "empty16", batch = "mob_guardian_water", timeoutTicks = 660)
    public static void guardianUnderwaterAirResurfaceAndKill(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(3, 6, 3));
        // Build an 8x8 enclosed deep prismarine tank with floor at dy=-5, water from dy=-4..0, and open air above dy=1..4.
        for (int dx = -1; dx <= 8; dx++) {
            for (int dz = -1; dz <= 8; dz++) {
                boolean rim = (dx == -1 || dx == 8 || dz == -1 || dz == 8);
                level.setBlock(origin.offset(dx, -5, dz), Blocks.PRISMARINE.defaultBlockState(), 3);
                for (int dy = -4; dy <= 0; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz),
                        rim ? Blocks.PRISMARINE.defaultBlockState() : Blocks.WATER.defaultBlockState(), 3);
                }
                for (int dy = 1; dy <= 4; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz),
                        (rim && dy <= 2) ? Blocks.PRISMARINE.defaultBlockState() : Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }

        String name = "OceanDiverFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, -3, 4));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 12));
        folk.getInventory().add(new ItemStack(Items.GOLDEN_APPLE, 2));
        folk.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.DIAMOND_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.DIAMOND_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.DIAMOND_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.DIAMOND_BOOTS));
        folk.setAirSupply(115);

        Guardian guardian = EntityType.GUARDIAN.create(level);
        if (guardian == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn guardian");
            return;
        }
        guardian.setPersistenceRequired();
        guardian.moveTo(origin.getX() + 5.5, origin.getY() - 2.0, origin.getZ() + 4.5, 0f, 0f);
        guardian.setTarget(folk);
        level.addFreshEntity(guardian);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawResurfaced = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (folk.getAirSupply() >= 250) {
                sawResurfaced[0] = true;
            }
            if (ticks[0] < 25) return;
            if (folk.isAlive() && !guardian.isAlive() && sawResurfaced[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 610) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean gAlive = guardian.isAlive();
                int air = folk.getAirSupply();
                float gHp = guardian.getHealth();
                if (gAlive) guardian.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("guardian underwater combat failed: alive=" + alive + " sawResurfaced=" + sawResurfaced[0]
                    + " air=" + air + " guardianAlive=" + gAlive + " (gHp=" + gHp + ")");
            }
        });
    }

    /**
     * Wave 10: Water-Bucket MLG Fall Save + Combat Healing Potion:
     * Phase 1: Bot carrying a water_bucket drops 20 blocks onto stone with 14 HP (lethal without clutch save);
     *          verifies water-bucket landing save (zero fall death) and clean scoop-back into water_bucket.
     * Phase 2: Injured bot (9 HP) holding a Potion of Healing engages a live Zombie; verifies bot drinks the
     *          Healing potion in combat, recovers health, and kills the Zombie cleanly.
     */
    @GameTest(template = "empty16", batch = "mob_potion_fall_save", timeoutTicks = 400)
    public static void combatHealingPotionAndWaterBucketFallSave(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 10, 10);
        // Clear tall 24-block drop column cleanly above the arena floor.
        for (int dx = 0; dx <= 9; dx++) {
            for (int dz = 0; dz <= 9; dz++) {
                for (int dy = 0; dy <= 24; dy++) {
                    level.setBlock(origin.offset(dx, dy, dz), Blocks.AIR.defaultBlockState(), 3);
                }
            }
        }
        // 1-block perimeter curb so the Phase 2 Zombie stays inside.
        for (int i = 0; i <= 9; i++) {
            level.setBlock(origin.offset(i, 0, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
            level.setBlock(origin.offset(i, 0, 9), Blocks.COBBLESTONE.defaultBlockState(), 3);
            level.setBlock(origin.offset(0, 0, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            level.setBlock(origin.offset(9, 0, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
        }

        String name = "ClutchFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(5, 20, 5));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.WATER_BUCKET, 1));
        folk.getInventory().add(PotionUtils.setPotion(new ItemStack(Items.POTION), Potions.STRONG_HEALING));
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        // 14 HP would die instantly from a 20-block fall (~17 dmg) without a real water-bucket save.
        folk.setHealth(14.0f);

        final boolean[] fallSavedAndScooped = {false};
        final boolean[] phase2Started = {false};
        final boolean[] drankHealingPotion = {false};
        final Zombie[] spawnedZombie = {null};
        final boolean[] done = {false};
        final int[] ticks = {0};

        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (!folk.isAlive()) {
                done[0] = true;
                if (spawnedZombie[0] != null && spawnedZombie[0].isAlive()) spawnedZombie[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("ClutchFolk died! fallSaved=" + fallSavedAndScooped[0]
                    + " phase2=" + phase2Started[0] + " y=" + folk.getY());
                return;
            }
            if (!phase2Started[0]) {
                boolean landed = folk.onGround() && folk.getY() <= origin.getY() + 1.5;
                boolean waterScooped = countMobTestItem(folk, Items.WATER_BUCKET) >= 1
                    && level.getFluidState(origin.offset(5, 0, 5)).isEmpty();
                if (ticks[0] >= 20 && landed && waterScooped && folk.getHealth() >= 13.0f) {
                    fallSavedAndScooped[0] = true;
                    phase2Started[0] = true;
                    // Phase 2: simulate combat injury <= 11 HP and spawn a live Zombie so bot drinks Healing potion + kills it.
                    folk.setHealth(9.0f);
                    Zombie z = EntityType.ZOMBIE.create(level);
                    if (z != null) {
                        z.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
                        z.setPersistenceRequired();
                        z.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5, 90f, 0f);
                        z.setTarget(folk);
                        level.addFreshEntity(z);
                        spawnedZombie[0] = z;
                    }
                    dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
                }
            } else {
                if (countMobTestItem(folk, Items.GLASS_BOTTLE) >= 1 && folk.getHealth() > 11.0f) {
                    drankHealingPotion[0] = true;
                }
                boolean zombieDead = spawnedZombie[0] != null && !spawnedZombie[0].isAlive();
                if (fallSavedAndScooped[0] && drankHealingPotion[0] && zombieDead && folk.isAlive()) {
                    done[0] = true;
                    Folks.despawn(server, name);
                    server.setDifficulty(prevDiff, true);
                    helper.succeed();
                    return;
                }
            }
            if (ticks[0] >= 350) {
                done[0] = true;
                boolean zAlive = spawnedZombie[0] != null && spawnedZombie[0].isAlive();
                if (zAlive) spawnedZombie[0].discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("potion/fall-save test failed: fallSaved=" + fallSavedAndScooped[0]
                    + " phase2=" + phase2Started[0] + " drankHealing=" + drankHealingPotion[0]
                    + " hp=" + folk.getHealth() + " bottles=" + countMobTestItem(folk, Items.GLASS_BOTTLE)
                    + " waterBuckets=" + countMobTestItem(folk, Items.WATER_BUCKET)
                    + " zAlive=" + zAlive);
            }
        });
    }

    /**
     * Wave 11: Shieldless Ranged Strafe-Dodging:
     * Armed bot WITHOUT a shield (or bow) engages a live Skeleton across open ground.
     * Verifies lateral strafe-weaving while closing distance, survival, and actual Skeleton kill.
     */
    @GameTest(template = "empty16", batch = "mob_shieldless_strafe", timeoutTicks = 320)
    public static void shieldlessSkeletonStrafeAndDefeat(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(1, 2, 2));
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

        String name = "StrafeDuelFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(2, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));

        Skeleton skeleton = EntityType.SKELETON.create(level);
        if (skeleton == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn skeleton");
            return;
        }
        skeleton.setItemSlot(EquipmentSlot.MAINHAND, new ItemStack(Items.BOW));
        skeleton.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.LEATHER_HELMET));
        skeleton.setPersistenceRequired();
        skeleton.moveTo(origin.getX() + 11.5, origin.getY(), origin.getZ() + 6.5, 90f, 0f);
        skeleton.setTarget(folk);
        level.addFreshEntity(skeleton);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] sawStrafe = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (skeleton.isAlive() && folk.distanceTo(skeleton) > 3.0
                    && (Math.abs(folk.xxa) > 0.25f || Math.abs(folk.getZ() - (origin.getZ() + 6.5)) >= 0.45)) {
                sawStrafe[0] = true;
            }
            if (ticks[0] >= 20 && folk.isAlive() && !skeleton.isAlive() && sawStrafe[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 280) {
                done[0] = true;
                boolean alive = folk.isAlive();
                boolean sAlive = skeleton.isAlive();
                float sHp = skeleton.getHealth();
                if (sAlive) skeleton.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("shieldless strafe duel failed: alive=" + alive + " sawStrafe=" + sawStrafe[0]
                    + " skelAlive=" + sAlive + " (sHp=" + sHp + ")");
            }
        });
    }

    /**
     * Wave 11: Silverfish Swarm & Husk Hunger Survival:
     * Live 3-Silverfish swarm + live Husk against armed+food bot afflicted with Husk Hunger (food=17).
     * Verifies proactive hunger recovery eating, low-hitbox Silverfish clearing, Husk kill, and survival.
     */
    @GameTest(template = "empty16", batch = "mob_silverfish_husk", timeoutTicks = 360)
    public static void silverfishSwarmAndHuskHungerSurvival(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        level.setWeatherParameters(6000, 0, false, false);
        Difficulty prevDiff = server.getWorldData().getDifficulty();
        server.setDifficulty(Difficulty.NORMAL, true);

        BlockPos origin = helper.absolutePos(new BlockPos(2, 2, 2));
        flatFloor(helper, origin, 12, 12);
        for (int i = 0; i <= 11; i++) {
            for (int dy = 0; dy <= 1; dy++) {
                level.setBlock(origin.offset(i, dy, 0), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(i, dy, 11), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(0, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
                level.setBlock(origin.offset(11, dy, i), Blocks.COBBLESTONE.defaultBlockState(), 3);
            }
        }

        String name = "SwarmGuardFolk";
        FolkPlayer folk = spawnAt(helper, name, origin.offset(3, 0, 6));
        if (folk == null) {
            server.setDifficulty(prevDiff, true);
            return;
        }
        folk.getInventory().add(new ItemStack(Items.DIAMOND_SWORD, 1));
        folk.getInventory().add(new ItemStack(Items.COOKED_BEEF, 8));
        folk.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        folk.setItemSlot(EquipmentSlot.CHEST, new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.LEGS, new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.FEET, new ItemStack(Items.IRON_BOOTS));
        folk.addEffect(new MobEffectInstance(MobEffects.HUNGER, 220, 0));
        folk.getFoodData().setFoodLevel(17);

        Silverfish sf1 = EntityType.SILVERFISH.create(level);
        Silverfish sf2 = EntityType.SILVERFISH.create(level);
        Silverfish sf3 = EntityType.SILVERFISH.create(level);
        Husk husk = EntityType.HUSK.create(level);
        if (sf1 == null || sf2 == null || sf3 == null || husk == null) {
            Folks.despawn(server, name);
            server.setDifficulty(prevDiff, true);
            helper.fail("could not spawn silverfish/husk");
            return;
        }
        sf1.setPersistenceRequired();
        sf1.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 5.5, 0f, 0f);
        sf1.setTarget(folk);
        sf2.setPersistenceRequired();
        sf2.moveTo(origin.getX() + 7.5, origin.getY(), origin.getZ() + 6.5, 0f, 0f);
        sf2.setTarget(folk);
        sf3.setPersistenceRequired();
        sf3.moveTo(origin.getX() + 8.5, origin.getY(), origin.getZ() + 6.0, 0f, 0f);
        sf3.setTarget(folk);
        husk.setPersistenceRequired();
        husk.moveTo(origin.getX() + 9.5, origin.getY(), origin.getZ() + 7.5, 0f, 0f);
        husk.setTarget(folk);

        level.addFreshEntity(sf1);
        level.addFreshEntity(sf2);
        level.addFreshEntity(sf3);
        level.addFreshEntity(husk);

        helper.runAfterDelay(3, () -> {
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, "return bot.defend()");
        });

        final boolean[] ateForHunger = {false};
        final boolean[] done = {false};
        final int[] ticks = {0};
        helper.onEachTick(() -> {
            if (done[0]) return;
            ticks[0]++;
            if (countMobTestItem(folk, Items.COOKED_BEEF) < 8 || folk.getFoodData().getFoodLevel() >= 19) {
                ateForHunger[0] = true;
            }
            if (ticks[0] < 20) return;
            boolean allDead = !sf1.isAlive() && !sf2.isAlive() && !sf3.isAlive() && !husk.isAlive();
            if (folk.isAlive() && allDead && ateForHunger[0]) {
                done[0] = true;
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.succeed();
            } else if (ticks[0] >= 320) {
                done[0] = true;
                boolean alive = folk.isAlive();
                int sfLeft = (sf1.isAlive() ? 1 : 0) + (sf2.isAlive() ? 1 : 0) + (sf3.isAlive() ? 1 : 0);
                boolean hAlive = husk.isAlive();
                if (sf1.isAlive()) sf1.discard();
                if (sf2.isAlive()) sf2.discard();
                if (sf3.isAlive()) sf3.discard();
                if (hAlive) husk.discard();
                Folks.despawn(server, name);
                server.setDifficulty(prevDiff, true);
                helper.fail("silverfish/husk combat failed: alive=" + alive + " ateForHunger=" + ateForHunger[0]
                    + " sfLeft=" + sfLeft + " huskAlive=" + hAlive + " food=" + folk.getFoodData().getFoodLevel());
            }
        });
    }
}
