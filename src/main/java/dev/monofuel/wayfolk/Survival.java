package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.Comparator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.AreaEffectCloud;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.Mob;
import net.minecraft.world.entity.NeutralMob;
import net.minecraft.world.entity.TamableAnimal;
import net.minecraft.world.entity.animal.IronGolem;
import net.minecraft.world.entity.animal.horse.AbstractHorse;
import net.minecraft.world.entity.boss.enderdragon.EndCrystal;
import net.minecraft.world.entity.boss.enderdragon.EnderDragon;
import net.minecraft.world.entity.boss.wither.WitherBoss;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.CaveSpider;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.ElderGuardian;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.entity.monster.Ghast;
import net.minecraft.world.entity.monster.Guardian;
import net.minecraft.world.entity.monster.Phantom;
import net.minecraft.world.entity.monster.Pillager;
import net.minecraft.world.entity.monster.Shulker;
import net.minecraft.world.entity.monster.Skeleton;
import net.minecraft.world.entity.monster.Spider;
import net.minecraft.world.entity.monster.Stray;
import net.minecraft.world.entity.monster.Vex;
import net.minecraft.world.entity.monster.Vindicator;
import net.minecraft.world.entity.monster.Witch;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.entity.monster.piglin.PiglinBrute;
import net.minecraft.world.entity.monster.warden.Warden;
import net.minecraft.world.entity.npc.AbstractVillager;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.entity.projectile.LargeFireball;
import net.minecraft.world.entity.projectile.ShulkerBullet;
import net.minecraft.world.entity.projectile.ThrownTrident;
import net.minecraft.world.item.ArmorItem;
import net.minecraft.world.item.AxeItem;
import net.minecraft.world.item.BowItem;
import net.minecraft.world.item.CrossbowItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.PotionItem;
import net.minecraft.world.item.TridentItem;
import net.minecraft.world.item.alchemy.PotionUtils;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.LightLayer;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;

/** Bounded observations, threat classification, and survival action facade without AI decisions. */
final class Survival {
    private Survival() {}

    static boolean custom(ItemStack item) {
        return item.hasTag() && !(item.isDamageableItem() && item.getTag().size()==1 && item.getTag().contains("Damage"));
    }

    static JsonObject stack(ItemStack item) {
        JsonObject result=new JsonObject();
        result.addProperty("item",BuiltInRegistries.ITEM.getKey(item.getItem()).getPath());
        result.addProperty("count",item.getCount());
        result.addProperty("damage",item.getDamageValue());
        result.addProperty("maxDamage",item.getMaxDamage());
        result.addProperty("custom",custom(item));
        result.addProperty("enchanted",item.isEnchanted());
        if(item.getItem() instanceof ArmorItem armor) {
            result.addProperty("slot",armor.getEquipmentSlot().getName());
            result.addProperty("defense",armor.getDefense());
        }
        if(item.hasTag()) {
            String tag=item.getTag().toString();
            result.addProperty("nbt",tag.length()<=4096?tag:tag.substring(0,4096));
            result.addProperty("nbt_truncated",tag.length()>4096);
        }
        return result;
    }

    static String inspect(FolkPlayer folk) {
        try { return inspectCurrent(folk); }
        catch(RuntimeException error) {
            JsonObject result=new JsonObject();
            result.addProperty("ok",false);
            result.addProperty("error",error.getMessage()==null?error.getClass().getSimpleName():error.getMessage());
            return result.toString();
        }
    }

    /** True when the mob is currently neutral toward this folk (should not be attacked unprovoked). */
    static boolean isNeutralNow(FolkPlayer folk, LivingEntity target) {
        if (target instanceof NeutralMob) {
            return !(target instanceof Mob mob && mob.getTarget() == folk);
        }
        if (target instanceof Piglin piglin) {
            boolean targetingMe = piglin.getTarget() == folk;
            return !targetingMe && PiglinAi.isWearingGold(folk);
        }
        if (target instanceof Spider spider && !(target instanceof CaveSpider)) {
            boolean targetingMe = spider.getTarget() == folk;
            return !targetingMe && spider.getLightLevelDependentMagicValue() >= 0.5f;
        }
        return false;
    }

