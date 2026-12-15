package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.Comparator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.InteractionHand;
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
import net.minecraft.world.entity.npc.AbstractVillager;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.CaveSpider;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.ElderGuardian;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.entity.monster.Ghast;
import net.minecraft.world.entity.monster.Guardian;
import net.minecraft.world.entity.monster.Monster;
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
import net.minecraft.world.entity.projectile.EyeOfEnder;
import net.minecraft.world.entity.projectile.LargeFireball;
import net.minecraft.world.entity.projectile.ShulkerBullet;
import net.minecraft.world.entity.projectile.ThrownEnderpearl;
import net.minecraft.world.entity.projectile.ThrownTrident;
import net.minecraft.world.item.ArmorItem;
import net.minecraft.world.item.ArrowItem;
import net.minecraft.world.item.AxeItem;
import net.minecraft.world.item.BowItem;
import net.minecraft.world.item.CrossbowItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.PotionItem;
import net.minecraft.world.item.ShieldItem;
import net.minecraft.world.item.SwordItem;
import net.minecraft.world.item.TridentItem;
import net.minecraft.world.item.alchemy.PotionUtils;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.LightLayer;
import net.minecraft.world.level.block.BedBlock;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.EndPortalFrameBlock;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;

/** Bounded observations and vanilla player interactions, without AI decisions. */
final class Survival {
    private Survival() {}

    static boolean custom(ItemStack item) {
        return item.hasTag() && !(item.isDamageableItem() && item.getTag().size()==1 && item.getTag().contains("Damage"));
    }

