package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.CompoundContainer;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.entity.AbstractFurnaceBlockEntity;
import net.minecraft.world.level.block.entity.HopperBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.BlockHitResult;

/** Block inspection, interaction, container transfer, tool use, and mining-fact queries for FolkPlayer. */
final class FolkWorldActions {
    private FolkWorldActions() {}

    /** Vanilla digging tools, lowest tier first, checked against an observed block. */
    private static final Item[] HARVEST_TOOLS = {
        Items.WOODEN_PICKAXE, Items.STONE_PICKAXE, Items.IRON_PICKAXE, Items.GOLDEN_PICKAXE, Items.DIAMOND_PICKAXE, Items.NETHERITE_PICKAXE,
        Items.WOODEN_SHOVEL, Items.STONE_SHOVEL, Items.IRON_SHOVEL, Items.GOLDEN_SHOVEL, Items.DIAMOND_SHOVEL, Items.NETHERITE_SHOVEL,
        Items.WOODEN_AXE, Items.STONE_AXE, Items.IRON_AXE, Items.GOLDEN_AXE, Items.DIAMOND_AXE, Items.NETHERITE_AXE,
        Items.WOODEN_HOE, Items.STONE_HOE, Items.IRON_HOE, Items.GOLDEN_HOE, Items.DIAMOND_HOE, Items.NETHERITE_HOE,
    };

    private static int requestInt(JsonObject request, String key) {
        if (!request.has(key) || !request.get(key).isJsonPrimitive() || !request.getAsJsonPrimitive(key).isNumber()) {
            throw new IllegalArgumentException("missing integer: " + key);
        }
        return request.get(key).getAsBigDecimal().intValueExact();
    }

