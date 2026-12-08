package dev.monofuel.wayfolk;

import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import net.minecraft.core.component.DataComponentPatch;
import net.minecraft.core.component.DataComponents;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.core.registries.Registries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.tags.TagKey;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.ai.attributes.Attributes;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.component.ItemAttributeModifiers;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Recipe;
import net.minecraft.world.item.crafting.ShapedRecipe;
import net.minecraft.world.item.crafting.display.RecipeDisplay;
import net.minecraft.world.item.crafting.display.SlotDisplay;
import net.minecraft.world.item.equipment.Equippable;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.chunk.LevelChunk;
import net.minecraft.world.level.chunk.status.ChunkStatus;
import org.bukkit.Chunk;
import org.bukkit.NamespacedKey;
import org.bukkit.craftbukkit.CraftChunk;
import org.bukkit.persistence.PersistentDataType;

/** Minecraft 1.21.8 and Paper API compatibility helpers for server companions. */
public final class Mc21 {
    static final TagKey<Block> C_ORES = TagKey.create(Registries.BLOCK, ResourceLocation.fromNamespaceAndPath("c", "ores"));
    private static final NamespacedKey STORAGE_ID_KEY = new NamespacedKey(Wayfolk.MODID, "storage_id");

    private Mc21() {}

    static List<LevelChunk> loadedChunks(ServerLevel level) {
        List<LevelChunk> chunks = new ArrayList<>();
        for (Chunk chunk : level.getWorld().getLoadedChunks()) {
            if (((CraftChunk) chunk).getHandle(ChunkStatus.FULL) instanceof LevelChunk full) {
                chunks.add(full);
            }
        }
        return chunks;
    }

    static UUID readStorageId(ChestBlockEntity chest) {
        String raw = chest.persistentDataContainer.get(STORAGE_ID_KEY, PersistentDataType.STRING);
        if (raw == null || raw.isEmpty()) return null;
        try {
            return UUID.fromString(raw);
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    static void writeStorageId(ChestBlockEntity chest, UUID id) {
        chest.persistentDataContainer.set(STORAGE_ID_KEY, PersistentDataType.STRING, id.toString());
    }

    public static boolean customStack(ItemStack stack) {
        if (stack.isEmpty()) return false;
        DataComponentPatch patch = stack.getComponentsPatch();
        if (patch.isEmpty()) return false;
        if (stack.isDamageableItem() && patch.forget(type -> type == DataComponents.DAMAGE).isEmpty()) {
            return false;
        }
        return true;
    }

    public static boolean hasExtraComponents(ItemStack stack) {
        return !stack.isEmpty() && !stack.getComponentsPatch().isEmpty();
    }

    static boolean isEdible(ItemStack stack) {
        return !stack.isEmpty() && stack.has(DataComponents.FOOD);
    }

    static boolean isArmor(ItemStack stack) {
        Equippable eq = stack.get(DataComponents.EQUIPPABLE);
        return eq != null && eq.slot().isArmor();
    }

    static EquipmentSlot armorSlot(ItemStack stack) {
        Equippable eq = stack.get(DataComponents.EQUIPPABLE);
        return eq != null ? eq.slot() : EquipmentSlot.MAINHAND;
    }

    static int armorDefense(ItemStack stack) {
        Equippable eq = stack.get(DataComponents.EQUIPPABLE);
        if (eq == null) return 0;
        ItemAttributeModifiers mods = stack.getOrDefault(DataComponents.ATTRIBUTE_MODIFIERS, ItemAttributeModifiers.EMPTY);
        double[] total = {0.0};
        mods.forEach(eq.slot(), (attr, mod) -> {
            if (attr.equals(Attributes.ARMOR)) total[0] += mod.amount();
        });
        return (int) Math.round(total[0]);
    }

    public static ItemStack craftingRemainder(ItemStack stack) {
        return stack.getItem().getCraftingRemainder();
    }

    static int burnTime(ServerLevel level, ItemStack stack) {
        if (stack.isEmpty()) return 0;
        return level.fuelValues().burnDuration(stack);
    }

    static boolean isOre(BlockState state) {
        if (state.is(C_ORES)) return true;
        return state.getBlock().builtInRegistryHolder().tags().anyMatch(tag -> {
            ResourceLocation id = tag.location();
            return (id.getNamespace().equals("c") && (id.getPath().equals("ores") || id.getPath().startsWith("ores/")))
                || (id.getNamespace().equals("minecraft") && id.getPath().endsWith("_ores"));
        });
    }

    public static void swingHand(LivingEntity entity, InteractionHand hand) {
        entity.swing(hand, true);
    }

    static ItemStack recipeOutput(Recipe<?> recipe) {
        for (RecipeDisplay display : recipe.display()) {
            SlotDisplay result = display.result();
            if (result instanceof SlotDisplay.ItemStackSlotDisplay stackDisplay) {
                return stackDisplay.stack().copy();
            }
            if (result instanceof SlotDisplay.ItemSlotDisplay itemDisplay) {
                return new ItemStack(itemDisplay.item());
            }
        }
        return ItemStack.EMPTY;
    }

    static boolean fitsIn2x2(CraftingRecipe recipe) {
        if (recipe instanceof ShapedRecipe shaped) {
            return shaped.getWidth() <= 2 && shaped.getHeight() <= 2;
        }
        return recipe.placementInfo().ingredients().size() <= 4;
    }

    static Item itemOrAir(ResourceLocation id) {
        return BuiltInRegistries.ITEM.getValue(id);
    }
}
