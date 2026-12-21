package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import net.minecraft.core.RegistryAccess;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.RecipeType;

/** Vanilla-legal 2x2 and crafting-table recipe execution for FolkPlayer. */
final class FolkCrafting {
    private FolkCrafting() {}

    /**
     * Crafts one batch of the item if a crafting recipe fits what the folk is
     * carrying. 3x3 recipes need a crafting table within reach, like a player.
     */
    static void craft(FolkPlayer folk, int itemId) {
        Item target = BuiltInRegistries.ITEM.byId(itemId);
        RegistryAccess access = folk.serverLevel().registryAccess();
        Boolean table = null;
        Inventory inventory = folk.getInventory();
        for (CraftingRecipe recipe : folk.server.getRecipeManager().getAllRecipesFor(RecipeType.CRAFTING)) {
            ItemStack result = recipe.getResultItem(access);
            if (recipe.isSpecial() || result.isEmpty() || !result.is(target)) {
                continue;
            }
            if (!recipe.canCraftInDimensions(2, 2)) {
                if (table == null) {
                    table = folk.craftingTableInReach();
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
                folk.drop(made, false);
            }
            for (ItemStack rest : remainders) {
                if (!rest.isEmpty() && !inventory.add(rest)) folk.drop(rest, false);
            }
            folk.swing(InteractionHand.MAIN_HAND, true);
            return;
        }
    }

    /**
     * Crafts one batch of an exact fixed crafting recipe for a requested item.
     * Only the listed carried items, up to their counts, may be consumed;
     * damaged or custom-tagged stacks are never used. Nothing is consumed
     * unless the result and every crafting remainder fit in the inventory.
     */
    static String craftRequest(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        try {
            if (payload.length() > 4096) throw new IllegalArgumentException("craft request too large");
            JsonObject request = JsonParser.parseString(payload).getAsJsonObject();
            ResourceLocation id = ResourceLocation.tryParse(request.get("recipe").getAsString());
            ResourceLocation outputId = ResourceLocation.tryParse(request.get("output").getAsString());
            if (id == null || outputId == null) throw new IllegalArgumentException("invalid recipe or output");
            var found = folk.server.getRecipeManager().byKey(id);
            if (found.isEmpty() || !(found.get() instanceof CraftingRecipe recipe) || recipe.isSpecial()) {
                throw new IllegalArgumentException("fixed crafting recipe is unavailable");
            }
            ItemStack output = recipe.getResultItem(folk.serverLevel().registryAccess());
            if (output.isEmpty() || !BuiltInRegistries.ITEM.getKey(output.getItem()).equals(outputId)) {
                throw new IllegalArgumentException("recipe output changed");
            }
            if (!recipe.canCraftInDimensions(2, 2) && !folk.craftingTableInReach()) {
                throw new IllegalArgumentException("crafting table is not in reach");
            }
            Map<Item, Integer> allowed = new HashMap<>();
            for (var entry : request.getAsJsonObject("use").entrySet()) {
                ResourceLocation key = ResourceLocation.tryParse(entry.getKey());
                if (key == null || !BuiltInRegistries.ITEM.containsKey(key)) throw new IllegalArgumentException("unknown ingredient item");
                int limit = entry.getValue().getAsBigDecimal().intValueExact();
                if (limit < 0 || limit > 4096) throw new IllegalArgumentException("invalid ingredient allowance");
                allowed.put(BuiltInRegistries.ITEM.get(key), limit);
            }
            Inventory inventory = folk.getInventory();
            int[] use = new int[inventory.items.size()];
            Map<Item, Integer> spent = new HashMap<>();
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
            folk.swing(InteractionHand.MAIN_HAND, true);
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
