package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.google.gson.JsonPrimitive;
import com.mojang.authlib.GameProfile;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.NonNullList;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.network.chat.ChatType;
import net.minecraft.network.chat.Component;
import net.minecraft.network.chat.OutgoingChatMessage;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientGamePacketListener;
import net.minecraft.network.protocol.game.ClientboundBundlePacket;
import net.minecraft.network.protocol.game.ClientboundPlayerInfoRemovePacket;
import net.minecraft.network.protocol.game.ClientboundPlayerInfoUpdatePacket;
import net.minecraft.network.protocol.game.ClientboundRemoveEntitiesPacket;
import net.minecraft.network.protocol.game.ClientboundRotateHeadPacket;
import net.minecraft.network.protocol.game.ServerboundPlayerActionPacket;
import net.minecraft.resources.Identifier;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ClientInformation;
import net.minecraft.server.level.ServerEntity;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.CompoundContainer;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.UpdateInterval;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.entity.AbstractFurnaceBlockEntity;
import net.minecraft.world.level.block.entity.BaseContainerBlockEntity;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.HopperBlockEntity;
import net.minecraft.world.level.block.entity.RandomizableContainerBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.entity.SignTextSlot;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.level.chunk.LevelChunk;
import net.minecraft.world.level.portal.TeleportTransition;
import net.minecraft.world.level.storage.ValueInput;
import net.minecraft.world.level.storage.ValueOutput;
import net.minecraft.world.phys.BlockHitResult;

/**
 * A server-side player with no client. The server simulates its movement:
 * it is ticked like a connected player would be, and its inputs come from
 * the Nim action buffer instead of movement packets.
 */
public class FolkPlayer extends ServerPlayer {
    private static final int SWING_EVERY_TICKS = 4;
    private static final String CHOSEN_NAME_TAG = "WayfolkChosenName";
    private static final String WAYFOLK_DATA_TAG = "WayfolkData";
    private GameProfile chosenProfile;
    private CompoundTag wayfolkData = new CompoundTag();

    /** Action slot written by Nim for this folk, or -1 before the first snapshot. */
    int slot = -1;

    private BlockPos miningPos;
    private float miningProgress;
    private int miningTicks;
    private int actionSequence;

    public FolkPlayer(MinecraftServer server, ServerLevel level, GameProfile profile) {
        super(server, level, profile, ClientInformation.createDefault());
    }

    CompoundTag wayfolkData() {
        return wayfolkData;
    }

    @Override
    public ServerPlayer teleport(TeleportTransition transition) {
        ServerLevel origin = level();
        ServerPlayer changed = super.teleport(transition);
        if (changed == this && origin != transition.newLevel() && level() == transition.newLevel() && isChangingDimension()) {
            hasChangedDimension();
        }
        return changed;
    }

    /** Native state, UUID-derived saves and permissions retain the original identity. */
    public String identityName() {
        return super.getGameProfile().name();
    }

    @Override
    public GameProfile getGameProfile() {
        return chosenProfile == null ? super.getGameProfile() : chosenProfile;
    }

    @Override
    public Component getName() {
        return Component.literal(getGameProfile().name());
    }

    /** Change the presented name without replacing the server entity or its UUID. */
    public void chooseName(String name) {
        validateName(name);
        if (name.equals(getGameProfile().name())) return;
        applyName(name);
        Folks.rememberName(this);
        MinecraftServer mcServer = level().getServer();
        mcServer.getPlayerList().broadcastAll(new ClientboundPlayerInfoRemovePacket(List.of(getUUID())));
        mcServer.getPlayerList().broadcastAll(ClientboundPlayerInfoUpdatePacket.createPlayerInitializing(List.of(this)));
        List<Packet<? super ClientGamePacketListener>> refresh = new ArrayList<>();
        refresh.add(new ClientboundRemoveEntitiesPacket(getId()));
        ServerEntity.Synchronizer noopSync = new ServerEntity.Synchronizer() {
            @Override public void sendToTrackingPlayers(Packet<? super ClientGamePacketListener> packet) {}
            @Override public void sendToTrackingPlayersAndSelf(Packet<? super ClientGamePacketListener> packet) {}
            @Override public void sendToTrackingPlayersFiltered(Packet<? super ClientGamePacketListener> packet, java.util.function.Predicate<ServerPlayer> filter) {}
        };
        new ServerEntity(level(), this, UpdateInterval.periodic(20), false, noopSync).sendPairingData(this, refresh::add);
        refresh.add(new ClientboundRotateHeadPacket(this, (byte) (getYHeadRot() * 256.0F / 360.0F)));
        level().getChunkSource().sendToTrackingPlayers(this, new ClientboundBundlePacket(refresh));
    }

