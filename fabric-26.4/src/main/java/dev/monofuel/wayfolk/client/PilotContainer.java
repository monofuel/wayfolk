package dev.monofuel.wayfolk.client;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.inventory.AbstractContainerMenu;
import net.minecraft.world.inventory.ContainerInput;
import net.minecraft.world.inventory.FurnaceMenu;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;

/** Bounded, slot-specific vanilla furnace inspection/transfer. No inventory writes. */
final class PilotContainer {
    private final Minecraft mc;
    private final JsonObject args;
    private final long id, deadline;
    private final String actor;
    private int stage, menuId = -1, source, destination, amount, remaining, beforeInventory, beforeSlot, clickedState;
    private String item;
    private boolean deposit;
    private BlockPos position;
    boolean ownsScreen;

    PilotContainer(Minecraft mc, long id, String actor, JsonObject args, long tick) {
        this.mc = mc;
        this.id = id;
        this.actor = actor;
        this.args = args;
        deadline = tick + 36;
    }

    long id() { return id; }
    String actor() { return actor; }

    private int count() {
        int n = 0;
        for (var s : mc.player.getInventory().getNonEquipmentItems()) {
            if (PilotWorld.name(s).equals(item) && !PilotWorld.custom(s)) n += s.getCount();
        }
        return n;
    }

    private static boolean outputFits(AbstractContainerMenu menu, ItemStack output) {
        int remaining = output.getCount();
        for (int i = 3; i < menu.slots.size(); i++) {
            var slot = menu.getSlot(i);
            var carried = slot.getItem();
            if (!slot.mayPlace(output) || !(carried.isEmpty() || ItemStack.isSameItemSameComponents(carried, output))) continue;
            remaining -= Math.max(0, slot.getMaxStackSize(output) - carried.getCount());
            if (remaining <= 0) return true;
        }
        return false;
    }

    private JsonObject finish(JsonObject result) {
        if (ownsScreen && mc.player.containerMenu.containerId == menuId) mc.player.closeContainer();
        ownsScreen = false;
        return result;
    }

