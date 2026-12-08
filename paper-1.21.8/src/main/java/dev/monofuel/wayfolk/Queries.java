package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonNull;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.mojang.logging.LogUtils;
import com.mojang.serialization.JsonOps;
import dev.monofuel.wayfolk.nim.Query;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.util.ArrayList;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.core.component.DataComponents;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.ai.attributes.Attributes;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.AbstractCookingRecipe;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.item.crafting.RecipeHolder;
import net.minecraft.world.item.crafting.ShapedRecipe;
import net.minecraft.world.level.BlockGetter;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.chunk.status.ChunkStatus;
import net.minecraft.world.level.pathfinder.PathType;
import net.minecraft.world.level.pathfinder.PathfindingContext;
import net.minecraft.world.level.pathfinder.WalkNodeEvaluator;
import net.minecraft.world.phys.Vec3;

/** Answers world queries that Lua policies send through Nim. */
public final class Queries {
    private static final int MAX_QUERIES_PER_TICK = 2;
    private static final int MAX_RECIPES = 16;
    private static final int MAX_RECIPE_SCAN = 4096;
    private static final int MAX_RECIPE_BYTES = 24000;
    private static final int MAX_RECIPE_CANDIDATES = 96;

    private Queries() {}

    /** Answers every pending query. Server thread. */
    public static void answerPending() {
        for (int i = 0; i < MAX_QUERIES_PER_TICK && Wayfolk.pendingQueries() > 0; i++) {
            try (Query q = Wayfolk.takeQuery()) {
                FolkPlayer folk = Folks.get(q.getFolk());
                String result = "";
                if (folk != null && q.getKind().equals("findBlocks")) {
                    result = BlockDiscovery.find(folk, q.getName(), (int) q.getRadius());
                } else if (folk != null && q.getKind().equals("region")) {
                    result = region(folk, q.getName());
                } else if (folk != null && q.getKind().equals("recipe")) {
                    result = recipe(folk, q.getName());
                } else if (folk != null && q.getKind().equals("path")) {
                    result = walkingPath(folk, q.getName());
                } else if (folk != null && q.getKind().equals("inventory")) {
                    JsonObject reply = new JsonObject();
                    JsonArray items = new JsonArray();
                    var invItems = folk.getInventory().getNonEquipmentItems();
                    for (int slot = 0; slot < invItems.size(); slot++) {
                        ItemStack stack = invItems.get(slot);
                        if (stack.isEmpty()) continue;
                        JsonObject entry = new JsonObject();
                        entry.addProperty("slot", slot);
                        entry.addProperty("item", BuiltInRegistries.ITEM.getKey(stack.getItem()).getPath());
                        entry.addProperty("count", stack.getCount());
                        entry.addProperty("damage", stack.getDamageValue());
                        entry.addProperty("maxDamage", stack.getMaxDamage());
                        var food = stack.get(DataComponents.FOOD);
                        if (food != null) entry.addProperty("nutrition", food.nutrition());
                        entry.addProperty("custom", Survival.custom(stack));
                        items.add(entry);
                    }
                    reply.addProperty("ok", true);
                    reply.add("items", items);
                    result = reply.toString();
                } else if (folk != null && q.getKind().equals("pickupDrops")) {
                    result = PickupSurvey.observe(folk.level(), folk, Bridge.DROP_RANGE, q.getName());
                } else if (folk != null && q.getKind().equals("survival")) {
                    result = Survival.inspect(folk);
                } else if (folk != null && q.getKind().equals("livestock")) {
                    result = Livestock.inspect(folk, (int) q.getRadius(), q.getRadius() == 0);
                } else if (folk != null && q.getKind().equals("visibleLivestock")) {
                    result = Livestock.inspect(folk, (int) q.getRadius(), true);
                } else if (folk != null && q.getKind().equals("villagers")) {
                    result = Trading.inspect(folk, (int) q.getRadius());
                } else if (folk != null && q.getKind().equals("villagerOffers")) {
                    result = Trading.offers(folk, q.getName());
                } else if (folk != null && q.getKind().equals("villagerTrade")) {
                    result = Trading.trade(folk, q.getName());
                } else if (folk != null && q.getKind().equals("villagerTradeResolve")) {
                    result = Trading.resolve(folk, q.getName());
                } else if (folk != null && q.getKind().equals("useHeld")) {
                    result = Survival.useHeld(folk, q.getName());
                } else if (folk != null && q.getKind().equals("attackEntity")) {
                    result = Survival.attack(folk, q.getName());
                } else if (folk != null && q.getKind().equals("craft")) {
                    result = folk.craftRequest(q.getName());
                } else if (folk != null && q.getKind().equals("chooseName")) {
                    JsonObject reply = new JsonObject();
                    try {
                        folk.chooseName(q.getName());
                        reply.addProperty("ok", true);
                        reply.addProperty("name", folk.getGameProfile().getName());
                    } catch (IllegalArgumentException error) {
                        reply.addProperty("ok", false);
                        reply.addProperty("error", error.getMessage());
                    }
                    result = reply.toString();
                } else if (folk != null && (q.getKind().equals("inspect") || q.getKind().equals("interact")
                        || q.getKind().equals("inspectLoadedChests")
                        || q.getKind().equals("chestDestinations") || q.getKind().equals("craftIngredients")
                        || q.getKind().equals("wheatPlot"))) {
                    result = folk.worldRequest(q.getKind(), q.getName());
                }
                Wayfolk.queryResult(q.getId(), q.getFolk(), result);
            }
        }
    }