    private void validateName(String name) {
        if (name == null || !name.matches("[A-Za-z0-9_]{1,16}")) {
            throw new IllegalArgumentException("use 1-16 letters, numbers or underscores");
        }
        MinecraftServer mcServer = level().getServer();
        for (String reserved : mcServer.getPlayerList().getWhiteListNames()) {
            if (reserved.equalsIgnoreCase(name)) throw new IllegalArgumentException("that name belongs to a whitelisted human player");
        }
        for (ServerPlayer player : mcServer.getPlayerList().getPlayers()) {
            if (player.getUUID().equals(getUUID())) continue;
            if (player.getGameProfile().name().equalsIgnoreCase(name)
                    || player instanceof FolkPlayer folk && folk.identityName().equalsIgnoreCase(name)) {
                throw new IllegalArgumentException("that player name is already in use");
            }
        }
    }

    private void applyName(String name) {
        chosenProfile = new GameProfile(super.getGameProfile().id(), name, super.getGameProfile().properties());
    }

    @Override
    protected void addAdditionalSaveData(ValueOutput output) {
        super.addAdditionalSaveData(output);
        if (chosenProfile != null) output.putString(CHOSEN_NAME_TAG, chosenProfile.name());
        if (!wayfolkData.isEmpty()) output.store(WAYFOLK_DATA_TAG, CompoundTag.CODEC, wayfolkData);
    }

    @Override
    protected void readAdditionalSaveData(ValueInput input) {
        chosenProfile = null;
        super.readAdditionalSaveData(input);
        wayfolkData = input.read(WAYFOLK_DATA_TAG, CompoundTag.CODEC).map(CompoundTag::copy).orElseGet(CompoundTag::new);
        input.getString(CHOSEN_NAME_TAG).ifPresent(name -> {
            try {
                validateName(name);
                applyName(name);
            } catch (IllegalArgumentException error) {
                DevLog.info("stored name for " + identityName() + " refused: " + error.getMessage());
            }
        });
    }

    @Override
    public void sendChatMessage(OutgoingChatMessage message, boolean filtered, ChatType.Bound type) {
        if (type.chatType().equals(ChatType.bind(ChatType.MSG_COMMAND_INCOMING, this).chatType())) {
            MinecraftServer mcServer = level().getServer();
            var sender = message instanceof OutgoingChatMessage.Player incoming
                ? mcServer.getPlayerList().getPlayer(incoming.message().sender())
                : mcServer.getPlayerList().getPlayers().stream()
                    .filter(p -> p.getDisplayName().equals(type.name())).findFirst().orElse(null);
            if (sender != null && !(sender instanceof FolkPlayer)) {
                String text = message.content().getString();
                ReloadCoordinator.privateChat(identityName(), sender.getId(),
                    sender.getGameProfile().name(), text, sender.getUUID().toString());
            }
        }
        super.sendChatMessage(message, filtered, type);
    }

