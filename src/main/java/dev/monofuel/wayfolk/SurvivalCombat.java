package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.boss.enderdragon.EndCrystal;
import net.minecraft.world.entity.boss.enderdragon.EnderDragon;
import net.minecraft.world.entity.boss.wither.WitherBoss;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.entity.monster.warden.Warden;
import net.minecraft.world.entity.projectile.LargeFireball;
import net.minecraft.world.entity.projectile.ShulkerBullet;
import net.minecraft.world.entity.projectile.ThrownEnderpearl;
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
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;

/** Combat, shield, projectile, potion, and emergency escape actions for FolkPlayer. */
final class SurvivalCombat {
    private SurvivalCombat() {}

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
                if (!Survival.isAttackable(folk, living)) {
                    throw new IllegalArgumentException("target is neutral or custom-named");
                }
                target = living;
            }
            double dist = folk.distanceTo(target);
            double maxBowDist = (isCrystal || target instanceof EnderDragon) ? 46.0 : 28.0;
            if (dist > maxBowDist || !folk.hasLineOfSight(target)) {
                throw new IllegalArgumentException("target out of bow sight or range");
            }
            if (Survival.hasFriendlyInLineOfFire(folk, target)) {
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

    static String attack(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject req = JsonParser.parseString(payload).getAsJsonObject();
            int id = req.get("id").getAsInt();
            boolean provoke = req.has("provoke") && req.get("provoke").getAsBoolean();
            var entity = folk.serverLevel().getEntity(id);
            if (!(entity instanceof LivingEntity target) || !(target instanceof Enemy) || !target.isAlive())
                throw new IllegalArgumentException("the target is not a living hostile mob");
            if (target instanceof Warden) {
                throw new IllegalArgumentException("refusing to provoke a Warden; sneak away silently");
            }
            boolean allowProvoke = provoke && target instanceof EnderMan && !target.hasCustomName();
            if (!Survival.isAttackable(folk, target) && !allowProvoke)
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
            if (edgeDist > 3.15 || !hasSight)
                throw new IllegalArgumentException("the hostile mob is outside melee sight or reach");
            // Prevent vanilla sword horizontal sweep cleave from clipping adjacent Villagers, neutral Iron Golems,
            // tamed pets, or players: a vanilla sprinting strike sets flag1=true -> flag3=false (zero sweep cleave)
            // while still landing full single-target damage and knocking the hostile away from the ally.
            var friendly = folk.serverLevel().getEntitiesOfClass(LivingEntity.class,
                target.getBoundingBox().inflate(1.25, 0.45, 1.25),
                other -> other != target && Survival.isProtectedFriendly(folk, other) && folk.distanceToSqr(other) < 10.25);
            boolean suppressSweep = !friendly.isEmpty() && folk.getMainHandItem().getItem() instanceof SwordItem;
            // Lower shield momentarily if currently blocking so the melee strike can execute cleanly.
            if (folk.isUsingItem() && folk.getUseItem().getItem() instanceof ShieldItem) {
                folk.stopUsingItem();
            }
            result.addProperty("ok", true);
            if (folk.isUsingItem() || folk.getAttackStrengthScale(0) < 0.9F) {
                result.addProperty("performed", false);
                result.addProperty("reason", folk.isUsingItem() ? "using an item" : "weapon recharging");
                result.addProperty("attackCharge", folk.getAttackStrengthScale(0));
            } else {
                float before = target.getHealth();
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
                folk.swing(InteractionHand.MAIN_HAND, true);
                result.addProperty("performed", true);
                result.addProperty("sweepSuppressed", suppressSweep);
                result.addProperty("healthBefore", before);
                result.addProperty("healthAfter", target.getHealth());
                result.addProperty("alive", target.isAlive());
                result.addProperty("attackCharge", folk.getAttackStrengthScale(0));
            }
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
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
}
