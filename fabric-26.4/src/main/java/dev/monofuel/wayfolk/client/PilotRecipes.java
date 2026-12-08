package dev.monofuel.wayfolk.client;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonNull;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.logging.LogUtils;
import com.mojang.serialization.JsonOps;
import dev.monofuel.wayfolk.Mc26;
import java.util.ArrayList;
import java.util.List;
import net.minecraft.SharedConstants;
import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import net.minecraft.core.component.DataComponents;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.Identifier;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.display.FurnaceRecipeDisplay;
import net.minecraft.world.item.crafting.display.RecipeDisplay;
import net.minecraft.world.item.crafting.display.RecipeDisplayEntry;
import net.minecraft.world.item.crafting.display.ShapedCraftingRecipeDisplay;
import net.minecraft.world.item.crafting.display.ShapelessCraftingRecipeDisplay;
import net.minecraft.world.item.crafting.display.SlotDisplay;
import net.minecraft.world.item.crafting.display.SlotDisplayContext;
import net.minecraft.world.level.block.FallingBlock;

/** Client-side recipe observations backed by Minecraft 26.4's synced ClientRecipeBook. */
final class PilotRecipes {
    private static final int MAX_RECIPES = 16;
    private static final int MAX_RECIPE_SCAN = 4096;
    private static final int MAX_RECIPE_BYTES = 24000;
    private static final int MAX_RECIPE_CANDIDATES = 96;
    private static final String PREFIX = "recipe_book:";

    private PilotRecipes() {}

    static RecipeDisplayEntry findById(Minecraft mc, String recipeId) {
        if (mc.player == null || recipeId == null || !recipeId.startsWith(PREFIX)) return null;
        int targetIndex;
        try {
            targetIndex = Integer.parseInt(recipeId.substring(PREFIX.length()));
        } catch (NumberFormatException e) {
            return null;
        }
        for (var collection : mc.player.getRecipeBook().getCollections()) {
            for (var entry : collection.getRecipes()) {
                if (entry.id().index() == targetIndex) return entry;
            }
        }
        return null;
    }

    static ItemStack primaryOutput(Minecraft mc, RecipeDisplayEntry entry) {
        var ctx = SlotDisplayContext.fromLevel(mc.level);
        var outputs = entry.resultItems(ctx);
        return outputs.isEmpty() ? ItemStack.EMPTY : outputs.get(0);
    }

    static boolean fits2x2(RecipeDisplay display) {
        if (display instanceof ShapedCraftingRecipeDisplay shaped) {
            return shaped.width() <= 2 && shaped.height() <= 2;
        }
        if (display instanceof ShapelessCraftingRecipeDisplay shapeless) {
            return shapeless.ingredients().size() <= 4;
        }
        return false;
    }