    static String worldRequest(FolkPlayer folk, String kind, String payload) {
        JsonObject result = new JsonObject();
        try {
            if (payload.length() > 4096) throw new IllegalArgumentException("world request too large");
            int depth = 0;
            boolean quoted = false, escaped = false;
            for (char c : payload.toCharArray()) {
                if (quoted) {
                    if (escaped) escaped = false;
                    else if (c == '\\') escaped = true;
                    else if (c == '"') quoted = false;
                } else if (c == '"') quoted = true;
                else if (c == '{' || c == '[') {
                    if (++depth > 4) throw new IllegalArgumentException("world request nesting too deep");
                } else if (c == '}' || c == ']') depth--;
            }
            JsonObject request = JsonParser.parseString(payload).getAsJsonObject();
            ServerLevel level = folk.serverLevel();
            if (kind.equals("inspectLoadedChests")) return LoadedChests.counts(folk, request.get("item").getAsString()).toString();
            if (kind.equals("chestDestinations")) return LoadedChests.destinations(folk).toString();
            if (kind.equals("craftIngredients")) return LoadedChests.ingredients(folk).toString();
            if (kind.equals("wheatPlot")) {
                return LoadedCrops.wheat(level, requestInt(request, "x0"), requestInt(request, "x1"),
                    requestInt(request, "y"), requestInt(request, "z0"), requestInt(request, "z1")).toString();
            }
            BlockPos pos = new BlockPos(requestInt(request, "x"), requestInt(request, "y"), requestInt(request, "z"));
            if (Math.abs((long)pos.getX()) > 30000000 || Math.abs((long)pos.getZ()) > 30000000
                    || level.isOutsideBuildHeight(pos) || !level.hasChunkAt(pos)) {
                throw new IllegalArgumentException("block is outside the loaded world");
            }
            BlockState state = level.getBlockState(pos);
            // Inspection uses resident chunks; writes still need the same real reach below.
            if (!kind.equals("inspect") && pos.distSqr(folk.blockPosition()) > 24 * 24) {
                throw new IllegalArgumentException("block is outside observation range");
            }
            if (kind.equals("interact")) {
                String action = request.get("action").getAsString();
                if (!folk.inReach(pos)) {
                    throw new IllegalArgumentException("interaction target is out of reach");
                }
                BlockHitResult target = Bridge.lookTarget(folk, Bridge.FOLK_REACH);
                if (LoadedChests.reserved(level, pos)) throw new IllegalArgumentException("storage unavailable");
                switch (action) {
                    case "placeBlock" -> PlacementInteraction.placeSurvivalBlock(folk,
                        level, pos, request.get("item").getAsString(),
                        request.has("facing") && !request.get("facing").isJsonNull() ? request.get("facing").getAsString() : "");
                    case "openDoor" -> {
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock)) {
                            throw new IllegalArgumentException("door is missing");
                        }
                        if (!state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)) {
                            BlockHitResult doorHit = target != null && target.getBlockPos().equals(pos)
                                ? target : new BlockHitResult(pos.getCenter(), Direction.NORTH, pos, false);
                            folk.gameMode.useItemOn(folk, level, folk.getMainHandItem(), InteractionHand.MAIN_HAND, doorHit);
                            folk.swing(InteractionHand.MAIN_HAND, true);
                        }
                    }
                    case "closeDoor" -> {
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock)) {
                            throw new IllegalArgumentException("door is missing");
                        }
                        if (state.is(net.minecraft.world.level.block.Blocks.IRON_DOOR)) {
                            throw new IllegalArgumentException("iron door requires redstone");
                        }
                        if (state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)) {
                            BlockHitResult doorHit = target != null && target.getBlockPos().equals(pos)
                                ? target : new BlockHitResult(pos.getCenter(), Direction.NORTH, pos, false);
                            folk.gameMode.useItemOn(folk, level, folk.getMainHandItem(), InteractionHand.MAIN_HAND, doorHit);
                            folk.swing(InteractionHand.MAIN_HAND, true);
                        }
                    }
                    case "setGate" -> {
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock))
                            throw new IllegalArgumentException("the remembered gate is missing");
                        if (!request.has("open") || !request.get("open").isJsonPrimitive() || !request.getAsJsonPrimitive("open").isBoolean())
                            throw new IllegalArgumentException("gate state must be true or false");
                        if (!request.has("block") || !request.get("block").isJsonPrimitive() || !request.getAsJsonPrimitive("block").isString())
                            throw new IllegalArgumentException("the observed gate type is required");
                        String expected = request.get("block").getAsString();
                        var actual = BuiltInRegistries.BLOCK.getKey(state.getBlock());
                        if (!expected.equals(actual.getPath()) && !expected.equals(actual.toString()))
                            throw new IllegalArgumentException("the remembered gate changed");
                        boolean wanted = request.get("open").getAsBoolean();
                        if (wanted && request.has("closedPeers")) {
                            var peers = request.getAsJsonArray("closedPeers");
                            if (peers.isEmpty() || peers.size() > 3) throw new IllegalArgumentException("invalid airlock peer set");
                            for (var element : peers) {
                                var peer = element.getAsJsonObject();
                                var at = new BlockPos(peer.get("x").getAsInt(), peer.get("y").getAsInt(), peer.get("z").getAsInt());
                                if (at.equals(pos) || at.distManhattan(pos) > 8 || !level.hasChunkAt(at))
                                    throw new IllegalArgumentException("airlock peer is outside the observed gate pair");
                                var ps = level.getBlockState(at);
                                var type = BuiltInRegistries.BLOCK.getKey(ps.getBlock());
                                String expectedPeer = peer.get("block").getAsString();
                                if (!(ps.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock)
                                    || (!expectedPeer.equals(type.getPath()) && !expectedPeer.equals(type.toString()))
                                    || ps.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN))
                                    throw new IllegalArgumentException("the other airlock barrier is not closed");
                            }
                        }
                        if (!wanted && state.getValue(net.minecraft.world.level.block.FenceGateBlock.POWERED))
                            throw new IllegalArgumentException("the gate is held open by redstone");
                        if (state.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN) != wanted) {
                            if (!wanted && !level.getEntitiesOfClass(net.minecraft.world.entity.LivingEntity.class,
                                new net.minecraft.world.phys.AABB(pos).expandTowards(0, 0.5, 0), entity -> entity.isAlive()).isEmpty())
                                throw new IllegalArgumentException("the gate opening is occupied");
                            folk.gameMode.useItemOn(folk, level, folk.getMainHandItem(), InteractionHand.MAIN_HAND, target);
                            folk.swing(InteractionHand.MAIN_HAND, true);
                            if (level.getBlockState(pos).getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN) != wanted)
                                throw new IllegalStateException("the gate did not reach the requested state");
                        }
                    }
                    case "ignitePortal" -> PortalInteraction.ignite(folk, level, target, request);
                    case "placeOrdinaryBlock" -> PlacementInteraction.place(folk, level, target, pos, request.getAsJsonObject("placement"));
                    case "transfer" -> result.addProperty("moved", transfer(folk, pos, request));
                    case "dropItem" -> result.addProperty("dropped", dropCarriedItem(folk, request));
                    case "enchant" -> EnchantingActions.enchantAtTable(folk, level, pos, request, result);
                    case "equipArmor" -> {
                        boolean preferGold = (request.has("preferGold") && request.get("preferGold").getAsBoolean())
                            || level.dimension() == Level.NETHER;
                        result.addProperty("equipped", EnchantingActions.equipBestArmor(folk, preferGold));
                    }
                    case "till" -> useToolOnBlock(folk, level, pos, net.minecraft.world.item.HoeItem.class, "hoe");
                    case "path" -> useToolOnBlock(folk, level, pos, net.minecraft.world.item.ShovelItem.class, "shovel");
                    case "harvest" -> {
                        if (!(state.getBlock() instanceof CropBlock crop) || !crop.isMaxAge(state)) {
                            throw new IllegalArgumentException("crop is not mature");
                        }
                        if (!folk.gameMode.destroyBlock(pos)) throw new IllegalStateException("could not harvest crop");
                        folk.swing(InteractionHand.MAIN_HAND, true);
                        result.addProperty("harvested", 1);
                    }
                    case "sign" -> {
                        if (!(level.getBlockEntity(pos) instanceof SignBlockEntity sign) || sign.isWaxed()) {
                            throw new IllegalArgumentException("sign is missing or waxed");
                        }
                        var editor = sign.getPlayerWhoMayEdit();
                        if (editor != null && !editor.equals(folk.getUUID())) throw new IllegalArgumentException("sign is being edited by another player");
                        JsonArray lines = request.getAsJsonArray("lines");
                        if (lines == null || lines.size() != 4) throw new IllegalArgumentException("sign needs four lines");
                        String[] parsed = new String[4];
                        for (int i = 0; i < 4; i++) {
                            if (!lines.get(i).isJsonPrimitive() || !lines.get(i).getAsJsonPrimitive().isString()) {
                                throw new IllegalArgumentException("sign lines must be strings");
                            }
                            String line = lines.get(i).getAsString();
                            if (line.length() > 32 || line.chars().anyMatch(c -> Character.isISOControl(c))) {
                                throw new IllegalArgumentException("sign line too long or contains control characters");
                            }
                            parsed[i] = line;
                        }
                        boolean isWallSign = state.getBlock() instanceof net.minecraft.world.level.block.WallSignBlock
                            || state.getBlock() instanceof net.minecraft.world.level.block.WallHangingSignBlock;
                        boolean front = isWallSign || sign.isFacingFrontText(folk);
                        var frontText = sign.getText(true);
                        for (int i = 0; i < 4; i++) frontText = frontText.setMessage(i, Component.literal(parsed[i]));
                        if (isWallSign) {
                            // Wall signs only expose their front face; always write to front so the sign is never blank.
                            sign.setText(frontText, true);
                        } else {
                            // Standing/hanging signs are readable from both sides; write both front and back.
                            sign.setText(frontText, true);
                            var backText = sign.getText(false);
                            for (int i = 0; i < 4; i++) backText = backText.setMessage(i, Component.literal(parsed[i]));
                            sign.setText(backText, false);
                        }
                        sign.setAllowedPlayerEditor(null);
                        sign.setChanged();
                        level.sendBlockUpdated(pos, state, state, 3);
                        result.addProperty("front", front);
                    }
                    default -> throw new IllegalArgumentException("unknown world interaction");
                }
                state = level.getBlockState(pos);
            }
            result.addProperty("ok", true);
            result.addProperty("block", BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath());
            if (kind.equals("inspect")) CropObservations.addCaneSupport(result, level, pos, state);
            if (state.hasProperty(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING)) {
                result.addProperty("facing", state.getValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING).getSerializedName());
            }
            result.addProperty("light", level.getMaxLocalRawBrightness(pos));
            if (state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock) {
                result.addProperty("open", state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN));
            }
            if (state.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock) {
                result.addProperty("open", state.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN));
                result.addProperty("powered", state.getValue(net.minecraft.world.level.block.FenceGateBlock.POWERED));
            }
            if (state.getBlock() instanceof net.minecraft.world.level.block.SlabBlock) {
                result.addProperty("slabType", state.getValue(net.minecraft.world.level.block.SlabBlock.TYPE).getSerializedName());
                result.addProperty("waterlogged", state.getValue(net.minecraft.world.level.block.SlabBlock.WATERLOGGED));
            }
            if (state.getBlock() instanceof CropBlock crop) {
                result.addProperty("age", crop.getAge(state));
                result.addProperty("maxAge", crop.getMaxAge());
            }
            var eyes = folk.getEyePosition();
            var targetPoint = net.minecraft.world.phys.Vec3.atCenterOf(pos);
            boolean visibilityKnown = Queries.loadedSightPath(level, eyes, targetPoint);
            result.addProperty("visibilityKnown", visibilityKnown);
            if (visibilityKnown) {
                var sight = level.clip(new net.minecraft.world.level.ClipContext(eyes, targetPoint,
                    net.minecraft.world.level.ClipContext.Block.COLLIDER, net.minecraft.world.level.ClipContext.Fluid.NONE, folk));
                result.addProperty("visible", sight.getType() == net.minecraft.world.phys.HitResult.Type.MISS || sight.getBlockPos().equals(pos));
            } else {
                result.addProperty("visible", false);
            }
            if (state.isAir()) BlockHazards.observe(result, level, pos, state);
            if (state.is(net.minecraftforge.common.Tags.Blocks.ORES) || state.is(Blocks.OBSIDIAN) ||
                    state.is(Blocks.STONE) || state.is(Blocks.DEEPSLATE) || state.is(Blocks.GRANITE) || state.is(Blocks.DIORITE) ||
                    state.is(Blocks.ANDESITE) || state.is(Blocks.TUFF) || state.is(Blocks.DIRT) || state.is(Blocks.GRASS_BLOCK) ||
                    state.is(Blocks.COARSE_DIRT) || state.is(Blocks.ROOTED_DIRT) || state.is(Blocks.PODZOL) || state.is(Blocks.MYCELIUM))
                addMiningFacts(folk, result, level, pos, state);
            if (level.getBlockEntity(pos) instanceof AbstractFurnaceBlockEntity furnace) {
                var data = furnace.saveWithFullMetadata();
                result.addProperty("burnTicks", Math.max(0, data.getShort("BurnTime")));
                result.addProperty("cookTicks", Math.max(0, data.getShort("CookTime")));
                result.addProperty("cookTotalTicks", Math.max(0, data.getShort("CookTimeTotal")));
                var fuel = furnace.getItem(1);
                result.addProperty("storedFuelTicks", Math.max(0, net.minecraftforge.common.ForgeHooks.getBurnTime(fuel, net.minecraft.world.item.crafting.RecipeType.SMELTING)) * fuel.getCount());
            }
            Container container = LoadedChests.container(level, pos, kind.equals("inspect"));
            if (container != null) {
                result.addProperty("containerSlots", container.getContainerSize());
                // Vanilla only returns a CompoundContainer for a connected pair.
                if (kind.equals("inspect") && container instanceof CompoundContainer
                        && state.getBlock() instanceof ChestBlock) {
                    BlockPos peer = pos.relative(ChestBlock.getConnectedDirection(state));
                    JsonObject otherHalf = new JsonObject();
                    otherHalf.addProperty("x", peer.getX());
                    otherHalf.addProperty("y", peer.getY());
                    otherHalf.addProperty("z", peer.getZ());
                    result.add("chestPeer", otherHalf);
                }
                JsonArray items = new JsonArray();
                for (int i = 0; i < Math.min(container.getContainerSize(), Bridge.MAX_CONTAINER_SLOTS); i++) {
                    ItemStack stack = container.getItem(i);
                    if (stack.isEmpty()) continue;
                    JsonObject entry = new JsonObject();
                    entry.addProperty("slot", i);
                    entry.addProperty("item", BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath());
                    entry.addProperty("count", stack.getCount());
                    entry.addProperty("maxCount", stack.getMaxStackSize());
                    entry.addProperty("damage", stack.getDamageValue());
                    entry.addProperty("maxDamage", stack.getMaxDamage());
                    entry.addProperty("custom", Survival.custom(stack));
                    entry.addProperty("food", stack.isEdible() && BuiltInRegistries.ITEM.getKey(stack.getItem()).getNamespace().equals("minecraft"));
                    items.add(entry);
                }
                result.add("items", items);
                if (kind.equals("inspect") && (state.is(Blocks.CHEST) || state.is(Blocks.TRAPPED_CHEST))
                    && request.has("labelSide") && request.get("labelSide").isJsonPrimitive()
                    && request.getAsJsonPrimitive("labelSide").isString()) {
                    Direction side = Direction.byName(request.get("labelSide").getAsString());
                    if (side != null && pos.relative(side).distSqr(folk.blockPosition()) <= 24 * 24)
                        LoadedChests.addLabel(result, level, pos, side);
                }
            }
            if (level.getBlockEntity(pos) instanceof SignBlockEntity sign) {
                JsonArray front = new JsonArray(), back = new JsonArray();
                for (int i = 0; i < 4; i++) {
                    front.add(sign.getFrontText().getMessage(i, false).getString());
                    back.add(sign.getBackText().getMessage(i, false).getString());
                }
                result.add("front", front); result.add("back", back);
            }
        } catch (RuntimeException e) {
            result = new JsonObject();
            result.addProperty("ok", false);
            result.addProperty("error", e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage());
        }
        return result.toString();
    }

    /**
     * Mining facts for an observed ore or obsidian: its actual forge ore
     * kinds, which plain vanilla tools the game accepts for its drops, the item
     * identities its loot table yields with such a tool, and whether removing
     * it could release fluid, drop a falling block or detach a neighbour.
     * These are server observations; Lua never guesses tool or drop rules.
     */
    private static void addMiningFacts(FolkPlayer folk, JsonObject result, ServerLevel level, BlockPos pos, BlockState state) {
        // Obsidian is an explicit mining resource, not a forge ore. Keep the
        // existing tool/drop fact keys; neither identity nor tool rules are guessed.
        result.addProperty("ore", state.is(net.minecraftforge.common.Tags.Blocks.ORES));
        JsonArray kinds = new JsonArray();
        state.getTags().forEach(tag -> {
            ResourceLocation id = tag.location();
            if (id.getNamespace().equals("forge") && id.getPath().startsWith("ores/")) kinds.add(id.getPath().substring(5));
        });
        result.add("oreKinds", kinds);
        boolean requires = state.requiresCorrectToolForDrops();
        result.addProperty("requiresTool", requires);
        JsonArray harvest = new JsonArray();
        ItemStack sample = ItemStack.EMPTY;
        for (Item tool : HARVEST_TOOLS) {
            ItemStack stack = new ItemStack(tool);
            if (stack.isCorrectToolForDrops(state)) {
                harvest.add(BuiltInRegistries.ITEM.getKey(tool).getPath());
                if (sample.isEmpty()) sample = stack;
            }
        }
        result.add("harvestTools", harvest);
        if (!requires || !sample.isEmpty()) {
            JsonArray drops = new JsonArray();
            var loot = new net.minecraft.world.level.storage.loot.LootParams.Builder(level)
                .withParameter(net.minecraft.world.level.storage.loot.parameters.LootContextParams.BLOCK_STATE, state)
                .withParameter(net.minecraft.world.level.storage.loot.parameters.LootContextParams.ORIGIN, net.minecraft.world.phys.Vec3.atCenterOf(pos))
                .withParameter(net.minecraft.world.level.storage.loot.parameters.LootContextParams.TOOL, requires ? sample : ItemStack.EMPTY)
                .withOptionalParameter(net.minecraft.world.level.storage.loot.parameters.LootContextParams.BLOCK_ENTITY, level.getBlockEntity(pos))
                .withOptionalParameter(net.minecraft.world.level.storage.loot.parameters.LootContextParams.THIS_ENTITY, folk)
                .create(net.minecraft.world.level.storage.loot.parameters.LootContextParamSets.BLOCK);
            // A read must not advance the world's loot RNG. This private,
            // fixed seed samples identities only; actual mining supplies yield.
            var table = level.getServer().getLootData().getLootTable(state.getBlock().getLootTable());
            for (ItemStack drop : table.getRandomItems(loot, 1L)) {
                var id = new com.google.gson.JsonPrimitive(BuiltInRegistries.ITEM.getKey(drop.getItem()).getPath());
                if (!drop.isEmpty() && !drops.contains(id)) drops.add(id);
            }
            result.add("oreDrops", drops);
        }
        result.addProperty("oreItem", BuiltInRegistries.ITEM.getKey(state.getBlock().asItem()).getPath());
        BlockHazards.observe(result, level, pos, state);
    }

    private static int transfer(FolkPlayer folk, BlockPos pos, JsonObject request) {
        Container container = FolkPlayer.containerAt(folk.serverLevel(), pos);
        if (container == null) throw new IllegalArgumentException("target is not a container");
        ResourceLocation key = ResourceLocation.tryParse(request.get("item").getAsString());
        if (key == null || !BuiltInRegistries.ITEM.containsKey(key)) throw new IllegalArgumentException("unknown transfer item");
        Item item = BuiltInRegistries.ITEM.get(key);
        if (item == Items.AIR) throw new IllegalArgumentException("cannot transfer air");
        int remaining = requestInt(request, "count"), moved = 0;
        boolean outputTaken = false;
        if (remaining < 1 || remaining > 64) throw new IllegalArgumentException("transfer count must be between one and 64");
        int slot = request.has("slot") ? requestInt(request, "slot") : -1;
        if (slot < -1 || slot >= container.getContainerSize()) throw new IllegalArgumentException("invalid container slot");
        boolean withdraw = switch (request.get("direction").getAsString()) {
            case "withdraw" -> true;
            case "deposit" -> false;
            default -> throw new IllegalArgumentException("invalid transfer direction");
        };
        int fromSlot = request.has("fromSlot") ? requestInt(request, "fromSlot") : -1;
        if (fromSlot < -1 || fromSlot >= folk.getInventory().items.size() || (withdraw && fromSlot != -1)) {
            throw new IllegalArgumentException("invalid carried source slot");
        }
        boolean requirePlain = false;
        if (request.has("requirePlain")) {
            var flag = request.get("requirePlain");
            if (!flag.isJsonPrimitive() || !flag.getAsJsonPrimitive().isBoolean()) {
                throw new IllegalArgumentException("ordinary-stack filter must be a boolean");
            }
            requirePlain = flag.getAsBoolean();
        }
        if (requirePlain && (withdraw ? slot : fromSlot) < 0) {
            throw new IllegalArgumentException("ordinary transfer needs an exact source slot");
        }
        for (int i = 0; i < (withdraw ? container.getContainerSize() : folk.getInventory().items.size()) && remaining > 0; i++) {
            if (withdraw && slot >= 0 && i != slot) continue;
            if (!withdraw && fromSlot >= 0 && i != fromSlot) continue;
            ItemStack source = withdraw ? container.getItem(i) : folk.getInventory().items.get(i);
            if (!source.is(item) || (requirePlain && Survival.custom(source))) {
                if (requirePlain) throw new IllegalArgumentException("the selected ordinary source changed; stock was left in place");
                continue;
            }
            ItemStack moving = source.copy();
            int offered = Math.min(remaining, source.getCount());
            moving.setCount(offered);
            if (withdraw) folk.getInventory().add(moving);
            else if (slot < 0) moving = HopperBlockEntity.addItem(null, container, moving, null);
            else if (container.canPlaceItem(slot, moving)) {
                ItemStack destination = container.getItem(slot);
                int limit = Math.min(container.getMaxStackSize(), moving.getMaxStackSize());
                int accepted = destination.isEmpty() ? Math.min(limit, offered)
                    : ItemStack.isSameItemSameTags(destination, moving) ? Math.min(limit - destination.getCount(), offered) : 0;
                if (accepted > 0) {
                    if (destination.isEmpty()) { ItemStack inserted = moving.copy(); inserted.setCount(accepted); container.setItem(slot, inserted); }
                    else destination.grow(accepted);
                    moving.shrink(accepted);
                }
            }
            int accepted = offered - moving.getCount();
            if (withdraw && i == 2 && accepted > 0) outputTaken = true;
            source.shrink(accepted);
            remaining -= accepted; moved += accepted;
        }
        container.setChanged();
        if (moved > 0) {
            folk.getInventory().setChanged();
            if (outputTaken && container instanceof AbstractFurnaceBlockEntity furnace) furnace.awardUsedRecipesAndPopExperience(folk);
            folk.swing(InteractionHand.MAIN_HAND, true);
        }
        return moved;
    }

    /**
     * Tosses carried items forward along the folk's look direction, like a
     * player pressing Q to hand an item to a friend.
     */
    private static int dropCarriedItem(FolkPlayer folk, JsonObject request) {
        if (!request.has("item")) throw new IllegalArgumentException("dropItem requires item");
        String itemName = request.get("item").getAsString();
        int want = Math.max(1, request.has("count") ? request.get("count").getAsInt() : 1);
        ResourceLocation id = ResourceLocation.tryParse(itemName.contains(":") ? itemName : "minecraft:" + itemName);
        if (id == null) return 0;
        Item target = BuiltInRegistries.ITEM.get(id);
        if (target == Items.AIR) return 0;
        int dropped = 0;
        Inventory inv = folk.getInventory();
        for (int i = 0; i < inv.getContainerSize() && dropped < want; i++) {
            ItemStack stack = inv.getItem(i);
            if (stack.isEmpty() || stack.getItem() != target) continue;
            int take = Math.min(want - dropped, stack.getCount());
            ItemStack part = stack.split(take);
            if (folk.drop(part, false, true) != null) {
                dropped += take;
                folk.swing(InteractionHand.MAIN_HAND, true);
            }
        }
        if (dropped > 0) inv.setChanged();
        return dropped;
    }

    /** Uses a carried hoe or shovel on the top face of a ground block (tilling farmland or creating dirt_path). */
    private static void useToolOnBlock(FolkPlayer folk, ServerLevel level, BlockPos pos, Class<?> toolClass, String toolLabel) {
        Inventory inv = folk.getInventory();
        int slot = -1;
        for (int i = 0; i < inv.items.size(); i++) {
            ItemStack s = inv.items.get(i);
            if (!s.isEmpty() && toolClass.isInstance(s.getItem())) {
                slot = i;
                break;
            }
        }
        if (slot < 0) throw new IllegalArgumentException("missing " + toolLabel + " in inventory");
        if (slot >= Inventory.getSelectionSize()) {
            ItemStack swap = inv.items.get(0);
            inv.items.set(0, inv.items.get(slot));
            inv.items.set(slot, swap);
            slot = 0;
        }
        inv.selected = slot;
        BlockPos abovePos = pos.above();
        BlockState aboveState = level.getBlockState(abovePos);
        if (!aboveState.isAir() && aboveState.canBeReplaced() && aboveState.getFluidState().isEmpty()) {
            folk.gameMode.destroyBlock(abovePos);
        }
        BlockHitResult hit = new BlockHitResult(
            net.minecraft.world.phys.Vec3.atCenterOf(pos).add(0, 0.5, 0), Direction.UP, pos, false);
        folk.gameMode.useItemOn(folk, level, inv.getItem(slot), InteractionHand.MAIN_HAND, hit);
        folk.swing(InteractionHand.MAIN_HAND, true);
    }
}
