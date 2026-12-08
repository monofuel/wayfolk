package dev.monofuel.wayfolk;

import java.util.Optional;
import java.util.UUID;
import net.fabricmc.fabric.api.attachment.v1.AttachmentRegistry;
import net.fabricmc.fabric.api.attachment.v1.AttachmentType;
import net.minecraft.core.UUIDUtil;
import net.minecraft.core.component.DataComponentPatch;
import net.minecraft.core.component.DataComponents;
import net.minecraft.core.registries.Registries;
import net.minecraft.resources.Identifier;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.tags.TagKey;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.ai.attributes.Attributes;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.ItemStackTemplate;
import net.minecraft.world.item.component.CookingFuel;
import net.minecraft.world.item.component.ItemAttributeModifiers;
import net.minecraft.world.item.component.SwingAnimation;
import net.minecraft.world.item.crafting.CraftingRecipe;
import net.minecraft.world.item.crafting.Recipe;
import net.minecraft.world.item.crafting.ShapedRecipe;
import net.minecraft.world.item.crafting.display.RecipeDisplay;
import net.minecraft.world.item.crafting.display.SlotDisplay;
import net.minecraft.world.item.equipment.Equippable;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.storage.loot.LootContext;
import net.minecraft.world.level.storage.loot.LootParams;
import net.minecraft.world.level.storage.loot.parameters.LootContextParamSets;
import net.minecraft.world.level.storage.loot.providers.number.ints.ResolvableInt;

/** Minecraft 26.4 and Fabric API compatibility helpers for server companions. */
public final class Mc26 {
    static final TagKey<Block> C_ORES = TagKey.create(Registries.BLOCK, Identifier.fromNamespaceAndPath("c", "ores"));
    static final AttachmentType<UUID> STORAGE_ID = AttachmentRegistry.createPersistent(
        Identifier.fromNamespaceAndPath(Wayfolk.MODID, "storage_id"), UUIDUtil.STRING_CODEC);

    private Mc26() {}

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
        return (int) Math.round(mods.compute(Attributes.ARMOR, 0.0, eq.slot()));
    }

    public static ItemStack craftingRemainder(ItemStack stack) {
        ItemStackTemplate remainder = stack.getItem().getCraftingRemainder();
        return remainder == null ? ItemStack.EMPTY : remainder.create();
    }

    static int burnTime(ServerLevel level, ItemStack stack) {
        if (stack.isEmpty()) return 0;
        LootParams params = new LootParams.Builder(level).create(LootContextParamSets.EMPTY);
        LootContext ctx = new LootContext.Builder(params).create(Optional.empty());
        return ResolvableInt.getFromItem(stack, DataComponents.COOKING_FUEL, CookingFuel::burnTime, ctx, 0);
    }

    static boolean isOre(BlockState state) {
        if (state.is(C_ORES)) return true;
        return state.typeHolder().tags().anyMatch(tag -> {
            Identifier id = tag.location();
            return (id.getNamespace().equals("c") && (id.getPath().equals("ores") || id.getPath().startsWith("ores/")))
                || (id.getNamespace().equals("minecraft") && id.getPath().endsWith("_ores"));
        });
    }

    public static void swingHand(LivingEntity entity, InteractionHand hand) {
        entity.swing(hand, SwingAnimation.DEFAULT, true);
    }

    static ItemStack recipeOutput(Recipe<?> recipe) {
        for (RecipeDisplay display : recipe.display()) {
            SlotDisplay result = display.result();
            if (result instanceof SlotDisplay.ItemStackSlotDisplay stackDisplay) {
                return stackDisplay.stack().create();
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

    static Item itemOrAir(Identifier id) {
        return BuiltInRegistriesHelper.item(id);
    }

    private static final class BuiltInRegistriesHelper {
        static Item item(Identifier id) {
            return net.minecraft.core.registries.BuiltInRegistries.ITEM.getValue(id);
        }
    }
}