    /** True when a living hostile mob is currently an active attackable threat to this folk. */
    static boolean isAttackable(FolkPlayer folk, LivingEntity target) {
        if (!(target instanceof Enemy) || !target.isAlive() || target.hasCustomName()) return false;
        return !isNeutralNow(folk, target);
    }

    /** True for allies, neutral Iron Golems, Villagers, tamed pets, and human players that must never be clipped. */
    static boolean isProtectedFriendly(FolkPlayer folk, LivingEntity other) {
        if (other == folk || !other.isAlive()) return false;
        if (other instanceof Player || other instanceof AbstractVillager) return true;
        if (other instanceof IronGolem golem) return golem.getTarget() != folk;
        if (other instanceof TamableAnimal pet && pet.isTame()) return true;
        if (other instanceof AbstractHorse horse && horse.isTamed()) return true;
        return !isAttackable(folk, other);
    }

    /** True when a protected friendly entity sits along, near, or right behind the bow's line of fire toward target. */
    static boolean hasFriendlyInLineOfFire(FolkPlayer folk, Entity target) {
        Vec3 eye = folk.getEyePosition();
        double horiz = Math.hypot(target.getX() - eye.x, target.getZ() - eye.z);
        Vec3 aim = new Vec3(target.getX(), target.getY() + target.getBbHeight() * 0.55, target.getZ());
        Vec3 dir = aim.subtract(eye);
        double len = dir.length();
        Vec3 overAim = len > 0.1 ? aim.add(dir.scale(1.6 / len)) : aim;
        Vec3 loftAim = overAim.add(0.0, horiz * 0.045, 0.0);
        var sweepBox = new net.minecraft.world.phys.AABB(eye, loftAim).inflate(1.3);
        var candidates = folk.serverLevel().getEntitiesOfClass(LivingEntity.class, sweepBox,
            other -> other != target && isProtectedFriendly(folk, other));
        for (var other : candidates) {
            var box = other.getBoundingBox().inflate(0.65, 0.4, 0.65);
            if (box.clip(eye, overAim).isPresent() || box.clip(eye, loftAim).isPresent()) {
                return true;
            }
        }
        return false;
    }

    /** True when an AreaEffectCloud deals harmful lingering effects (Dragon's Breath, Poison, Harming, Wither, etc.). */
    static boolean isHarmfulCloud(AreaEffectCloud cloud) {
        if (!cloud.isAlive() || cloud.getRadius() <= 0.15f) return false;
        if (cloud.getParticle().getType() == net.minecraft.core.particles.ParticleTypes.DRAGON_BREATH) {
            return true;
        }
        var tag = new net.minecraft.nbt.CompoundTag();
        cloud.saveWithoutId(tag);
        for (var eff : PotionUtils.getAllEffects(tag)) {
            if (!eff.getEffect().isBeneficial()) {
                return true;
            }
        }
        return false;
    }

    static boolean isCreeperSwelling(LivingEntity target) {
        return target instanceof Creeper creeper && (creeper.isIgnited() || creeper.getSwellDir() > 0);
    }

    static boolean isRangedHostile(LivingEntity target) {
        if (target instanceof Skeleton || target instanceof Stray || target instanceof Pillager
                || target instanceof Blaze || target instanceof Ghast || target instanceof Witch
                || target instanceof Shulker || target instanceof Guardian || target instanceof ElderGuardian
                || target instanceof WitherBoss) {
            return true;
        }
        if (target instanceof Mob mob) {
            Item held = mob.getMainHandItem().getItem();
            Item off = mob.getOffhandItem().getItem();
            return held instanceof BowItem || held instanceof CrossbowItem || held instanceof TridentItem
                || off instanceof TridentItem;
        }
        return false;
    }

    static boolean isAxeWielder(LivingEntity target) {
        if (target instanceof Vindicator || target instanceof PiglinBrute) return true;
        return target instanceof Mob mob && mob.getMainHandItem().getItem() instanceof AxeItem;
    }