    private static JsonObject stack(ItemStack item) {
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

    static String useHeld(FolkPlayer folk,String payload) {
        JsonObject result=new JsonObject();
        result.addProperty("ok",false);
        try {
            JsonObject request=JsonParser.parseString(payload).getAsJsonObject();
            if(request.has("release") && request.get("release").getAsBoolean()) {
                folk.stopUsingItem();
                result.addProperty("ok",true);
                return result.toString();
            }
            double requestedSlot=request.get("slot").getAsDouble();
            int slot=(int)requestedSlot;
            if(!Double.isFinite(requestedSlot) || requestedSlot!=slot) throw new IllegalArgumentException("hotbar slot must be an integer");
            if(slot<0 || slot>8) throw new IllegalArgumentException("item must be in the hotbar");
            ItemStack item=folk.getInventory().getItem(slot);
            if(item.isEmpty() || !BuiltInRegistries.ITEM.getKey(item.getItem()).getPath().equals(request.get("item").getAsString()))
                throw new IllegalArgumentException("the selected item changed");
            if(!(item.getItem() instanceof ArmorItem) && !item.isEdible() && !(item.getItem() instanceof ShieldItem)
                && !(item.getItem() instanceof net.minecraft.world.item.BucketItem)
                && !(item.getItem() instanceof net.minecraft.world.item.FishingRodItem)
                && !(item.getItem() instanceof net.minecraft.world.item.BoatItem)
                && !(item.getItem() instanceof BowItem))
                throw new IllegalArgumentException("that held item has no supported survival use");
            if(folk.isUsingItem() && !(item.getItem() instanceof net.minecraft.world.item.FishingRodItem))
                throw new IllegalArgumentException("an item is already being used");
            folk.getInventory().selected=slot;
            var used=folk.gameMode.useItem(folk,folk.serverLevel(),item,InteractionHand.MAIN_HAND);
            result.addProperty("ok",true);
            result.addProperty("result",used.toString());
            result.addProperty("usingItem",folk.isUsingItem());
            result.add("held",stack(folk.getMainHandItem()));
        } catch(RuntimeException error) {
            result.addProperty("ok",false);
            result.addProperty("error",error.getMessage()==null?error.getClass().getSimpleName():error.getMessage());
        }
        return result.toString();
    }

    /** Equip a carried item (such as a shield) into the offhand slot. */
    static String equipOffhand(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject req = payload == null || payload.isBlank() ? new JsonObject() : JsonParser.parseString(payload).getAsJsonObject();
            String want = req.has("item") ? req.get("item").getAsString() : "shield";
            ResourceLocation key = ResourceLocation.tryParse(want.contains(":") ? want : "minecraft:" + want);
            if (key == null || !BuiltInRegistries.ITEM.containsKey(key)) {
                throw new IllegalArgumentException("unknown offhand item: " + want);
            }
            Item target = BuiltInRegistries.ITEM.get(key);
            ItemStack current = folk.getOffhandItem();
            var inv = folk.getInventory();
            int bestIdx = -1;
            int bestScore = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack cand = inv.items.get(i);
                if (!cand.is(target)) continue;
                int score = (cand.isEnchanted() ? 100000 : 0) + (cand.isDamageableItem() ? (cand.getMaxDamage() - cand.getDamageValue()) : 1);
                if (score > bestScore) {
                    bestScore = score;
                    bestIdx = i;
                }
            }
            if (current.is(target)) {
                int curScore = (current.isEnchanted() ? 100000 : 0)
                    + (current.isDamageableItem() ? (current.getMaxDamage() - current.getDamageValue()) : 1);
                if (bestIdx < 0 || current.isEnchanted() || bestScore <= curScore) {
                    result.addProperty("ok", true);
                    result.addProperty("alreadyEquipped", true);
                    return result.toString();
                }
            }
            if (bestIdx < 0) throw new IllegalArgumentException("not carrying " + want);
            ItemStack next = inv.items.get(bestIdx).copy();
            inv.items.set(bestIdx, current.copy());
            folk.setItemSlot(EquipmentSlot.OFFHAND, next);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("equipped", want);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Raise or lower a held shield (preferring offhand, falling back to main hand). */
    static String raiseShield(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject req = payload == null || payload.isBlank() ? new JsonObject() : JsonParser.parseString(payload).getAsJsonObject();
            boolean raise = !req.has("raise") || req.get("raise").getAsBoolean();
            if (!raise) {
                if (folk.isUsingItem() && folk.getUseItem().getItem() instanceof ShieldItem) {
                    folk.stopUsingItem();
                }
                result.addProperty("ok", true);
                result.addProperty("blocking", folk.isBlocking());
                return result.toString();
            }
            if (folk.getCooldowns().isOnCooldown(Items.SHIELD)) {
                result.addProperty("ok", true);
                result.addProperty("blocking", false);
                result.addProperty("cooldown", true);
                return result.toString();
            }
            InteractionHand hand = null;
            if (folk.getOffhandItem().getItem() instanceof ShieldItem) {
                hand = InteractionHand.OFF_HAND;
            } else if (folk.getMainHandItem().getItem() instanceof ShieldItem) {
                hand = InteractionHand.MAIN_HAND;
            }
            if (hand == null) throw new IllegalArgumentException("no shield equipped in offhand or main hand");
            if (!folk.isUsingItem() || folk.getUsedItemHand() != hand) {
                folk.startUsingItem(hand);
            }
            result.addProperty("ok", true);
            result.addProperty("usingItem", folk.isUsingItem());
            result.addProperty("blocking", folk.isBlocking());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Fire one vanilla-legal arrow from a carried bow at a visible attackable hostile. */
    static String shootBow(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
            int id = req.get("id").getAsInt();
            var entity = folk.serverLevel().getEntity(id);
            Entity target = null;
            boolean isCrystal = entity instanceof EndCrystal && entity.isAlive();
            if (isCrystal) {
                target = entity;
                double cDist = folk.distanceTo(target);
                if (cDist < 6.5) {
                    throw new IllegalArgumentException("too close to End Crystal blast radius; back off before shooting");
                }
            } else {
                if (!(entity instanceof LivingEntity living) || !(living instanceof Enemy) || !living.isAlive()) {
                    throw new IllegalArgumentException("target is not a living hostile mob or End Crystal");
                }
                if (living instanceof Warden) {
                    throw new IllegalArgumentException("refusing to provoke a Warden; sneak away silently");
                }
                if (living instanceof WitherBoss wb && wb.isPowered()) {
                    throw new IllegalArgumentException("Wither Armor is active (projectile immune); switch to melee");
                }
                if (living instanceof EnderDragon ed && ed.getPhaseManager().getCurrentPhase().isSitting()) {
                    throw new IllegalArgumentException("Ender Dragon is perched (projectile immune); switch to melee");
                }
                if (!isAttackable(folk, living)) {
                    throw new IllegalArgumentException("target is neutral or custom-named");
                }
                target = living;
            }
            double dist = folk.distanceTo(target);
            double maxBowDist = (isCrystal || target instanceof EnderDragon) ? 46.0 : 28.0;
            if (dist > maxBowDist || !folk.hasLineOfSight(target)) {
                throw new IllegalArgumentException("target out of bow sight or range");
            }
            if (hasFriendlyInLineOfFire(folk, target)) {
                result.addProperty("blockedByAlly", true);
                throw new IllegalArgumentException("friendly ally in bow line of fire");
            }
            var inv = folk.getInventory();
            int bowSlot = -1;
            int xbowSlot = -1;
            int loyaltyTridentSlot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack st = inv.items.get(i);
                if (bowSlot < 0 && st.getItem() instanceof BowItem) {
                    bowSlot = i;
                } else if (xbowSlot < 0 && st.getItem() instanceof CrossbowItem) {
                    xbowSlot = i;
                } else if (loyaltyTridentSlot < 0 && st.getItem() instanceof TridentItem
                        && net.minecraft.world.item.enchantment.EnchantmentHelper.getLoyalty(st) > 0) {
                    loyaltyTridentSlot = i;
                }
            }

            // Pick best available ranged weapon: Bow (+ammo), Crossbow (+ammo or charged), or Loyalty Trident (never over End void/lava).
            int useSlot = -1;
            String weaponKind = "";
            if (bowSlot >= 0 && !folk.getProjectile(inv.getItem(bowSlot)).isEmpty()) {
                useSlot = bowSlot;
                weaponKind = "bow";
            } else if (xbowSlot >= 0 && (CrossbowItem.isCharged(inv.getItem(xbowSlot))
                    || !folk.getProjectile(inv.getItem(xbowSlot)).isEmpty())) {
                useSlot = xbowSlot;
                weaponKind = "crossbow";
            } else if (loyaltyTridentSlot >= 0 && folk.serverLevel().dimension() != Level.END
                    && !target.isInLava()) {
                useSlot = loyaltyTridentSlot;
                weaponKind = "trident";
            }
            if (useSlot < 0) throw new IllegalArgumentException("no bow/crossbow with ammo or Loyalty trident in inventory");
            if (useSlot >= 9) {
                ItemStack swap = inv.items.get(0);
                inv.items.set(0, inv.items.get(useSlot));
                inv.items.set(useSlot, swap);
                useSlot = 0;
            }
            inv.selected = useSlot;
            ItemStack weapon = inv.getItem(useSlot);

            // Aim with weapon-appropriate vertical arc compensation for projectile gravity.
            Vec3 eye = folk.getEyePosition();
            double dx = target.getX() - eye.x;
            double dz = target.getZ() - eye.z;
            double horiz = Math.hypot(dx, dz);
            double arcFactor = weaponKind.equals("crossbow") ? 0.030 : (weaponKind.equals("trident") ? 0.055 : 0.045);
            double dy = (target.getY() + target.getBbHeight() * 0.55) - eye.y + horiz * arcFactor;
            float yaw = (float) Math.toDegrees(Math.atan2(-dx, dz));
            float pitch = (float) Math.toDegrees(-Math.atan2(dy, Math.max(0.01, horiz)));
            folk.setYRot(yaw);
            folk.setYHeadRot(yaw);
            folk.setXRot(Math.max(-89f, Math.min(89f, pitch)));
            if (folk.isUsingItem()) folk.stopUsingItem();

            if (weaponKind.equals("bow")) {
                int chargeTicks = req.has("charge") ? Math.max(8, Math.min(20, req.get("charge").getAsInt())) : 20;
                ((BowItem) weapon.getItem()).releaseUsing(weapon, folk.serverLevel(), folk, weapon.getUseDuration() - chargeTicks);
            } else if (weaponKind.equals("crossbow")) {
                if (!CrossbowItem.isCharged(weapon)) {
                    ((CrossbowItem) weapon.getItem()).releaseUsing(weapon, folk.serverLevel(), folk, 0);
                }
                if (!CrossbowItem.isCharged(weapon)) {
                    throw new IllegalArgumentException("no arrows in inventory to load crossbow");
                }
                CrossbowItem.performShooting(folk.serverLevel(), folk, InteractionHand.MAIN_HAND, weapon, 3.15F, 1.0F);
                CrossbowItem.setCharged(weapon, false);
            } else {
                ((TridentItem) weapon.getItem()).releaseUsing(weapon, folk.serverLevel(), folk, weapon.getUseDuration() - 20);
            }
            folk.swing(InteractionHand.MAIN_HAND, true);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("fired", true);
            result.addProperty("weapon", weaponKind);
            result.addProperty("distance", dist);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Throw a carried Ender Pearl toward verified solid non-lava ground for emergency escape (never in the End or at <= 6 HP). */
    static String throwEnderPearl(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            if (level.dimension() == Level.END) {
                throw new IllegalArgumentException("refusing blind ender pearl escape in the End");
            }
            if (folk.getHealth() <= 6.0f) {
                throw new IllegalArgumentException("health too low to survive ender pearl landing damage");
            }
            if (folk.getCooldowns().isOnCooldown(Items.ENDER_PEARL)) {
                throw new IllegalArgumentException("ender pearl on cooldown");
            }
            var inv = folk.getInventory();
            int slot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(Items.ENDER_PEARL)) {
                    slot = i;
                    break;
                }
            }
            if (slot < 0) throw new IllegalArgumentException("not carrying an ender pearl");

            BlockPos origin = folk.blockPosition();
            Vec3 eye = folk.getEyePosition();
            var nearbyHostiles = level.getEntitiesOfClass(LivingEntity.class, folk.getBoundingBox().inflate(12.0),
                e -> e instanceof Enemy && e.isAlive());
            BlockPos bestPos = null;
            double bestScore = -1e9;
            for (int dx = -10; dx <= 10; dx++) {
                for (int dz = -10; dz <= 10; dz++) {
                    double hd = Math.hypot(dx, dz);
                    if (hd < 2.8 || hd > 10.5) continue;
                    for (int dy = -2; dy <= 3; dy++) {
                        BlockPos cand = origin.offset(dx, dy, dz);
                        BlockPos below = cand.below();
                        var belowSt = level.getBlockState(below);
                        if (!belowSt.isSolid() || !belowSt.getFluidState().isEmpty()) continue;
                        if (!level.getBlockState(cand).getCollisionShape(level, cand).isEmpty()) continue;
                        if (!level.getBlockState(cand.above()).getCollisionShape(level, cand.above()).isEmpty()) continue;
                        if (!level.getFluidState(cand).isEmpty() || !level.getFluidState(cand.above()).isEmpty()) continue;
                        boolean lavaAdj = false;
                        for (int lx = -1; lx <= 1 && !lavaAdj; lx++) {
                            for (int lz = -1; lz <= 1 && !lavaAdj; lz++) {
                                for (int ly = -1; ly <= 1 && !lavaAdj; ly++) {
                                    if (level.getBlockState(cand.offset(lx, ly, lz)).is(Blocks.LAVA)) {
                                        lavaAdj = true;
                                    }
                                }
                            }
                        }
                        if (lavaAdj) continue;
                        Vec3 targetPt = new Vec3(cand.getX() + 0.5, cand.getY() + 1.0, cand.getZ() + 0.5);
                        var hit = level.clip(new net.minecraft.world.level.ClipContext(
                            eye, targetPt,
                            net.minecraft.world.level.ClipContext.Block.COLLIDER,
                            net.minecraft.world.level.ClipContext.Fluid.NONE, folk));
                        if (hit.getType() != net.minecraft.world.phys.HitResult.Type.MISS
                                && hit.getLocation().distanceTo(targetPt) > 1.8) {
                            continue;
                        }
                        double minHostile = 14.0;
                        for (LivingEntity h : nearbyHostiles) {
                            minHostile = Math.min(minHostile, h.distanceToSqr(targetPt.x, targetPt.y, targetPt.z));
                        }
                        double score = Math.sqrt(minHostile) * 2.0 + hd * 0.6 + dy * 0.8;
                        if (score > bestScore) {
                            bestScore = score;
                            bestPos = cand;
                        }
                    }
                }
            }
            if (bestPos == null) throw new IllegalArgumentException("no safe solid landing spot for ender pearl");

            double tdx = (bestPos.getX() + 0.5) - eye.x;
            double tdz = (bestPos.getZ() + 0.5) - eye.z;
            double horiz = Math.hypot(tdx, tdz);
            double tdy = (bestPos.getY() + 0.65) - eye.y + horiz * 0.085;
            float yaw = (float) Math.toDegrees(Math.atan2(-tdx, tdz));
            float pitch = (float) Math.toDegrees(-Math.atan2(tdy, Math.max(0.01, horiz)));
            folk.setYRot(yaw);
            folk.setYHeadRot(yaw);
            folk.setXRot(Math.max(-85f, Math.min(85f, pitch)));
            if (folk.isUsingItem()) folk.stopUsingItem();

            ItemStack stack = inv.getItem(slot);
            ThrownEnderpearl pearl = new ThrownEnderpearl(level, folk);
            pearl.setItem(stack.copyWithCount(1));
            pearl.shootFromRotation(folk, folk.getXRot(), folk.getYRot(), 0.0F, 1.5F, 1.0F);
            level.addFreshEntity(pearl);
            folk.getCooldowns().addCooldown(Items.ENDER_PEARL, 20);
            if (!folk.getAbilities().instabuild) {
                stack.shrink(1);
            }
            folk.swing(InteractionHand.MAIN_HAND, true);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("thrown", true);
            result.addProperty("x", bestPos.getX());
            result.addProperty("y", bestPos.getY());
            result.addProperty("z", bestPos.getZ());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Drink a carried milk bucket to clear negative status effects (e.g. Poison/Wither). */
    static String drinkMilk(FolkPlayer folk) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            var inv = folk.getInventory();
            int slot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(Items.MILK_BUCKET)) {
                    slot = i;
                    break;
                }
            }
            if (slot < 0) throw new IllegalArgumentException("not carrying a milk bucket");
            ItemStack milk = inv.items.get(slot);
            ItemStack after = milk.finishUsingItem(folk.serverLevel(), folk);
            inv.items.set(slot, after);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("poisoned", folk.hasEffect(MobEffects.POISON) || folk.hasEffect(MobEffects.WITHER));
            result.addProperty("withered", folk.hasEffect(MobEffects.WITHER));
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Strike a nearby Ghast fireball or Shulker bullet within melee reach to deflect or destroy it. */
    static String deflectProjectile(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            int id = JsonParser.parseString(payload).getAsJsonObject().get("id").getAsInt();
            var entity = folk.serverLevel().getEntity(id);
            if ((!(entity instanceof LargeFireball) && !(entity instanceof ShulkerBullet)) || !entity.isAlive()) {
                throw new IllegalArgumentException("projectile is gone");
            }
            if (folk.distanceToSqr(entity) > 30.25) {
                throw new IllegalArgumentException("projectile is out of deflection reach");
            }
            Vec3 eye = folk.getEyePosition();
            Vec3 aimTarget = entity.getBoundingBox().getCenter();
            if (entity instanceof LargeFireball fb && fb.getOwner() instanceof LivingEntity owner && owner.isAlive()) {
                aimTarget = owner.getBoundingBox().getCenter();
            }
            double dx = aimTarget.x - eye.x;
            double dy = aimTarget.y - eye.y;
            double dz = aimTarget.z - eye.z;
            double horiz = Math.max(0.01, Math.hypot(dx, dz));
            float yaw = (float) Math.toDegrees(Math.atan2(-dx, dz));
            float pitch = (float) Math.toDegrees(-Math.atan2(dy, horiz));
            folk.setYRot(yaw);
            folk.setYHeadRot(yaw);
            folk.setXRot(Math.max(-89f, Math.min(89f, pitch)));
            if (folk.isUsingItem()) folk.stopUsingItem();
            folk.attack(entity);
            folk.swing(InteractionHand.MAIN_HAND, true);
            result.addProperty("ok", true);
            result.addProperty("deflected", true);
            result.addProperty("kind", entity instanceof ShulkerBullet ? "shulker_bullet" : "fireball");
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Safely interact with an Overworld bed to set respawn or sleep through night/thunderstorm. */
    static String sleepInBed(FolkPlayer folk, BlockPos pos) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            if (level.dimension() != Level.OVERWORLD) {
                throw new IllegalArgumentException("beds explode outside the Overworld; refusing to use bed");
            }
            if (pos.distSqr(folk.blockPosition()) > 25.0) {
                throw new IllegalArgumentException("bed is out of reach");
            }
            var state = level.getBlockState(pos);
            if (!(state.getBlock() instanceof BedBlock)) {
                throw new IllegalArgumentException("target block is not a bed");
            }
            // Vanilla startSleepInBed checks distance (<= 3 blocks) from the HEAD part of the bed.
            BlockPos usePos = pos;
            if (state.hasProperty(BedBlock.PART)
                    && state.getValue(BedBlock.PART) != net.minecraft.world.level.block.state.properties.BedPart.HEAD) {
                BlockPos headPos = pos.relative(state.getValue(BedBlock.FACING));
                if (level.getBlockState(headPos).getBlock() instanceof BedBlock) {
                    usePos = headPos;
                }
            }
            if (folk.isUsingItem()) folk.stopUsingItem();
            BlockHitResult hit = new BlockHitResult(Vec3.atCenterOf(usePos), Direction.UP, usePos, false);
            var useRes = folk.gameMode.useItemOn(folk, level, folk.getMainHandItem(), InteractionHand.MAIN_HAND, hit);
            folk.swing(InteractionHand.MAIN_HAND, true);
            result.addProperty("ok", true);
            result.addProperty("result", useRes.toString());
            result.addProperty("sleeping", folk.isSleeping());
            result.addProperty("hasBedSpawn", folk.getRespawnPosition() != null);
            result.addProperty("canSleepNow", canSleepNow(level));
            Vec3 bedCenter = Vec3.atBottomCenterOf(usePos);
            boolean monstersNearby = !level.getEntitiesOfClass(Monster.class,
                new net.minecraft.world.phys.AABB(
                    bedCenter.x() - 8.0, bedCenter.y() - 5.0, bedCenter.z() - 8.0,
                    bedCenter.x() + 8.0, bedCenter.y() + 5.0, bedCenter.z() + 8.0),
                m -> m.isAlive() && m.isPreventingPlayerRest(folk)).isEmpty();
            result.addProperty("monstersNearby", monstersNearby);
            result.addProperty("timeOfDay", level.getDayTime() % 24000L);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    static String attack(FolkPlayer folk,String payload) {
        JsonObject result=new JsonObject();
        result.addProperty("ok",false);
        try {
            JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
            int id = req.get("id").getAsInt();
            boolean provoke = req.has("provoke") && req.get("provoke").getAsBoolean();
            var entity = folk.serverLevel().getEntity(id);
            if(!(entity instanceof LivingEntity target) || !(target instanceof Enemy) || !target.isAlive())
                throw new IllegalArgumentException("the target is not a living hostile mob");
            if (target instanceof Warden) {
                throw new IllegalArgumentException("refusing to provoke a Warden; sneak away silently");
            }
            boolean allowProvoke = provoke && target instanceof EnderMan && !target.hasCustomName();
            if(!isAttackable(folk,target) && !allowProvoke)
                throw new IllegalArgumentException("the target is neutral or custom-named; keeping clear");
            // Vanilla-accurate melee reach: distance from eye position to target's bounding box (handles hovering Wither/Blaze/Phantom & EnderDragon parts).
            Vec3 eye = folk.getEyePosition();
            var tb = target.getBoundingBox();
            double cx = Math.max(tb.minX, Math.min(eye.x, tb.maxX));
            double cy = Math.max(tb.minY, Math.min(eye.y, tb.maxY));
            double cz = Math.max(tb.minZ, Math.min(eye.z, tb.maxZ));
            double boxDist = Math.sqrt((eye.x - cx) * (eye.x - cx) + (eye.y - cy) * (eye.y - cy) + (eye.z - cz) * (eye.z - cz));
            double dragonHeadDist = Double.MAX_VALUE;
            if (target instanceof EnderDragon dragon && dragon.head != null) {
                var hb = dragon.head.getBoundingBox();
                double hx = Math.max(hb.minX, Math.min(eye.x, hb.maxX));
                double hy = Math.max(hb.minY, Math.min(eye.y, hb.maxY));
                double hz = Math.max(hb.minZ, Math.min(eye.z, hb.maxZ));
                dragonHeadDist = Math.sqrt((eye.x - hx) * (eye.x - hx) + (eye.y - hy) * (eye.y - hy) + (eye.z - hz) * (eye.z - hz));
                boxDist = Math.min(boxDist, dragonHeadDist);
            }
            double edgeDist = Math.min(boxDist, Math.max(0.0, folk.distanceTo(target) - target.getBbWidth() * 0.5));
            boolean hasSight = folk.hasLineOfSight(target)
                || (target instanceof EnderDragon dr && dr.head != null && folk.hasLineOfSight(dr.head));
            if(edgeDist>3.15 || !hasSight)
                throw new IllegalArgumentException("the hostile mob is outside melee sight or reach");
            // Prevent vanilla sword horizontal sweep cleave from clipping adjacent Villagers, neutral Iron Golems,
            // tamed pets, or players: a vanilla sprinting strike sets flag1=true -> flag3=false (zero sweep cleave)
            // while still landing full single-target damage and knocking the hostile away from the ally.
            var friendly = folk.serverLevel().getEntitiesOfClass(LivingEntity.class,
                target.getBoundingBox().inflate(1.25, 0.45, 1.25),
                other -> other != target && isProtectedFriendly(folk, other) && folk.distanceToSqr(other) < 10.25);
            boolean suppressSweep = !friendly.isEmpty() && folk.getMainHandItem().getItem() instanceof SwordItem;
            // Lower shield momentarily if currently blocking so the melee strike can execute cleanly.
            if (folk.isUsingItem() && folk.getUseItem().getItem() instanceof ShieldItem) {
                folk.stopUsingItem();
            }
            result.addProperty("ok",true);
            if(folk.isUsingItem() || folk.getAttackStrengthScale(0)<0.9F) {
                result.addProperty("performed",false);
                result.addProperty("reason",folk.isUsingItem()?"using an item":"weapon recharging");
                result.addProperty("attackCharge",folk.getAttackStrengthScale(0));
            } else {
                float before=target.getHealth();
                boolean prevSprint = folk.isSprinting();
                if (suppressSweep) {
                    folk.setSprinting(true);
                }
                try {
                    if (target instanceof EnderDragon dragon && dragon.head != null) {
                        folk.attack(dragon.head);
                    } else {
                        folk.attack(target);
                    }
                } finally {
                    if (suppressSweep) {
                        folk.setSprinting(prevSprint);
                    }
                }
                folk.swing(InteractionHand.MAIN_HAND,true);
                result.addProperty("performed",true);
                result.addProperty("sweepSuppressed", suppressSweep);
                result.addProperty("healthBefore",before);
                result.addProperty("healthAfter",target.getHealth());
                result.addProperty("alive",target.isAlive());
                result.addProperty("attackCharge",folk.getAttackStrengthScale(0));
            }
        } catch(RuntimeException error) {
            result.addProperty("ok",false);
            result.addProperty("error",error.getMessage()==null?error.getClass().getSimpleName():error.getMessage());
        }
        return result.toString();
    }

    /** Vanilla entity interaction (breeding/shearing livestock, boarding boats) within normal reach. */
    static String interactEntity(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject request = JsonParser.parseString(payload).getAsJsonObject();
            int id = request.get("id").getAsInt();
            var entity = folk.serverLevel().getEntity(id);
            if (entity == null || !entity.isAlive()) throw new IllegalArgumentException("target entity is missing");
            if (folk.distanceToSqr(entity) > 20.25) throw new IllegalArgumentException("target entity is out of reach");
            int slot = request.has("slot") ? request.get("slot").getAsInt() : -1;
            if (slot >= 0 && slot <= 8) {
                ItemStack held = folk.getInventory().getItem(slot);
                if (request.has("item") && !request.get("item").getAsString().isEmpty()) {
                    String want = request.get("item").getAsString();
                    String actual = BuiltInRegistries.ITEM.getKey(held.getItem()).getPath();
                    if (held.isEmpty() || !actual.equals(want)) {
                        throw new IllegalArgumentException("selected item changed: expected " + want + ", got " + actual);
                    }
                }
                folk.getInventory().selected = slot;
            }
            var res = folk.interactOn(entity, InteractionHand.MAIN_HAND);
            folk.swing(InteractionHand.MAIN_HAND, true);
            result.addProperty("ok", true);
            result.addProperty("result", res.toString());
            result.addProperty("riding", folk.isPassenger());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    static String dismount(FolkPlayer folk) {
        folk.stopRiding();
        JsonObject result = new JsonObject();
        result.addProperty("ok", true);
        result.addProperty("riding", folk.isPassenger());
        return result.toString();
    }

    static String clearLastDeath(FolkPlayer folk) {
        Folks.clearLastDeath(folk.identityName());
        JsonObject result = new JsonObject();
        result.addProperty("ok", true);
        return result.toString();
    }

    /** Drink a carried potion matching the requested effect (e.g. fire_resistance, healing, regeneration). */
    static String drinkPotion(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            String want = "";
            if (payload != null && !payload.isBlank()) {
                JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
                if (req.has("effect")) want = req.get("effect").getAsString().toLowerCase(java.util.Locale.ROOT);
            }
            var inv = folk.getInventory();
            int slot = -1;
            String matched = "";
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack st = inv.items.get(i);
                if (!(st.getItem() instanceof PotionItem)) continue;
                for (var eff : PotionUtils.getMobEffects(st)) {
                    var regKey = BuiltInRegistries.MOB_EFFECT.getKey(eff.getEffect());
                    String name = regKey == null ? "" : regKey.getPath();
                    boolean match = want.isEmpty()
                        || name.equals(want)
                        || (want.equals("healing") && eff.getEffect() == MobEffects.HEAL)
                        || (want.equals("fire_resistance") && eff.getEffect() == MobEffects.FIRE_RESISTANCE)
                        || (want.equals("regeneration") && eff.getEffect() == MobEffects.REGENERATION);
                    if (match) {
                        slot = i;
                        matched = name;
                        break;
                    }
                }
                if (slot >= 0) break;
            }
            if (slot < 0) throw new IllegalArgumentException("no matching potion in inventory: " + want);
            ItemStack potion = inv.items.get(slot);
            ItemStack after = potion.finishUsingItem(folk.serverLevel(), folk);
            inv.items.set(slot, after);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("effect", matched);
            result.addProperty("fireResistant", folk.hasEffect(MobEffects.FIRE_RESISTANCE));
            result.addProperty("regenerating", folk.hasEffect(MobEffects.REGENERATION));
            result.addProperty("health", folk.getHealth());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Toss an item (e.g. gold_ingot) toward a target entity or coordinate using vanilla player drop physics. */
    static String tossAtEntity(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
            String itemName = req.get("item").getAsString();
            int count = req.has("count") ? Math.max(1, Math.min(64, req.get("count").getAsInt())) : 1;
            double tx = folk.getX(), ty = folk.getY() + 1.0, tz = folk.getZ();
            if (req.has("id")) {
                var target = folk.serverLevel().getEntity(req.get("id").getAsInt());
                if (target == null || !target.isAlive()) throw new IllegalArgumentException("target entity is missing");
                if (folk.distanceToSqr(target) > 100.0) throw new IllegalArgumentException("target entity too far to toss");
                tx = target.getX(); ty = target.getY() + target.getBbHeight() * 0.5; tz = target.getZ();
            } else if (req.has("x") && req.has("z")) {
                tx = req.get("x").getAsDouble();
                ty = req.has("y") ? req.get("y").getAsDouble() : folk.getY() + 0.5;
                tz = req.get("z").getAsDouble();
            }
            var inv = folk.getInventory();
            int slot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack st = inv.items.get(i);
                if (!st.isEmpty() && BuiltInRegistries.ITEM.getKey(st.getItem()).getPath().equals(itemName)) {
                    slot = i;
                    break;
                }
            }
            if (slot < 0) throw new IllegalArgumentException("not carrying " + itemName);
            double dx = tx - folk.getX();
            double dy = ty - folk.getEyeY();
            double dz = tz - folk.getZ();
            double horiz = Math.sqrt(dx * dx + dz * dz);
            float yaw = (float) Math.toDegrees(Math.atan2(-dx, dz));
            float pitch = (float) -Math.toDegrees(Math.atan2(dy, Math.max(horiz, 1e-4)));
            folk.setYRot(yaw);
            folk.setYHeadRot(yaw);
            folk.setXRot(Math.max(-85f, Math.min(85f, pitch)));
            ItemStack split = inv.removeItem(slot, count);
            var dropped = folk.drop(split, true, false);
            folk.swing(InteractionHand.MAIN_HAND, true);
            inv.setChanged();
            result.addProperty("ok", dropped != null);
            result.addProperty("tossed", split.getCount());
            result.addProperty("item", itemName);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Throw a carried Eye of Ender via vanilla useItem and report the spawned EyeOfEnder entity. */
    static String throwEnderEye(FolkPlayer folk) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            var inv = folk.getInventory();
            int slot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(Items.ENDER_EYE)) { slot = i; break; }
            }
            if (slot < 0) throw new IllegalArgumentException("not carrying ender_eye");
            if (slot >= 9) {
                ItemStack tmp = inv.items.get(0);
                inv.items.set(0, inv.items.get(slot));
                inv.items.set(slot, tmp);
                slot = 0;
            }
            inv.selected = slot;
            ItemStack eyeStack = inv.items.get(slot);
            if (folk.isUsingItem()) folk.stopUsingItem();
            var useRes = folk.gameMode.useItem(folk, level, eyeStack, InteractionHand.MAIN_HAND);
            folk.swing(InteractionHand.MAIN_HAND, true);
            inv.setChanged();
            var eyes = level.getEntitiesOfClass(EyeOfEnder.class, folk.getBoundingBox().inflate(8), e -> e.isAlive());
            eyes.sort(Comparator.comparingDouble(e -> folk.distanceToSqr(e)));
            result.addProperty("ok", true);
            result.addProperty("result", useRes.toString());
            result.addProperty("startX", folk.getX());
            result.addProperty("startY", folk.getEyeY());
            result.addProperty("startZ", folk.getZ());
            if (!eyes.isEmpty()) {
                var e = eyes.get(0);
                result.addProperty("entityId", e.getId());
                result.addProperty("x", e.getX());
                result.addProperty("y", e.getY());
                result.addProperty("z", e.getZ());
            }
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Read the current position of a flying EyeOfEnder entity so Nim can compute its real heading vector. */
    static String trackEnderEye(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            int id = JsonParser.parseString(payload).getAsJsonObject().get("id").getAsInt();
            var entity = folk.serverLevel().getEntity(id);
            if (!(entity instanceof EyeOfEnder eye) || !eye.isAlive()) {
                result.addProperty("ok", true);
                result.addProperty("alive", false);
                return result.toString();
            }
            result.addProperty("ok", true);
            result.addProperty("alive", true);
            result.addProperty("x", eye.getX());
            result.addProperty("y", eye.getY());
            result.addProperty("z", eye.getZ());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Scan loaded blocks near the bot for End Portal frames (filled/empty), Silverfish spawners, and active portal blocks. */
    static String inspectEndPortal(FolkPlayer folk, int radius) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            int r = Math.max(4, Math.min(24, radius <= 0 ? 16 : radius));
            ServerLevel level = folk.serverLevel();
            BlockPos center = folk.blockPosition();
            JsonArray frames = new JsonArray();
            JsonArray spawners = new JsonArray();
            int portalBlocks = 0;
            BlockPos.MutableBlockPos cursor = new BlockPos.MutableBlockPos();
            for (int dx = -r; dx <= r; dx++) {
                for (int dz = -r; dz <= r; dz++) {
                    if (!level.hasChunkAt(cursor.set(center.getX() + dx, center.getY(), center.getZ() + dz))) continue;
                    for (int dy = -6; dy <= 6; dy++) {
                        int y = center.getY() + dy;
                        if (y < level.getMinBuildHeight() || y >= level.getMaxBuildHeight()) continue;
                        var state = level.getBlockState(cursor.set(center.getX() + dx, y, center.getZ() + dz));
                        if (state.is(Blocks.END_PORTAL_FRAME)) {
                            JsonObject row = new JsonObject();
                            row.addProperty("x", cursor.getX());
                            row.addProperty("y", cursor.getY());
                            row.addProperty("z", cursor.getZ());
                            row.addProperty("eye", state.hasProperty(EndPortalFrameBlock.HAS_EYE)
                                && state.getValue(EndPortalFrameBlock.HAS_EYE));
                            frames.add(row);
                        } else if (state.is(Blocks.SPAWNER)) {
                            JsonObject row = new JsonObject();
                            row.addProperty("x", cursor.getX());
                            row.addProperty("y", cursor.getY());
                            row.addProperty("z", cursor.getZ());
                            spawners.add(row);
                        } else if (state.is(Blocks.END_PORTAL)) {
                            portalBlocks++;
                        }
                    }
                }
            }
            result.addProperty("ok", true);
            result.add("frames", frames);
            result.add("spawners", spawners);
            result.addProperty("portalBlocks", portalBlocks);
            result.addProperty("active", portalBlocks > 0);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Insert a carried Eye of Ender into an empty End Portal Frame block within normal player reach. */
    static String fillEndFrame(FolkPlayer folk, BlockPos pos) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            if (pos.distSqr(folk.blockPosition()) > 25.0) {
                throw new IllegalArgumentException("end portal frame is out of reach");
            }
            var state = level.getBlockState(pos);
            if (!state.is(Blocks.END_PORTAL_FRAME)) {
                throw new IllegalArgumentException("target block is not an end_portal_frame");
            }
            if (state.hasProperty(EndPortalFrameBlock.HAS_EYE) && state.getValue(EndPortalFrameBlock.HAS_EYE)) {
                result.addProperty("ok", true);
                result.addProperty("alreadyFilled", true);
                result.addProperty("hasEye", true);
                return result.toString();
            }
            var inv = folk.getInventory();
            int slot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(Items.ENDER_EYE)) { slot = i; break; }
            }
            if (slot < 0) throw new IllegalArgumentException("not carrying ender_eye");
            if (slot >= 9) {
                ItemStack tmp = inv.items.get(0);
                inv.items.set(0, inv.items.get(slot));
                inv.items.set(slot, tmp);
                slot = 0;
            }
            inv.selected = slot;
            if (folk.isUsingItem()) folk.stopUsingItem();
            BlockHitResult hit = new BlockHitResult(Vec3.atCenterOf(pos), Direction.UP, pos, false);
            var useRes = folk.gameMode.useItemOn(folk, level, inv.items.get(slot), InteractionHand.MAIN_HAND, hit);
            folk.swing(InteractionHand.MAIN_HAND, true);
            inv.setChanged();
            var after = level.getBlockState(pos);
            boolean hasEye = after.is(Blocks.END_PORTAL_FRAME)
                && after.hasProperty(EndPortalFrameBlock.HAS_EYE)
                && after.getValue(EndPortalFrameBlock.HAS_EYE);
            result.addProperty("ok", true);
            result.addProperty("result", useRes.toString());
            result.addProperty("hasEye", hasEye);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Eat carried safe high-saturation food (or golden_apple when requested/low HP) using vanilla finishUsingItem. */
    static String eatFood(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            boolean preferGoldenApple = false;
            if (payload != null && !payload.isBlank()) {
                JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
                preferGoldenApple = req.has("prefer")
                    && "golden_apple".equalsIgnoreCase(req.get("prefer").getAsString());
            }
            var inv = folk.getInventory();
            int bestSlot = -1;
            int bestScore = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack st = inv.items.get(i);
                if (st.isEmpty() || !st.isEdible()) continue;
                var props = st.getItem().getFoodProperties();
                if (props == null) continue;
                // Skip raw/poisonous foods unless nothing else is safe.
                if (st.is(Items.ROTTEN_FLESH) || st.is(Items.SPIDER_EYE) || st.is(Items.PUFFERFISH)
                        || st.is(Items.POISONOUS_POTATO) || st.is(Items.CHORUS_FRUIT)) {
                    continue;
                }
                boolean isGap = st.is(Items.GOLDEN_APPLE) || st.is(Items.ENCHANTED_GOLDEN_APPLE);
                if (isGap && !preferGoldenApple && folk.getHealth() > 10.0f) continue;
                int score = props.getNutrition() * 10 + Math.round(props.getSaturationModifier() * 20);
                if (isGap && preferGoldenApple) score += 1000;
                if (score > bestScore) {
                    bestScore = score;
                    bestSlot = i;
                }
            }
            if (bestSlot < 0) throw new IllegalArgumentException("no safe food in inventory");
            ItemStack food = inv.items.get(bestSlot);
            boolean canAlways = food.getItem().getFoodProperties().canAlwaysEat();
            if (!canAlways && !folk.canEat(false)) {
                result.addProperty("ok", true);
                result.addProperty("eaten", false);
                result.addProperty("reason", "already full");
                result.addProperty("food", folk.getFoodData().getFoodLevel());
                return result.toString();
            }
            String itemName = BuiltInRegistries.ITEM.getKey(food.getItem()).getPath();
            ItemStack after = food.finishUsingItem(folk.serverLevel(), folk);
            inv.items.set(bestSlot, after);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("eaten", true);
            result.addProperty("item", itemName);
            result.addProperty("food", folk.getFoodData().getFoodLevel());
            result.addProperty("saturation", folk.getFoodData().getSaturationLevel());
            result.addProperty("health", folk.getHealth());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Locate the nearest Overworld village (checking loaded villagers/bells first, then nearest map structure). */
    static String locateVillage(FolkPlayer folk) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            if (level.dimension() != Level.OVERWORLD) {
                throw new IllegalArgumentException("villages only exist in the Overworld");
            }
            var villagers = level.getEntitiesOfClass(net.minecraft.world.entity.npc.Villager.class,
                folk.getBoundingBox().inflate(96), v -> v.isAlive());
            if (!villagers.isEmpty()) {
                villagers.sort(Comparator.comparingDouble(v -> folk.distanceToSqr(v)));
                var v = villagers.get(0);
                result.addProperty("ok", true);
                result.addProperty("source", "loaded_villager");
                result.addProperty("x", v.blockPosition().getX());
                result.addProperty("y", v.blockPosition().getY());
                result.addProperty("z", v.blockPosition().getZ());
                result.addProperty("distance", Math.sqrt(folk.distanceToSqr(v)));
                return result.toString();
            }
            BlockPos found = level.findNearestMapStructure(
                net.minecraft.tags.StructureTags.VILLAGE, folk.blockPosition(), 64, false);
            if (found == null) throw new IllegalArgumentException("no village found within 64 chunks");
            result.addProperty("ok", true);
            result.addProperty("source", "structure_map");
            result.addProperty("x", found.getX());
            result.addProperty("y", folk.blockPosition().getY());
            result.addProperty("z", found.getZ());
            result.addProperty("distance", Math.hypot(found.getX() - folk.getX(), found.getZ() - folk.getZ()));
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Pour a carried water_bucket at feet to extinguish fire in the Overworld, or scoop it back into an empty bucket. */
    static String useWaterBucket(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            if (level.dimension() == Level.NETHER) {
                throw new IllegalArgumentException("water evaporates in the Nether");
            }
            String mode = "place";
            int tx = folk.blockPosition().getX();
            int ty = folk.blockPosition().getY();
            int tz = folk.blockPosition().getZ();
            if (payload != null && !payload.isBlank()) {
                JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
                if (req.has("mode")) mode = req.get("mode").getAsString();
                if (req.has("x") && req.has("y") && req.has("z")) {
                    tx = req.get("x").getAsInt();
                    ty = req.get("y").getAsInt();
                    tz = req.get("z").getAsInt();
                }
            }
            var inv = folk.getInventory();
            BlockPos pos = new BlockPos(tx, ty, tz);
            if ("scoop".equalsIgnoreCase(mode)) {
                int slot = -1;
                for (int i = 0; i < inv.items.size(); i++) {
                    if (inv.items.get(i).is(Items.BUCKET)) { slot = i; break; }
                }
                if (slot < 0) throw new IllegalArgumentException("no empty bucket carried");
                if (!level.getFluidState(pos).is(net.minecraft.world.level.material.Fluids.WATER)
                        || !level.getFluidState(pos).isSource()) {
                    throw new IllegalArgumentException("no water source at target");
                }
                if (folk.distanceToSqr(pos.getX() + 0.5, pos.getY() + 0.5, pos.getZ() + 0.5) > 25.0) {
                    throw new IllegalArgumentException("water source out of reach");
                }
                var state = level.getBlockState(pos);
                if (state.getBlock() instanceof net.minecraft.world.level.block.BucketPickup pickup) {
                    ItemStack filled = pickup.pickupBlock(level, pos, state);
                    if (filled.isEmpty()) throw new IllegalStateException("could not scoop water");
                    inv.items.get(slot).shrink(1);
                    if (inv.items.get(slot).isEmpty()) {
                        inv.items.set(slot, filled);
                    } else if (!inv.add(filled)) {
                        folk.drop(filled, false);
                    }
                    inv.setChanged();
                    result.addProperty("ok", true);
                    result.addProperty("scooped", true);
                    return result.toString();
                }
                throw new IllegalStateException("block is not scoopable");
            }
            int slot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(Items.WATER_BUCKET)) { slot = i; break; }
            }
            if (slot < 0) throw new IllegalArgumentException("no water_bucket carried");
            if (folk.distanceToSqr(pos.getX() + 0.5, pos.getY() + 0.5, pos.getZ() + 0.5) > 25.0) {
                throw new IllegalArgumentException("target out of reach");
            }
            ItemStack st = inv.items.get(slot);
            if (!(st.getItem() instanceof net.minecraft.world.item.BucketItem bucket)) {
                throw new IllegalArgumentException("not a bucket");
            }
            if (!bucket.emptyContents(folk, level, pos, null)) {
                throw new IllegalStateException("could not place water at feet");
            }
            inv.items.set(slot, new ItemStack(Items.BUCKET));
            inv.setChanged();
            folk.clearFire();
            result.addProperty("ok", true);
            result.addProperty("placed", true);
            result.addProperty("x", pos.getX());
            result.addProperty("y", pos.getY());
            result.addProperty("z", pos.getZ());
            result.addProperty("onFire", folk.isOnFire());
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Scan nearby spawnable tiles with blockLight == 0 (plus open doors) for base-security lighting passes. */
    static String findDarkSpots(FolkPlayer folk, int radius) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            ServerLevel level = folk.serverLevel();
            int r = Math.max(4, Math.min(20, radius <= 0 ? 12 : radius));
            BlockPos center = folk.blockPosition();
            java.util.List<BlockPos> candidates = new java.util.ArrayList<>();
            java.util.List<BlockPos> openDoorList = new java.util.ArrayList<>();
            int openDoors = 0;
            for (int dx = -r; dx <= r; dx++) {
                for (int dz = -r; dz <= r; dz++) {
                    for (int dy = -3; dy <= 4; dy++) {
                        BlockPos pos = center.offset(dx, dy, dz);
                        if (!level.hasChunkAt(pos)) continue;
                        var state = level.getBlockState(pos);
                        if (state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock
                                && state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)
                                && state.getValue(net.minecraft.world.level.block.DoorBlock.HALF) == net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER) {
                            openDoors++;
                            if (!state.is(Blocks.IRON_DOOR)) {
                                boolean nearPlate = false;
                                for (Direction dir : Direction.Plane.HORIZONTAL) {
                                    var adj = level.getBlockState(pos.relative(dir));
                                    if (adj.getBlock() instanceof net.minecraft.world.level.block.BasePressurePlateBlock) {
                                        nearPlate = true;
                                        break;
                                    }
                                }
                                if (!nearPlate) openDoorList.add(pos);
                            }
                            continue;
                        }
                        if (!state.isAir() && !state.is(Blocks.SNOW)) continue;
                        if (!level.getBlockState(pos.above()).isAir()) continue;
                        if (level.getBrightness(LightLayer.BLOCK, pos) > 0) continue;
                        BlockPos floorPos = pos.below();
                        var floor = level.getBlockState(floorPos);
                        if (!floor.isFaceSturdy(level, floorPos, Direction.UP)) continue;
                        if (floor.getBlock() instanceof net.minecraft.world.level.block.SlabBlock
                                || floor.getBlock() instanceof net.minecraft.world.level.block.LeavesBlock
                                || floor.getBlock() instanceof net.minecraft.world.level.block.FarmBlock
                                || floor.getBlock() instanceof net.minecraft.world.level.block.BedBlock) {
                            continue;
                        }
                        if (!level.getFluidState(pos).isEmpty() || !level.getFluidState(floorPos).isEmpty()) continue;
                        candidates.add(pos);
                    }
                }
            }
            candidates.sort(Comparator.comparingDouble(p -> folk.distanceToSqr(p.getX() + 0.5, p.getY(), p.getZ() + 0.5)));
            java.util.List<BlockPos> chosen = new java.util.ArrayList<>();
            for (BlockPos c : candidates) {
                boolean tooClose = false;
                for (BlockPos existing : chosen) {
                    if (existing.distManhattan(c) < 9) { tooClose = true; break; }
                }
                if (!tooClose) {
                    chosen.add(c);
                    if (chosen.size() >= 16) break;
                }
            }
            JsonArray spots = new JsonArray();
            for (BlockPos p : chosen) {
                JsonObject row = new JsonObject();
                row.addProperty("x", p.getX());
                row.addProperty("y", p.getY());
                row.addProperty("z", p.getZ());
                spots.add(row);
            }
            openDoorList.sort(Comparator.comparingDouble(p -> folk.distanceToSqr(p.getX() + 0.5, p.getY(), p.getZ() + 0.5)));
            JsonArray openDoorPositions = new JsonArray();
            for (int i = 0; i < Math.min(openDoorList.size(), 8); i++) {
                BlockPos p = openDoorList.get(i);
                JsonObject row = new JsonObject();
                row.addProperty("x", p.getX());
                row.addProperty("y", p.getY());
                row.addProperty("z", p.getZ());
                openDoorPositions.add(row);
            }
            result.addProperty("ok", true);
            result.add("spots", spots);
            result.addProperty("totalDarkTiles", candidates.size());
            result.addProperty("openDoors", openDoors);
            result.add("openDoorPositions", openDoorPositions);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Locate the nearest roofed wooden-door shelter (or open roof cover when allowOpenRoof=true) for tactical retreat. */
    static String findShelter(FolkPlayer folk, int radius, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            boolean allowOpenRoof = false;
            int maxRoofHeight = 5;
            if (payload != null && !payload.isEmpty() && payload.trim().startsWith("{")) {
                try {
                    JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
                    allowOpenRoof = req.has("allowOpenRoof") && req.get("allowOpenRoof").getAsBoolean();
                    if (req.has("maxRoofHeight")) {
                        maxRoofHeight = Math.max(2, Math.min(5, req.get("maxRoofHeight").getAsInt()));
                    }
                } catch (RuntimeException ignored) {}
            }
            ServerLevel level = folk.serverLevel();
            int r = Math.max(4, Math.min(20, radius <= 0 ? 16 : radius));
            BlockPos center = folk.blockPosition();
            var hostiles = level.getEntitiesOfClass(LivingEntity.class, folk.getBoundingBox().inflate(r + 4),
                e -> e instanceof Enemy && e.isAlive() && isAttackable(folk, e));

            BlockPos bestDoor = null;
            BlockPos bestInside = null;
            boolean bestOpen = false;
            double bestScore = Double.MAX_VALUE;

            for (int dx = -r; dx <= r; dx++) {
                for (int dz = -r; dz <= r; dz++) {
                    for (int dy = -2; dy <= 3; dy++) {
                        BlockPos pos = center.offset(dx, dy, dz);
                        if (!level.hasChunkAt(pos)) continue;
                        var state = level.getBlockState(pos);
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock)) continue;
                        if (state.is(Blocks.IRON_DOOR)) continue;
                        if (state.getValue(net.minecraft.world.level.block.DoorBlock.HALF)
                                != net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER) continue;

                        Direction facing = state.getValue(net.minecraft.world.level.block.DoorBlock.FACING);
                        Direction[] axes = {facing, facing.getOpposite()};
                        for (Direction inward : axes) {
                            BlockPos step1 = pos.relative(inward);
                            BlockPos step2 = step1.relative(inward);
                            BlockPos inside = isRoofedWalkable(level, step2) ? step2
                                : (isRoofedWalkable(level, step1) ? step1 : null);
                            if (inside == null) continue;
                            // Reject shelter if a hostile is already inside right next to that interior spot.
                            boolean hostileInside = false;
                            for (var h : hostiles) {
                                if (h.distanceToSqr(inside.getX() + 0.5, inside.getY(), inside.getZ() + 0.5) < 9.0) {
                                    hostileInside = true;
                                    break;
                                }
                            }
                            if (hostileInside) continue;
                            double dist = folk.distanceToSqr(pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5);
                            if (dist < bestScore) {
                                bestScore = dist;
                                bestDoor = pos;
                                bestInside = inside;
                                bestOpen = state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN);
                            }
                        }
                    }
                }
            }

            if (bestDoor == null && allowOpenRoof) {
                double bestRoofScore = Double.MAX_VALUE;
                for (int dx = -r; dx <= r; dx++) {
                    for (int dz = -r; dz <= r; dz++) {
                        for (int dy = -2; dy <= 2; dy++) {
                            BlockPos pos = center.offset(dx, dy, dz);
                            if (!isRoofedWalkable(level, pos, maxRoofHeight)) continue;
                            boolean hostileInside = false;
                            for (var h : hostiles) {
                                if (!(h instanceof Phantom) && !(h instanceof EnderMan)
                                        && h.distanceToSqr(pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5) < 9.0) {
                                    hostileInside = true;
                                    break;
                                }
                            }
                            if (hostileInside) continue;
                            double dist = folk.distanceToSqr(pos.getX() + 0.5, pos.getY(), pos.getZ() + 0.5);
                            if (dist < bestRoofScore) {
                                bestRoofScore = dist;
                                bestInside = pos;
                            }
                        }
                    }
                }
            }

            result.addProperty("ok", true);
            result.addProperty("found", bestInside != null);
            result.addProperty("hasDoor", bestDoor != null);
            if (bestInside != null) {
                if (bestDoor != null) {
                    JsonObject dObj = new JsonObject();
                    dObj.addProperty("x", bestDoor.getX());
                    dObj.addProperty("y", bestDoor.getY());
                    dObj.addProperty("z", bestDoor.getZ());
                    result.add("door", dObj);
                    result.addProperty("open", bestOpen);
                }
                JsonObject iObj = new JsonObject();
                iObj.addProperty("x", bestInside.getX());
                iObj.addProperty("y", bestInside.getY());
                iObj.addProperty("z", bestInside.getZ());
                result.add("inside", iObj);
            }
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    private static boolean isUnderSolidRoof(ServerLevel level, BlockPos pos) {
        return isUnderSolidRoof(level, pos, 5);
    }

    private static boolean isUnderSolidRoof(ServerLevel level, BlockPos pos, int maxRoofHeight) {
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

    private static boolean isRoofedWalkable(ServerLevel level, BlockPos pos) {
        return isRoofedWalkable(level, pos, 5);
    }

    private static boolean isRoofedWalkable(ServerLevel level, BlockPos pos, int maxRoofHeight) {
        if (!level.hasChunkAt(pos)) return false;
        BlockPos below = pos.below();
        if (!level.getBlockState(below).isFaceSturdy(level, below, Direction.UP)) return false;
        if (!level.getBlockState(pos).getCollisionShape(level, pos).isEmpty()) return false;
        if (!level.getBlockState(pos.above()).getCollisionShape(level, pos.above()).isEmpty()) return false;
        if (!level.getFluidState(pos).isEmpty() || !level.getFluidState(below).isEmpty()) return false;
        return isUnderSolidRoof(level, pos, maxRoofHeight);
    }
}
