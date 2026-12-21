package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientGamePacketListener;
import net.minecraft.network.protocol.game.ClientboundBundlePacket;
import net.minecraft.network.protocol.game.ClientboundPlayerInfoRemovePacket;
import net.minecraft.network.protocol.game.ClientboundPlayerInfoUpdatePacket;
import net.minecraft.network.protocol.game.ClientboundRemoveEntitiesPacket;
import net.minecraft.network.protocol.game.ClientboundRotateHeadPacket;
import net.minecraft.network.protocol.game.ServerboundPlayerActionPacket;
import net.minecraft.network.chat.Component;
import net.minecraft.network.chat.ChatType;
import net.minecraft.network.chat.OutgoingChatMessage;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.server.level.ServerEntity;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.BucketItem;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.BucketPickup;
import net.minecraft.world.level.block.entity.HopperBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.material.Fluids;
import net.minecraft.world.phys.BlockHitResult;

/**
 * A server-side player with no client. The server simulates its movement:
 * it is ticked like a connected player would be, and its inputs come from
 * the Nim action buffer instead of movement packets.
 */
public class FolkPlayer extends ServerPlayer {
    private static final int SWING_EVERY_TICKS = 4;
    private static final String CHOSEN_NAME_TAG = "WayfolkChosenName";
    private static final net.minecraft.server.level.TicketType<Integer> FOLK_CHUNK_TICKET =
        net.minecraft.server.level.TicketType.create("wayfolk_chunk", Integer::compareTo);
    private GameProfile chosenProfile;
    private net.minecraft.world.level.ChunkPos loadedChunkPos;
    private ServerLevel loadedChunkLevel;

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
    public net.minecraft.world.entity.Entity changeDimension(ServerLevel destination, net.minecraftforge.common.util.ITeleporter teleporter) {
        clearChunkTicket();
        ServerLevel origin = serverLevel();
        var changed = super.changeDimension(destination, teleporter);
        // Connected players finish this handoff on their teleport acknowledgement.
        // Our connection has no client; complete only a successful vanilla/Forge
        // placement of this same player so its normal portal cooldown can tick.
        if (changed == this && origin != destination && serverLevel() == destination && isChangingDimension()) {
            hasChangedDimension();
        }
        return changed;
    }

    /** Native state, UUID-derived saves and permissions retain the original identity. */
    public String identityName() {
        return super.getGameProfile().getName();
    }

    @Override
    public GameProfile getGameProfile() {
        return chosenProfile == null ? super.getGameProfile() : chosenProfile;
    }

    @Override
    public Component getName() {
        return Component.literal(getGameProfile().getName());
    }

    /** Change the presented name without replacing the server entity or its UUID. */
    public void chooseName(String name) {
        validateName(name);
        if (name.equals(getGameProfile().getName())) return;
        applyName(name);
        Folks.rememberName(this);
        server.getPlayerList().broadcastAll(new ClientboundPlayerInfoRemovePacket(List.of(getUUID())));
        server.getPlayerList().broadcastAll(ClientboundPlayerInfoUpdatePacket.createPlayerInitializing(List.of(this)));
        List<Packet<ClientGamePacketListener>> refresh = new ArrayList<>();
        refresh.add(new ClientboundRemoveEntitiesPacket(getId()));
        new ServerEntity(serverLevel(), this, 20, false, packet -> {}).sendPairingData(this, refresh::add);
        refresh.add(new ClientboundRotateHeadPacket(this, (byte)(getYHeadRot() * 256.0F / 360.0F)));
        serverLevel().getChunkSource().broadcast(this, new ClientboundBundlePacket(refresh));
    }

    private void validateName(String name) {
        if (name == null || !name.matches("[A-Za-z0-9_]{1,16}")) {
            throw new IllegalArgumentException("use 1-16 letters, numbers or underscores");
        }
        for (String reserved : server.getPlayerList().getWhiteListNames()) {
            if (reserved.equalsIgnoreCase(name)) throw new IllegalArgumentException("that name belongs to a whitelisted human player");
        }
        for (ServerPlayer player : server.getPlayerList().getPlayers()) {
            if (player.getUUID().equals(getUUID())) continue;
            if (player.getGameProfile().getName().equalsIgnoreCase(name)
                    || player instanceof FolkPlayer folk && folk.identityName().equalsIgnoreCase(name)) {
                throw new IllegalArgumentException("that player name is already in use");
            }
        }
    }

