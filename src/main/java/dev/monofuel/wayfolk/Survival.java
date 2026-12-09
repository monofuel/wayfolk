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
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.Mob;
import net.minecraft.world.entity.NeutralMob;
import net.minecraft.world.entity.monster.Blaze;
import net.minecraft.world.entity.monster.CaveSpider;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.entity.monster.Ghast;
import net.minecraft.world.entity.monster.Pillager;
import net.minecraft.world.entity.monster.Skeleton;
import net.minecraft.world.entity.monster.Spider;
import net.minecraft.world.entity.monster.Stray;
import net.minecraft.world.entity.monster.Vindicator;
import net.minecraft.world.entity.monster.Witch;
import net.minecraft.world.entity.monster.piglin.Piglin;
import net.minecraft.world.entity.monster.piglin.PiglinAi;
import net.minecraft.world.entity.monster.piglin.PiglinBrute;
import net.minecraft.world.entity.projectile.LargeFireball;
import net.minecraft.world.item.ArmorItem;
import net.minecraft.world.item.ArrowItem;
import net.minecraft.world.item.AxeItem;
import net.minecraft.world.item.BowItem;
import net.minecraft.world.item.CrossbowItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.ShieldItem;
import net.minecraft.world.item.TridentItem;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.BedBlock;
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

    static boolean isCreeperSwelling(LivingEntity target) {
        return target instanceof Creeper creeper && (creeper.isIgnited() || creeper.getSwellDir() > 0);
    }

    static boolean isRangedHostile(LivingEntity target) {
        if (target instanceof Skeleton || target instanceof Stray || target instanceof Pillager
                || target instanceof Blaze || target instanceof Ghast || target instanceof Witch) {
            return true;
        }
        if (target instanceof Mob mob) {
            Item held = mob.getMainHandItem().getItem();
            return held instanceof BowItem || held instanceof CrossbowItem || held instanceof TridentItem;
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
        result.addProperty("poisoned",folk.hasEffect(MobEffects.POISON) || folk.hasEffect(MobEffects.WITHER));
        result.addProperty("wearingGold",PiglinAi.isWearingGold(folk));
        result.addProperty("attackCharge",folk.getAttackStrengthScale(0));
        result.addProperty("dimension",level.dimension().location().toString());
        long timeOfDay = level.getDayTime() % 24000L;
        result.addProperty("timeOfDay", timeOfDay);
        result.addProperty("isNight", level.isNight());
        result.addProperty("isThundering", level.isThundering());
        result.addProperty("canSleepNow", canSleepNow(level));
        result.addProperty("isSleeping", folk.isSleeping());
        result.addProperty("hasBedSpawn", folk.getRespawnPosition() != null);
        result.addProperty("x",folk.getX()); result.addProperty("y",folk.getY()); result.addProperty("z",folk.getZ());
        result.addProperty("experience",folk.totalExperience);
        result.addProperty("experienceLevel",folk.experienceLevel);
        JsonObject equipment=new JsonObject();
        for(EquipmentSlot slot:EquipmentSlot.values()) equipment.add(slot.getName(),stack(folk.getItemBySlot(slot)));
        result.add("equipment",equipment);
        JsonArray hostiles=new JsonArray();
        var nearby=level.getEntitiesOfClass(LivingEntity.class,folk.getBoundingBox().inflate(16),
            entity->entity instanceof Enemy && entity.isAlive());
        nearby.sort(Comparator.comparingDouble((LivingEntity entity)->folk.distanceToSqr(entity)));
        for(int i=0;i<Math.min(16,nearby.size());i++) {
            var entity=nearby.get(i);
            JsonObject view=new JsonObject();
            view.addProperty("id",entity.getId());
            view.addProperty("uuid",entity.getUUID().toString());
            view.addProperty("type",BuiltInRegistries.ENTITY_TYPE.getKey(entity.getType()).getPath());
            view.addProperty("x",entity.getX()); view.addProperty("y",entity.getY()); view.addProperty("z",entity.getZ());
            view.addProperty("health",entity.getHealth());
            view.addProperty("visible",folk.hasLineOfSight(entity));
            view.addProperty("attackable",isAttackable(folk,entity));
            view.addProperty("neutral",isNeutralNow(folk,entity));
            view.addProperty("swelling",isCreeperSwelling(entity));
            view.addProperty("ranged",isRangedHostile(entity));
            view.addProperty("axeWielder",isAxeWielder(entity));
            view.addProperty("distance",folk.distanceTo(entity));
            var target=entity instanceof Mob mob?mob.getTarget():null;
            view.addProperty("target",target==null?0:target.getId());
            view.addProperty("targetingMe",target==folk);
            hostiles.add(view);
        }
        result.add("hostiles",hostiles);
        result.addProperty("hostiles_truncated",nearby.size()>16);
        JsonArray fireballs = new JsonArray();
        var nearbyBalls = level.getEntitiesOfClass(LargeFireball.class, folk.getBoundingBox().inflate(16),
            fb -> fb.isAlive());
        nearbyBalls.sort(Comparator.comparingDouble(fb -> folk.distanceToSqr(fb)));
        for (int i = 0; i < Math.min(4, nearbyBalls.size()); i++) {
            var fb = nearbyBalls.get(i);
            JsonObject row = new JsonObject();
            row.addProperty("id", fb.getId());
            row.addProperty("x", fb.getX()); row.addProperty("y", fb.getY()); row.addProperty("z", fb.getZ());
            row.addProperty("distance", folk.distanceTo(fb));
            fireballs.add(row);
        }
        result.add("nearbyFireballs", fireballs);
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
            if (current.is(target)) {
                result.addProperty("ok", true);
                result.addProperty("alreadyEquipped", true);
                return result.toString();
            }
            var inv = folk.getInventory();
            int found = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(target)) {
                    found = i;
                    break;
                }
            }
            if (found < 0) throw new IllegalArgumentException("not carrying " + want);
            ItemStack next = inv.items.get(found).copy();
            inv.items.set(found, current.copy());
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
            if (!(entity instanceof LivingEntity target) || !(target instanceof Enemy) || !target.isAlive()) {
                throw new IllegalArgumentException("target is not a living hostile mob");
            }
            if (!isAttackable(folk, target)) {
                throw new IllegalArgumentException("target is neutral or custom-named");
            }
            double dist = folk.distanceTo(target);
            if (dist > 28.0 || !folk.hasLineOfSight(target)) {
                throw new IllegalArgumentException("target out of bow sight or range");
            }
            var inv = folk.getInventory();
            int bowSlot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).getItem() instanceof BowItem) {
                    bowSlot = i;
                    break;
                }
            }
            if (bowSlot < 0) throw new IllegalArgumentException("no bow in inventory");
            if (bowSlot >= 9) {
                ItemStack swap = inv.items.get(0);
                inv.items.set(0, inv.items.get(bowSlot));
                inv.items.set(bowSlot, swap);
                bowSlot = 0;
            }
            inv.selected = bowSlot;
            ItemStack bow = inv.getItem(bowSlot);
            ItemStack ammo = folk.getProjectile(bow);
            if (ammo.isEmpty()) throw new IllegalArgumentException("no arrows in inventory");

            // Aim with mild vertical arc compensation for arrow gravity.
            Vec3 eye = folk.getEyePosition();
            double dx = target.getX() - eye.x;
            double dz = target.getZ() - eye.z;
            double horiz = Math.hypot(dx, dz);
            double dy = (target.getY() + target.getBbHeight() * 0.55) - eye.y + horiz * 0.045;
            float yaw = (float) Math.toDegrees(Math.atan2(-dx, dz));
            float pitch = (float) Math.toDegrees(-Math.atan2(dy, Math.max(0.01, horiz)));
            folk.setYRot(yaw);
            folk.setYHeadRot(yaw);
            folk.setXRot(Math.max(-89f, Math.min(89f, pitch)));
            if (folk.isUsingItem()) folk.stopUsingItem();

            // Vanilla full-draw release (20 ticks draw => velocity 1.0, consumes ammo & durability).
            int chargeTicks = req.has("charge") ? Math.max(8, Math.min(20, req.get("charge").getAsInt())) : 20;
            ((BowItem) bow.getItem()).releaseUsing(bow, folk.serverLevel(), folk, bow.getUseDuration() - chargeTicks);
            folk.swing(InteractionHand.MAIN_HAND, true);
            inv.setChanged();
            result.addProperty("ok", true);
            result.addProperty("fired", true);
            result.addProperty("distance", dist);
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
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    /** Strike a nearby Ghast fireball within melee reach to deflect it. */
    static String deflectProjectile(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            int id = JsonParser.parseString(payload).getAsJsonObject().get("id").getAsInt();
            var entity = folk.serverLevel().getEntity(id);
            if (!(entity instanceof LargeFireball fb) || !fb.isAlive()) {
                throw new IllegalArgumentException("fireball is gone");
            }
            if (folk.distanceToSqr(fb) > 25.0) {
                throw new IllegalArgumentException("fireball is out of deflection reach");
            }
            if (folk.isUsingItem()) folk.stopUsingItem();
            folk.attack(fb);
            folk.swing(InteractionHand.MAIN_HAND, true);
            result.addProperty("ok", true);
            result.addProperty("deflected", true);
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
            int id=JsonParser.parseString(payload).getAsJsonObject().get("id").getAsInt();
            var entity=folk.serverLevel().getEntity(id);
            if(!(entity instanceof LivingEntity target) || !(target instanceof Enemy) || !target.isAlive())
                throw new IllegalArgumentException("the target is not a living hostile mob");
            if(!isAttackable(folk,target)) throw new IllegalArgumentException("the target is neutral or custom-named; keeping clear");
            if(folk.distanceToSqr(target)>9.5 || !folk.hasLineOfSight(target))
                throw new IllegalArgumentException("the hostile mob is outside melee sight or reach");
            // A vanilla sword sweep can otherwise hit a nearby player or pet.
            var friendly=folk.serverLevel().getEntitiesOfClass(LivingEntity.class,
                target.getBoundingBox().inflate(1,0.25,1),
                other->other!=folk && !isAttackable(folk,other) && other.isAlive() && folk.distanceToSqr(other)<9);
            if(!friendly.isEmpty()) throw new IllegalArgumentException("a friendly creature is too close for a safe melee swing");
            // Lower shield momentarily if currently blocking so the melee strike can execute cleanly.
            if (folk.isUsingItem() && folk.getUseItem().getItem() instanceof ShieldItem) {
                folk.stopUsingItem();
            }
            result.addProperty("ok",true);
            if(folk.isUsingItem() || folk.getAttackStrengthScale(0)<0.9F) {
                result.addProperty("performed",false);
                result.addProperty("reason",folk.isUsingItem()?"using an item":"weapon recharging");
            } else {
                float before=target.getHealth();
                folk.attack(target);
                folk.swing(InteractionHand.MAIN_HAND,true);
                result.addProperty("performed",true);
                result.addProperty("healthBefore",before);
                result.addProperty("healthAfter",target.getHealth());
                result.addProperty("alive",target.isAlive());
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
}
