package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import java.nio.ByteBuffer;
import net.minecraft.core.BlockPos;
import net.minecraft.core.RegistryAccess;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.network.protocol.game.ServerboundPlayerActionPacket;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.RecipeType;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.entity.HopperBlockEntity;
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
