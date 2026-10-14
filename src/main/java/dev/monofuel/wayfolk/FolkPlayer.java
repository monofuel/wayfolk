package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.nio.ByteBuffer;
import net.minecraft.core.BlockPos;
import net.minecraft.core.RegistryAccess;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.network.protocol.game.ServerboundPlayerActionPacket;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.RecipeType;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.entity.AbstractFurnaceBlockEntity;
import net.minecraft.world.level.block.entity.HopperBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.BlockHitResult;

/**
 * A server-side player with no client. The server simulates its movement:
 * it is ticked like a connected player would be, and its inputs come from
 * the Nim action buffer instead of movement packets.
 */
public class FolkPlayer extends ServerPlayer {
    private static final int SWING_EVERY_TICKS = 4;

    /** Action slot written by Nim for this folk, or -1 before the first snapshot. */
    int slot = -1;

    private BlockPos miningPos;
    private float miningProgress;
    private int miningTicks;
    private int actionSequence;

    public FolkPlayer(MinecraftServer server, ServerLevel level, GameProfile profile) {
        super(server, level, profile);
    }

    @Override
    public boolean isControlledByLocalInstance() {
        return true;
    }

    @Override
    public void tick() {
        applyActions();
        super.tick();
        doTick();
    }

    float miningProgress() {
        return miningProgress;
    }

    private void applyActions() {
        ByteBuffer actions = Bridge.actions();
        if (slot < 0 || actions == null) {
            neutralize();
            return;
        }
        int a = slot * Bridge.ACTION_SLOT_SIZE;
        float yaw = actions.getFloat(a + Bridge.ACTION_YAW);
        float pitch = actions.getFloat(a + Bridge.ACTION_PITCH);
        float forward = actions.getFloat(a + Bridge.ACTION_FORWARD);
        float strafe = actions.getFloat(a + Bridge.ACTION_STRAFE);
        if (!Float.isFinite(yaw) || !Float.isFinite(pitch) || !Float.isFinite(forward)
                || !Float.isFinite(strafe) || Math.abs(pitch) > 90 || Math.abs(forward) > 1 || Math.abs(strafe) > 1) {
            neutralize();
            return;
        }
        zza = forward;
        xxa = strafe;
        setYRot(yaw);
        setYHeadRot(yaw);
        setYBodyRot(yaw);
        setXRot(pitch);
        setJumping(actions.get(a + Bridge.ACTION_JUMP) != 0);
        setSprinting(actions.get(a + Bridge.ACTION_SPRINT) != 0);
        setShiftKeyDown(actions.get(a + Bridge.ACTION_SNEAK) != 0);

        int swapFrom = actions.get(a + Bridge.ACTION_SWAP_FROM);
        int swapTo = actions.get(a + Bridge.ACTION_SWAP_TO);
        if (swapFrom >= 0 && swapFrom < getInventory().items.size() && swapTo >= 0
                && swapTo < Inventory.getSelectionSize() && swapFrom != swapTo) {
            ItemStack from = getInventory().items.get(swapFrom);
            getInventory().items.set(swapFrom, getInventory().items.get(swapTo));
            getInventory().items.set(swapTo, from);
        }
        int select = actions.get(a + Bridge.ACTION_SELECT_SLOT);
        if (select >= 0 && select < Inventory.getSelectionSize()) {
            getInventory().selected = select;
        }

        BlockHitResult target = Bridge.lookTarget(this, Bridge.FOLK_REACH);
        if (actions.get(a + Bridge.ACTION_MINE) != 0 && target != null) {
            mine(target);
        } else {
            stopMining();
        }
        if (actions.get(a + Bridge.ACTION_USE) != 0 && target != null) {
            gameMode.useItemOn(this, serverLevel(), getMainHandItem(), InteractionHand.MAIN_HAND, target);
            swing(InteractionHand.MAIN_HAND, true);
        }
        if (actions.get(a + Bridge.ACTION_DEPOSIT) != 0 && target != null) {
            deposit(target.getBlockPos(), actions.getInt(a + Bridge.ACTION_DEPOSIT_ITEM));
        }
        if (actions.get(a + Bridge.ACTION_WITHDRAW) != 0 && target != null) {
            withdraw(target.getBlockPos(), actions.getInt(a + Bridge.ACTION_WITHDRAW_ITEM));
        }
        if (actions.get(a + Bridge.ACTION_CRAFT) != 0) {
            craft(actions.getInt(a + Bridge.ACTION_CRAFT_ITEM));
        }
    }

