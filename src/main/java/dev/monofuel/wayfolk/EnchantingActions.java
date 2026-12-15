package dev.monofuel.wayfolk;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.sounds.SoundEvents;
import net.minecraft.sounds.SoundSource;
import net.minecraft.util.RandomSource;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.item.ArmorItem;
import net.minecraft.world.item.EnchantedBookItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.enchantment.EnchantmentHelper;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.EnchantmentTableBlock;

/** Vanilla survival enchanting and armor-equipping helpers extracted from FolkPlayer. */
final class EnchantingActions {
    private EnchantingActions() {}

    static void enchantAtTable(FolkPlayer folk, ServerLevel level, BlockPos pos, JsonObject request, JsonObject result) {
        if (!level.getBlockState(pos).is(Blocks.ENCHANTING_TABLE)) {
            throw new IllegalArgumentException("enchanting table is missing");
        }
        if (!request.has("item")) throw new IllegalArgumentException("enchant requires item");
        String itemName = request.get("item").getAsString();
        ResourceLocation id = ResourceLocation.tryParse(itemName.contains(":") ? itemName : "minecraft:" + itemName);
        if (id == null) throw new IllegalArgumentException("unknown enchant item");
        Item targetItem = BuiltInRegistries.ITEM.get(id);
        if (targetItem == Items.AIR) throw new IllegalArgumentException("unknown enchant item");

        Inventory inv = folk.getInventory();
        int itemSlot = -1;
        for (int i = 0; i < inv.items.size(); i++) {
            ItemStack s = inv.items.get(i);
            if (!s.isEmpty() && s.is(targetItem) && !s.isEnchanted() && (s.isEnchantable() || s.is(Items.BOOK))) {
                itemSlot = i;
                break;
            }
        }
        if (itemSlot < 0) throw new IllegalArgumentException("no unenchanted " + itemName + " in inventory");

        int lapisHave = 0;
        for (int i = 0; i < inv.items.size(); i++) {
            ItemStack s = inv.items.get(i);
            if (s.is(Items.LAPIS_LAZULI)) lapisHave += s.getCount();
        }

        int bookshelfPower = 0;
        for (BlockPos offset : EnchantmentTableBlock.BOOKSHELF_OFFSETS) {
            if (EnchantmentTableBlock.isValidBookShelf(level, pos, offset)) {
                bookshelfPower++;
            }
        }
        bookshelfPower = Math.min(15, bookshelfPower);

        ItemStack stack = inv.items.get(itemSlot);
        var random = RandomSource.create(folk.getEnchantmentSeed());
        int[] costs = new int[3];
        for (int s = 0; s < 3; s++) {
            int c = EnchantmentHelper.getEnchantmentCost(random, s, bookshelfPower, stack);
            costs[s] = c < s + 1 ? 0 : c;
        }

        int chosen = -1;
        int requestedSlot = request.has("slot") ? request.get("slot").getAsInt() : -1;
        if (requestedSlot >= 0 && requestedSlot <= 2) {
            if (costs[requestedSlot] > 0 && folk.experienceLevel >= costs[requestedSlot] && lapisHave >= requestedSlot + 1) {
                chosen = requestedSlot;
            }
        } else {
            for (int s = 2; s >= 0; s--) {
                if (costs[s] > 0 && folk.experienceLevel >= costs[s] && lapisHave >= s + 1) {
                    chosen = s;
                    break;
                }
            }
        }
        result.addProperty("bookshelves", bookshelfPower);
        result.addProperty("experienceLevel", folk.experienceLevel);
        result.addProperty("lapis", lapisHave);
        if (chosen < 0) {
            int minCost = costs[0] > 0 ? costs[0] : 1;
            throw new IllegalArgumentException("need at least " + minCost + " XP levels and 1 lapis_lazuli (have "
                + folk.experienceLevel + " XP, " + lapisHave + " lapis)");
        }

        int lapisCost = chosen + 1;
        var enchantRandom = RandomSource.create(folk.getEnchantmentSeed() + chosen);
        var applied = EnchantmentHelper.selectEnchantment(enchantRandom, stack, costs[chosen], false);
        if (applied.isEmpty()) throw new IllegalStateException("no valid enchantments rolled for " + itemName);

        int lapisLeft = lapisCost;
        for (int i = 0; i < inv.items.size() && lapisLeft > 0; i++) {
            ItemStack s = inv.items.get(i);
            if (!s.is(Items.LAPIS_LAZULI)) continue;
            int take = Math.min(lapisLeft, s.getCount());
            s.shrink(take);
            lapisLeft -= take;
        }

        ItemStack out = stack;
        if (stack.is(Items.BOOK)) {
            stack.shrink(1);
            out = new ItemStack(Items.ENCHANTED_BOOK);
            for (var inst : applied) {
                EnchantedBookItem.addEnchantment(out, inst);
            }
            if (!inv.add(out)) folk.drop(out, false, true);
        } else {
            for (var inst : applied) {
                out.enchant(inst.enchantment, inst.level);
            }
        }
        folk.onEnchantmentPerformed(out, lapisCost);
        inv.setChanged();
        folk.swing(InteractionHand.MAIN_HAND, true);
        level.playSound(null, pos, SoundEvents.ENCHANTMENT_TABLE_USE,
            SoundSource.BLOCKS, 1.0f, level.random.nextFloat() * 0.1f + 0.9f);

        JsonArray names = new JsonArray();
        for (var inst : applied) {
            var key = BuiltInRegistries.ENCHANTMENT.getKey(inst.enchantment);
            names.add((key != null ? key.getPath() : "enchant") + " " + inst.level);
        }
        result.addProperty("slot", chosen);
        result.addProperty("levelCost", costs[chosen]);
        result.addProperty("lapisSpent", lapisCost);
        result.add("enchantments", names);
    }