    /** Vanilla collision/door/elevation search only; the fake player still walks normally. */
    public static String walkingPath(FolkPlayer folk, String arguments) {
        JsonObject reply = new JsonObject();
        reply.addProperty("ok", false);
        reply.addProperty("source", "Minecraft PathFinder/WalkNodeEvaluator");
        try {
            JsonObject args = JsonParser.parseString(arguments).getAsJsonObject();
            double x = args.get("x").getAsDouble(), z = args.get("z").getAsDouble();
            double radius = args.get("radius").getAsDouble();
            double targetY = args.has("targetY") ? args.get("targetY").getAsDouble() : folk.getY();
            if (!Double.isFinite(x) || !Double.isFinite(z) || !Double.isFinite(radius) || radius < 0.1 || radius > 5
                || Math.abs(x - folk.getX()) > 48 || Math.abs(z - folk.getZ()) > 48
                || !Double.isFinite(targetY) || Math.abs(targetY - folk.getY()) > 12)
                throw new IllegalArgumentException("walking target is outside the bounded search");
            var level = folk.level();
            var context = new net.minecraft.world.entity.npc.Villager(net.minecraft.world.entity.EntityType.VILLAGER, level) {
                @Override public net.minecraft.world.entity.EntityDimensions getDefaultDimensions(net.minecraft.world.entity.Pose pose) {
                    return net.minecraft.world.entity.EntityDimensions.fixed(0.6F, 1.8F);
                }
            };
            context.snapTo(folk.getX(), folk.getY(), folk.getZ());
            context.setOnGround(folk.onGround());
            var stepAttr = context.getAttribute(Attributes.STEP_HEIGHT);
            if (stepAttr != null) stepAttr.setBaseValue(folk.maxUpStep());
            context.setPathfindingMalus(PathType.WATER, 8);
            context.setPathfindingMalus(PathType.LAVA, -1);
            JsonObject avoid = args.has("avoid") ? args.getAsJsonObject("avoid") : null;
            JsonObject support = args.has("avoidSupport") ? args.getAsJsonObject("avoidSupport") : null;
            BlockPos excludedFeet = support == null ? null : new BlockPos(support.get("x").getAsInt(), support.get("y").getAsInt() + 1, support.get("z").getAsInt());
            var evaluator = new WalkNodeEvaluator() {
                @Override public int getNeighbors(net.minecraft.world.level.pathfinder.Node[] neighbors,
                    net.minecraft.world.level.pathfinder.Node from) {
                    int count = super.getNeighbors(neighbors, from), kept = 0;
                    double start = WalkNodeEvaluator.getFloorLevel(level, new BlockPos(from.x, from.y, from.z));
                    for (int i = 0; i < count; i++) {
                        var node = neighbors[i];
                        if (excludedFeet != null && node.x == excludedFeet.getX() && node.y == excludedFeet.getY() && node.z == excludedFeet.getZ()) continue;
                        double height = WalkNodeEvaluator.getFloorLevel(level, new BlockPos(node.x, node.y, node.z));
                        if (height - start <= 1.001 && start - height <= 2.001) neighbors[kept++] = node;
                    }
                    return kept;
                }
                @Override public PathType getPathTypeOfMob(PathfindingContext ctx, int bx, int by, int bz, net.minecraft.world.entity.Mob mob) {
                    if (avoid != null && bx >= avoid.get("x0").getAsInt() && bx <= avoid.get("x1").getAsInt()
                        && bz >= avoid.get("z0").getAsInt() && bz <= avoid.get("z1").getAsInt())
                        return PathType.BLOCKED;
                    var type = super.getPathTypeOfMob(ctx, bx, by, bz, mob);
                    if (type == PathType.WATER) {
                        BlockPos at = new BlockPos(bx, by, bz);
                        BlockGetter world = ctx.level();
                        if (!world.getFluidState(at.above()).isEmpty() || world.getBlockState(at.below()).getCollisionShape(world, at.below()).isEmpty())
                            return PathType.BLOCKED;
                    }
                    return type;
                }
            };
            evaluator.setCanOpenDoors(true);
            evaluator.setCanPassDoors(true);
            evaluator.setCanFloat(false);
            var targets = new java.util.HashSet<BlockPos>();
            int y = (int) Math.floor(folk.getY());
            double cellRadius = Math.max(radius, Math.sqrt(0.5));
            for (int tx = (int) Math.floor(x - cellRadius); tx <= (int) Math.floor(x + cellRadius); tx++)
                for (int tz = (int) Math.floor(z - cellRadius); tz <= (int) Math.floor(z + cellRadius); tz++) {
                    if (Math.hypot(tx + 0.5 - x, tz + 0.5 - z) > cellRadius) continue;
                    int low = args.has("targetY") ? (int) Math.floor(targetY) - 1 : y - 6;
                    int high = args.has("targetY") ? (int) Math.ceil(targetY) + 1 : y + 6;
                    for (int ty = low; ty <= high; ty++) {
                        BlockPos at = new BlockPos(tx, ty, tz);
                        if (at.equals(excludedFeet)) continue;
                        if (level.getBlockState(at.below()).getCollisionShape(level, at.below()).isEmpty()
                            || level.getBlockState(at.below()).hasBlockEntity()
                            || (!level.getFluidState(at).isEmpty() && !level.getFluidState(at).is(net.minecraft.tags.FluidTags.WATER))
                            || !level.getFluidState(at.below()).isEmpty() || !level.getFluidState(at.above()).isEmpty()) continue;
                        var body = level.getBlockState(at); var head = level.getBlockState(at.above());
                        if (args.has("targetY") && Math.abs(WalkNodeEvaluator.getFloorLevel(level, at) - targetY) > 1.2) continue;
                        if ((body.getCollisionShape(level, at).isEmpty() || body.is(net.minecraft.tags.BlockTags.WOODEN_DOORS))
                            && (head.getCollisionShape(level, at.above()).isEmpty() || head.is(net.minecraft.tags.BlockTags.WOODEN_DOORS))) targets.add(at);
                    }
                }
            var origin = folk.blockPosition();
            var region = new net.minecraft.world.level.PathNavigationRegion(level, origin.offset(-64, -16, -64), origin.offset(64, 16, 64));
            var path = targets.isEmpty() ? null : new net.minecraft.world.level.pathfinder.PathFinder(evaluator, 4096)
                .findPath(region, context, targets, 64, 0, 1);
            JsonArray nodes = new JsonArray();
            if (path != null) for (int i = 0; i < Math.min(128, path.getNodeCount()); i++) {
                var node = path.getNode(i);
                JsonObject n = new JsonObject();
                n.addProperty("x", node.x + 0.5); n.addProperty("z", node.z + 0.5);
                double feetY = WalkNodeEvaluator.getFloorLevel(level, new BlockPos(node.x, node.y, node.z));
                n.addProperty("y", feetY);
                n.addProperty("water", level.getFluidState(BlockPos.containing(node.x, feetY, node.z)).is(net.minecraft.tags.FluidTags.WATER));
                BlockPos feet = BlockPos.containing(node.x, feetY, node.z);
                var gate = level.getBlockState(feet);
                if (gate.getBlock() instanceof net.minecraft.world.level.block.FenceGateBlock
                    && gate.getValue(net.minecraft.world.level.block.FenceGateBlock.OPEN)) n.addProperty("gateY", feet.getY());
                nodes.add(n);
            }
            context.discard();
            reply.addProperty("ok", true);
            reply.addProperty("reached", path != null && path.canReach());
            reply.add("nodes", nodes);
            if (path == null || !path.canReach()) reply.addProperty("error", "no complete Minecraft walking path within the bounded search");
        } catch (RuntimeException error) {
            reply.addProperty("error", error.getMessage());
        }
        return reply.toString();
    }