    static String lookup(Minecraft mc, String arguments) {
        JsonObject reply = new JsonObject();
        reply.addProperty("ok", false);
        reply.addProperty("complete", false);
        try {
            if (mc.player == null || mc.level == null) throw new IllegalStateException("no active client world");
            if (arguments.length() > 4096) throw new IllegalArgumentException("recipe arguments exceed size limit");
            JsonObject args = JsonParser.parseString(arguments).getAsJsonObject();
            String name = args.get("item").getAsString();
            if (name.startsWith("minecraft:")) name = name.substring(10);
            JsonArray candidateArgs = args.has("candidates") ? args.getAsJsonArray("candidates") : null;
            if (args.size() != (candidateArgs == null ? 1 : 2) || name.length() > 128 || !name.matches("[a-z0-9_]+")) {
                throw new IllegalArgumentException("recipe lookup requires an exact vanilla item identifier");
            }
            List<ItemStack> candidates = new ArrayList<>();
            if (candidateArgs != null) {
                if (candidateArgs.size() > MAX_RECIPE_CANDIDATES) throw new IllegalArgumentException("too many recipe candidates");
                for (var value : candidateArgs) {
                    Identifier key = Identifier.tryParse(value.getAsString());
                    if (key != null && BuiltInRegistries.ITEM.containsKey(key)) {
                        candidates.add(new ItemStack(BuiltInRegistries.ITEM.getValue(key)));
                    }
                }
            }
            Identifier id = Identifier.fromNamespaceAndPath("minecraft", name);
            reply.addProperty("item", id.toString());
            reply.addProperty("minecraft_version", SharedConstants.getCurrentVersion().name());
            reply.addProperty("source", "Minecraft ClientRecipeBook synced from the server");
            reply.addProperty("scope", "Unlocked recipes in the client recipe book only. Missing recipes may not be unlocked yet.");
            reply.addProperty("remainders_reported", true);
            JsonArray recipes = new JsonArray();
            reply.add("recipes", recipes);
            boolean registered = BuiltInRegistries.ITEM.containsKey(id);
            reply.addProperty("registered_item", registered);
            if (!registered) {
                reply.addProperty("ok", true);
                reply.addProperty("complete", true);
                return reply.toString();
            }
            Item target = BuiltInRegistries.ITEM.getValue(id);
            boolean buildable = false;
            if (target instanceof BlockItem blockItem) {
                var state = blockItem.getBlock().defaultBlockState();
                buildable = state.isCollisionShapeFullBlock(mc.level, BlockPos.ZERO) && state.getFluidState().isEmpty()
                    && !(blockItem.getBlock() instanceof FallingBlock) && !state.hasBlockEntity();
            }
            reply.addProperty("building_block", buildable);
            JsonObject fuels = new JsonObject();
            for (var candidate : candidates) {
                if (candidate.has(DataComponents.COOKING_FUEL)) {
                    // Client does not evaluate server loot contexts; expose conservative presence.
                    fuels.addProperty(BuiltInRegistries.ITEM.getKey(candidate.getItem()).getPath(), 200);
                }
            }
            reply.add("fuels", fuels);

            var ctx = SlotDisplayContext.fromLevel(mc.level);
            boolean complete = true;
            int scanned = 0;
            outer:
            for (var collection : mc.player.getRecipeBook().getCollections()) {
                for (var recipeEntry : collection.getRecipes()) {
                    if (++scanned > MAX_RECIPE_SCAN) { complete = false; break outer; }
                    var outputs = recipeEntry.resultItems(ctx);
                    if (outputs.isEmpty()) continue;
                    ItemStack output = outputs.get(0);
                    if (output.isEmpty() || !output.is(target)) continue;
                    if (recipes.size() >= MAX_RECIPES) { complete = false; continue; }

                    RecipeDisplay display = recipeEntry.display();
                    JsonObject entry = new JsonObject();
                    entry.addProperty("id", PREFIX + recipeEntry.id().index());
                    if (display instanceof ShapedCraftingRecipeDisplay shaped) {
                        entry.addProperty("type", "minecraft:crafting");
                        entry.addProperty("requires_crafting_table", !fits2x2(shaped));
                        entry.addProperty("width", shaped.width());
                        entry.addProperty("height", shaped.height());
                    } else if (display instanceof ShapelessCraftingRecipeDisplay shapeless) {
                        entry.addProperty("type", "minecraft:crafting");
                        entry.addProperty("requires_crafting_table", !fits2x2(shapeless));
                    } else if (display instanceof FurnaceRecipeDisplay furnace) {
                        entry.addProperty("type", "minecraft:smelting");
                        entry.addProperty("cooking_ticks", furnace.duration());
                    } else {
                        continue;
                    }
                    entry.addProperty("output_count", output.getCount());
                    if (Mc26.hasExtraComponents(output)) entry.addProperty("output_nbt", output.getComponentsPatch().toString());

                    JsonArray slots = new JsonArray();
                    var requirements = recipeEntry.craftingRequirements();
                    boolean detailsComplete = requirements.isPresent() && !requirements.get().isEmpty() && requirements.get().size() <= 9;
                    if (requirements.isPresent()) {
                        List<Ingredient> ingredients = requirements.get();
                        for (int i = 0; i < Math.min(ingredients.size(), 9); i++) {
                            Ingredient ingredient = ingredients.get(i);
                            if (ingredient.isEmpty()) { slots.add(JsonNull.INSTANCE); continue; }
                            JsonElement constraint = Ingredient.CODEC.encodeStart(JsonOps.INSTANCE, ingredient).result().orElse(JsonNull.INSTANCE);
                            if (constraint.toString().length() > 2048) { detailsComplete = false; break; }
                            JsonObject slot = new JsonObject();
                            slot.add("constraint", constraint);
                            JsonArray examples = new JsonArray();
                            JsonObject remainders = new JsonObject();
                            var matches = ingredient.items().toList();
                            for (int j = 0; j < Math.min(matches.size(), 4); j++) {
                                ItemStack sample = new ItemStack(matches.get(j));
                                examples.add(BuiltInRegistries.ITEM.getKey(sample.getItem()).toString());
                                addRemainder(remainders, sample);
                            }
                            slot.add("example_items", examples);
                            slot.addProperty("examples_only", true);
                            slot.addProperty("examples_truncated", matches.size() > 4);
                            if (candidateArgs != null) {
                                JsonArray accepted = new JsonArray();
                                for (ItemStack candidate : candidates) {
                                    if (!ingredient.test(candidate)) continue;
                                    accepted.add(BuiltInRegistries.ITEM.getKey(candidate.getItem()).toString());
                                    addRemainder(remainders, candidate);
                                }
                                slot.add("candidates", accepted);
                            }
                            slot.add("remainders", remainders);
                            slots.add(slot);
                        }
                    }
                    entry.add("slots", slots);
                    entry.addProperty("ingredients_complete", detailsComplete);
                    if (reply.toString().length() + entry.toString().length() + 2 > MAX_RECIPE_BYTES) {
                        complete = false;
                        continue;
                    }
                    recipes.add(entry);
                }
            }
            reply.addProperty("ok", true);
            reply.addProperty("complete", complete);
            return reply.toString();
        } catch (RuntimeException error) {
            LogUtils.getLogger().warn("wayfolk: client recipe observation failed", error);
            reply.addProperty("error", "recipe data is unavailable");
            return reply.toString();
        }
    }

    private static void addRemainder(JsonObject remainders, ItemStack sample) {
        ItemStack rest = Mc26.craftingRemainder(sample);
        if (rest.isEmpty()) return;
        remainders.addProperty(BuiltInRegistries.ITEM.getKey(sample.getItem()).toString(),
            BuiltInRegistries.ITEM.getKey(rest.getItem()).toString());
    }
}
