package dev.monofuel.wayfolk;

import com.google.gson.JsonObject;
import java.util.HashSet;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.portal.PortalShape;
import net.minecraft.world.phys.BlockHitResult;

/** Recheck the Nim placement and tool receipts at the actual Minecraft action. */
final class PortalInteraction {
    private PortalInteraction() {}

    static void ignite(FolkPlayer folk, ServerLevel level, BlockHitResult target, JsonObject request) {
        var pos = target.getBlockPos();
        var frame = request.getAsJsonArray("frame");
        if (frame == null || frame.size() != 14)
            throw new IllegalArgumentException("ignition requires the recorded frame");
        var observed = new HashSet<BlockPos>();
        for (var cell : frame) {
            var point = cell.getAsJsonObject();
            var block = new BlockPos(point.get("x").getAsInt(), point.get("y").getAsInt(), point.get("z").getAsInt());
            if (block.getZ() != pos.getZ() || Math.abs((long) block.getX() - pos.getX()) > 2
                || block.getY() < pos.getY() || (long) block.getY() - pos.getY() > 4 || !observed.add(block))
                throw new IllegalArgumentException("invalid recorded portal frame");
            if (!level.hasChunkAt(block) || !level.getBlockState(block).is(Blocks.OBSIDIAN))
                throw new IllegalArgumentException("the confirmed portal frame changed; leaving it untouched");
        }
        if (!observed.contains(pos) || target.getDirection() != Direction.UP
            || PortalShape.findEmptyPortalShape(level, pos.above(), Direction.Axis.X).isEmpty())
            throw new IllegalArgumentException("the observed portal opening changed");

        var inventory = folk.getInventory();
        int slot = request.get("ignitionSlot").getAsInt();
        if (slot < 0 || slot > 8) throw new IllegalArgumentException("ignition requires a hotbar slot");
        var tool = inventory.getItem(slot);
        int damage = request.get("toolDamage").getAsInt();
        int maximum = request.get("toolMaxDamage").getAsInt();
        if (!tool.is(Items.FLINT_AND_STEEL) || Survival.custom(tool) || tool.getCount() != 1
            || tool.getDamageValue() != damage || tool.getMaxDamage() != maximum || maximum - damage < 2)
            throw new IllegalArgumentException("the ordinary ignition tool changed");

        inventory.setSelectedSlot(slot);
        folk.gameMode.useItemOn(folk, level, tool, InteractionHand.MAIN_HAND, target);
        Mc26.swingHand(folk, InteractionHand.MAIN_HAND);
        if (!level.getBlockState(pos.above()).is(Blocks.NETHER_PORTAL))
            throw new IllegalStateException("the portal did not ignite");
    }
}