    private void applyName(String name) {
        chosenProfile = new GameProfile(super.getGameProfile().getId(), name);
        chosenProfile.getProperties().putAll(super.getGameProfile().getProperties());
        refreshDisplayName();
    }

    @Override
    public void addAdditionalSaveData(CompoundTag tag) {
        super.addAdditionalSaveData(tag);
        if (chosenProfile != null) tag.putString(CHOSEN_NAME_TAG, chosenProfile.getName());
    }

    @Override
    public void readAdditionalSaveData(CompoundTag tag) {
        chosenProfile = null;
        super.readAdditionalSaveData(tag);
        if (tag.contains(CHOSEN_NAME_TAG, 8)) {
            String name = tag.getString(CHOSEN_NAME_TAG);
            try {
                validateName(name);
                applyName(name);
            } catch (IllegalArgumentException error) {
                DevLog.info("stored name for " + identityName() + " refused: " + error.getMessage());
            }
        }
        refreshDisplayName();
    }

    @Override
    public void sendChatMessage(OutgoingChatMessage message, boolean filtered, ChatType.Bound type) {
        if (type.chatType().equals(ChatType.bind(ChatType.MSG_COMMAND_INCOMING, this).chatType())) {
            var sender = message instanceof OutgoingChatMessage.Player incoming
                ? server.getPlayerList().getPlayer(incoming.message().sender())
                : server.getPlayerList().getPlayers().stream()
                    .filter(p -> p.getDisplayName().equals(type.name())).findFirst().orElse(null);
            if (sender != null && !(sender instanceof FolkPlayer)) {
                String text = message.content().getString();
                ReloadCoordinator.privateChat(identityName(), sender.getId(),
                    sender.getGameProfile().getName(), text, sender.getUUID().toString());
            }
        }
        super.sendChatMessage(message, filtered, type);
    }

    @Override
    public boolean isControlledByLocalInstance() {
        return true;
    }

    private int eatCooldown;
    private BlockPos fallSaveWaterPos;
    private int fallSaveScoopDelay;
    private int fallSaveAge;

    @Override
    public void die(net.minecraft.world.damagesource.DamageSource source) {
        Folks.recordDeath(this);
        super.die(source);
    }

    @Override
    public void tick() {
        updateChunkTicket();
        applyActions();
        tickHungerUpkeep();
        tickWaterBucketFallSave();
        super.tick();
        doTick();
    }

