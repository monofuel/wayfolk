package dev.monofuel.wayfolk.client;

import com.google.gson.JsonObject;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.inventory.AbstractContainerMenu;
import net.minecraft.world.inventory.ContainerInput;
import net.minecraft.world.inventory.CraftingMenu;
import net.minecraft.world.inventory.InventoryMenu;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.display.RecipeDisplayEntry;
import net.minecraft.world.item.crafting.display.ShapedCraftingRecipeDisplay;
import net.minecraft.world.item.crafting.display.ShapelessCraftingRecipeDisplay;
import net.minecraft.world.item.crafting.display.SlotDisplay;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;

/** One bounded vanilla crafting-grid transaction, acknowledged by inventory. */
final class PilotCraft {
    private final Minecraft mc;
    private final long id, deadline;
    private final String actor, output;
    private final RecipeDisplayEntry entry;
    private final ItemStack outputStack;
    private final JsonObject allowance;
    private final int before;
    private int stage, menuId = -1, clickedState;
    boolean ownsScreen;
    private String error;
    private record Placement(int source, int destination, String item) {}
    private final List<Placement> placements = new ArrayList<>();
    private int nextPlacement;

    PilotCraft(Minecraft mc, long id, String actor, JsonObject args, long tick) {
        this.mc = mc;
        this.id = id;
        this.actor = actor;
        deadline = tick + 30;
        output = args.get("output").getAsString();
        allowance = args.getAsJsonObject("use");
        entry = PilotRecipes.findById(mc, args.get("recipe").getAsString());
        outputStack = entry == null ? ItemStack.EMPTY : PilotRecipes.primaryOutput(mc, entry);
        before = count(output);
        if (entry == null || entry.craftingRequirements().isEmpty()
                || !(entry.display() instanceof ShapedCraftingRecipeDisplay || entry.display() instanceof ShapelessCraftingRecipeDisplay)) {
            error = "That fixed crafting recipe is unavailable.";
        } else if (!PilotWorld.name(outputStack).equals(output)) {
            error = "The recipe output changed.";
        }
    }

    private int count(String item) {
        int n = 0;
        for (var s : mc.player.getInventory().getNonEquipmentItems()) {
            if (PilotWorld.name(s).equals(item) && !PilotWorld.custom(s)) n += s.getCount();
        }
        return n;
    }

    private String planIngredients(AbstractContainerMenu menu) {
        var use = new HashMap<String, Integer>();
        var slots = new HashMap<Integer, Integer>();
        int grid = menu instanceof CraftingMenu ? 3 : 2;
        List<Ingredient> requirements = entry.craftingRequirements().orElse(List.of());
        int reqIndex = 0;
        if (entry.display() instanceof ShapedCraftingRecipeDisplay shaped) {
            int width = shaped.width();
            List<SlotDisplay> cells = shaped.ingredients();
            for (int i = 0; i < cells.size(); i++) {
                if (cells.get(i) instanceof SlotDisplay.Empty) continue;
                if (reqIndex >= requirements.size()) return "Recipe slot layout did not match its ingredients.";
                String err = planOne(menu, requirements.get(reqIndex++), 1 + (i / width) * grid + i % width, use, slots);
                if (err != null) return err;
            }
        } else {
            for (int i = 0; i < requirements.size(); i++) {
                String err = planOne(menu, requirements.get(i), 1 + i, use, slots);
                if (err != null) return err;
            }
        }
        return null;
    }

    private String planOne(AbstractContainerMenu menu, Ingredient ingredient, int dest,
            HashMap<String, Integer> use, HashMap<Integer, Integer> slots) {
        if (ingredient.isEmpty()) return null;
        int selected = -1;
        for (int slot = 0; slot < 36; slot++) {
            var stack = mc.player.getInventory().getItem(slot);
            String item = PilotWorld.name(stack);
            if (!stack.isEmpty() && !PilotWorld.custom(stack) && ingredient.test(stack) && allowance.has(item)
                    && slots.getOrDefault(slot, 0) < stack.getCount()
                    && use.getOrDefault(item, 0) < allowance.get(item).getAsInt()) {
                selected = slot;
                break;
            }
        }
        if (selected < 0) return "The planned ordinary ingredients are no longer available; custom items were left alone.";
        String item = PilotWorld.name(mc.player.getInventory().getItem(selected));
        slots.merge(selected, 1, Integer::sum);
        use.merge(item, 1, Integer::sum);
        int source = menu instanceof CraftingMenu
            ? (selected < 9 ? 37 + selected : 10 + selected - 9)
            : (selected < 9 ? 36 + selected : selected);
        placements.add(new Placement(source, dest, item));
        return null;
    }