    static boolean canSleepNow(ServerLevel level) {
        if (level.dimension() != Level.OVERWORLD) return false;
        if (level.isThundering()) return true;
        long timeOfDay = level.getDayTime() % 24000L;
        return timeOfDay >= 12541L && timeOfDay <= 23458L;
    }

    private static String inspectCurrent(FolkPlayer folk) {
        ServerLevel level = folk.serverLevel();
        JsonObject result=new JsonObject();
        result.addProperty("ok",true);
        result.addProperty("health",folk.getHealth());
        result.addProperty("maxHealth",folk.getMaxHealth());
        result.addProperty("food",folk.getFoodData().getFoodLevel());
        result.addProperty("saturation",folk.getFoodData().getSaturationLevel());
        result.addProperty("usingItem",folk.isUsingItem());
        result.addProperty("shieldBlocking",folk.isBlocking());
        result.addProperty("shieldCooldown",folk.getCooldowns().isOnCooldown(Items.SHIELD));
        result.addProperty("hasTotemOffhand",folk.getOffhandItem().is(Items.TOTEM_OF_UNDYING));
        result.addProperty("poisoned",folk.hasEffect(MobEffects.POISON) || folk.hasEffect(MobEffects.WITHER));
        result.addProperty("withered",folk.hasEffect(MobEffects.WITHER));
        result.addProperty("levitating",folk.hasEffect(MobEffects.LEVITATION));
        result.addProperty("regenerating",folk.hasEffect(MobEffects.REGENERATION));
        result.addProperty("hungry",folk.hasEffect(MobEffects.HUNGER));
        result.addProperty("slowed",folk.hasEffect(MobEffects.MOVEMENT_SLOWDOWN));
        result.addProperty("blinded",folk.hasEffect(MobEffects.BLINDNESS) || folk.hasEffect(MobEffects.DARKNESS));
        boolean inCobweb = false;
        BlockPos feetPos = folk.blockPosition();
        if (level.getBlockState(feetPos).is(Blocks.COBWEB)) {
            inCobweb = true;
            result.addProperty("cobwebX", feetPos.getX());
            result.addProperty("cobwebY", feetPos.getY());
            result.addProperty("cobwebZ", feetPos.getZ());
        } else if (level.getBlockState(feetPos.above()).is(Blocks.COBWEB)) {
            inCobweb = true;
            result.addProperty("cobwebX", feetPos.getX());
            result.addProperty("cobwebY", feetPos.getY() + 1);
            result.addProperty("cobwebZ", feetPos.getZ());
        }
        result.addProperty("inCobweb", inCobweb);
        boolean freezing = folk.isInPowderSnow || folk.getTicksFrozen() > 20
            || level.getBlockState(feetPos).is(Blocks.POWDER_SNOW)
            || level.getBlockState(feetPos.above()).is(Blocks.POWDER_SNOW);
        result.addProperty("freezing", freezing);
        result.addProperty("fallDistance",folk.fallDistance);
        result.addProperty("airSupply",folk.getAirSupply());
        result.addProperty("maxAirSupply",folk.getMaxAirSupply());
        result.addProperty("fireResistant",folk.hasEffect(MobEffects.FIRE_RESISTANCE));
        result.addProperty("onFire",folk.isOnFire());
        result.addProperty("inLava",folk.isInLava());
        boolean hasFireRes = false;
        boolean hasHealing = false;
        boolean hasRegen = false;
        boolean hasLoyaltyTrident = false;
        for (int i = 0; i < folk.getInventory().items.size(); i++) {
            ItemStack st = folk.getInventory().items.get(i);
            if (st.getItem() instanceof PotionItem) {
                for (var eff : PotionUtils.getMobEffects(st)) {
                    if (eff.getEffect() == MobEffects.FIRE_RESISTANCE) hasFireRes = true;
                    if (eff.getEffect() == MobEffects.HEAL) hasHealing = true;
                    if (eff.getEffect() == MobEffects.REGENERATION) hasRegen = true;
                }
            } else if (st.getItem() instanceof TridentItem
                    && net.minecraft.world.item.enchantment.EnchantmentHelper.getLoyalty(st) > 0) {
                hasLoyaltyTrident = true;
            }
        }
        result.addProperty("hasFireResPotion", hasFireRes);
        result.addProperty("hasHealingPotion", hasHealing);
        result.addProperty("hasRegenPotion", hasRegen);
        result.addProperty("hasLoyaltyTrident", hasLoyaltyTrident);
        boolean tridentInFlight = !level.getEntitiesOfClass(ThrownTrident.class,
            folk.getBoundingBox().inflate(36.0), t -> t.isAlive() && folk.equals(t.getOwner())).isEmpty();
        result.addProperty("tridentInFlight", tridentInFlight);
        result.addProperty("wearingGold",PiglinAi.isWearingGold(folk));
        result.addProperty("attackCharge",folk.getAttackStrengthScale(0));
        result.addProperty("dimension",level.dimension().location().toString());
        result.addProperty("difficulty",level.getDifficulty().getKey());
        long timeOfDay = level.getDayTime() % 24000L;
        result.addProperty("timeOfDay", timeOfDay);
        result.addProperty("dayCount", level.getDayTime() / 24000L);
        result.addProperty("isNight", level.isNight());
        result.addProperty("isThundering", level.isThundering());
        result.addProperty("canSleepNow", canSleepNow(level));
        result.addProperty("isSleeping", folk.isSleeping());
        result.addProperty("hasBedSpawn", folk.getRespawnPosition() != null);
        result.addProperty("x",folk.getX()); result.addProperty("y",folk.getY()); result.addProperty("z",folk.getZ());
        result.addProperty("blockLight", level.getBrightness(LightLayer.BLOCK, folk.blockPosition()));
        result.addProperty("skyLight", level.getBrightness(LightLayer.SKY, folk.blockPosition()));
        result.addProperty("underRoof", isUnderSolidRoof(level, folk.blockPosition()));
        result.addProperty("experience",folk.totalExperience);
        result.addProperty("experienceLevel",folk.experienceLevel);
        JsonObject equipment=new JsonObject();
        for(EquipmentSlot slot:EquipmentSlot.values()) equipment.add(slot.getName(),stack(folk.getItemBySlot(slot)));
        result.add("equipment",equipment);
        JsonArray invGear = new JsonArray();
        for (int i = 0; i < folk.getInventory().items.size(); i++) {
            ItemStack st = folk.getInventory().items.get(i);
            if (st.isEmpty() || !st.isDamageableItem()) continue;
            JsonObject g = stack(st);
            g.addProperty("slot", i);
            invGear.add(g);
        }
        result.add("inventoryGear", invGear);
        JsonArray hostiles=new JsonArray();
        var nearby=level.getEntitiesOfClass(LivingEntity.class,folk.getBoundingBox().inflate(36, 28, 36),
            entity->entity instanceof Enemy && entity.isAlive()
                && (entity instanceof Ghast || entity instanceof Warden || entity instanceof WitherBoss
                    || entity instanceof EnderDragon
                    || folk.distanceToSqr(entity) <= 400.0));
        nearby.sort(Comparator.comparingDouble((LivingEntity entity)->folk.distanceToSqr(entity)));
        for(int i=0;i<Math.min(16,nearby.size());i++) {
            var entity=nearby.get(i);
            JsonObject view=new JsonObject();
            view.addProperty("id",entity.getId());
            view.addProperty("uuid",entity.getUUID().toString());
            view.addProperty("type",BuiltInRegistries.ENTITY_TYPE.getKey(entity.getType()).getPath());
            boolean witherArmored = entity instanceof WitherBoss wb && wb.isPowered();
            boolean dragonPerched = entity instanceof EnderDragon ed && ed.getPhaseManager().getCurrentPhase().isSitting();
            view.addProperty("x",entity.getX()); view.addProperty("y",entity.getY()); view.addProperty("z",entity.getZ());
            view.addProperty("health",entity.getHealth());
            view.addProperty("maxHealth",entity.getMaxHealth());
            view.addProperty("baby",entity.isBaby());
            view.addProperty("height",entity.getBbHeight());
            view.addProperty("width",entity.getBbWidth());
            view.addProperty("projectileImmune", witherArmored || dragonPerched);
            view.addProperty("flying", entity instanceof Phantom || entity instanceof Vex
                || entity instanceof Blaze || entity instanceof Ghast
                || (entity instanceof WitherBoss && !witherArmored)
                || (entity instanceof EnderDragon && !dragonPerched));
            view.addProperty("inWater", entity.isInWater());
            boolean entityVisible = folk.hasLineOfSight(entity)
                || (entity instanceof EnderDragon ed && ed.head != null && folk.hasLineOfSight(ed.head));
            view.addProperty("visible", entityVisible);
            view.addProperty("attackable",isAttackable(folk,entity));
            view.addProperty("neutral",isNeutralNow(folk,entity));
            view.addProperty("swelling",isCreeperSwelling(entity));
            view.addProperty("charged", entity instanceof Creeper cr && cr.isPowered());
            view.addProperty("ranged",isRangedHostile(entity));
            view.addProperty("axeWielder",isAxeWielder(entity));
            view.addProperty("distance",folk.distanceTo(entity));
            var target=entity instanceof Mob mob?mob.getTarget():null;
            view.addProperty("target",target==null?0:target.getId());
            view.addProperty("targetingMe",target==folk);
            view.addProperty("targetingPlayer", target instanceof Player && target != folk);
            view.addProperty("targetingVillager", target instanceof AbstractVillager);
            view.addProperty("bowBlockedByAlly", hasFriendlyInLineOfFire(folk, entity));
            hostiles.add(view);
        }
        result.add("hostiles",hostiles);
        result.addProperty("hostiles_truncated",nearby.size()>16);
        // Detect nearby End Crystals so combat snipes them safely from >= 8 blocks instead of meleeing their blast.
        JsonArray endCrystals = new JsonArray();
        var nearbyCrystals = level.getEntitiesOfClass(EndCrystal.class, folk.getBoundingBox().inflate(42, 42, 42),
            Entity::isAlive);
        nearbyCrystals.sort(Comparator.comparingDouble(c -> folk.distanceToSqr(c)));
        for (int i = 0; i < Math.min(8, nearbyCrystals.size()); i++) {
            var c = nearbyCrystals.get(i);
            JsonObject row = new JsonObject();
            row.addProperty("id", c.getId());
            row.addProperty("x", c.getX()); row.addProperty("y", c.getY()); row.addProperty("z", c.getZ());
            row.addProperty("distance", folk.distanceTo(c));
            row.addProperty("visible", folk.hasLineOfSight(c));
            endCrystals.add(row);
        }
        result.add("endCrystals", endCrystals);
        JsonArray fireballs = new JsonArray();
        var nearbyProj = level.getEntitiesOfClass(net.minecraft.world.entity.Entity.class, folk.getBoundingBox().inflate(16),
            e -> e.isAlive() && (e instanceof LargeFireball || e instanceof ShulkerBullet));
        nearbyProj.sort(Comparator.comparingDouble(e -> folk.distanceToSqr(e)));
        for (int i = 0; i < Math.min(6, nearbyProj.size()); i++) {
            var p = nearbyProj.get(i);
            JsonObject row = new JsonObject();
            row.addProperty("id", p.getId());
            row.addProperty("kind", p instanceof ShulkerBullet ? "shulker_bullet" : "fireball");
            row.addProperty("x", p.getX()); row.addProperty("y", p.getY()); row.addProperty("z", p.getZ());
            row.addProperty("distance", folk.distanceTo(p));
            fireballs.add(row);
        }
        result.add("nearbyFireballs", fireballs);
        // Detect nearby harmful AreaEffectCloud puddles (Dragon's Breath, lingering Harming/Poison/Wither).
        boolean inHarmCloud = false;
        double cloudX = 0, cloudY = 0, cloudZ = 0, cloudRadius = 0;
        double bestCloudMargin = Double.MAX_VALUE;
        for (var cloud : level.getEntitiesOfClass(AreaEffectCloud.class, folk.getBoundingBox().inflate(12.0, 4.0, 12.0),
                Survival::isHarmfulCloud)) {
            if (Math.abs(folk.getY() - cloud.getY()) > 2.5) continue;
            double r = cloud.getRadius();
            double d = Math.hypot(folk.getX() - cloud.getX(), folk.getZ() - cloud.getZ());
            double margin = d - r;
            if (margin <= 3.0 && margin < bestCloudMargin) {
                bestCloudMargin = margin;
                cloudX = cloud.getX();
                cloudY = cloud.getY();
                cloudZ = cloud.getZ();
                cloudRadius = r;
                inHarmCloud = margin <= 0.9;
            }
        }
        result.addProperty("inHarmCloud", inHarmCloud);
        if (cloudRadius > 0.0) {
            result.addProperty("harmCloudX", cloudX);
            result.addProperty("harmCloudY", cloudY);
            result.addProperty("harmCloudZ", cloudZ);
            result.addProperty("harmCloudRadius", cloudRadius);
        }
        result.addProperty("riding",folk.isPassenger());
        if(folk.getVehicle()!=null) {
            result.addProperty("vehicleType",BuiltInRegistries.ENTITY_TYPE.getKey(folk.getVehicle().getType()).getPath());
            result.addProperty("vehicleId",folk.getVehicle().getId());
        }
        JsonArray boats=new JsonArray();
        var nearbyBoats=level.getEntitiesOfClass(net.minecraft.world.entity.vehicle.Boat.class,
            folk.getBoundingBox().inflate(16), boat->boat.isAlive());
        nearbyBoats.sort(Comparator.comparingDouble(boat->folk.distanceToSqr(boat)));
        for(int i=0;i<Math.min(8,nearbyBoats.size());i++) {
            var b=nearbyBoats.get(i);
            JsonObject row=new JsonObject();
            row.addProperty("id",b.getId());
            row.addProperty("x",b.getX()); row.addProperty("y",b.getY()); row.addProperty("z",b.getZ());
            row.addProperty("passengers",b.getPassengers().size());
            row.addProperty("distance",folk.distanceTo(b));
            boats.add(row);
        }
        result.add("nearbyBoats",boats);
        JsonObject fishing=new JsonObject();
        if(folk.fishing!=null && folk.fishing.isAlive()) {
            int nibble=0;
            boolean biting=false;
            try {
                Integer n=net.minecraftforge.fml.util.ObfuscationReflectionHelper.getPrivateValue(
                    net.minecraft.world.entity.projectile.FishingHook.class, folk.fishing, "f_37089_");
                if(n!=null) nibble=n;
            } catch(RuntimeException ignored) {}
            try {
                Boolean b=net.minecraftforge.fml.util.ObfuscationReflectionHelper.getPrivateValue(
                    net.minecraft.world.entity.projectile.FishingHook.class, folk.fishing, "f_37099_");
                if(b!=null) biting=b;
            } catch(RuntimeException ignored) {}
            fishing.addProperty("cast",true);
            fishing.addProperty("nibble",nibble);
            fishing.addProperty("biting",biting || nibble>0 || folk.fishing.getDeltaMovement().y < -0.15);
            fishing.addProperty("x",folk.fishing.getX());
            fishing.addProperty("y",folk.fishing.getY());
            fishing.addProperty("z",folk.fishing.getZ());
        } else {
            fishing.addProperty("cast",false);
            fishing.addProperty("biting",false);
        }
        result.add("fishing",fishing);
        result.addProperty("keepInventory",level.getGameRules().getBoolean(
            net.minecraft.world.level.GameRules.RULE_KEEPINVENTORY));
        JsonObject death=Folks.lastDeath(folk.identityName());
        if(death!=null) result.add("lastDeath",death);
        return result.toString();
    }

