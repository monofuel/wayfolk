package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import net.minecraft.core.BlockPos;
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
            || inventory.getNonEquipmentItems().stream().filter(item -> ordinary(item, itemId)).mapToInt(ItemStack::getCount).sum() <= held)
            throw new IllegalArgumentException("the ordinary block supply changed");

        var current = level.getBlockState(pos);
        var blockId = BuiltInRegistries.BLOCK.getKey(current.getBlock());
        String replaces = placement.get("replaces").getAsString();
        var context = new BlockPlaceContext(folk, InteractionHand.MAIN_HAND, stack, hit);
        if (!context.getClickedPos().equals(pos) || !context.canPlace()
            || !(replaces.equals("air") && current.isAir() || replaces.equals(blockId.getPath()) || replaces.equals(blockId.toString())))
            throw new IllegalArgumentException("the observed placement cell changed or is out of reach");

        inventory.setSelectedSlot(slot);
        folk.gameMode.useItemOn(folk, level, stack, InteractionHand.MAIN_HAND, hit);
        Mc21.swingHand(folk, InteractionHand.MAIN_HAND);
        if (!level.getBlockState(pos).is(block.getBlock()))
            throw new IllegalStateException("the block was not placed");
    }

    private static boolean ordinary(ItemStack stack, ResourceLocation item) {
        return !stack.isEmpty() && BuiltInRegistries.ITEM.getKey(stack.getItem()).equals(item) && !Survival.custom(stack);
    }
}