    private boolean emptyGrid(AbstractContainerMenu menu) {
        int slots = menu instanceof CraftingMenu ? 9 : 4;
        if (!menu.getCarried().isEmpty()) return false;
        for (int i = 0; i <= slots; i++) {
            if (!menu.getSlot(i).getItem().isEmpty()) return false;
        }
        return true;
    }

    /** Null while awaiting a server update; one final ordinary query result otherwise. */
    JsonObject tick(long tick) {
        if (error != null) return PilotWorld.error(error);
        if (tick >= deadline) return PilotWorld.error("Minecraft did not confirm crafting in time. Check the crafting grid before resuming.");
        if (stage == 0) {
            if (PilotRecipes.fits2x2(entry.display())) {
                if (mc.player.containerMenu != mc.player.inventoryMenu) return PilotWorld.error("Close the current container before crafting.");
                stage = 1;
            } else {
                var remembered = Autopilot.INSTANCE.view().workstation();
                if (remembered != null) {
                    var pos = new BlockPos(remembered.x(), remembered.y(), remembered.z());
                    var center = Vec3.atCenterOf(pos);
                    if (mc.level.hasChunkAt(pos) && PilotWorld.name(mc.level.getBlockState(pos)).equals("crafting_table")
                            && mc.player.getEyePosition().distanceTo(center) <= 4.5) {
                        Autopilot.INSTANCE.aimAt(center);
                    }
                }
                var target = mc.player.pick(4.5, 1, false);
                if (!(target instanceof BlockHitResult hit) || !PilotWorld.name(mc.level.getBlockState(hit.getBlockPos())).equals("crafting_table")) {
                    return PilotWorld.error("The selected crafting table face is obstructed.");
                }
                mc.gameMode.useItemOn(mc.player, InteractionHand.MAIN_HAND, hit);
                ownsScreen = true;
                stage = 1;
                return null;
            }
        }
        var menu = mc.player.containerMenu;
        if (stage == 1) {
            if (!PilotRecipes.fits2x2(entry.display()) && !(menu instanceof CraftingMenu)) return null;
            if (!(menu instanceof InventoryMenu) && !(menu instanceof CraftingMenu)) return PilotWorld.error("The crafting menu changed.");
            if (!emptyGrid(menu)) return PilotWorld.error("The crafting grid already contains items. Clear it before resuming.");
            menuId = menu.containerId;
            error = planIngredients(menu);
            if (error != null) return PilotWorld.error(error);
            stage = 2;
            return null;
        }
        if (menu.containerId != menuId) return PilotWorld.error("The crafting menu closed before confirmation.");
        if (stage == 2) {
            if (nextPlacement < placements.size()) {
                if (!menu.getCarried().isEmpty()) return PilotWorld.error("The crafting cursor changed; its items were left in the menu.");
                var place = placements.get(nextPlacement++);
                var stack = menu.getSlot(place.source()).getItem();
                if (stack.isEmpty() || PilotWorld.custom(stack) || !PilotWorld.name(stack).equals(place.item())) {
                    return PilotWorld.error("The selected ordinary crafting stack changed.");
                }
                mc.gameMode.handleContainerInput(menuId, place.source(), 0, ContainerInput.PICKUP, mc.player);
                mc.gameMode.handleContainerInput(menuId, place.destination(), 1, ContainerInput.PICKUP, mc.player);
                if (!menu.getCarried().isEmpty()) {
                    mc.gameMode.handleContainerInput(menuId, place.source(), 0, ContainerInput.PICKUP, mc.player);
                }
                return null;
            }
            var result = menu.getSlot(0).getItem();
            if (result.isEmpty()) return null;
            if (!PilotWorld.name(result).equals(output) || PilotWorld.custom(result)) {
                return PilotWorld.error("The observed crafting result differs from the requested item.");
            }
            clickedState = menu.getStateId();
            mc.gameMode.handleContainerInput(menuId, 0, 0, ContainerInput.QUICK_MOVE, mc.player);
            stage = 3;
            return null;
        }
        if (menu.getStateId() == clickedState) return null;
        if (count(output) < before + outputStack.getCount()) return null;
        var result = new JsonObject();
        result.addProperty("ok", true);
        result.addProperty("count", count(output) - before);
        if (ownsScreen) mc.player.closeContainer();
        ownsScreen = false;
        return result;
    }

    long id() { return id; }
    String actor() { return actor; }
    String output() { return output; }
}