    /** Server simulates fake-player movement directly instead of waiting for client packets. */
    @Override
    public boolean isClientAuthoritative() {
        return false;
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

        NonNullList<ItemStack> items = getInventory().getNonEquipmentItems();
        int swapFrom = actions.get(a + Bridge.ACTION_SWAP_FROM);
        int swapTo = actions.get(a + Bridge.ACTION_SWAP_TO);
        if (swapFrom >= 0 && swapFrom < items.size() && swapTo >= 0
                && swapTo < Inventory.getSelectionSize() && swapFrom != swapTo) {
            ItemStack from = items.get(swapFrom);
            items.set(swapFrom, items.get(swapTo));
            items.set(swapTo, from);
        }
        int select = actions.get(a + Bridge.ACTION_SELECT_SLOT);
        if (select >= 0 && select < Inventory.getSelectionSize()) {
            getInventory().setSelectedSlot(select);
        }

        BlockHitResult target = Bridge.lookTarget(this, Bridge.FOLK_REACH);
        if (actions.get(a + Bridge.ACTION_MINE) != 0 && target != null) {
            mine(target);
        } else {
            stopMining();
        }
        if (actions.get(a + Bridge.ACTION_USE) != 0 && target != null) {
            gameMode.useItemOn(this, level(), getMainHandItem(), InteractionHand.MAIN_HAND, target);
            Mc26.swingHand(this, InteractionHand.MAIN_HAND);
        }
        if (actions.get(a + Bridge.ACTION_DEPOSIT) != 0 && target != null) {
            deposit(target.getBlockPos(), actions.getInt(a + Bridge.ACTION_DEPOSIT_ITEM));
        }
        if (actions.get(a + Bridge.ACTION_WITHDRAW) != 0 && target != null) {
            withdraw(target.getBlockPos(), actions.getInt(a + Bridge.ACTION_WITHDRAW_ITEM));
        }
        if (actions.get(a + Bridge.ACTION_CRAFT) != 0) {
            FolkCrafting.craft(this, actions.getInt(a + Bridge.ACTION_CRAFT_ITEM));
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
                target.getDirection(), level().getMaxY() + 1, ++actionSequence);
        }
        BlockState state = level().getBlockState(pos);
        if (state.isAir()) {
            miningPos = null;
            miningProgress = 0;
            return;
        }
        miningProgress += state.getDestroyProgress(this, level(), pos);
        if (miningTicks++ % SWING_EVERY_TICKS == 0) {
            Mc26.swingHand(this, InteractionHand.MAIN_HAND);
        }
        if (miningProgress >= 1) {
            gameMode.handleBlockBreakAction(pos, ServerboundPlayerActionPacket.Action.STOP_DESTROY_BLOCK,
                target.getDirection(), level().getMaxY() + 1, ++actionSequence);
            miningPos = null;
            miningProgress = 0;
        }
    }

    private void stopMining() {
        if (miningPos != null) {
            gameMode.handleBlockBreakAction(miningPos, ServerboundPlayerActionPacket.Action.ABORT_DESTROY_BLOCK,
                Direction.UP, level().getMaxY() + 1, ++actionSequence);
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
        return getEyePosition().distanceToSqr(net.minecraft.world.phys.Vec3.atCenterOf(pos)) <= r * r;
    }

    private void deposit(BlockPos pos, int itemId) {
        Container container = inReach(pos) ? containerAt(level(), pos) : null;
        if (container == null) return;
        NonNullList<ItemStack> items = getInventory().getNonEquipmentItems();
        for (int i = 0; i < items.size(); i++) {
            ItemStack stack = items.get(i);
            if (stack.isEmpty() || (itemId != 0 && BuiltInRegistries.ITEM.getId(stack.getItem()) != itemId)) {
                continue;
            }
            items.set(i, HopperBlockEntity.addItem(null, container, stack, null));
        }
        container.setChanged();
        Mc26.swingHand(this, InteractionHand.MAIN_HAND);
    }

    private void withdraw(BlockPos pos, int itemId) {
        Container container = inReach(pos) ? containerAt(level(), pos) : null;
        if (container == null) return;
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
        Mc26.swingHand(this, InteractionHand.MAIN_HAND);
    }

    boolean craftingTableInReach() {
        BlockPos eye = BlockPos.containing(getEyePosition());
        int r = (int) Math.ceil(Bridge.FOLK_REACH);
        for (BlockPos p : BlockPos.betweenClosed(eye.offset(-r, -r, -r), eye.offset(r, r, r))) {
            if (level().getBlockState(p).is(Blocks.CRAFTING_TABLE) && inReach(p)) {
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
            ServerLevel level = level();
            if (kind.equals("inspectLoadedChests")) return LoadedChests.counts(this, request.get("item").getAsString()).toString();
            if (kind.equals("chestDestinations")) return LoadedChests.destinations(this).toString();
            if (kind.equals("craftIngredients")) return LoadedChests.ingredients(this).toString();
            if (kind.equals("wheatPlot")) {
                return LoadedCrops.wheat(level, requestInt(request, "x0"), requestInt(request, "x1"),
                    requestInt(request, "y"), requestInt(request, "z0"), requestInt(request, "z1")).toString();
            }
            BlockPos pos = new BlockPos(requestInt(request, "x"), requestInt(request, "y"), requestInt(request, "z"));
            if (Math.abs((long) pos.getX()) > 30000000 || Math.abs((long) pos.getZ()) > 30000000
                    || level.isOutsideBuildHeight(pos) || !level.hasChunkAt(pos)) {
                throw new IllegalArgumentException("block is outside the loaded world");
            }
            BlockState state = level.getBlockState(pos);
            if (!kind.equals("inspect") && pos.distSqr(blockPosition()) > 24 * 24) {
                throw new IllegalArgumentException("block is outside observation range");
            }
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
                String action = request.get("action").getAsString();
                if (target == null || (!action.equals("placeOrdinaryBlock") && !target.getBlockPos().equals(pos)))
                    throw new IllegalArgumentException("interaction target is not in sight and reach");
                switch (action) {
                    case "openDoor" -> {
                        if (!(state.getBlock() instanceof net.minecraft.world.level.block.DoorBlock)) {
                            throw new IllegalArgumentException("door is missing");
                        }
                        if (!state.getValue(net.minecraft.world.level.block.DoorBlock.OPEN)) {
                            gameMode.useItemOn(this, level, getMainHandItem(), InteractionHand.MAIN_HAND, target);
                            Mc26.swingHand(this, InteractionHand.MAIN_HAND);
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
                            gameMode.useItemOn(this, level, getMainHandItem(), InteractionHand.MAIN_HAND, target);
                            Mc26.swingHand(this, InteractionHand.MAIN_HAND);
                            if (level.getBlockState(pos).getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN) != wanted)
                                throw new IllegalStateException("the gate did not reach the requested state");
                        }
                    }
                    case "ignitePortal" -> PortalInteraction.ignite(this, level, target, request);
                    case "placeOrdinaryBlock" -> PlacementInteraction.place(this, level, target, pos, request.getAsJsonObject("placement"));
                    case "transfer" -> result.addProperty("moved", transfer(pos, request));
                    case "harvest" -> {
                        if (!(state.getBlock() instanceof CropBlock crop) || !crop.isMaxAge(state)) {
                            throw new IllegalArgumentException("crop is not mature");
                        }
                        if (!gameMode.destroyBlock(pos)) throw new IllegalStateException("could not harvest crop");
                        Mc26.swingHand(this, InteractionHand.MAIN_HAND);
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
                        SignTextSlot signSlot = sign.getSlotPlayerIsFacing(this);
                        var mutable = sign.getText(signSlot).asMutable();
                        for (int i = 0; i < 4; i++) {
                            if (!lines.get(i).isJsonPrimitive() || !lines.get(i).getAsJsonPrimitive().isString()) {
                                throw new IllegalArgumentException("sign lines must be strings");
                            }
                            String line = lines.get(i).getAsString();
                            if (line.length() > 32 || line.chars().anyMatch(c -> Character.isISOControl(c))) {
                                throw new IllegalArgumentException("sign line too long or contains control characters");
                            }
                            mutable.setLine(i, Component.literal(line));
                        }
                        sign.setText(mutable.asImmutable(), signSlot);
                        sign.setAllowedPlayerEditor(null);
                        result.addProperty("front", signSlot == SignTextSlot.FRONT);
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
            var eyes = getEyePosition();
            var targetPoint = net.minecraft.world.phys.Vec3.atCenterOf(pos);
            boolean visibilityKnown = Queries.loadedSightPath(level, eyes, targetPoint);
            result.addProperty("visibilityKnown", visibilityKnown);
            if (visibilityKnown) {
                var sight = level.clip(new net.minecraft.world.level.ClipContext(eyes, targetPoint,
                    net.minecraft.world.level.ClipContext.Block.COLLIDER, net.minecraft.world.level.ClipContext.Fluid.NONE, this));
                result.addProperty("visible", sight.getType() == net.minecraft.world.phys.HitResult.Type.MISS || sight.getBlockPos().equals(pos));
            } else {
                result.addProperty("visible", false);
            }
            if (state.isAir()) BlockHazards.observe(result, level, pos, state);
            if (Mc26.isOre(state) || state.is(Blocks.OBSIDIAN)
                    || state.is(Blocks.STONE) || state.is(Blocks.DEEPSLATE) || state.is(Blocks.GRANITE) || state.is(Blocks.DIORITE)
                    || state.is(Blocks.ANDESITE) || state.is(Blocks.TUFF) || state.is(Blocks.DIRT) || state.is(Blocks.GRASS_BLOCK)
                    || state.is(Blocks.COARSE_DIRT) || state.is(Blocks.ROOTED_DIRT) || state.is(Blocks.PODZOL) || state.is(Blocks.MYCELIUM))
                addMiningFacts(result, level, pos, state);
            if (level.getBlockEntity(pos) instanceof AbstractFurnaceBlockEntity furnace) {
                var data = furnace.saveWithFullMetadata(level.registryAccess());
                result.addProperty("burnTicks", Math.max(0, data.getIntOr("lit_time_remaining", 0)));
                result.addProperty("cookTicks", Math.max(0, data.getIntOr("cooking_time_spent", 0)));
                result.addProperty("cookTotalTicks", Math.max(0, data.getIntOr("cooking_total_time", 0)));
                var fuel = furnace.getItem(1);
                result.addProperty("storedFuelTicks", Math.max(0, Mc26.burnTime(level, fuel)) * fuel.getCount());
            }
            Container container = containerAt(level, pos);
            if (kind.equals("inspect") && isSharedChest(state)) {
                result.addProperty("exactStackTransfer", true);
                result.addProperty("containerProtected", container == null);
                if (container == null) return result.toString();
                UUID id = pos.distSqr(blockPosition()) <= 24 * 24 ? observeStorageId(level, pos) : null;
                if (id != null) result.addProperty("storageId", id.toString());
            }
            if (container != null) {
                result.addProperty("containerSlots", container.getContainerSize());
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
                    entry.addProperty("food", Mc26.isEdible(stack) && BuiltInRegistries.ITEM.getKey(stack.getItem()).getNamespace().equals("minecraft"));
                    items.add(entry);
                }
                result.add("items", items);
                if (kind.equals("inspect") && (state.is(Blocks.CHEST) || state.is(Blocks.TRAPPED_CHEST))
                    && request.has("labelSide") && request.get("labelSide").isJsonPrimitive()
                    && request.getAsJsonPrimitive("labelSide").isString()) {
                    Direction side = Direction.byName(request.get("labelSide").getAsString());
                    if (side != null && pos.relative(side).distSqr(blockPosition()) <= 24 * 24)
                        LoadedChests.addLabel(result, level, pos, side);
                }
            }
            if (level.getBlockEntity(pos) instanceof SignBlockEntity sign) {
                JsonArray front = new JsonArray(), back = new JsonArray();
                var frontMsgs = sign.getText(SignTextSlot.FRONT).getMessages(false);
                var backMsgs = sign.getText(SignTextSlot.BACK).getMessages(false);
                for (int i = 0; i < 4; i++) {
                    front.add(frontMsgs.get(i).getString());
                    back.add(backMsgs.get(i).getString());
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

    private static boolean protectedStorage(BaseContainerBlockEntity chest) {
        if (chest.isLocked()) return true;
        return chest instanceof RandomizableContainerBlockEntity randomizable && randomizable.getLootTable() != null;
    }

    private static boolean isSharedChest(BlockState state) {
        return state.is(Blocks.CHEST) || state.is(Blocks.TRAPPED_CHEST);
    }

    static UUID observeStorageId(ServerLevel level, BlockPos pos) {
        if (!level.dimension().equals(Level.OVERWORLD)) return null;
        LevelChunk chunk = loadedChunk(level, pos);
        if (chunk == null || !isSharedChest(chunk.getBlockState(pos))
            || !(chunk.getBlockEntity(pos) instanceof ChestBlockEntity chest) || chest.isRemoved()
            || protectedStorage(chest)) return null;
        UUID existing = chest.getAttached(Mc26.STORAGE_ID);
        if (existing == null) {
            existing = UUID.randomUUID();
            chest.setAttached(Mc26.STORAGE_ID, existing);
            chunk.markUnsaved();
        }
        return existing;
    }

    private static boolean matchesStorageId(ChestBlockEntity chest, JsonElement expected) {
        if (chest.isRemoved() || expected == null || !expected.isJsonPrimitive()
            || !expected.getAsJsonPrimitive().isString()) return false;
        UUID existing = chest.getAttached(Mc26.STORAGE_ID);
        return existing != null && existing.toString().equals(expected.getAsString());
    }

    private static final Item[] HARVEST_TOOLS = {
        Items.WOODEN_PICKAXE, Items.STONE_PICKAXE, Items.IRON_PICKAXE, Items.GOLDEN_PICKAXE, Items.DIAMOND_PICKAXE, Items.NETHERITE_PICKAXE,
        Items.WOODEN_SHOVEL, Items.STONE_SHOVEL, Items.IRON_SHOVEL, Items.GOLDEN_SHOVEL, Items.DIAMOND_SHOVEL, Items.NETHERITE_SHOVEL,
        Items.WOODEN_AXE, Items.STONE_AXE, Items.IRON_AXE, Items.GOLDEN_AXE, Items.DIAMOND_AXE, Items.NETHERITE_AXE,
        Items.WOODEN_HOE, Items.STONE_HOE, Items.IRON_HOE, Items.GOLDEN_HOE, Items.DIAMOND_HOE, Items.NETHERITE_HOE,
    };

    private void addMiningFacts(JsonObject result, ServerLevel level, BlockPos pos, BlockState state) {
        result.addProperty("ore", Mc26.isOre(state));
        JsonArray kinds = new JsonArray();
        state.typeHolder().tags().forEach(tag -> {
            Identifier id = tag.location();
            if (id.getNamespace().equals("c") && id.getPath().startsWith("ores/")) {
                JsonPrimitive kind = new JsonPrimitive(id.getPath().substring(5));
                if (!kinds.contains(kind)) kinds.add(kind);
            } else if (id.getNamespace().equals("minecraft") && id.getPath().endsWith("_ores")) {
                String path = id.getPath();
                JsonPrimitive kind = new JsonPrimitive(path.substring(0, path.length() - 5));
                if (!kinds.contains(kind)) kinds.add(kind);
            }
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
            state.getBlock().getLootTable().ifPresent(tableKey -> {
                var table = level.getServer().reloadableRegistries().getLootTable(tableKey);
                for (ItemStack drop : table.getRandomItems(loot, 1L)) {
                    var id = new JsonPrimitive(BuiltInRegistries.ITEM.getKey(drop.getItem()).getPath());
                    if (!drop.isEmpty() && !drops.contains(id)) drops.add(id);
                }
            });
            result.add("oreDrops", drops);
        }
        result.addProperty("oreItem", BuiltInRegistries.ITEM.getKey(state.getBlock().asItem()).getPath());
        BlockHazards.observe(result, level, pos, state);
    }

    private int transfer(BlockPos pos, JsonObject request) {
        if (request.has("exactStack")) return transferExactFood(pos, request);
        Container container = containerAt(level(), pos);
        if (container == null) throw new IllegalArgumentException("target is not a container");
        Identifier key = Identifier.tryParse(request.get("item").getAsString());
        if (key == null || !BuiltInRegistries.ITEM.containsKey(key)) throw new IllegalArgumentException("unknown transfer item");
        Item item = BuiltInRegistries.ITEM.getValue(key);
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
        NonNullList<ItemStack> items = getInventory().getNonEquipmentItems();
        int fromSlot = request.has("fromSlot") ? requestInt(request, "fromSlot") : -1;
        if (fromSlot < -1 || fromSlot >= items.size() || (withdraw && fromSlot != -1)) {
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
        for (int i = 0; i < (withdraw ? container.getContainerSize() : items.size()) && remaining > 0; i++) {
            if (withdraw && slot >= 0 && i != slot) continue;
            if (!withdraw && fromSlot >= 0 && i != fromSlot) continue;
            ItemStack source = withdraw ? container.getItem(i) : items.get(i);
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
                    : ItemStack.isSameItemSameComponents(destination, moving) ? Math.min(limit - destination.getCount(), offered) : 0;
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
            Mc26.swingHand(this, InteractionHand.MAIN_HAND);
        }
        return moved;
    }

    private int transferExactFood(BlockPos pos, JsonObject request) {
        ServerLevel level = level();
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
        Identifier id = Identifier.tryParse(request.get("item").getAsString());
        if (id == null || !id.getNamespace().equals("minecraft") || !BuiltInRegistries.ITEM.containsKey(id)
                || !Mc26.isEdible(new ItemStack(BuiltInRegistries.ITEM.getValue(id)))) {
            throw new IllegalArgumentException("exact food transfer needs an ordinary vanilla food item");
        }
        Item item = BuiltInRegistries.ITEM.getValue(id);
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
        NonNullList<ItemStack> items = carried.getNonEquipmentItems();
        switch (request.get("direction").getAsString()) {
            case "withdraw" -> {
                int empty = carried.getFreeSlot();
                if (restore || before < count || request.has("fromSlot") || empty < 0
                        || items.stream().anyMatch(s -> s.is(item)) || getOffhandItem().is(item)) {
                    throw new IllegalArgumentException("cannot take the exact stack into empty custody");
                }
                carried.setItem(empty, container.removeItem(slot, count));
            }
            case "deposit" -> {
                int from = requestInt(request, "fromSlot");
                if (from < 0 || from >= items.size() || (!restore && before == 0)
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
        Mc26.swingHand(this, InteractionHand.MAIN_HAND);
        return count;
    }

    String craftRequest(String payload) {
        return FolkCrafting.craftRequest(this, payload);
    }
}