    public static String recipe(FolkPlayer folk, String arguments) {
        return recipe(folk.level(), arguments);
    }

    /** Fixed recipes from this world's server recipe manager. */
    public static String recipe(ServerLevel level, String arguments) {
        JsonObject reply = new JsonObject();
        reply.addProperty("ok", false);
        reply.addProperty("complete", false);
        try {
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
                    ResourceLocation key = ResourceLocation.tryParse(value.getAsString());
                    if (key != null && BuiltInRegistries.ITEM.containsKey(key)) candidates.add(new ItemStack(BuiltInRegistries.ITEM.getValue(key)));
                }
            }
            ResourceLocation id = ResourceLocation.fromNamespaceAndPath("minecraft", name);
            reply.addProperty("item", id.toString());
            reply.addProperty("minecraft_version", net.minecraft.SharedConstants.getCurrentVersion().name());
            reply.addProperty("source", "Minecraft RecipeManager with this world's active datapacks");
            reply.addProperty("scope", "Fixed recipe outputs and exposed ingredients only. Special/dynamic recipes are not evaluated. Missing recipes do not prove an item is unobtainable.");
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
            var target = BuiltInRegistries.ITEM.getValue(id);
            boolean buildable = false;
            if (target instanceof net.minecraft.world.item.BlockItem blockItem) {
                var state = blockItem.getBlock().defaultBlockState();
                buildable = state.isCollisionShapeFullBlock(level, BlockPos.ZERO) && state.getFluidState().isEmpty()
                    && !(blockItem.getBlock() instanceof net.minecraft.world.level.block.FallingBlock) && !state.hasBlockEntity();
            }
            reply.addProperty("building_block", buildable);
            JsonObject fuels = new JsonObject();
            for (var candidate : candidates) {
                int ticks = Mc21.burnTime(level, candidate);
                if (ticks > 0) fuels.addProperty(BuiltInRegistries.ITEM.getKey(candidate.getItem()).getPath(), ticks);
            }
            reply.add("fuels", fuels);
            boolean complete = true;
            int scanned = 0;
            for (RecipeHolder<?> holder : level.getServer().getRecipeManager().getRecipes()) {
                if (++scanned > MAX_RECIPE_SCAN) { complete = false; break; }
                var recipe = holder.value();
                if (recipe.isSpecial()) continue;
                var output = Mc21.recipeOutput(recipe);
                if (output.isEmpty() || !output.is(target)) continue;
                if (recipes.size() >= MAX_RECIPES) { complete = false; continue; }
                JsonObject entry = new JsonObject();
                entry.addProperty("id", holder.id().location().toString());
                entry.addProperty("type", BuiltInRegistries.RECIPE_TYPE.getKey(recipe.getType()).toString());
                entry.addProperty("output_count", output.getCount());
                if (Mc21.hasExtraComponents(output)) entry.addProperty("output_nbt", output.getComponentsPatch().toString());
                if (recipe instanceof CraftingRecipe crafting) entry.addProperty("requires_crafting_table", !Mc21.fitsIn2x2(crafting));
                if (recipe instanceof ShapedRecipe shaped) {
                    entry.addProperty("width", shaped.getWidth());
                    entry.addProperty("height", shaped.getHeight());
                }
                if (recipe instanceof AbstractCookingRecipe cooking) entry.addProperty("cooking_ticks", cooking.cookingTime());
                JsonArray slots = new JsonArray();
                var placement = recipe.placementInfo();
                var ingredients = placement.ingredients();
                boolean detailsComplete = !placement.isImpossibleToPlace() && !ingredients.isEmpty() && ingredients.size() <= 9;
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
                entry.add("slots", slots);
                entry.addProperty("ingredients_complete", detailsComplete);
                if (reply.toString().length() + entry.toString().length() + 2 > MAX_RECIPE_BYTES) {
                    complete = false;
                    continue;
                }
                recipes.add(entry);
            }
            reply.addProperty("ok", true);
            reply.addProperty("complete", complete);
            return reply.toString();
        } catch (RuntimeException error) {
            LogUtils.getLogger().warn("wayfolk: recipe observation failed", error);
            reply.addProperty("error", "recipe data is unavailable");
            return reply.toString();
        }
    }

    private static void addRemainder(JsonObject remainders, ItemStack sample) {
        ItemStack rest = Mc21.craftingRemainder(sample);
        if (rest.isEmpty()) return;
        remainders.addProperty(BuiltInRegistries.ITEM.getKey(sample.getItem()).toString(),
            BuiltInRegistries.ITEM.getKey(rest.getItem()).toString());
    }

    static boolean globMatches(String pattern, String value) {
        int p = 0, v = 0, star = -1, matched = 0;
        while (v < value.length()) {
            if (p < pattern.length() && pattern.charAt(p) == value.charAt(v)) { p++; v++; }
            else if (p < pattern.length() && pattern.charAt(p) == '*') { star = p++; matched = v; }
            else if (star >= 0) { p = star + 1; v = ++matched; }
            else return false;
        }
        while (p < pattern.length() && pattern.charAt(p) == '*') p++;
        return p == pattern.length();
    }

    public static boolean loadedSightPath(Level level, Vec3 start, Vec3 end) {
        int[] visited = {0};
        return BlockGetter.traverseBlocks(new Vec3(start.x / 16, .5, start.z / 16),
            new Vec3(end.x / 16, .5, end.z / 16), level,
            (world, pos) -> {
                if (++visited[0] > 64) return Boolean.FALSE;
                int x = pos.getX(), z = pos.getZ();
                var chunk = world instanceof ServerLevel server ? server.getChunkSource().getChunkNow(x, z)
                    : world.getChunkSource().getChunk(x, z, ChunkStatus.FULL, false);
                return chunk == null ? Boolean.FALSE : null;
            },
            world -> Boolean.TRUE);
    }

    private static final int MAX_REGION_SIDE = 16;

    static String region(FolkPlayer folk, String box) {
        String[] p = box.split(",");
        if (p.length != 6) return "";
        int[] v = new int[6];
        try {
            for (int i = 0; i < 6; i++) v[i] = Integer.parseInt(p[i].trim());
        } catch (NumberFormatException e) {
            return "";
        }
        int x1 = Math.min(v[0], v[3]), x2 = Math.max(v[0], v[3]);
        int y1 = Math.min(v[1], v[4]), y2 = Math.max(v[1], v[4]);
        int z1 = Math.min(v[2], v[5]), z2 = Math.max(v[2], v[5]);
        if ((long) x2 - x1 >= MAX_REGION_SIDE || (long) y2 - y1 >= MAX_REGION_SIDE
                || (long) z2 - z1 >= MAX_REGION_SIDE || x1 < -30000000 || x2 > 30000000
                || z1 < -30000000 || z2 > 30000000) {
            return "";
        }
        ServerLevel level = folk.level();
        if (y1 < level.getMinY() || y2 > level.getMaxY()) return "";
        StringBuilder out = new StringBuilder();
        BlockPos.MutableBlockPos cursor = new BlockPos.MutableBlockPos();
        for (int x = x1; x <= x2; x++) {
            for (int z = z1; z <= z2; z++) {
                if (!level.hasChunkAt(cursor.set(x, y1, z))) return "error: chunk unavailable";
                for (int y = y1; y <= y2; y++) {
                    var state = level.getBlockState(cursor.set(x, y, z));
                    if (state.isAir()) continue;
                    if (out.length() > 0) out.append(';');
                    out.append(x).append(',').append(y).append(',').append(z).append(',')
                        .append(BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath());
                }
            }
        }
        return out.toString();
    }
}
