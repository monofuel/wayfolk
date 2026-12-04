package dev.monofuel.wayfolk;

import com.mojang.authlib.GameProfile;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.RegistryAccess;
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
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.server.level.ServerEntity;
import net.minecraft.world.CompoundContainer;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.LockCode;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.RecipeType;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.AbstractFurnaceBlockEntity;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.HopperBlockEntity;
import net.minecraft.world.level.block.entity.RandomizableContainerBlockEntity;
import net.minecraft.world.level.block.entity.BaseContainerBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.level.chunk.LevelChunk;
import net.minecraft.world.phys.BlockHitResult;

/**
 * A server-side player with no client. The server simulates its movement:
 * it is ticked like a connected player would be, and its inputs come from
 * the Nim action buffer instead of movement packets.
 */
public class FolkPlayer extends ServerPlayer {
    private static final int SWING_EVERY_TICKS = 4;
    private static final String CHOSEN_NAME_TAG = "WayfolkChosenName";
    private GameProfile chosenProfile;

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

    /** A loaded, unprotected container; never implicitly open loot or bypass a lock. */
    static Container containerAt(ServerLevel level, BlockPos pos) {
        LevelChunk chunk = loadedChunk(level, pos);
        if (chunk == null) return null;
        var entity = chunk.getBlockEntity(pos);
        if (!(entity instanceof Container container) || entity.isRemoved()
            || entity instanceof BaseContainerBlockEntity base && protectedStorage(base)) return null;
        BlockState state = chunk.getBlockState(pos);
        if (state.getBlock() instanceof ChestBlock chest) {
            if (state.getValue(ChestBlock.TYPE) != ChestType.SINGLE) {
                BlockPos peer = pos.relative(ChestBlock.getConnectedDirection(state));
                LevelChunk other = loadedChunk(level, peer);
                if (other == null || !(other.getBlockEntity(peer) instanceof ChestBlockEntity half)
                    || half.isRemoved() || protectedStorage(half)) return null;
            }
            return ChestBlock.getContainer(chest, state, level, pos, false);
        }
        return container;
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
            ServerLevel level = serverLevel();
            if (kind.equals("inspectNearbyChests")) return inspectNearbyChests(level, request.get("item").getAsString()).toString();
            BlockPos pos = new BlockPos(requestInt(request, "x"), requestInt(request, "y"), requestInt(request, "z"));
            if (kind.equals("inspectSharedStorage")) return inspectSharedStorage(level, pos, request).toString();
            if (Math.abs((long)pos.getX()) > 30000000 || Math.abs((long)pos.getZ()) > 30000000
                    || level.isOutsideBuildHeight(pos) || pos.distSqr(blockPosition()) > 24 * 24 || !level.hasChunkAt(pos)) {
                throw new IllegalArgumentException("block unavailable or outside observation range");
            }
            BlockState state = level.getBlockState(pos);
            if (kind.equals("inspect") && request.has("storageId")) {
                if (!level.dimension().equals(Level.OVERWORLD) || !isSharedChest(state)
                    || state.getValue(ChestBlock.TYPE) != ChestType.SINGLE
                    || !(level.getBlockEntity(pos) instanceof ChestBlockEntity chest)
                    || !matchesStorageId(chest, request.get("storageId"))) {
                    throw new IllegalArgumentException("the registered food chest was replaced or joined to another chest");
                }
            }
            if (kind.equals("interact")) {
                BlockHitResult target = Bridge.lookTarget(this, Bridge.FOLK_REACH);
                if (target == null || !target.getBlockPos().equals(pos)) throw new IllegalArgumentException("interaction target is not in sight and reach");
                switch (request.get("action").getAsString()) {
                    case "openDoor" -> {
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock)) {
                            throw new IllegalArgumentException("door is missing");
                        }
                        if (!state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)) {
                            gameMode.useItemOn(this, level, getMainHandItem(), InteractionHand.MAIN_HAND, target);
                            swing(InteractionHand.MAIN_HAND, true);
                        }
                    }
                    case "setGate" -> {
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock))
                            throw new IllegalArgumentException("the remembered gate is missing");
                        if (!request.has("open") || !request.get("open").isJsonPrimitive() || !request.getAsJsonPrimitive("open").isBoolean())
                            throw new IllegalArgumentException("gate state must be true or false");
                        if (!request.has("block") || !request.get("block").isJsonPrimitive() || !request.getAsJsonPrimitive("block").isString())
                            throw new IllegalArgumentException("the observed gate type is required");
                        String expected=request.get("block").getAsString();
                        var actual=BuiltInRegistries.BLOCK.getKey(state.getBlock());
                        if (!expected.equals(actual.getPath()) && !expected.equals(actual.toString()))
                            throw new IllegalArgumentException("the remembered gate changed");
                        boolean wanted=request.get("open").getAsBoolean();
                        if (wanted && request.has("closedPeers")) {
                            var peers=request.getAsJsonArray("closedPeers");
                            if (peers.isEmpty() || peers.size()>3) throw new IllegalArgumentException("invalid airlock peer set");
                            for(var element:peers) {
                                var peer=element.getAsJsonObject();
                                var at=new BlockPos(peer.get("x").getAsInt(),peer.get("y").getAsInt(),peer.get("z").getAsInt());
                                if(at.equals(pos) || at.distManhattan(pos)>8 || !level.hasChunkAt(at))
                                    throw new IllegalArgumentException("airlock peer is outside the observed gate pair");
                                var ps=level.getBlockState(at);
                                var type=BuiltInRegistries.BLOCK.getKey(ps.getBlock());
                                String expectedPeer=peer.get("block").getAsString();
                                if(!(ps.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock)
                                    || (!expectedPeer.equals(type.getPath()) && !expectedPeer.equals(type.toString()))
                                    || ps.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN))
                                    throw new IllegalArgumentException("the other airlock barrier is not closed");
                            }
                        }
                        if (!wanted && state.getValue(net.minecraft.world.level.block.FenceGateBlock.POWERED))
                            throw new IllegalArgumentException("the gate is held open by redstone");
                        if (state.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN)!=wanted) {
                            if (!wanted && !level.getEntitiesOfClass(net.minecraft.world.entity.LivingEntity.class,
                                new net.minecraft.world.phys.AABB(pos).expandTowards(0,0.5,0),entity->entity.isAlive()).isEmpty())
                                throw new IllegalArgumentException("the gate opening is occupied");
                            gameMode.useItemOn(this,level,getMainHandItem(),InteractionHand.MAIN_HAND,target);
                            swing(InteractionHand.MAIN_HAND,true);
                            if (level.getBlockState(pos).getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN)!=wanted)
                                throw new IllegalStateException("the gate did not reach the requested state");
                        }
                    }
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
            if (state.hasProperty(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING)) {
                result.addProperty("facing", state.getValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING).getSerializedName());
            }
            result.addProperty("light", level.getMaxLocalRawBrightness(pos));
            if (state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock) {
                result.addProperty("open", state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN));
            }
            if (state.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock) {
                result.addProperty("open",state.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN));
                result.addProperty("powered",state.getValue(net.minecraft.world.level.block.FenceGateBlock.POWERED));
            }
            if (state.getBlock() instanceof net.minecraft.world.level.block.SlabBlock) {
                result.addProperty("slabType", state.getValue(net.minecraft.world.level.block.SlabBlock.TYPE).getSerializedName());
                result.addProperty("waterlogged", state.getValue(net.minecraft.world.level.block.SlabBlock.WATERLOGGED));
            }
            if (state.getBlock() instanceof CropBlock crop) {
                result.addProperty("age", crop.getAge(state));
                result.addProperty("maxAge", crop.getMaxAge());
            }
            var sight=level.clip(new net.minecraft.world.level.ClipContext(getEyePosition(),net.minecraft.world.phys.Vec3.atCenterOf(pos),
                net.minecraft.world.level.ClipContext.Block.COLLIDER,net.minecraft.world.level.ClipContext.Fluid.NONE,this));
            result.addProperty("visible",sight.getType()==net.minecraft.world.phys.HitResult.Type.MISS||sight.getBlockPos().equals(pos));
            if (state.is(net.minecraftforge.common.Tags.Blocks.ORES) || state.is(Blocks.OBSIDIAN) ||
                    state.is(Blocks.STONE)||state.is(Blocks.DEEPSLATE)||state.is(Blocks.GRANITE)||state.is(Blocks.DIORITE)||
                    state.is(Blocks.ANDESITE)||state.is(Blocks.TUFF)||state.is(Blocks.DIRT)||state.is(Blocks.GRASS_BLOCK)||
                    state.is(Blocks.COARSE_DIRT)||state.is(Blocks.ROOTED_DIRT)||state.is(Blocks.PODZOL)||state.is(Blocks.MYCELIUM))
                addMiningFacts(result, level, pos, state);
            if (level.getBlockEntity(pos) instanceof net.minecraft.world.level.block.entity.AbstractFurnaceBlockEntity furnace) {
                var data=furnace.saveWithFullMetadata();
                result.addProperty("burnTicks",Math.max(0,data.getShort("BurnTime")));
                result.addProperty("cookTicks",Math.max(0,data.getShort("CookTime")));
                result.addProperty("cookTotalTicks",Math.max(0,data.getShort("CookTimeTotal")));
                var fuel=furnace.getItem(1);
                result.addProperty("storedFuelTicks",Math.max(0,net.minecraftforge.common.ForgeHooks.getBurnTime(fuel,net.minecraft.world.item.crafting.RecipeType.SMELTING))*fuel.getCount());
            }
            Container container = containerAt(level, pos);
            if (kind.equals("inspect") && isSharedChest(state)) {
                result.addProperty("exactStackTransfer", true);
                result.addProperty("containerProtected", container == null);
                if (container == null) return result.toString();
                UUID id = observeStorageId(level, pos);
                if (id != null) result.addProperty("storageId", id.toString());
            }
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
                    addChestLabel(result, level, pos, Direction.byName(request.get("labelSide").getAsString()), false);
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

    private static LevelChunk loadedChunk(ServerLevel level, BlockPos pos) {
        return level.hasChunkAt(pos) ? level.getChunkSource().getChunkNow(pos.getX() >> 4, pos.getZ() >> 4) : null;
    }

    private static JsonObject storageUnavailable(String status) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        result.addProperty("status", status);
        return result;
    }

    private static boolean protectedStorage(BaseContainerBlockEntity chest) {
        // getItem() would generate unopened loot. Read the saved markers first,
        // without opening a menu, emitting a lock error, or disclosing any NBT.
        CompoundTag data = chest.saveWithoutMetadata();
        return data.contains(RandomizableContainerBlockEntity.LOOT_TABLE_TAG) || !data.getString(LockCode.TAG_LOCK).isEmpty();
    }

    private static final String STORAGE_ID = "wayfolk_storage_id";

    private static boolean isSharedChest(BlockState state) {
        return state.is(Blocks.CHEST) || state.is(Blocks.TRAPPED_CHEST);
    }

    /** Identify a seen chest for a new registration, not a coordinate-only legacy entry. */
    static UUID observeStorageId(ServerLevel level, BlockPos pos) {
        if (!level.dimension().equals(Level.OVERWORLD)) return null;
        LevelChunk chunk = loadedChunk(level, pos);
        if (chunk == null || !isSharedChest(chunk.getBlockState(pos))
            || !(chunk.getBlockEntity(pos) instanceof ChestBlockEntity chest) || chest.isRemoved()
            || protectedStorage(chest)) return null;
        var data = chest.getPersistentData();
        if (!data.hasUUID(STORAGE_ID)) {
            data.putUUID(STORAGE_ID, UUID.randomUUID());
            // No comparator/neighbor update or virtual container opening for this marker.
            chunk.setUnsaved(true);
        }
        return data.getUUID(STORAGE_ID);
    }

    private static boolean matchesStorageId(ChestBlockEntity chest, com.google.gson.JsonElement expected) {
        if (chest.isRemoved() || expected == null || !expected.isJsonPrimitive()
            || !expected.getAsJsonPrimitive().isString()) return false;
        var data = chest.getPersistentData();
        return data.hasUUID(STORAGE_ID) && data.getUUID(STORAGE_ID).toString().equals(expected.getAsString());
    }

    /** Read ordinary chests in already loaded chunks around the bot, without marking or opening them. */
    private JsonObject inspectNearbyChests(ServerLevel level, String item) {
        var center = chunkPosition();
        int radius = getServer().getPlayerList().getViewDistance();
        var seen = new HashSet<BlockPos>();
        var items = new JsonObject();
        int checked = 0, visited = 0;
        boolean complete = true;
        survey:
        for (int x = center.x - radius; x <= center.x + radius; x++) {
            for (int z = center.z - radius; z <= center.z + radius; z++) {
                LevelChunk chunk = level.getChunkSource().getChunkNow(x, z);
                if (chunk == null) continue;
                for (var entry : chunk.getBlockEntities().entrySet()) {
                    if (++visited > 8192) { complete = false; break survey; }
                    BlockPos pos = entry.getKey();
                    if (!(entry.getValue() instanceof ChestBlockEntity) || !seen.add(pos)) continue;
                    BlockState state = chunk.getBlockState(pos);
                    if (!isSharedChest(state)) continue;
                    Container chest = containerAt(level, pos);
                    if (chest == null) { complete = false; continue; }
                    if (checked == 64) { complete = false; break survey; }
                    if (state.getValue(ChestBlock.TYPE) != ChestType.SINGLE) {
                        seen.add(pos.relative(ChestBlock.getConnectedDirection(state)));
                    }
                    checked++;
                    for (int slot = 0; slot < chest.getContainerSize(); slot++) {
                        ItemStack stack = chest.getItem(slot);
                        if (stack.isEmpty()) continue;
                        var key = BuiltInRegistries.ITEM.getKey(stack.getItem());
                        if (!key.getNamespace().equals("minecraft")) continue;
                        String id = key.getPath();
                        if (!item.isEmpty() && !id.equals(item) && !(item.equals("pickaxes") && id.endsWith("_pickaxe"))
                            && !(item.equals("seeds") && id.endsWith("_seeds"))) continue;
                        if (!items.has(id) && items.size() == 256) { complete = false; continue; }
                        items.addProperty(id, stack.getCount() + (items.has(id) ? items.get(id).getAsInt() : 0));
                    }
                }
            }
        }
        var result = new JsonObject();
        result.addProperty("ok", true);
        result.addProperty("observed_containers", checked);
        result.addProperty("complete", complete);
        result.add("items", items);
        return result;
    }

    /** Read registered storage anchors supplied by Nim's observation queue, never by Lua or a model. */
    private JsonObject inspectSharedStorage(ServerLevel level, BlockPos pos, JsonObject request) {
        // Homestead registrations are only issued in the Overworld.
        if (!level.dimension().equals(Level.OVERWORLD)) return storageUnavailable("unsupported_dimension");
        if (!Level.isInSpawnableBounds(pos) || level.isOutsideBuildHeight(pos)) return storageUnavailable("invalid_position");
        LevelChunk chunk = loadedChunk(level, pos);
        if (chunk == null) return storageUnavailable("unloaded");
        BlockState state = chunk.getBlockState(pos);
        JsonObject result = new JsonObject();
        result.addProperty("ok", true);
        result.addProperty("block", BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath());
        if (!isSharedChest(state)) return result;

        if (!(chunk.getBlockEntity(pos) instanceof ChestBlockEntity first))
            return storageUnavailable("missing_inventory");
        if (!request.has("storageId")) return storageUnavailable("unverified_registration");
        if (!matchesStorageId(first, request.get("storageId"))) return storageUnavailable("changed_registration");
        if (protectedStorage(first)) return storageUnavailable("protected");
        Container inventory = first;
        ChestType type = state.getValue(ChestBlock.TYPE);
        if (type != ChestType.SINGLE) {
            Direction side = ChestBlock.getConnectedDirection(state);
            var allowed = request.get("sharedPeerIds");
            var peerId = allowed != null && allowed.isJsonObject() && allowed.getAsJsonObject().size() <= 4
                ? allowed.getAsJsonObject().get(side.getName()) : null;
            // A chest may have been joined to private storage after registration.
            // Don't read any contents or label until both halves are authorized.
            if (peerId == null) return storageUnavailable("unshared_peer");
            BlockPos peer = pos.relative(side);
            if (!Level.isInSpawnableBounds(peer)) return storageUnavailable("changed_peer");
            LevelChunk peerChunk = loadedChunk(level, peer);
            if (peerChunk == null) return storageUnavailable("unloaded");
            BlockState other = peerChunk.getBlockState(peer);
            if (!other.is(state.getBlock()) || other.getValue(ChestBlock.TYPE) == ChestType.SINGLE
                || other.getValue(ChestBlock.TYPE) == type || other.getValue(ChestBlock.FACING) != state.getValue(ChestBlock.FACING)
                || ChestBlock.getConnectedDirection(other) != side.getOpposite()) return storageUnavailable("changed_peer");
            if (!(peerChunk.getBlockEntity(peer) instanceof ChestBlockEntity second))
                return storageUnavailable("missing_inventory");
            if (!matchesStorageId(second, peerId)) return storageUnavailable("changed_peer");
            if (protectedStorage(second)) return storageUnavailable("protected");
            inventory = type == ChestType.RIGHT ? new CompoundContainer(first, second) : new CompoundContainer(second, first);
            JsonObject otherHalf = new JsonObject();
            otherHalf.addProperty("x", peer.getX());
            otherHalf.addProperty("y", peer.getY());
            otherHalf.addProperty("z", peer.getZ());
            result.add("chestPeer", otherHalf);
        }
        int size = inventory.getContainerSize();
        if (size > Bridge.MAX_CONTAINER_SLOTS) return storageUnavailable("missing_inventory");
        result.addProperty("containerSlots", size);
        JsonArray items = new JsonArray();
        for (int i = 0; i < size; i++) {
            ItemStack stack = inventory.getItem(i);
            if (stack.isEmpty()) continue;
            JsonObject entry = new JsonObject();
            entry.addProperty("item", BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath());
            entry.addProperty("count", stack.getCount());
            items.add(entry);
        }
        result.add("items", items);
        result.addProperty("storageId", request.get("storageId").getAsString());
        var labelSide = request.get("labelSide");
        if (labelSide != null && labelSide.isJsonPrimitive() && labelSide.getAsJsonPrimitive().isString())
            addChestLabel(result, level, pos, Direction.byName(labelSide.getAsString()), true);
        return result;
    }

    private void addChestLabel(JsonObject result, ServerLevel level, BlockPos chest, Direction side, boolean sharedRead) {
        if (side == null || side.getAxis() == Direction.Axis.Y) return;
        BlockPos pos = chest.relative(side);
        if (!sharedRead && pos.distSqr(blockPosition()) > 24 * 24) return;
        LevelChunk chunk = loadedChunk(level, pos);
        if (chunk == null) return;
        BlockState state = chunk.getBlockState(pos);
        if (state.getBlock() instanceof WallSignBlock && state.getValue(WallSignBlock.FACING) == side
            && chunk.getBlockEntities().get(pos) instanceof SignBlockEntity sign) {
            StringBuilder title = new StringBuilder();
            for (int i = 0; i < 4; i++) {
                String line = sign.getFrontText().getMessage(i, false).getString().strip();
                if (line.isEmpty()) continue;
                if (title.length() > 0) title.append(' ');
                if (line.length() > 160 - title.length()) return;
                title.append(line);
            }
            if (title.length() > 0) result.addProperty("chestLabel", title.toString());
        }
        result.addProperty("chestLabelObserved", true);
    }

    /** Vanilla digging tools, lowest tier first, checked against an observed block. */
    private static final Item[] HARVEST_TOOLS = {
        Items.WOODEN_PICKAXE, Items.STONE_PICKAXE, Items.IRON_PICKAXE, Items.GOLDEN_PICKAXE, Items.DIAMOND_PICKAXE, Items.NETHERITE_PICKAXE,
        Items.WOODEN_SHOVEL, Items.STONE_SHOVEL, Items.IRON_SHOVEL, Items.GOLDEN_SHOVEL, Items.DIAMOND_SHOVEL, Items.NETHERITE_SHOVEL,
        Items.WOODEN_AXE, Items.STONE_AXE, Items.IRON_AXE, Items.GOLDEN_AXE, Items.DIAMOND_AXE, Items.NETHERITE_AXE,
        Items.WOODEN_HOE, Items.STONE_HOE, Items.IRON_HOE, Items.GOLDEN_HOE, Items.DIAMOND_HOE, Items.NETHERITE_HOE,
    };

    /**
     * Mining facts for an observed ore or obsidian: its actual forge ore
     * kinds, which plain vanilla tools the game accepts for its drops, the item
     * identities its loot table yields with such a tool, and whether removing
     * it could release fluid, drop a falling block or detach a neighbour.
     * These are server observations; Lua never guesses tool or drop rules.
     */
    private void addMiningFacts(JsonObject result, ServerLevel level, BlockPos pos, BlockState state) {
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
                .withOptionalParameter(net.minecraft.world.level.storage.loot.parameters.LootContextParams.THIS_ENTITY, this)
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
        boolean fluid = !state.getFluidState().isEmpty(), stable = true;
        for (net.minecraft.core.Direction direction : net.minecraft.core.Direction.values()) {
            BlockPos at = pos.relative(direction);
            if (!level.hasChunkAt(at)) { stable = false; continue; }
            BlockState neighbor = level.getBlockState(at);
            if (!neighbor.getFluidState().isEmpty()) fluid = true;
            if (!neighbor.isAir() && (!neighbor.isCollisionShapeFullBlock(level, at)
                    || neighbor.getBlock() instanceof net.minecraft.world.level.block.FallingBlock || level.getBlockEntity(at) != null)) {
                stable = false;
            }
        }
        result.addProperty("fluidAdjacent", fluid);
        result.addProperty("fallingAbove", level.getBlockState(pos.above()).getBlock() instanceof net.minecraft.world.level.block.FallingBlock);
        result.addProperty("neighborsStable", stable);
    }

    private int transfer(BlockPos pos, JsonObject request) {
        if (request.has("exactStack")) return transferExactFood(pos, request);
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
        int fromSlot = request.has("fromSlot") ? requestInt(request, "fromSlot") : -1;
        if (fromSlot < -1 || fromSlot >= getInventory().items.size() || (withdraw && fromSlot != -1)) {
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
        for (int i = 0; i < (withdraw ? container.getContainerSize() : getInventory().items.size()) && remaining > 0; i++) {
            if (withdraw && slot >= 0 && i != slot) continue;
            if (!withdraw && fromSlot >= 0 && i != fromSlot) continue;
            ItemStack source = withdraw ? container.getItem(i) : getInventory().items.get(i);
            if (!source.is(item) || (requirePlain && Survival.custom(source))) {
                if (requirePlain) throw new IllegalArgumentException("the selected ordinary source changed; stock was left in place");
                continue;
            }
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

    /** Move one exact ordinary food stack, or leave both inventories unchanged. */
    private int transferExactFood(BlockPos pos, JsonObject request) {
        ServerLevel level = serverLevel();
        BlockState state = level.getBlockState(pos);
        JsonObject expected = request.getAsJsonObject("exactStack");
        if (!level.dimension().equals(Level.OVERWORLD) || !(state.getBlock() instanceof ChestBlock chest)
                || !BuiltInRegistries.BLOCK.getKey(chest).getPath().equals(expected.get("block").getAsString())
                || state.getValue(ChestBlock.TYPE) != ChestType.SINGLE
                || !isSharedChest(state) || !(level.getBlockEntity(pos) instanceof ChestBlockEntity container)
                || !matchesStorageId(container, expected.get("storageId")) || protectedStorage(container)
                || ChestBlock.getContainer(chest, state, level, pos, false) != container) {
            throw new IllegalArgumentException("the exact food chest changed or cannot be opened");
        }
        ResourceLocation id = ResourceLocation.tryParse(request.get("item").getAsString());
        if (id == null || !id.getNamespace().equals("minecraft") || !BuiltInRegistries.ITEM.containsKey(id)
                || !BuiltInRegistries.ITEM.get(id).isEdible()) {
            throw new IllegalArgumentException("exact food transfer needs an ordinary vanilla food item");
        }
        Item item = BuiltInRegistries.ITEM.get(id);
        int slot = requestInt(request, "slot"), count = requestInt(request, "count");
        int before = requestInt(expected, "count"), max = requestInt(expected, "maxCount");
        var restoreFlag = expected.get("restore");
        if (restoreFlag == null || !restoreFlag.isJsonPrimitive() || !restoreFlag.getAsJsonPrimitive().isBoolean()
                || slot < 0 || slot >= container.getContainerSize() || count < 1 || count > 64
                || max != new ItemStack(item).getMaxStackSize() || before < 0 || before > max) {
            throw new IllegalArgumentException("invalid exact food stack contract");
        }
        boolean restore = restoreFlag.getAsBoolean();
        ItemStack inChest = container.getItem(slot);
        if (before == 0 ? !inChest.isEmpty() : !inChest.is(item) || Survival.custom(inChest) || inChest.getCount() != before) {
            throw new IllegalArgumentException("the exact food chest slot changed");
        }
        Inventory carried = getInventory();
        switch (request.get("direction").getAsString()) {
            case "withdraw" -> {
                int empty = carried.getFreeSlot();
                if (restore || before < count || request.has("fromSlot") || empty < 0
                        || carried.items.stream().anyMatch(s -> s.is(item)) || getOffhandItem().is(item)) {
                    throw new IllegalArgumentException("cannot take the exact stack into empty custody");
                }
                carried.setItem(empty, container.removeItem(slot, count));
            }
            case "deposit" -> {
                int from = requestInt(request, "fromSlot");
                if (from < 0 || from >= carried.items.size() || (!restore && before == 0)
                        || before + count > Math.min(max, container.getMaxStackSize())) {
                    throw new IllegalArgumentException("the exact food destination has no matching merge room");
                }
                ItemStack stack = carried.getItem(from);
                if (!stack.is(item) || Survival.custom(stack) || stack.getCount() != count || !container.canPlaceItem(slot, stack)) {
                    throw new IllegalArgumentException("the exact carried food stack changed");
                }
                if (inChest.isEmpty()) container.setItem(slot, stack.copy());
                else inChest.grow(count);
                carried.setItem(from, ItemStack.EMPTY);
            }
            default -> throw new IllegalArgumentException("invalid exact food transfer direction");
        }
        container.setChanged();
        carried.setChanged();
        swing(InteractionHand.MAIN_HAND, true);
        return count;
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
            List<ItemStack> remainders = new ArrayList<>();
            for (int i = 0; i < use.length; i++) {
                if (use[i] > 0) {
                    ItemStack one = inventory.items.get(i).copy();
                    one.setCount(1);
                    if (one.hasCraftingRemainingItem()) {
                        for (int n = 0; n < use[i]; n++) remainders.add(one.getCraftingRemainingItem());
                    }
                    inventory.items.get(i).shrink(use[i]);
                }
            }
            ItemStack made = result.copy();
            if (!inventory.add(made)) {
                drop(made, false);
            }
            for (ItemStack rest : remainders) {
                if (!rest.isEmpty() && !inventory.add(rest)) drop(rest, false);
            }
            swing(InteractionHand.MAIN_HAND, true);
            return;
        }
    }

    /**
     * Crafts one batch of an exact fixed crafting recipe for a requested item.
     * Only the listed carried items, up to their counts, may be consumed;
     * damaged or custom-tagged stacks are never used. Nothing is consumed
     * unless the result and every crafting remainder fit in the inventory.
     */
    String craftRequest(String payload) {
        JsonObject result = new JsonObject();
        try {
            if (payload.length() > 4096) throw new IllegalArgumentException("craft request too large");
            JsonObject request = JsonParser.parseString(payload).getAsJsonObject();
            ResourceLocation id = ResourceLocation.tryParse(request.get("recipe").getAsString());
            ResourceLocation outputId = ResourceLocation.tryParse(request.get("output").getAsString());
            if (id == null || outputId == null) throw new IllegalArgumentException("invalid recipe or output");
            var found = server.getRecipeManager().byKey(id);
            if (found.isEmpty() || !(found.get() instanceof CraftingRecipe recipe) || recipe.isSpecial()) {
                throw new IllegalArgumentException("fixed crafting recipe is unavailable");
            }
            ItemStack output = recipe.getResultItem(serverLevel().registryAccess());
            if (output.isEmpty() || !BuiltInRegistries.ITEM.getKey(output.getItem()).equals(outputId)) {
                throw new IllegalArgumentException("recipe output changed");
            }
            if (!recipe.canCraftInDimensions(2, 2) && !craftingTableInReach()) {
                throw new IllegalArgumentException("crafting table is not in reach");
            }
            java.util.Map<Item, Integer> allowed = new java.util.HashMap<>();
            for (var entry : request.getAsJsonObject("use").entrySet()) {
                ResourceLocation key = ResourceLocation.tryParse(entry.getKey());
                if (key == null || !BuiltInRegistries.ITEM.containsKey(key)) throw new IllegalArgumentException("unknown ingredient item");
                int limit = entry.getValue().getAsBigDecimal().intValueExact();
                if (limit < 0 || limit > 4096) throw new IllegalArgumentException("invalid ingredient allowance");
                allowed.put(BuiltInRegistries.ITEM.get(key), limit);
            }
            Inventory inventory = getInventory();
            int[] use = new int[inventory.items.size()];
            java.util.Map<Item, Integer> spent = new java.util.HashMap<>();
            for (Ingredient ingredient : recipe.getIngredients()) {
                if (ingredient.isEmpty()) continue;
                int slot = -1;
                for (int i = 0; i < inventory.items.size() && slot < 0; i++) {
                    ItemStack stack = inventory.items.get(i);
                    if (stack.isEmpty() || stack.getCount() <= use[i] || stack.isDamaged() || stack.hasTag()) continue;
                    if (spent.getOrDefault(stack.getItem(), 0) >= allowed.getOrDefault(stack.getItem(), 0)) continue;
                    if (ingredient.test(stack)) slot = i;
                }
                if (slot < 0) throw new IllegalArgumentException("planned ingredients are not carried");
                use[slot]++;
                spent.merge(inventory.items.get(slot).getItem(), 1, Integer::sum);
            }
            List<ItemStack> made = new ArrayList<>();
            List<ItemStack> after = new ArrayList<>();
            for (int i = 0; i < inventory.items.size(); i++) {
                ItemStack stack = inventory.items.get(i).copy();
                if (use[i] > 0) {
                    ItemStack one = stack.copy();
                    one.setCount(1);
                    if (one.hasCraftingRemainingItem()) {
                        for (int n = 0; n < use[i]; n++) made.add(one.getCraftingRemainingItem());
                    }
                    stack.shrink(use[i]);
                }
                after.add(stack);
            }
            made.add(0, output.copy());
            for (ItemStack piece : made) {
                int remaining = piece.getCount();
                for (int i = 0; i < after.size() && remaining > 0; i++) {
                    ItemStack stack = after.get(i);
                    if (stack.isEmpty()) {
                        int placed = Math.min(remaining, piece.getMaxStackSize());
                        ItemStack copy = piece.copy();
                        copy.setCount(placed);
                        after.set(i, copy);
                        remaining -= placed;
                    } else if (ItemStack.isSameItemSameTags(stack, piece) && stack.getCount() < stack.getMaxStackSize()) {
                        int placed = Math.min(remaining, stack.getMaxStackSize() - stack.getCount());
                        stack.grow(placed);
                        remaining -= placed;
                    }
                }
                if (remaining > 0) throw new IllegalArgumentException("no inventory space for the crafted items");
            }
            for (int i = 0; i < after.size(); i++) inventory.items.set(i, after.get(i));
            inventory.setChanged();
            swing(InteractionHand.MAIN_HAND, true);
            result.addProperty("ok", true);
            result.addProperty("item", outputId.toString());
            result.addProperty("crafted", output.getCount());
        } catch (RuntimeException error) {
            result = new JsonObject();
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? "crafting failed" : error.getMessage());
        }
        return result.toString();
    }
}
