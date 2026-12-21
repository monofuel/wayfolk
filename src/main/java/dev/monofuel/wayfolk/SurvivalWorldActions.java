package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.Comparator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.monster.EnderMan;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.entity.monster.Monster;
import net.minecraft.world.entity.monster.Phantom;
import net.minecraft.world.entity.projectile.EyeOfEnder;
import net.minecraft.world.item.ArmorItem;
import net.minecraft.world.item.BowItem;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.ShieldItem;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.LightLayer;
import net.minecraft.world.level.block.BedBlock;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.EndPortalFrameBlock;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;

/** Held-item, shelter, lighting, food, bed, End portal, and village survival actions. */
final class SurvivalWorldActions {
    private SurvivalWorldActions() {}

    static String useHeld(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            JsonObject request = JsonParser.parseString(payload).getAsJsonObject();
            if (request.has("release") && request.get("release").getAsBoolean()) {
                folk.stopUsingItem();
                result.addProperty("ok", true);
                return result.toString();
            }
            double requestedSlot = request.get("slot").getAsDouble();
            int slot = (int) requestedSlot;
            if (!Double.isFinite(requestedSlot) || requestedSlot != slot) throw new IllegalArgumentException("hotbar slot must be an integer");
            if (slot < 0 || slot > 8) throw new IllegalArgumentException("item must be in the hotbar");
            ItemStack item = folk.getInventory().getItem(slot);
            if (item.isEmpty() || !BuiltInRegistries.ITEM.getKey(item.getItem()).getPath().equals(request.get("item").getAsString()))
                throw new IllegalArgumentException("the selected item changed");
            if (!(item.getItem() instanceof ArmorItem) && !item.isEdible() && !(item.getItem() instanceof ShieldItem)
                && !(item.getItem() instanceof net.minecraft.world.item.BucketItem)
                && !(item.getItem() instanceof net.minecraft.world.item.FishingRodItem)
                && !(item.getItem() instanceof net.minecraft.world.item.BoatItem)
                && !(item.getItem() instanceof BowItem))
                throw new IllegalArgumentException("that held item has no supported survival use");
            if (folk.isUsingItem() && !(item.getItem() instanceof net.minecraft.world.item.FishingRodItem))
                throw new IllegalArgumentException("an item is already being used");
            folk.getInventory().selected = slot;
            var used = folk.gameMode.useItem(folk, folk.serverLevel(), item, InteractionHand.MAIN_HAND);
            result.addProperty("ok", true);
            result.addProperty("result", used.toString());
            result.addProperty("usingItem", folk.isUsingItem());
            result.add("held", Survival.stack(folk.getMainHandItem()));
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
            result.addProperty("canSleepNow", Survival.canSleepNow(level));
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
                e -> e instanceof Enemy && e.isAlive() && Survival.isAttackable(folk, e));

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
                            BlockPos inside = Survival.isRoofedWalkable(level, step2) ? step2
                                : (Survival.isRoofedWalkable(level, step1) ? step1 : null);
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
                            if (!Survival.isRoofedWalkable(level, pos, maxRoofHeight)) continue;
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
}