    JsonObject tick(long tick) {
        if (tick >= deadline) {
            var menu = mc.player.containerMenu;
            com.mojang.logging.LogUtils.getLogger().warn("Autopilot furnace acknowledgement: stage={} menu={}/{} state={}/{} item={} inventory={}/{} cursor={} destination={}/{} amount={}",
                stage, menu.containerId, menuId, menu.getStateId(), clickedState, item, item == null ? -1 : count(), beforeInventory,
                menu.getCarried().getCount(), destination < menu.slots.size() ? menu.getSlot(destination).getItem().getCount() : -1, beforeSlot, amount);
            return PilotWorld.error("Minecraft has not confirmed the furnace interaction; its input receipt is retained.");
        }
        if (stage == 0) {
            var pos = new BlockPos(args.get("x").getAsInt(), args.get("y").getAsInt(), args.get("z").getAsInt());
            position = pos;
            if (!mc.level.hasChunkAt(pos) || !mc.level.getBlockState(pos).is(Blocks.FURNACE)
                    || mc.player.getEyePosition().distanceTo(Vec3.atCenterOf(pos)) > 4.5) {
                return PilotWorld.error("The retained furnace is not reachable.");
            }
            if (mc.player.containerMenu != mc.player.inventoryMenu) return PilotWorld.error("Another container is open; its contents were left alone.");
            Autopilot.INSTANCE.aimAt(Vec3.atCenterOf(pos));
            var hit = mc.player.pick(4.5, 1, false);
            if (!(hit instanceof BlockHitResult block) || !block.getBlockPos().equals(pos)) return PilotWorld.error("The furnace face is obstructed.");
            mc.gameMode.useItemOn(mc.player, InteractionHand.MAIN_HAND, block);
            ownsScreen = true;
            stage = 1;
            return null;
        }
        var menu = mc.player.containerMenu;
        if (stage == 1) {
            if (!(menu instanceof FurnaceMenu) || menu.getStateId() == 0) return null;
            menuId = menu.containerId;
            if (!menu.getCarried().isEmpty()) return finish(PilotWorld.error("The furnace cursor contains an unconfirmed stack; it was left untouched."));
            String action = args.get("action").getAsString();
            if (action.equals("inspect")) {
                var result = new JsonObject();
                result.addProperty("ok", true);
                var items = new JsonArray();
                for (int i = 0; i < 3; i++) {
                    var stack = menu.getSlot(i).getItem();
                    if (stack.isEmpty()) continue;
                    var entry = new JsonObject();
                    entry.addProperty("slot", i);
                    entry.addProperty("item", PilotWorld.name(stack));
                    entry.addProperty("count", stack.getCount());
                    entry.addProperty("custom", PilotWorld.custom(stack));
                    items.add(entry);
                }
                var furnace = (FurnaceMenu) menu;
                var cooking = new JsonObject();
                cooking.addProperty("lit", furnace.isLit());
                cooking.addProperty("progress", furnace.getBurnProgress());
                result.add("cooking", cooking);
                result.add("items", items);
                return finish(result);
            }
            if (!action.equals("transfer")) return finish(PilotWorld.error("Unsupported furnace operation."));
            item = args.get("item").getAsString();
            amount = args.get("count").getAsInt();
            deposit = args.get("direction").getAsString().equals("deposit");
            if (amount < 1) return finish(PilotWorld.error("Furnace transfers require a positive item count."));
            if (deposit) {
                if (amount > 8) return finish(PilotWorld.error("Furnace deposits use at most eight items per acknowledged batch."));
                int slot = args.get("fromSlot").getAsInt();
                destination = args.get("toSlot").getAsInt();
                if (slot < 0 || slot >= 36 || destination < 0 || destination > 1) return finish(PilotWorld.error("Invalid furnace input slot."));
                source = slot < 9 ? 30 + slot : 3 + slot - 9;
                var stack = menu.getSlot(source).getItem();
                var into = menu.getSlot(destination).getItem();
                if (PilotWorld.custom(stack) || !PilotWorld.name(stack).equals(item) || stack.getCount() < amount
                        || !menu.getSlot(destination).mayPlace(stack)
                        || !into.isEmpty() && (PilotWorld.custom(into) || !PilotWorld.name(into).equals(item))) {
                    return finish(PilotWorld.error("The exact ordinary furnace input is no longer available."));
                }
                beforeSlot = into.getCount();
                if (beforeSlot + amount > stack.getMaxStackSize()) return finish(PilotWorld.error("The furnace input slot is full."));
            } else {
                source = args.get("fromSlot").getAsInt();
                if (source != 2) return finish(PilotWorld.error("Only confirmed furnace output can be collected."));
                var output = menu.getSlot(source).getItem();
                if (output.isEmpty() || PilotWorld.custom(output) || !PilotWorld.name(output).equals(item)
                        || output.getCount() != amount || amount > output.getMaxStackSize()) {
                    return finish(PilotWorld.error("The furnace output does not match the retained batch."));
                }
                if (!outputFits(menu, output)) {
                    return finish(PilotWorld.error("There is not enough inventory room for the confirmed furnace output."));
                }
            }
            beforeInventory = count();
            clickedState = menu.getStateId();
            if (!deposit) {
                mc.gameMode.handleContainerInput(menuId, source, 0, ContainerInput.QUICK_MOVE, mc.player);
                stage = 5;
            } else {
                mc.gameMode.handleContainerInput(menuId, source, 0, ContainerInput.PICKUP, mc.player);
                remaining = amount;
                stage = 2;
            }
            return null;
        }
        if (stage == 6) {
            if (menu != mc.player.inventoryMenu) return PilotWorld.error("Another container replaced the furnace confirmation.");
            Autopilot.INSTANCE.aimAt(Vec3.atCenterOf(position));
            var hit = mc.player.pick(4.5, 1, false);
            if (!(hit instanceof BlockHitResult block) || !block.getBlockPos().equals(position)) {
                return PilotWorld.error("The furnace face became obstructed before confirmation.");
            }
            mc.gameMode.useItemOn(mc.player, InteractionHand.MAIN_HAND, block);
            stage = 7;
            return null;
        }
        if (stage == 7) {
            if (!(menu instanceof FurnaceMenu) || menu.containerId == menuId || menu.getStateId() == 0) return null;
            menuId = menu.containerId;
            if (!menu.getCarried().isEmpty() || count() != beforeInventory + (deposit ? -amount : amount)) {
                return finish(PilotWorld.error("The furnace transfer differs from the fresh server inventory; its receipt is retained."));
            }
            if (deposit && menu.getSlot(destination).getItem().getCount() != beforeSlot + amount
                    && !(destination == 1 && ((FurnaceMenu) menu).isLit() && menu.getSlot(1).getItem().getCount() == beforeSlot + amount - 1)) {
                return finish(PilotWorld.error("The furnace slot differs from its retained transfer receipt."));
            }
            var result = new JsonObject();
            result.addProperty("ok", true);
            result.addProperty("moved", amount);
            return finish(result);
        }
        if (menu.containerId != menuId) return PilotWorld.error("The furnace menu changed before its transfer was confirmed.");
        if (stage == 2 && remaining > 0) {
            mc.gameMode.handleContainerInput(menuId, destination, 1, ContainerInput.PICKUP, mc.player);
            remaining--;
            return null;
        }
        if (stage == 2) {
            if (!menu.getCarried().isEmpty()) mc.gameMode.handleContainerInput(menuId, source, 0, ContainerInput.PICKUP, mc.player);
            stage = 5;
            return null;
        }
        if (!menu.getCarried().isEmpty()) return null;
        mc.player.closeContainer();
        stage = 6;
        return null;
    }
}