    void neutralize() {
        zza = 0;
        xxa = 0;
        setJumping(false);
        setSprinting(false);
        setShiftKeyDown(false);
        stopMining();
    }

    public boolean inputsNeutral() {
        return zza == 0 && xxa == 0 && !jumping && !isSprinting() && !isShiftKeyDown();
    }

    /** Keeps breaking the looked-at block with survival timing. */
    private void mine(BlockHitResult target) {
        BlockPos pos = target.getBlockPos();
        if (!pos.equals(miningPos)) {
            stopMining();
            miningPos = pos;
            miningProgress = 0;
            miningTicks = 0;
            gameMode.handleBlockBreakAction(pos, ServerboundPlayerActionPacket.Action.START_DESTROY_BLOCK,
                target.getDirection(), serverLevel().getMaxBuildHeight(), ++actionSequence);
        }
        BlockState state = serverLevel().getBlockState(pos);
        if (state.isAir()) {
            miningPos = null;
            miningProgress = 0;
            return;
        }
        miningProgress += state.getDestroyProgress(this, serverLevel(), pos);
        if (miningTicks++ % SWING_EVERY_TICKS == 0) {
            swing(InteractionHand.MAIN_HAND, true);
        }
        if (miningProgress >= 1) {
            gameMode.handleBlockBreakAction(pos, ServerboundPlayerActionPacket.Action.STOP_DESTROY_BLOCK,
                target.getDirection(), serverLevel().getMaxBuildHeight(), ++actionSequence);
            miningPos = null;
            miningProgress = 0;
        }
    }

    private void stopMining() {
        if (miningPos != null) {
            gameMode.handleBlockBreakAction(miningPos, ServerboundPlayerActionPacket.Action.ABORT_DESTROY_BLOCK,
                net.minecraft.core.Direction.UP, serverLevel().getMaxBuildHeight(), ++actionSequence);
        }
        miningPos = null;
        miningProgress = 0;
    }

    /** The container (double chests combined) at pos, or null. */
    static Container containerAt(ServerLevel level, BlockPos pos) {
        BlockState state = level.getBlockState(pos);
        if (state.getBlock() instanceof ChestBlock chest) {
            return ChestBlock.getContainer(chest, state, level, pos, true);
        }
        return level.getBlockEntity(pos) instanceof Container c ? c : null;
    }

    private boolean inReach(BlockPos pos) {
        double r = Bridge.FOLK_REACH + 1;
        return getEyePosition().distanceToSqr(pos.getCenter()) <= r * r;
    }

    /** Moves matching stacks (item id, 0 = any) into the container at pos. */
    private void deposit(BlockPos pos, int itemId) {
        Container container = inReach(pos) ? containerAt(serverLevel(), pos) : null;
        if (container == null) {
            return;
        }
        Inventory inventory = getInventory();
        for (int i = 0; i < inventory.items.size(); i++) {
            ItemStack stack = inventory.items.get(i);
            if (stack.isEmpty() || (itemId != 0 && BuiltInRegistries.ITEM.getId(stack.getItem()) != itemId)) {
                continue;
            }
            inventory.items.set(i, HopperBlockEntity.addItem(null, container, stack, null));
        }
        container.setChanged();
        swing(InteractionHand.MAIN_HAND, true);
    }