    static boolean isUnderSolidRoof(ServerLevel level, BlockPos pos) {
        return isUnderSolidRoof(level, pos, 5);
    }

    static boolean isUnderSolidRoof(ServerLevel level, BlockPos pos, int maxRoofHeight) {
        if (!level.hasChunkAt(pos)) return false;
        int top = Math.max(2, Math.min(5, maxRoofHeight));
        for (int up = 2; up <= top; up++) {
            BlockPos ceiling = pos.above(up);
            if (!level.getBlockState(ceiling).getCollisionShape(level, ceiling).isEmpty()) {
                return true;
            }
        }
        return false;
    }

    static boolean isRoofedWalkable(ServerLevel level, BlockPos pos) {
        return isRoofedWalkable(level, pos, 5);
    }

    static boolean isRoofedWalkable(ServerLevel level, BlockPos pos, int maxRoofHeight) {
        if (!level.hasChunkAt(pos)) return false;
        BlockPos below = pos.below();
        if (!level.getBlockState(below).isFaceSturdy(level, below, Direction.UP)) return false;
        if (!level.getBlockState(pos).getCollisionShape(level, pos).isEmpty()) return false;
        if (!level.getBlockState(pos.above()).getCollisionShape(level, pos.above()).isEmpty()) return false;
        if (!level.getFluidState(pos).isEmpty() || !level.getFluidState(below).isEmpty()) return false;
        return isUnderSolidRoof(level, pos, maxRoofHeight);
    }

