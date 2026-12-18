package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.StandingAndWallBlockItem;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.context.BlockPlaceContext;
import net.minecraft.world.phys.BlockHitResult;

/** Recheck the observed cell and reserved material at the vanilla placement. */
final class PlacementInteraction {
    private PlacementInteraction() {}

    static void place(FolkPlayer folk, ServerLevel level, BlockHitResult hit, BlockPos pos, JsonObject placement) {
        var inventory = folk.getInventory();
        int slot = placement.get("slot").getAsInt();
        int held = placement.get("held").getAsInt();
        var itemId = ResourceLocation.tryParse(placement.get("item").getAsString());
        if (slot < 0 || slot >= Inventory.getSelectionSize() || held < 0 || itemId == null)
            throw new IllegalArgumentException("invalid ordinary block placement");
        var stack = inventory.getItem(slot);
        if (!(stack.getItem() instanceof BlockItem block) || !ordinary(stack, itemId)
            || inventory.items.stream().filter(item -> ordinary(item, itemId)).mapToInt(ItemStack::getCount).sum() <= held)
            throw new IllegalArgumentException("the ordinary block supply changed");

        var current = level.getBlockState(pos);
        var blockId = BuiltInRegistries.BLOCK.getKey(current.getBlock());
        String replaces = placement.get("replaces").getAsString();
        var context = new BlockPlaceContext(folk, InteractionHand.MAIN_HAND, stack, hit);
        if (!context.getClickedPos().equals(pos) || !context.canPlace()
            || !(replaces.equals("air") && current.isAir() || replaces.equals(blockId.getPath()) || replaces.equals(blockId.toString())))
            throw new IllegalArgumentException("the observed placement cell changed or is out of reach");

        if (LoadedChests.reserved(level, hit.getBlockPos())) throw new IllegalArgumentException("storage unavailable");
        inventory.selected = slot;
        folk.gameMode.useItemOn(folk, level, stack, InteractionHand.MAIN_HAND, hit);
        folk.swing(InteractionHand.MAIN_HAND, true);
        if (!matches(level.getBlockState(pos), block))
            throw new IllegalStateException("the block was not placed");
    }

    private static boolean ordinary(ItemStack stack, ResourceLocation item) {
        return !stack.isEmpty() && BuiltInRegistries.ITEM.getKey(stack.getItem()).equals(item) && !Survival.custom(stack);
    }

    /** Only the standing and wall forms of the same registered item are interchangeable. */
    static boolean matches(BlockState state, BlockItem requested) {
        return state.is(requested.getBlock())
            || (requested instanceof StandingAndWallBlockItem && state.getBlock().asItem() == requested);
    }

    private static boolean isInteractiveSupport(net.minecraft.world.level.block.Block block) {
        return block instanceof net.minecraft.world.level.block.DoorBlock
            || block instanceof net.minecraft.world.level.block.CraftingTableBlock
            || block instanceof net.minecraft.world.level.block.ChestBlock
            || block instanceof net.minecraft.world.level.block.BarrelBlock
            || block instanceof net.minecraft.world.level.block.AbstractFurnaceBlock
            || block instanceof net.minecraft.world.level.block.EnchantmentTableBlock
            || block instanceof net.minecraft.world.level.block.BedBlock
            || block instanceof net.minecraft.world.level.block.FenceGateBlock
            || block instanceof net.minecraft.world.level.block.TrapDoorBlock
            || block instanceof net.minecraft.world.level.block.AnvilBlock
            || block instanceof net.minecraft.world.level.block.SignBlock;
    }