    /**
     * 20 Hz Overworld/End water-bucket MLG fall-save reflex: when falling >= 4 blocks while carrying a
     * water_bucket (e.g. after Shulker Levitation ends or Ravager/Hoglin knockback), places water right
     * beneath the landing spot to negate lethal fall damage and scoops it cleanly back up once landed.
     */
    private void tickWaterBucketFallSave() {
        ServerLevel level = serverLevel();
        if (fallSaveWaterPos != null) {
            fallSaveAge++;
            if (!isAlive() || level.dimension() == Level.NETHER || fallSaveAge > 80
                    || distanceToSqr(fallSaveWaterPos.getX() + 0.5, fallSaveWaterPos.getY() + 0.5, fallSaveWaterPos.getZ() + 0.5) > 25.0) {
                fallSaveWaterPos = null;
                return;
            }
            if ((onGround() || isInWater()) && fallDistance == 0f) {
                if (fallSaveScoopDelay > 0) {
                    fallSaveScoopDelay--;
                    return;
                }
                if (level.getFluidState(fallSaveWaterPos).is(Fluids.WATER) && level.getFluidState(fallSaveWaterPos).isSource()) {
                    BlockState state = level.getBlockState(fallSaveWaterPos);
                    if (state.getBlock() instanceof BucketPickup pickup) {
                        Inventory inv = getInventory();
                        boolean offhandBucket = getOffhandItem().is(Items.BUCKET);
                        int bucketSlot = -1;
                        if (!offhandBucket) {
                            for (int i = 0; i < inv.items.size(); i++) {
                                if (inv.items.get(i).is(Items.BUCKET)) { bucketSlot = i; break; }
                            }
                        }
                        if (offhandBucket || bucketSlot >= 0) {
                            ItemStack filled = pickup.pickupBlock(level, fallSaveWaterPos, state);
                            if (!filled.isEmpty()) {
                                if (offhandBucket) {
                                    ItemStack cur = getOffhandItem();
                                    cur.shrink(1);
                                    if (cur.isEmpty()) setItemSlot(EquipmentSlot.OFFHAND, filled);
                                    else if (!inv.add(filled)) drop(filled, false);
                                } else {
                                    inv.items.get(bucketSlot).shrink(1);
                                    if (inv.items.get(bucketSlot).isEmpty()) inv.items.set(bucketSlot, filled);
                                    else if (!inv.add(filled)) drop(filled, false);
                                }
                                swing(InteractionHand.MAIN_HAND, true);
                                inv.setChanged();
                            }
                        }
                    }
                }
                fallSaveWaterPos = null;
            }
            return;
        }

        if (!isAlive() || onGround() || isInWater() || isInLava()) return;
        if (fallDistance < 4.0f || getDeltaMovement().y >= -0.1) return;

        Inventory inv = getInventory();
        boolean canPlaceWater = level.dimension() != Level.NETHER;
        boolean offhandWater = canPlaceWater && getOffhandItem().is(Items.WATER_BUCKET);
        int waterSlot = -1;
        if (canPlaceWater && !offhandWater) {
            for (int i = 0; i < inv.items.size(); i++) {
                if (inv.items.get(i).is(Items.WATER_BUCKET)) { waterSlot = i; break; }
            }
        }
        if (!offhandWater && waterSlot < 0) {
            // No water bucket available (or in the Nether): if carrying a Totem of Undying, swap it into offhand before impact!
            if (!getOffhandItem().is(Items.TOTEM_OF_UNDYING)) {
                for (int i = 0; i < inv.items.size(); i++) {
                    if (inv.items.get(i).is(Items.TOTEM_OF_UNDYING)) {
                        ItemStack prevOff = getOffhandItem().copy();
                        setItemSlot(EquipmentSlot.OFFHAND, inv.items.get(i).copy());
                        inv.items.set(i, prevOff);
                        inv.setChanged();
                        break;
                    }
                }
            }
            return;
        }

        BlockPos base = blockPosition();
        double triggerDist = Math.max(3.0, Math.abs(getDeltaMovement().y) * 2.5);
        for (int dy = 0; dy <= 5; dy++) {
            BlockPos cand = base.below(dy);
            if (level.getFluidState(cand).is(Fluids.WATER)) return;
            if (!level.getBlockState(cand).getCollisionShape(level, cand).isEmpty()) {
                double distToGround = getY() - (cand.getY() + 1.0);
                if (distToGround <= triggerDist && distToGround >= -0.5) {
                    BlockPos placePos = cand.above();
                    if (level.getBlockState(placePos).canBeReplaced(Fluids.WATER)) {
                        setXRot(88.0f);
                        if (((BucketItem) Items.WATER_BUCKET).emptyContents(this, level, placePos, null)) {
                            if (offhandWater) {
                                setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.BUCKET));
                            } else {
                                inv.items.set(waterSlot, new ItemStack(Items.BUCKET));
                            }
                            inv.setChanged();
                            swing(InteractionHand.MAIN_HAND, true);
                            fallSaveWaterPos = placePos;
                            fallSaveScoopDelay = 3;
                            fallSaveAge = 0;
                        }
                    }
                }
                break;
            }
        }
    }

    @Override
    public void onRemovedFromWorld() {
        clearChunkTicket();
        super.onRemovedFromWorld();
    }

    /** Keep a small 3-chunk radius loaded around this folk so overland exploration works unattended. */
    private void updateChunkTicket() {
        if (!isAlive()) return;
        ServerLevel level = serverLevel();
        var now = chunkPosition();
        if (level == loadedChunkLevel && now.equals(loadedChunkPos)) return;
        clearChunkTicket();
        level.getChunkSource().addRegionTicket(FOLK_CHUNK_TICKET, now, 3, getId());
        loadedChunkLevel = level;
        loadedChunkPos = now;
    }

    private void clearChunkTicket() {
        if (loadedChunkLevel != null && loadedChunkPos != null) {
            loadedChunkLevel.getChunkSource().removeRegionTicket(FOLK_CHUNK_TICKET, loadedChunkPos, 3, getId());
            loadedChunkLevel = null;
            loadedChunkPos = null;
        }
    }

    /** Automatically eat safe carried food when hungry or hurt, obeying vanilla pacing. */
    private void tickHungerUpkeep() {
        if (eatCooldown > 0) {
            eatCooldown--;
            return;
        }
        var food = getFoodData();
        if (!food.needsFood()) return;
        if (food.getFoodLevel() > 16 && getHealth() >= getMaxHealth() - 2.0f) return;
        Inventory inv = getInventory();
        int bestSlot = -1;
        int bestNutrition = 0;
        for (int i = 0; i < inv.items.size(); i++) {
            ItemStack stack = inv.items.get(i);
            if (stack.isEmpty() || !stack.isEdible()) continue;
            var props = stack.getFoodProperties(this);
            if (props == null) continue;
            String path = BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath();
            if (path.equals("rotten_flesh") || path.equals("spider_eye") || path.equals("pufferfish")
                    || path.equals("poisonous_potato") || path.equals("chorus_fruit") || path.equals("suspicious_stew")) {
                continue;
            }
            if (props.getNutrition() > bestNutrition) {
                bestNutrition = props.getNutrition();
                bestSlot = i;
            }
        }
        if (bestSlot < 0) return;
        ItemStack foodStack = inv.items.get(bestSlot);
        ItemStack after = eat(serverLevel(), foodStack);
        inv.items.set(bestSlot, after);
        inv.setChanged();
        eatCooldown = 40;
    }

    float miningProgress() {
        return miningProgress;
    }

    private void applyActions() {
        ByteBuffer actions = Bridge.actions();
        if (slot < 0 || actions == null || isSleeping()) {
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
        if (getVehicle() instanceof net.minecraft.world.entity.vehicle.Boat boat) {
            boat.setInput(strafe > 0.1f, strafe < -0.1f, forward > 0.1f, forward < -0.1f);
            boat.setYRot(yaw);
        }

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
        if (actions.get(a + Bridge.ACTION_USE) != 0 && target != null && !LoadedChests.reserved(serverLevel(), target.getBlockPos())) {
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
        if (LoadedChests.reserved(serverLevel(), pos)) {
            stopMining();
            return;
        }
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

    /** A loaded, unprotected container; never implicitly open loot or bypass a lock. */
    static Container containerAt(ServerLevel level, BlockPos pos) {
        return LoadedChests.container(level, pos, false);
    }

    boolean inReach(BlockPos pos) {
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

    boolean craftingTableInReach() {
        BlockPos eye = BlockPos.containing(getEyePosition());
        int r = (int) Math.ceil(Bridge.FOLK_REACH);
        for (BlockPos p : BlockPos.betweenClosed(eye.offset(-r, -r, -r), eye.offset(r, r, r))) {
            if (serverLevel().getBlockState(p).is(Blocks.CRAFTING_TABLE) && inReach(p)) {
                return true;
            }
        }
        return false;
    }

    String worldRequest(String kind, String payload) {
        return FolkWorldActions.worldRequest(this, kind, payload);
    }

    private void craft(int itemId) {
        FolkCrafting.craft(this, itemId);
    }

    String craftRequest(String payload) {
        return FolkCrafting.craftRequest(this, payload);
    }
}