    static int equipBestArmor(FolkPlayer folk) {
        return equipBestArmor(folk, false);
    }

    static int equipBestArmor(FolkPlayer folk, boolean preferGold) {
        Inventory inv = folk.getInventory();
        int equipped = 0;
        for (var eqSlot : new EquipmentSlot[]{
                EquipmentSlot.HEAD, EquipmentSlot.CHEST, EquipmentSlot.LEGS, EquipmentSlot.FEET}) {
            ItemStack current = folk.getItemBySlot(eqSlot);
            int curScore = armorScore(current);
            int bestIdx = -1;
            int bestScore = curScore;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack cand = inv.items.get(i);
                if (cand.isEmpty() || !(cand.getItem() instanceof ArmorItem armor)) continue;
                if (armor.getEquipmentSlot() != eqSlot) continue;
                int score = armorScore(cand);
                if (score > bestScore) {
                    bestScore = score;
                    bestIdx = i;
                }
            }
            if (bestIdx >= 0) {
                ItemStack next = inv.items.get(bestIdx).copy();
                inv.items.set(bestIdx, current.copy());
                folk.setItemSlot(eqSlot, next);
                equipped++;
            }
        }
        // In the Nether (or near Piglins), ensure at least one piece of gold armor is worn if carried.
        if (preferGold && !net.minecraft.world.entity.monster.piglin.PiglinAi.isWearingGold(folk)) {
            for (var eqSlot : new EquipmentSlot[]{
                    EquipmentSlot.FEET, EquipmentSlot.HEAD, EquipmentSlot.LEGS, EquipmentSlot.CHEST}) {
                int goldIdx = -1;
                for (int i = 0; i < inv.items.size(); i++) {
                    ItemStack cand = inv.items.get(i);
                    if (cand.isEmpty() || !(cand.getItem() instanceof ArmorItem armor)) continue;
                    if (armor.getEquipmentSlot() == eqSlot && cand.makesPiglinsNeutral(folk)) {
                        goldIdx = i;
                        break;
                    }
                }
                if (goldIdx >= 0) {
                    ItemStack current = folk.getItemBySlot(eqSlot);
                    ItemStack next = inv.items.get(goldIdx).copy();
                    inv.items.set(goldIdx, current.copy());
                    folk.setItemSlot(eqSlot, next);
                    equipped++;
                    break;
                }
            }
        }
        // Auto-equip the freshest/enchanted carried shield into offhand (replacing an unenchanted more-damaged shield).
        ItemStack curOff = folk.getOffhandItem();
        if (curOff.isEmpty() || (curOff.getItem() instanceof net.minecraft.world.item.ShieldItem && !curOff.isEnchanted())) {
            int curScore = curOff.isEmpty() ? -1 : (curOff.getMaxDamage() - curOff.getDamageValue());
            int bestIdx = -1;
            int bestScore = curScore;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack cand = inv.items.get(i);
                if (cand.getItem() instanceof net.minecraft.world.item.ShieldItem) {
                    int score = (cand.isEnchanted() ? 100000 : 0) + (cand.getMaxDamage() - cand.getDamageValue());
                    if (score > bestScore) {
                        bestScore = score;
                        bestIdx = i;
                    }
                }
            }
            if (bestIdx >= 0) {
                ItemStack next = inv.items.get(bestIdx).copy();
                inv.items.set(bestIdx, curOff.copy());
                folk.setItemSlot(EquipmentSlot.OFFHAND, next);
                equipped++;
            }
        }
        if (equipped > 0) inv.setChanged();
        return equipped;
    }

    private static int armorScore(ItemStack stack) {
        if (stack.isEmpty() || !(stack.getItem() instanceof ArmorItem armor)) return -1;
        int score = armor.getDefense() * 100 + (stack.isEnchanted() ? 500 : 0) + (int) (armor.getToughness() * 50);
        if (!stack.isEnchanted() && stack.isDamageableItem() && stack.getMaxDamage() > 0) {
            int rem = Math.max(0, stack.getMaxDamage() - stack.getDamageValue());
            int pct = (rem * 100) / stack.getMaxDamage();
            if (pct <= 15 || rem <= 2) {
                score -= 80;
            }
            score += pct / 5;
        }
        return score;
    }

    /** Upgrade a diamond armor piece or tool to Netherite at a nearby Smithing Table (consuming template + ingot, preserving NBT/enchants). */
    static String smithingUpgrade(FolkPlayer folk, String payload) {
        JsonObject result = new JsonObject();
        result.addProperty("ok", false);
        try {
            var level = folk.serverLevel();
            BlockPos tablePos = null;
            if (payload != null && !payload.isBlank()) {
                JsonObject req = com.google.gson.JsonParser.parseString(payload).getAsJsonObject();
                if (req.has("x") && req.has("y") && req.has("z")) {
                    tablePos = new BlockPos(req.get("x").getAsInt(), req.get("y").getAsInt(), req.get("z").getAsInt());
                }
            }
            if (tablePos == null) {
                BlockPos c = folk.blockPosition();
                for (int dx = -5; dx <= 5 && tablePos == null; dx++) {
                    for (int dy = -2; dy <= 2 && tablePos == null; dy++) {
                        for (int dz = -5; dz <= 5 && tablePos == null; dz++) {
                            BlockPos p = c.offset(dx, dy, dz);
                            if (level.getBlockState(p).is(Blocks.SMITHING_TABLE)) tablePos = p;
                        }
                    }
                }
            }
            if (tablePos == null || tablePos.distSqr(folk.blockPosition()) > 36.0
                    || !level.getBlockState(tablePos).is(Blocks.SMITHING_TABLE)) {
                throw new IllegalArgumentException("need a smithing_table within 6 blocks");
            }
            var inv = folk.getInventory();
            int tmplSlot = -1, ingotSlot = -1;
            for (int i = 0; i < inv.items.size(); i++) {
                ItemStack st = inv.items.get(i);
                if (tmplSlot < 0 && st.is(Items.NETHERITE_UPGRADE_SMITHING_TEMPLATE)) tmplSlot = i;
                if (ingotSlot < 0 && st.is(Items.NETHERITE_INGOT)) ingotSlot = i;
            }
            if (tmplSlot < 0) throw new IllegalArgumentException("missing netherite_upgrade_smithing_template");
            if (ingotSlot < 0) throw new IllegalArgumentException("missing netherite_ingot");

            String want = "";
            if (payload != null && !payload.isBlank()) {
                JsonObject req = com.google.gson.JsonParser.parseString(payload).getAsJsonObject();
                if (req.has("item")) want = req.get("item").getAsString().toLowerCase(java.util.Locale.ROOT);
            }
            // Check equipped armor slots first, then carried inventory.
            EquipmentSlot eqHit = null;
            int invHit = -1;
            net.minecraft.world.item.Item upgradedItem = null;
            for (EquipmentSlot eq : new EquipmentSlot[]{EquipmentSlot.CHEST, EquipmentSlot.LEGS, EquipmentSlot.FEET, EquipmentSlot.HEAD}) {
                ItemStack st = folk.getItemBySlot(eq);
                var up = diamondToNetherite(st.getItem());
                if (up != null && (want.isEmpty() || want.equals(BuiltInRegistries.ITEM.getKey(st.getItem()).getPath()))) {
                    eqHit = eq;
                    upgradedItem = up;
                    break;
                }
            }
            if (eqHit == null) {
                for (int i = 0; i < inv.items.size(); i++) {
                    ItemStack st = inv.items.get(i);
                    var up = diamondToNetherite(st.getItem());
                    if (up != null && (want.isEmpty() || want.equals(BuiltInRegistries.ITEM.getKey(st.getItem()).getPath()))) {
                        invHit = i;
                        upgradedItem = up;
                        break;
                    }
                }
            }
            if (upgradedItem == null) throw new IllegalArgumentException("no upgradable diamond armor or tool found");

            ItemStack src = eqHit != null ? folk.getItemBySlot(eqHit) : inv.items.get(invHit);
            String fromName = BuiltInRegistries.ITEM.getKey(src.getItem()).getPath();
            String toName = BuiltInRegistries.ITEM.getKey(upgradedItem).getPath();
            ItemStack out = new ItemStack(upgradedItem, 1);
            if (src.hasTag()) out.setTag(src.getTag().copy());

            inv.items.get(tmplSlot).shrink(1);
            inv.items.get(ingotSlot).shrink(1);
            if (eqHit != null) {
                folk.setItemSlot(eqHit, out);
            } else {
                inv.items.set(invHit, out);
            }
            inv.setChanged();
            folk.swing(net.minecraft.world.InteractionHand.MAIN_HAND, true);
            result.addProperty("ok", true);
            result.addProperty("from", fromName);
            result.addProperty("to", toName);
        } catch (RuntimeException error) {
            result.addProperty("ok", false);
            result.addProperty("error", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
        }
        return result.toString();
    }

    private static net.minecraft.world.item.Item diamondToNetherite(net.minecraft.world.item.Item item) {
        if (item == Items.DIAMOND_HELMET) return Items.NETHERITE_HELMET;
        if (item == Items.DIAMOND_CHESTPLATE) return Items.NETHERITE_CHESTPLATE;
        if (item == Items.DIAMOND_LEGGINGS) return Items.NETHERITE_LEGGINGS;
        if (item == Items.DIAMOND_BOOTS) return Items.NETHERITE_BOOTS;
        if (item == Items.DIAMOND_SWORD) return Items.NETHERITE_SWORD;
        if (item == Items.DIAMOND_PICKAXE) return Items.NETHERITE_PICKAXE;
        if (item == Items.DIAMOND_AXE) return Items.NETHERITE_AXE;
        if (item == Items.DIAMOND_SHOVEL) return Items.NETHERITE_SHOVEL;
        if (item == Items.DIAMOND_HOE) return Items.NETHERITE_HOE;
        return null;
    }
}