    /** Place a carried block item at pos using ordinary survival placement on a nearby support face. */
    static void placeSurvivalBlock(FolkPlayer folk, ServerLevel level, BlockPos pos, String itemName, String facingName) {
        String keyName = itemName.contains(":") ? itemName : "minecraft:" + itemName;
        ResourceLocation id = ResourceLocation.tryParse(keyName);
        if (id == null || !BuiltInRegistries.ITEM.containsKey(id)) {
            throw new IllegalArgumentException("unknown block item: " + itemName);
        }
        Item wanted = BuiltInRegistries.ITEM.get(id);
        if (!(wanted instanceof net.minecraft.world.item.BlockItem blockItem)) {
            throw new IllegalArgumentException("not a placeable block item: " + itemName);
        }
        if (matches(level.getBlockState(pos), blockItem)) return;
        if (blockItem.getBlock() instanceof net.minecraft.world.level.block.ChestBlock) {
            for (Direction side : Direction.Plane.HORIZONTAL) {
                if (LoadedChests.reserved(level, pos.relative(side))) throw new IllegalArgumentException("storage unavailable");
            }
        }
        Inventory inv = folk.getInventory();
        int slot = -1;
        for (int i = 0; i < inv.items.size(); i++) {
            ItemStack s = inv.items.get(i);
            if (!s.isEmpty() && s.is(wanted) && !Survival.custom(s)) {
                slot = i;
                break;
            }
        }
        if (slot < 0) throw new IllegalArgumentException("missing item in inventory: " + itemName);
        if (slot >= Inventory.getSelectionSize()) {
            ItemStack swap = inv.items.get(0);
            inv.items.set(0, inv.items.get(slot));
            inv.items.set(slot, swap);
            slot = 0;
        }
        inv.selected = slot;
        ItemStack stack = inv.getItem(slot);
        float prevYaw = folk.getYRot();
        boolean prevShift = folk.isShiftKeyDown();
        if (facingName != null && !facingName.isEmpty()) {
            Direction want = switch (facingName.toLowerCase(java.util.Locale.ROOT)) {
                case "north" -> Direction.NORTH;
                case "south" -> Direction.SOUTH;
                case "east" -> Direction.EAST;
                case "west" -> Direction.WEST;
                default -> null;
            };
            if (want != null) {
                boolean facesPlayer = blockItem.getBlock() instanceof net.minecraft.world.level.block.ChestBlock
                    || blockItem.getBlock() instanceof net.minecraft.world.level.block.AbstractFurnaceBlock
                    || blockItem.getBlock() instanceof net.minecraft.world.level.block.StandingSignBlock;
                folk.setYRot((facesPlayer ? want.getOpposite() : want).toYRot());
                folk.setYHeadRot(folk.getYRot());
            }
        } else if (blockItem.getBlock() instanceof net.minecraft.world.level.block.StandingSignBlock) {
            // Orient standing signs outward toward the clearest open cardinal air direction (away from adjacent walls/chests).
            Direction bestOpen = null;
            int bestScore = Integer.MIN_VALUE;
            for (Direction d : Direction.Plane.HORIZONTAL) {
                BlockPos inFront = pos.relative(d);
                BlockPos behind = pos.relative(d.getOpposite());
                int score = 0;
                if (level.getBlockState(inFront).isAir()) score += 4;
                if (level.getBlockState(inFront.above()).isAir()) score += 2;
                if (!level.getBlockState(behind).isAir()) score += 3;
                if (level.getBlockState(behind).getBlock() instanceof net.minecraft.world.level.block.ChestBlock) score += 2;
                if (score > bestScore) {
                    bestScore = score;
                    bestOpen = d;
                }
            }
            if (bestOpen != null) {
                folk.setYRot(bestOpen.getOpposite().toYRot());
                folk.setYHeadRot(folk.getYRot());
            }
        }
        if (blockItem.getBlock() instanceof net.minecraft.world.level.block.ChestBlock) {
            folk.setShiftKeyDown(false);
        }
        try {
            // Find an adjacent solid support block face (preferring non-interactive supports first so we
            // never accidentally open a crafting table/chest/furnace GUI or toggle a door instead of placing).
            Direction[] order = {Direction.DOWN, Direction.NORTH, Direction.SOUTH, Direction.EAST, Direction.WEST, Direction.UP};
            BlockHitResult hit = null;
            boolean needSneak = false;
            for (int pass = 0; pass < 2 && hit == null; pass++) {
                for (Direction dir : order) {
                    BlockPos support = pos.relative(dir);
                    var supportState = level.getBlockState(support);
                    // Never click a door as support (toggles it instead of placing the lintel).
                    if (supportState.getBlock() instanceof net.minecraft.world.level.block.DoorBlock) continue;
                    boolean interactive = isInteractiveSupport(supportState.getBlock());
                    if (pass == 0 && interactive) continue;
                    if (pass == 1 && (!interactive || blockItem.getBlock() instanceof net.minecraft.world.level.block.ChestBlock)) continue;
                    if (!supportState.isAir() && !LoadedChests.reserved(level, support)) {
                        Direction face = dir.getOpposite();
                        net.minecraft.world.phys.Vec3 hitPos = net.minecraft.world.phys.Vec3.atCenterOf(support)
                            .add(face.getStepX() * 0.5, face.getStepY() * 0.5, face.getStepZ() * 0.5);
                        BlockHitResult candidate = new BlockHitResult(hitPos, face, support, false);
                        var ctx = new net.minecraft.world.item.context.BlockPlaceContext(folk, InteractionHand.MAIN_HAND, stack, candidate);
                        if (ctx.getClickedPos().equals(pos) && ctx.canPlace()) {
                            hit = candidate;
                            needSneak = interactive;
                            break;
                        }
                    }
                }
            }
            if (needSneak) {
                folk.setShiftKeyDown(true);
            }
            if (hit == null) {
                BlockHitResult fallback = new BlockHitResult(pos.getCenter(), Direction.UP, pos, false);
                var ctx = new net.minecraft.world.item.context.BlockPlaceContext(folk, InteractionHand.MAIN_HAND, stack, fallback);
                if (ctx.getClickedPos().equals(pos) && ctx.canPlace()) hit = fallback;
            }
            if (hit == null) throw new IllegalArgumentException("no valid support face to place " + itemName + " at " + pos);
            folk.gameMode.useItemOn(folk, level, stack, InteractionHand.MAIN_HAND, hit);
            folk.swing(InteractionHand.MAIN_HAND, true);
            if (!matches(level.getBlockState(pos), blockItem)) {
                throw new IllegalStateException("block was not placed at " + pos);
            }
        } finally {
            folk.setYRot(prevYaw);
            folk.setYHeadRot(prevYaw);
            folk.setShiftKeyDown(prevShift);
        }
    }
}