    /** Moves matching stacks (item id, 0 = any) from the container at pos into the inventory. */
    private void withdraw(BlockPos pos, int itemId) {
        Container container = inReach(pos) ? containerAt(serverLevel(), pos) : null;
        if (container == null) {
            return;
        }
        for (int i = 0; i < container.getContainerSize(); i++) {
            ItemStack stack = container.getItem(i);
            if (stack.isEmpty() || (itemId != 0 && BuiltInRegistries.ITEM.getId(stack.getItem()) != itemId)) {
                continue;
            }
            ItemStack moving = stack.copy();
            getInventory().add(moving);
            container.setItem(i, moving);
        }
        container.setChanged();
        swing(InteractionHand.MAIN_HAND, true);
    }

    private boolean craftingTableInReach() {
        BlockPos eye = BlockPos.containing(getEyePosition());
        int r = (int) Math.ceil(Bridge.FOLK_REACH);
        for (BlockPos p : BlockPos.betweenClosed(eye.offset(-r, -r, -r), eye.offset(r, r, r))) {
            if (serverLevel().getBlockState(p).is(Blocks.CRAFTING_TABLE) && inReach(p)) {
                return true;
            }
        }
        return false;
    }

    private static int requestInt(JsonObject request, String key) {
        if (!request.has(key) || !request.get(key).isJsonPrimitive() || !request.getAsJsonPrimitive(key).isNumber()) {
            throw new IllegalArgumentException("missing integer: " + key);
        }
        return request.get(key).getAsBigDecimal().intValueExact();
    }

