package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.Comparator;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.Mob;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.item.ArmorItem;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.ShieldItem;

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

    private static boolean attackable(FolkPlayer folk,LivingEntity target) {
        if(!(target instanceof Enemy) || !target.isAlive() || target.hasCustomName()) return false;
        boolean neutral=target instanceof net.minecraft.world.entity.NeutralMob
            || target instanceof net.minecraft.world.entity.monster.piglin.Piglin;
        return !neutral || (target instanceof Mob mob && mob.getTarget()==folk);
    }

    private static String inspectCurrent(FolkPlayer folk) {
        JsonObject result=new JsonObject();
        result.addProperty("ok",true);
        result.addProperty("health",folk.getHealth());
        result.addProperty("maxHealth",folk.getMaxHealth());
        result.addProperty("food",folk.getFoodData().getFoodLevel());
        result.addProperty("saturation",folk.getFoodData().getSaturationLevel());
        result.addProperty("usingItem",folk.isUsingItem());
        result.addProperty("attackCharge",folk.getAttackStrengthScale(0));
        result.addProperty("dimension",folk.serverLevel().dimension().location().toString());
        result.addProperty("x",folk.getX()); result.addProperty("y",folk.getY()); result.addProperty("z",folk.getZ());
        result.addProperty("experience",folk.totalExperience);
        result.addProperty("experienceLevel",folk.experienceLevel);
        JsonObject equipment=new JsonObject();
        for(EquipmentSlot slot:EquipmentSlot.values()) equipment.add(slot.getName(),stack(folk.getItemBySlot(slot)));
        result.add("equipment",equipment);
        JsonArray hostiles=new JsonArray();
        var nearby=folk.serverLevel().getEntitiesOfClass(LivingEntity.class,folk.getBoundingBox().inflate(16),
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
            view.addProperty("attackable",attackable(folk,entity));
            view.addProperty("neutral",entity instanceof net.minecraft.world.entity.NeutralMob || entity instanceof net.minecraft.world.entity.monster.piglin.Piglin);
            view.addProperty("distance",folk.distanceTo(entity));
            var target=entity instanceof Mob mob?mob.getTarget():null;
            view.addProperty("target",target==null?0:target.getId());
            hostiles.add(view);
        }
        result.add("hostiles",hostiles);
        result.addProperty("hostiles_truncated",nearby.size()>16);
        result.addProperty("riding",folk.isPassenger());
        if(folk.getVehicle()!=null) {
            result.addProperty("vehicleType",BuiltInRegistries.ENTITY_TYPE.getKey(folk.getVehicle().getType()).getPath());
            result.addProperty("vehicleId",folk.getVehicle().getId());
        }
        JsonArray boats=new JsonArray();
        var nearbyBoats=folk.serverLevel().getEntitiesOfClass(net.minecraft.world.entity.vehicle.Boat.class,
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
        result.addProperty("keepInventory",folk.serverLevel().getGameRules().getBoolean(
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
                && !(item.getItem() instanceof net.minecraft.world.item.BoatItem))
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

    static String attack(FolkPlayer folk,String payload) {
        JsonObject result=new JsonObject();
        result.addProperty("ok",false);
        try {
            int id=JsonParser.parseString(payload).getAsJsonObject().get("id").getAsInt();
            var entity=folk.serverLevel().getEntity(id);
            if(!(entity instanceof LivingEntity target) || !(target instanceof Enemy) || !target.isAlive())
                throw new IllegalArgumentException("the target is not a living hostile mob");
            if(!attackable(folk,target)) throw new IllegalArgumentException("the target is neutral or custom-named; keeping clear");
            if(folk.distanceToSqr(target)>9 || !folk.hasLineOfSight(target))
                throw new IllegalArgumentException("the hostile mob is outside melee sight or reach");
            // A vanilla sword sweep can otherwise hit a nearby player or pet.
            var friendly=folk.serverLevel().getEntitiesOfClass(LivingEntity.class,
                target.getBoundingBox().inflate(1,0.25,1),
                other->other!=folk && !attackable(folk,other) && other.isAlive() && folk.distanceToSqr(other)<9);
            if(!friendly.isEmpty()) throw new IllegalArgumentException("a friendly creature is too close for a safe melee swing");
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