    // --- Forwarding delegates preserving exact Survival.* package API ---

    static String useHeld(FolkPlayer folk, String payload) { return SurvivalWorldActions.useHeld(folk, payload); }
    static String equipOffhand(FolkPlayer folk, String payload) { return SurvivalCombat.equipOffhand(folk, payload); }
    static String raiseShield(FolkPlayer folk, String payload) { return SurvivalCombat.raiseShield(folk, payload); }
    static String shootBow(FolkPlayer folk, String payload) { return SurvivalCombat.shootBow(folk, payload); }
    static String throwEnderPearl(FolkPlayer folk, String payload) { return SurvivalCombat.throwEnderPearl(folk, payload); }
    static String drinkMilk(FolkPlayer folk) { return SurvivalCombat.drinkMilk(folk); }
    static String deflectProjectile(FolkPlayer folk, String payload) { return SurvivalCombat.deflectProjectile(folk, payload); }
    static String sleepInBed(FolkPlayer folk, BlockPos pos) { return SurvivalWorldActions.sleepInBed(folk, pos); }
    static String attack(FolkPlayer folk, String payload) { return SurvivalCombat.attack(folk, payload); }
    static String interactEntity(FolkPlayer folk, String payload) { return SurvivalWorldActions.interactEntity(folk, payload); }
    static String dismount(FolkPlayer folk) { return SurvivalWorldActions.dismount(folk); }
    static String clearLastDeath(FolkPlayer folk) { return SurvivalWorldActions.clearLastDeath(folk); }
    static String drinkPotion(FolkPlayer folk, String payload) { return SurvivalCombat.drinkPotion(folk, payload); }
    static String tossAtEntity(FolkPlayer folk, String payload) { return SurvivalCombat.tossAtEntity(folk, payload); }
    static String throwEnderEye(FolkPlayer folk) { return SurvivalWorldActions.throwEnderEye(folk); }
    static String trackEnderEye(FolkPlayer folk, String payload) { return SurvivalWorldActions.trackEnderEye(folk, payload); }
    static String inspectEndPortal(FolkPlayer folk, int radius) { return SurvivalWorldActions.inspectEndPortal(folk, radius); }
    static String fillEndFrame(FolkPlayer folk, BlockPos pos) { return SurvivalWorldActions.fillEndFrame(folk, pos); }
    static String eatFood(FolkPlayer folk, String payload) { return SurvivalWorldActions.eatFood(folk, payload); }
    static String locateVillage(FolkPlayer folk) { return SurvivalWorldActions.locateVillage(folk); }
    static String useWaterBucket(FolkPlayer folk, String payload) { return SurvivalWorldActions.useWaterBucket(folk, payload); }
    static String findDarkSpots(FolkPlayer folk, int radius) { return SurvivalWorldActions.findDarkSpots(folk, radius); }
    static String findShelter(FolkPlayer folk, int radius, String payload) { return SurvivalWorldActions.findShelter(folk, radius, payload); }
}