    String worldRequest(String kind, String payload) {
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
            BlockPos pos = new BlockPos(requestInt(request, "x"), requestInt(request, "y"), requestInt(request, "z"));
            ServerLevel level = serverLevel();
            if (Math.abs((long)pos.getX()) > 30000000 || Math.abs((long)pos.getZ()) > 30000000
                    || level.isOutsideBuildHeight(pos) || pos.distSqr(blockPosition()) > 24 * 24 || !level.hasChunkAt(pos)) {
                throw new IllegalArgumentException("block unavailable or outside observation range");
            }
            BlockState state = level.getBlockState(pos);
            if (kind.equals("interact")) {
                BlockHitResult target = Bridge.lookTarget(this, Bridge.FOLK_REACH);
                if (target == null || !target.getBlockPos().equals(pos)) throw new IllegalArgumentException("interaction target is not in sight and reach");
                switch (request.get("action").getAsString()) {
                    case "transfer" -> result.addProperty("moved", transfer(pos, request));
                    case "harvest" -> {
                        if (!(state.getBlock() instanceof CropBlock crop) || !crop.isMaxAge(state)) {
                            throw new IllegalArgumentException("crop is not mature");
                        }
                        if (!gameMode.destroyBlock(pos)) throw new IllegalStateException("could not harvest crop");
                        swing(InteractionHand.MAIN_HAND, true);
                        result.addProperty("harvested", 1);
                    }
                    case "sign" -> {
                        if (!(level.getBlockEntity(pos) instanceof SignBlockEntity sign) || sign.isWaxed()) {
                            throw new IllegalArgumentException("sign is missing or waxed");
                        }
                        var editor = sign.getPlayerWhoMayEdit();
                        if (editor != null && !editor.equals(getUUID())) throw new IllegalArgumentException("sign is being edited by another player");
                        JsonArray lines = request.getAsJsonArray("lines");
                        if (lines == null || lines.size() != 4) throw new IllegalArgumentException("sign needs four lines");
                        boolean front = sign.isFacingFrontText(this);
                        var text = sign.getText(front);
                        for (int i = 0; i < 4; i++) {
                            if (!lines.get(i).isJsonPrimitive() || !lines.get(i).getAsJsonPrimitive().isString()) {
                                throw new IllegalArgumentException("sign lines must be strings");
                            }
                            String line = lines.get(i).getAsString();
                            if (line.length() > 32 || line.chars().anyMatch(c -> Character.isISOControl(c))) {
                                throw new IllegalArgumentException("sign line too long or contains control characters");
                            }
                            text = text.setMessage(i, Component.literal(line));
                        }
                        sign.setText(text, front);
                        sign.setAllowedPlayerEditor(null);
                        result.addProperty("front", front);
                    }
                    default -> throw new IllegalArgumentException("unknown world interaction");
                }
                state = level.getBlockState(pos);
            }
            result.addProperty("ok", true);
            result.addProperty("block", BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath());
            result.addProperty("light", level.getMaxLocalRawBrightness(pos));
            if (state.getBlock() instanceof CropBlock crop) {
                result.addProperty("age", crop.getAge(state));
                result.addProperty("maxAge", crop.getMaxAge());
            }
            Container container = containerAt(level, pos);
            if (container != null) {
                JsonArray items = new JsonArray();
                for (int i = 0; i < Math.min(container.getContainerSize(), Bridge.MAX_CONTAINER_SLOTS); i++) {
                    ItemStack stack = container.getItem(i);
                    if (stack.isEmpty()) continue;
                    JsonObject entry = new JsonObject();
                    entry.addProperty("slot", i);
                    entry.addProperty("item", BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath());
                    entry.addProperty("count", stack.getCount());
                    items.add(entry);
                }
                result.add("items", items);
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

    private int transfer(BlockPos pos, JsonObject request) {
        Container container = containerAt(serverLevel(), pos);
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
        for (int i = 0; i < (withdraw ? container.getContainerSize() : getInventory().items.size()) && remaining > 0; i++) {
            if (withdraw && slot >= 0 && i != slot) continue;
            ItemStack source = withdraw ? container.getItem(i) : getInventory().items.get(i);
            if (!source.is(item)) continue;
            ItemStack moving = source.copy();
            int offered = Math.min(remaining, source.getCount());
            moving.setCount(offered);
            if (withdraw) getInventory().add(moving);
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
            getInventory().setChanged();
            if (outputTaken && container instanceof AbstractFurnaceBlockEntity furnace) furnace.awardUsedRecipesAndPopExperience(this);
            swing(InteractionHand.MAIN_HAND, true);
        }
        return moved;
    }

    /**
     * Crafts one batch of the item if a crafting recipe fits what the folk is
     * carrying. 3x3 recipes need a crafting table within reach, like a player.
     */
    private void craft(int itemId) {
        Item target = BuiltInRegistries.ITEM.byId(itemId);
        RegistryAccess access = serverLevel().registryAccess();
        Boolean table = null;
        Inventory inventory = getInventory();
        for (CraftingRecipe recipe : server.getRecipeManager().getAllRecipesFor(RecipeType.CRAFTING)) {
            ItemStack result = recipe.getResultItem(access);
            if (recipe.isSpecial() || result.isEmpty() || !result.is(target)) {
                continue;
            }
            if (!recipe.canCraftInDimensions(2, 2)) {
                if (table == null) {
                    table = craftingTableInReach();
                }
                if (!table) {
                    continue;
                }
            }
            int[] use = new int[inventory.items.size()];
            boolean fits = true;
            for (Ingredient ingredient : recipe.getIngredients()) {
                if (ingredient.isEmpty()) {
                    continue;
                }
                int found = -1;
                for (int i = 0; i < inventory.items.size(); i++) {
                    ItemStack stack = inventory.items.get(i);
                    if (!stack.isEmpty() && stack.getCount() > use[i] && ingredient.test(stack)) {
                        found = i;
                        break;
                    }
                }
                if (found < 0) {
                    fits = false;
                    break;
                }
                use[found]++;
            }
            if (!fits) {
                continue;
            }
            for (int i = 0; i < use.length; i++) {
                if (use[i] > 0) {
                    inventory.items.get(i).shrink(use[i]);
                }
            }
            ItemStack made = result.copy();
            if (!inventory.add(made)) {
                drop(made, false);
            }
            swing(InteractionHand.MAIN_HAND, true);
            return;
        }
    }
}
