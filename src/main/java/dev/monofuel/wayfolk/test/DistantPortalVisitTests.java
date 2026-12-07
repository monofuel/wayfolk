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
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

import java.util.function.BiConsumer;

@GameTestHolder("wayfolk_distant_portal_visit")
@PrefixGameTestTemplate(false)
public final class DistantPortalVisitTests {
    @GameTest(template = "empty64x16", timeoutTicks = 14000, batch = "distant_recorded_portal")
    public static void visitsTheNetherThroughTheRequestedExistingDistantPortal(GameTestHelper h) {
        visit(h, Direction.Axis.X, true, false);
    }

    @GameTest(templateNamespace = "wayfolk_unrecorded_portal_visit", template = "empty64x16",
        timeoutTicks = 14000, batch = "distant_unrecorded_portal")
    public static void visitsThroughAnOrdinaryPortalWithoutAnActorRecord(GameTestHelper h) {
        visit(h, Direction.Axis.Z, false, false);
    }

    @GameTest(templateNamespace = "wayfolk_portal_alternate_return", template = "empty64x16",
        timeoutTicks = 14000, batch = "portal_alternate_return")
    public static void returnsFromThePhysicalExitWithoutWalkingBackToTheOutboundFrame(GameTestHelper h) {
        visit(h, Direction.Axis.Z, false, true);
    }

    private static BlockPos frameCell(BlockPos bottom, Direction.Axis axis, int across, int up) {
        return bottom.offset(axis == Direction.Axis.X ? across : 0, up, axis == Direction.Axis.Z ? across : 0);
    }

    private static void frame(BlockPos bottom, Direction.Axis axis, BiConsumer<BlockPos, BlockState> put) {
        for (int across = 0; across < 4; across++) for (int up = 0; up < 5; up++) {
            if (across == 0 || across == 3 || up == 0 || up == 4)
                put.accept(frameCell(bottom, axis, across, up), Blocks.OBSIDIAN.defaultBlockState());
        }
        var portal = Blocks.NETHER_PORTAL.defaultBlockState().setValue(NetherPortalBlock.AXIS, axis);
        for (int across = 1; across <= 2; across++) for (int up = 1; up <= 3; up++)
            put.accept(frameCell(bottom, axis, across, up), portal);
    }

    private static BlockPos connectReturnAccess(GameTestHelper h) {
        // The preceding ordinary round trip creates a real Nether link and leaves its Overworld frame.
        var wall = h.absolutePos(new BlockPos(1, 0, 6));
        var level = h.getLevel();
        BlockPos linked = null;
        for (int x = wall.getX() - 19; x < wall.getX(); x++) {
            var point = new BlockPos(x, wall.getY() + 2, wall.getZ() + 1);
            var state = level.getBlockState(point);
            if (state.is(Blocks.NETHER_PORTAL) && state.getValue(NetherPortalBlock.AXIS) == Direction.Axis.X) {
                linked = point;
                break;
            }
        }
        if (linked == null) throw new IllegalStateException("run the ordinary portal-travel fixture in this same isolated world first");
        for (int x = linked.getX(); x <= wall.getX(); x++) {
            var floor = new BlockPos(x, wall.getY(), wall.getZ());
            level.setBlockAndUpdate(floor, Blocks.STONE.defaultBlockState());
            level.setBlockAndUpdate(floor.above(), Blocks.AIR.defaultBlockState());
            level.setBlockAndUpdate(floor.above(2), Blocks.AIR.defaultBlockState());
        }
        return linked;
    }

    private static void visit(GameTestHelper h, Direction.Axis axis, boolean recorded, boolean alternateReturn) {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 1; x <= 62; x++) for (int z = 3; z <= 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            boolean edge = x == 1 || x == 62 || z == 3 || z == 12;
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
        }
        var bottom = new BlockPos(55, 1, 7);
        frame(bottom, axis, h::setBlock);
        var alternateOpening = alternateReturn ? connectReturnAccess(h) : null;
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
        boolean[] entered = {false}, arrivedAtAlternate = {false}, wentBackToOutbound = {false};
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (folk.level().dimension().equals(Level.NETHER)) entered[0] = true;
            if (alternateReturn && entered[0] && folk.level().dimension().equals(Level.OVERWORLD)) {
                if (folk.distanceToSqr(Vec3.atCenterOf(alternateOpening)) < 3 && folk.level()
                    .getBlockState(folk.blockPosition()).is(Blocks.NETHER_PORTAL)) arrivedAtAlternate[0] = true;
                if (folk.distanceToSqr(Vec3.atCenterOf(target)) < 36) wentBackToOutbound[0] = true;
            }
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
                + WayfolkTests.lua(name, "return memory.get('requests')[" + row + "].error")
                + "; actual alternate arrival=" + arrivedAtAlternate[0]);
            h.assertTrue(state.equals("done"), "requested round trip has not finished");
            h.assertTrue(entered[0] && generation[0] >= 0 && WayfolkTests.reloaded(h, folk, generation[0])
                && folk.level().dimension().equals(Level.OVERWORLD) && folk.distanceToSqr(departure) < .23,
                "actual Nether arrival, reload or return to the original departure is missing");
            if (alternateReturn) {
                h.assertTrue(arrivedAtAlternate[0], "the actual vanilla return did not link to the nearer alternate frame");
                if (wentBackToOutbound[0]) throw new IllegalStateException(
                    "after emerging at the alternate portal, the bot walked all the way back to the outbound frame");
                h.assertTrue(h.getLevel().getBlockState(alternateOpening).is(Blocks.NETHER_PORTAL),
                    "the actual alternate frame no longer has an opening");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local actual=memory.get('requests')[1].trip.returnArrival
                    return actual and actual.axis=='x' and actual.x==%d and actual.y==%d and actual.z==%d
                    """.formatted(alternateOpening.getX(), alternateOpening.getY(), alternateOpening.getZ()))),
                    "the saved receipt does not describe the actual Overworld arrival");
            }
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
