package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import net.minecraft.core.NonNullList;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.core.registries.Registries;
import net.minecraft.resources.Identifier;
import net.minecraft.resources.ResourceKey;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.Recipe;
import net.minecraft.world.item.crafting.RecipeHolder;
import net.minecraft.world.item.crafting.RecipeType;

/** Fixed crafting execution for a simulated companion on Minecraft 26.4. */
final class FolkCrafting {
    private FolkCrafting() {}

    static void craft(FolkPlayer folk, int itemId) {
        Item target = BuiltInRegistries.ITEM.byId(itemId);
        Boolean table = null;
        Inventory inventory = folk.getInventory();
        NonNullList<ItemStack> items = inventory.getNonEquipmentItems();
        for (RecipeHolder<?> holder : folk.level().getServer().getRecipeManager().getRecipes()) {
            if (!(holder.value() instanceof CraftingRecipe recipe) || recipe.isSpecial()) continue;
            if (recipe.getType() != RecipeType.CRAFTING) continue;
            ItemStack result = Mc26.recipeOutput(recipe);
            if (result.isEmpty() || !result.is(target)) continue;
            if (!Mc26.fitsIn2x2(recipe)) {
                if (table == null) table = folk.craftingTableInReach();
                if (!table) continue;
            }
            var placement = recipe.placementInfo();
            if (placement.isImpossibleToPlace()) continue;
            int[] use = new int[items.size()];
            boolean fits = true;
            for (Ingredient ingredient : placement.ingredients()) {
                if (ingredient.isEmpty()) continue;
                int found = -1;
                for (int i = 0; i < items.size(); i++) {
                    ItemStack stack = items.get(i);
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
            if (!fits) continue;
            List<ItemStack> remainders = new ArrayList<>();
            for (int i = 0; i < use.length; i++) {
                if (use[i] > 0) {
                    ItemStack remainder = Mc26.craftingRemainder(items.get(i));
                    if (!remainder.isEmpty()) {
                        for (int n = 0; n < use[i]; n++) remainders.add(remainder.copy());
                    }
                    items.get(i).shrink(use[i]);
                }
            }
            ItemStack made = result.copy();
            if (!inventory.add(made)) folk.drop(made, false, net.minecraft.util.Prediction.SERVER_ONLY);
            for (ItemStack rest : remainders) {
                if (!rest.isEmpty() && !inventory.add(rest)) folk.drop(rest, false, net.minecraft.util.Prediction.SERVER_ONLY);
            }
            Mc26.swingHand(folk, InteractionHand.MAIN_HAND);
            return;
        }
    }

    static String craftRequest(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        try {
            if (payload.length() > 4096) throw new IllegalArgumentException("craft request too large");
            JsonObject request = JsonParser.parseString(payload).getAsJsonObject();
            Identifier id = Identifier.tryParse(request.get("recipe").getAsString());
            Identifier outputId = Identifier.tryParse(request.get("output").getAsString());
            if (id == null || outputId == null) throw new IllegalArgumentException("invalid recipe or output");
            ResourceKey<Recipe<?>> recipeKey = ResourceKey.create(Registries.RECIPE, id);
            var found = folk.level().getServer().getRecipeManager().byKey(recipeKey);
            if (found.isEmpty() || !(found.get().value() instanceof CraftingRecipe recipe) || recipe.isSpecial()) {
                throw new IllegalArgumentException("fixed crafting recipe is unavailable");
            }
            ItemStack output = Mc26.recipeOutput(recipe);
            if (output.isEmpty() || !BuiltInRegistries.ITEM.getKey(output.getItem()).equals(outputId)) {
                throw new IllegalArgumentException("recipe output changed");
            }
            if (!Mc26.fitsIn2x2(recipe) && !folk.craftingTableInReach()) {
                throw new IllegalArgumentException("crafting table is not in reach");
            }
            Map<Item, Integer> allowed = new HashMap<>();
            for (var entry : request.getAsJsonObject("use").entrySet()) {
                Identifier key = Identifier.tryParse(entry.getKey());
                if (key == null || !BuiltInRegistries.ITEM.containsKey(key)) throw new IllegalArgumentException("unknown ingredient item");
                int limit = entry.getValue().getAsBigDecimal().intValueExact();
                if (limit < 0 || limit > 4096) throw new IllegalArgumentException("invalid ingredient allowance");
                allowed.put(BuiltInRegistries.ITEM.getValue(key), limit);
            }
            Inventory inventory = folk.getInventory();
            NonNullList<ItemStack> items = inventory.getNonEquipmentItems();
            int[] use = new int[items.size()];
            Map<Item, Integer> spent = new HashMap<>();
            var placement = recipe.placementInfo();
            if (placement.isImpossibleToPlace()) throw new IllegalArgumentException("fixed crafting recipe is unavailable");
            for (Ingredient ingredient : placement.ingredients()) {
                if (ingredient.isEmpty()) continue;
                int slot = -1;
                for (int i = 0; i < items.size() && slot < 0; i++) {
                    ItemStack stack = items.get(i);
                    if (stack.isEmpty() || stack.getCount() <= use[i] || stack.isDamaged() || Mc26.hasExtraComponents(stack)) continue;
                    if (spent.getOrDefault(stack.getItem(), 0) >= allowed.getOrDefault(stack.getItem(), 0)) continue;
                    if (ingredient.test(stack)) slot = i;
                }
                if (slot < 0) throw new IllegalArgumentException("planned ingredients are not carried");
                use[slot]++;
                spent.merge(items.get(slot).getItem(), 1, Integer::sum);
            }
            List<ItemStack> made = new ArrayList<>();
            List<ItemStack> after = new ArrayList<>();
            for (int i = 0; i < items.size(); i++) {
                ItemStack stack = items.get(i).copy();
                if (use[i] > 0) {
                    ItemStack remainder = Mc26.craftingRemainder(stack);
                    if (!remainder.isEmpty()) {
                        for (int n = 0; n < use[i]; n++) made.add(remainder.copy());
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
                    } else if (ItemStack.isSameItemSameComponents(stack, piece) && stack.getCount() < stack.getMaxStackSize()) {
                        int placed = Math.min(remaining, stack.getMaxStackSize() - stack.getCount());
                        stack.grow(placed);
                        remaining -= placed;
                    }
                }
                if (remaining > 0) throw new IllegalArgumentException("no inventory space for the crafted items");
            }
            for (int i = 0; i < after.size(); i++) items.set(i, after.get(i));
            inventory.setChanged();
            Mc26.swingHand(folk, InteractionHand.MAIN_HAND);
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
