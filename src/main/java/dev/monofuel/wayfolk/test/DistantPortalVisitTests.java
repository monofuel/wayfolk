package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.NetherPortalBlock;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_distant_portal_visit")
@PrefixGameTestTemplate(false)
public final class DistantPortalVisitTests {
    @GameTest(template = "empty64x16", timeoutTicks = 14000, batch = "distant_recorded_portal")
    public static void visitsTheNetherThroughTheRequestedExistingDistantPortal(GameTestHelper h) {
        visit(h, Direction.Axis.X, true);
    }

    @GameTest(templateNamespace = "wayfolk_unrecorded_portal_visit", template = "empty64x16",
        timeoutTicks = 14000, batch = "distant_unrecorded_portal")
    public static void visitsThroughAnOrdinaryPortalWithoutAnActorRecord(GameTestHelper h) {
        visit(h, Direction.Axis.Z, false);
    }

    private static BlockPos frameCell(BlockPos bottom, Direction.Axis axis, int across, int up) {
        return bottom.offset(axis == Direction.Axis.X ? across : 0, up, axis == Direction.Axis.Z ? across : 0);
    }

    private static void visit(GameTestHelper h, Direction.Axis axis, boolean recorded) {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 1; x <= 62; x++) for (int z = 3; z <= 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            boolean edge = x == 1 || x == 62 || z == 3 || z == 12;
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
        }
        var bottom = new BlockPos(55, 1, 7);
        for (int dx = 0; dx < 4; dx++) for (int dy = 0; dy < 5; dy++) {
            if (dx == 0 || dx == 3 || dy == 0 || dy == 4) h.setBlock(frameCell(bottom, axis, dx, dy), Blocks.OBSIDIAN);
        }
        var portal = Blocks.NETHER_PORTAL.defaultBlockState().setValue(NetherPortalBlock.AXIS, axis);
        for (int dx = 1; dx <= 2; dx++) for (int dy = 1; dy <= 3; dy++) h.setBlock(frameCell(bottom, axis, dx, dy), portal);
        var origin = new BlockPos(3, 1, 7);
        var departure = h.absoluteVec(new Vec3(3.5, 1, 7.5));
        var target = h.absolutePos(bottom);
        var owner = NewOwnerWoodTests.player(h, "PortalTraveler", new BlockPos(4, 1, 10));
        String name = WayfolkTests.spawn(h, origin, OrdinaryCraftSupplyTests.requestPolicy("visit_nether", "{items={},name=''}"));
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var personal = new ItemStack(Items.OBSIDIAN, 2);
        personal.setHoverName(net.minecraft.network.chat.Component.literal("Keep my obsidian"));
        inventory.setItem(1, personal.copy());
        int row = recorded ? 2 : 1;
        h.runAfterDelay(3, () -> {
            h.assertTrue(h.getLevel().hasChunkAt(target) && folk.distanceToSqr(Vec3.atCenterOf(target)) > 48 * 48,
                "the existing frame must be loaded beyond the old reuse limit");
            if (recorded) WayfolkTests.lua(name, """
                local p={x=%d,y=%d,z=%d,lit=true,framed=true}
                p.cells=nativePortalConstruction(p).frame
                for _,cell in ipairs(p.cells) do cell.placed=true end
                memory.set('requests',{{id=1,kind='portal',status='done',portal=p}})
                memory.set('request_sequence',1)
                """.formatted(target.getX(), target.getY(), target.getZ()));
            String message = "Please visit the Nether using the portal at " + target.getX() + ", "
                + target.getY() + ", " + target.getZ() + " and return to your departure.";
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " " + message);
        });
        boolean[] entered = {false};
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (folk.level().dimension().equals(Level.NETHER)) entered[0] = true;
            if (entered[0] && generation[0] < 0 && "true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[%d]
                return r and r.trip and r.trip.stage=='cooldown' and r.trip.remaining<250
                """.formatted(row)))) {
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "journey reload did not start");
            }
        });
        h.succeedWhen(() -> {
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[" + row + "];return r and r.status");
            if (state.equals("blocked")) throw new IllegalStateException("distant lit portal request blocked: "
                + WayfolkTests.lua(name, "return memory.get('requests')[" + row + "].error"));
            h.assertTrue(state.equals("done"), "requested round trip has not finished");
            h.assertTrue(entered[0] && generation[0] >= 0 && WayfolkTests.reloaded(h, folk, generation[0])
                && folk.level().dimension().equals(Level.OVERWORLD) && folk.distanceToSqr(departure) < .23,
                "actual Nether arrival, reload or return to the original departure is missing");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests')
                local r=rows[%d]
                return #rows==%d and r.recipient=='%s'
                  and r.target.x==%d and r.target.y==%d and r.target.z==%d
                  and r.portal==nil and r.trip.entered and r.trip.returned
                  and r.trip.entry.axis=='%s' and r.trip.entry.x==%d and r.trip.entry.y==%d and r.trip.entry.z==%d
                """.formatted(row, row, owner.getUUID(), target.getX(), target.getY(), target.getZ(), axis.getName(),
                    target.getX() + (axis == Direction.Axis.X ? 1 : 0), target.getY() + 1,
                    target.getZ() + (axis == Direction.Axis.Z ? 1 : 0)))),
                "the visit changed its requested portal or started a second construction");
            if (recorded) h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local old=memory.get('requests')[1]
                return old.status=='done' and old.portal.lit
                """)), "the existing portal's construction receipt changed");
            for (int dx = 0; dx < 4; dx++) for (int dy = 0; dy < 5; dy++) {
                var expected = dx == 0 || dx == 3 || dy == 0 || dy == 4 ? Blocks.OBSIDIAN : Blocks.NETHER_PORTAL;
                h.assertBlockPresent(expected, frameCell(bottom, axis, dx, dy));
            }
            h.assertTrue(ItemStack.matches(inventory.getItem(1), personal), "the visit spent the original named obsidian");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }
}
