package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Furnishing and furniture repair at active request receipt boundaries.
 *
 * Every request here is a controlled saved receipt fixture written straight
 * into memory, as a reload or restart would restore it; none is a new human
 * chat request. A small test job calls the real `settlement.furnish` or
 * `settlement.maintain` on a pre-built plank shed beside labelled storage.
 */
@GameTestHolder("wayfolk_furnish_reuse")
@PrefixGameTestTemplate(false)
public final class FurnishingReceiptBoundaryTests {
    private static final org.slf4j.Logger LOG = org.slf4j.LoggerFactory.getLogger("WayfolkFurnishReceipt");
    private static final BlockPos WOOD = new BlockPos(3, 1, 8), TABLE = new BlockPos(3, 1, 10), STONE = new BlockPos(3, 1, 12),
        MISSING = new BlockPos(5, 1, 10), CELL_A = new BlockPos(9, 1, 9), CELL_B = new BlockPos(11, 1, 9);
    private static final String ID = "receipt_shed";

    static void labelDelivery(GameTestHelper h, BlockPos chest) {
        BlockPos sign = chest.east();
        h.setBlock(sign, Blocks.OAK_WALL_SIGN.defaultBlockState()
            .setValue(net.minecraft.world.level.block.WallSignBlock.FACING, Direction.EAST));
        var label = (SignBlockEntity) h.getBlockEntity(sign);
        label.setText(label.getFrontText().setMessage(0, Component.literal("Receipt Order")), true);
    }

    /** Default policy plus a resumable job running `body` while `go` is set. */
    private static String policy(String body) {
        return WayfolkTests.normalPolicy("wait") + "\n"
            + "jobs.register('furnish_test', function()\n" + body + "\nend)\n"
            + "local baseUpdate=update\n"
            + "function update()\n"
            + "  if memory.get('go') and memory.get('done')==nil and not memory.get('failure') and not tasks.current() then jobs.start('furnish_test') end\n"
            + "  baseUpdate()\n"
            + "end\n"
            + "local baseDone=on_task_done\n"
            + "function on_task_done(name,ok)\n"
            + "  if name=='furnish_test' then memory.set('done',ok); memory.set('go',nil) end\n"
            + "  return baseDone(name,ok)\n"
            + "end\n";
    }

    private static final String FURNISH = "local ok,why=settlement.furnish(settlement.get().buildings." + ID + ")\n"
        + "if not ok then memory.set('failure',tostring(why)) end\nreturn ok";
    private static final String MAINTAIN = "local ok,why=settlement.maintain('" + ID + "')\n"
        + "if not ok then memory.set('failure',tostring(why)) end\nreturn ok";

    private static String abs(GameTestHelper h, BlockPos p) {
        BlockPos a = h.absolutePos(p);
        return "{x=" + a.getX() + ",y=" + a.getY() + ",z=" + a.getZ() + "}";
    }

    /** A plank shed (8..12, 8..12) with an east door, two chest cells and storage. */
    private static void site(GameTestHelper h, int storedPlain) {
        WayfolkTests.floor(h);
        for (int y = 1; y <= 4; y++) for (int x = 8; x <= 12; x++) for (int z = 8; z <= 12; z++) {
            boolean edge = x == 8 || x == 12 || z == 8 || z == 12;
            if (y == 4 || edge) h.setBlock(x, y, z, Blocks.OAK_PLANKS);
        }
        var lower = Blocks.OAK_DOOR.defaultBlockState().setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER);
        h.setBlock(12, 1, 10, lower);
        h.setBlock(12, 2, 10, lower.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER));
        h.setBlock(WOOD, Blocks.CHEST);
        h.setBlock(STONE, Blocks.CHEST);
        labelDelivery(h, STONE);
        h.setBlock(TABLE, Blocks.CRAFTING_TABLE);
        Container wood = (Container) h.getBlockEntity(WOOD), stone = (Container) h.getBlockEntity(STONE);
        wood.setItem(0, new ItemStack(Items.OAK_LOG, 16));
        wood.setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
        ItemStack keepsake = new ItemStack(Items.CHEST, 2);
        keepsake.setHoverName(Component.literal("Keepsake chest"));
        stone.setItem(0, keepsake);
        if (storedPlain > 0) stone.setItem(1, new ItemStack(Items.CHEST, storedPlain));
    }

    /** Lua registering storage and the shed with its two plain chest cells. */
    private static String setup(GameTestHelper h, boolean missingSource, String requests) {
        BlockPos o = h.absolutePos(BlockPos.ZERO);
        int ox = o.getX(), oy = o.getY(), oz = o.getZ();
        return "local plan=housePlan(" + (ox + 8) + "," + (oz + 8) + "," + (ox + 12) + "," + (oz + 12) + "," + oy + ",'oak','east')\n"
            + "local v=settlement.get()\n"
            + "v.buildings." + ID + "={id='" + ID + "',purpose='receipt shed',plan=plan,state='complete',"
            + "footprint={x0=" + (ox + 8) + ",x1=" + (ox + 12) + ",z0=" + (oz + 8) + ",z1=" + (oz + 12) + ",y0=" + oy + ",y1=" + (oy + 4) + "},"
            + "entrance=" + abs(h, new BlockPos(13, 1, 10)) + ",furniture={{x=" + (ox + 9) + ",y=" + (oy + 1) + ",z=" + (oz + 9) + ",item='chest'},"
            + "{x=" + (ox + 11) + ",y=" + (oy + 1) + ",z=" + (oz + 9) + ",item='chest'}}}\n"
            + "memory.set('settlement',v)\n"
            + WayfolkTests.chestRegistration(h, "wood", WOOD)
            // A registered Stone & Building chest that a human removed: unreadable, nearest to the bot.
            + (missingSource ? WayfolkTests.chestRegistration(h, "stone", MISSING) : "")
            + WayfolkTests.chestRegistration(h, "stone", STONE)
            + "memory.set('storage_labeled',true)\n"
            + "memory.set('requests',{" + requests + "})\n";
    }

    private static String receipt(int id, String fields) {
        return "{id=" + id + ",kind='craft',status='blocked',retryAt=900000000,sender='ReceiptFixture',"
            + "message='saved receipt fixture: craft two chests',destination='Receipt Order',"
            + "outputs={{item='chest',count=2,delivered=0" + fields + "}}}";
    }

    private static int[] chests(GameTestHelper h, String name) {
        int storedPlain = 0, storedCustom = 0, carriedPlain = 0, carriedCustom = 0;
        Container stone = (Container) h.getBlockEntity(STONE);
        for (int i = 0; i < stone.getContainerSize(); i++) {
            ItemStack s = stone.getItem(i);
            if (s.is(Items.CHEST)) { if (s.hasTag()) storedCustom += s.getCount(); else storedPlain += s.getCount(); }
        }
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(Items.CHEST)) {
            if (s.hasTag()) carriedCustom += s.getCount(); else carriedPlain += s.getCount();
        }
        int placed = 0, placedCustom = 0;
        for (BlockPos cell : new BlockPos[]{CELL_A, CELL_B}) if (h.getBlockState(cell).is(Blocks.CHEST)) {
            placed++;
            if (((ChestBlockEntity) h.getBlockEntity(cell)).hasCustomName()) placedCustom++;
        }
        return new int[]{placed, placedCustom, storedPlain, storedCustom, carriedPlain, carriedCustom};
    }

    private static String ledger(GameTestHelper h, String name, int initialPlain) {
        int[] c = chests(h, name);
        int raw = 4 * (WayfolkTests.stored(h, WOOD, Items.OAK_LOG) + WayfolkTests.count(name, Items.OAK_LOG))
            + WayfolkTests.stored(h, WOOD, Items.OAK_PLANKS) + WayfolkTests.count(name, Items.OAK_PLANKS);
        return "placed=" + c[0] + " placedCustom=" + c[1] + " storedPlain=" + c[2] + " storedCustom=" + c[3]
            + " carriedPlain=" + c[4] + " carriedCustom=" + c[5] + " craftedPlain=" + (c[0] - c[1] + c[2] + c[4] - initialPlain)
            + " plankEquivalentsLeft=" + raw + "/128 receipt=" + WayfolkTests.lua(name,
                "local out={}; for _,r in ipairs(memory.get('requests') or {}) do local o=r.outputs and r.outputs[1]; "
                + "out[#out+1]=r.id..':'..r.status..(o and (':delivered='..o.delivered..':target='..tostring(o.craftTarget)) or "
                + "(':consumed='..tostring(r.chestConsumed))) end; return table.concat(out,' ')");
    }

    private static void failIfFailed(GameTestHelper h, String name) {
        String failure = WayfolkTests.lua(name, "memory.get('failure')");
        if (!failure.equals("nil")) h.fail("furnishing failed: " + failure);
    }

    private static void release(String name, int id) {
        WayfolkTests.lua(name, "local rs=memory.get('requests'); for _,r in ipairs(rs) do if r.id==" + id
            + " then r.status='queued'; r.retryAt=nil end end; memory.set('requests',rs)");
    }

    private static String status(String name, int id) {
        return WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests')) do if r.id==" + id + " then return r.status..':'..tostring(r.error) end end");
    }

    private static ItemStack travel() {
        ItemStack carried = new ItemStack(Items.CHEST, 1);
        carried.setHoverName(Component.literal("Travel chest"));
        return carried;
    }

    /**
     * Saved receipt: chest order 902 recorded its target (one carried chest
     * plus two to make) but has made nothing yet. Furnishing two cells may not
     * spend that original chest, including after a Lua reload while its
     * withdrawn batch is carried. Released afterwards, the order makes and
     * delivers exactly its two new chests and keeps the original.
     */
    @GameTest(template = "empty16", timeoutTicks = 9000, batch = "furnish_receipt_zero")
    public static void zeroOutputReceiptKeepsBaselineAcrossReload(GameTestHelper h) {
        site(h, 3);
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 10), policy(FURNISH));
        Folks.get(name).getInventory().add(new ItemStack(Items.CHEST, 1));
        int[] generation = {0}, carriedAtReload = {-1}, boundary = {0};
        String[] boundaryLedger = {""};
        h.startSequence()
            .thenExecuteAfter(3, () -> WayfolkTests.lua(name, setup(h, false,
                receipt(902, ",craftTarget=3,planDelivered=0")) + "memory.set('go',true)"))
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue(chests(h, name)[4] >= 2, "withdrawn batch not yet carried"); })
            .thenExecute(() -> {
                carriedAtReload[0] = chests(h, name)[4];
                generation[0] = dev.monofuel.wayfolk.ReloadCoordinator.generation();
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, Folks.get(name), generation[0]), "reload pending"))
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "furnishing unfinished"); })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                boundaryLedger[0] = ledger(h, name, 4) + " plainCarriedAtReload=" + carriedAtReload[0];
                LOG.info("receipt zero-output boundary ledger: {}", boundaryLedger[0]);
                h.assertTrue(c[0] == 2 && c[1] == 0, "shed cells not furnished with plain chests: " + boundaryLedger[0]);
                h.assertTrue(c[4] == 1, "furnishing changed order 902's carried baseline or allocation: " + boundaryLedger[0]);
                h.assertTrue(c[2] == 2 && c[3] == 2, "reserved or custom stored chests moved: " + boundaryLedger[0]);
                h.assertTrue(c[0] + c[2] + c[4] - 4 == 1, "furnishing did not craft exactly its one-chest deficit: " + boundaryLedger[0]);
                h.assertTrue("blocked:nil".equals(status(name, 902)), "order 902 changed during furnishing");
                boundary[0] = c[0] + c[2] + c[4];
                release(name, 902);
            })
            .thenWaitUntil(() -> {
                String s = status(name, 902);
                if (s.startsWith("blocked") && !s.endsWith(":nil")) h.fail("order 902 blocked: " + s);
                h.assertTrue(s.startsWith("done"), "order 902 unfinished");
            })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                String end = ledger(h, name, 4);
                LOG.info("receipt zero-output release ledger: {}", end);
                h.assertTrue("2".equals(WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests')) do if r.id==902 then return tostring(r.outputs[1].delivered) end end")),
                    "order 902 did not deliver two: " + end);
                h.assertTrue(c[0] + c[2] + c[4] - boundary[0] == 2, "order 902 crafted other than its two new chests: " + end);
                h.assertTrue(c[4] == 1 && c[2] == 4 && c[3] == 2, "order 902's original chest or deliveries are wrong: " + end);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }

    /**
     * Saved receipt: order 903 already carries its two newly made chests above
     * its one-chest baseline. Furnishing must not spend them; released, the
     * order delivers those two without crafting. This case also passes on R11
     * and is a regression guard, not a defect contrast.
     */
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "furnish_receipt_carried")
    public static void carriedOutputReceiptIsDeliveredNotFurnished(GameTestHelper h) {
        site(h, 3);
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 10), policy(FURNISH));
        Folks.get(name).getInventory().add(new ItemStack(Items.CHEST, 3));
        h.startSequence()
            .thenExecuteAfter(3, () -> WayfolkTests.lua(name, setup(h, false,
                receipt(903, ",craftTarget=3,planDelivered=0")) + "memory.set('go',true)"))
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "furnishing unfinished"); })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                String l = ledger(h, name, 6);
                LOG.info("receipt carried-output boundary ledger: {}", l);
                h.assertTrue(c[0] == 2 && c[1] == 0 && c[4] == 3 && c[2] == 1 && c[3] == 2 && c[0] + c[2] + c[4] == 6,
                    "furnishing spent order 903's carried output or crafted: " + l);
                release(name, 903);
            })
            .thenWaitUntil(() -> {
                String s = status(name, 903);
                if (s.startsWith("blocked") && !s.endsWith(":nil")) h.fail("order 903 blocked: " + s);
                h.assertTrue(s.startsWith("done"), "order 903 unfinished");
            })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                String l = ledger(h, name, 6);
                LOG.info("receipt carried-output release ledger: {}", l);
                h.assertTrue(c[4] == 1 && c[2] == 3 && c[0] + c[2] + c[4] == 6, "order 903 crafted again or kept its output: " + l);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }

    /**
     * A registered Stone & Building chest is gone, so the reservation scan
     * cannot read it. Ordinary queued order 904 (no target yet) reserves two
     * stored chests. Furnishing must still finish from the readable chest:
     * keep the reservation there, reuse one surplus plain chest and craft
     * only the one-chest deficit.
     */
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "furnish_receipt_unreadable")
    public static void unreadableReservationSourceFallsBackToDeficit(GameTestHelper h) {
        reservedFurnitureCase(h, true);
    }

    static void reservedFurnitureCase(GameTestHelper h, boolean registered) {
        site(h, 3);
        if (!registered) h.setBlock(STONE.east(), Blocks.AIR);
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 10), policy(FURNISH));
        String stock = registered ? "" : "local stock=memory.get('storage');stock.stone=nil;memory.set('storage',stock);";
        h.startSequence()
            .thenExecuteAfter(3, () -> WayfolkTests.lua(name,
                setup(h, registered, receipt(904, "")) + stock + "memory.set('go',true)"))
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "furnishing unfinished"); })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                String l = ledger(h, name, 3);
                LOG.info("receipt unreadable-source ledger: {}", l);
                h.assertTrue(h.getBlockState(MISSING).isAir(), "the missing source was recreated");
                h.assertTrue(c[0] == 2 && c[1] == 0 && c[2] == 2 && c[3] == 2 && c[4] == 0 && c[0] + c[2] + c[4] - 3 == 1,
                    "expected one reused and one crafted chest with the reservation kept: " + l);
                h.assertTrue("2".equals(WayfolkTests.lua(name, "return tostring(storage.requestedOutstanding('chest'))")), "order 904 reservation changed: " + l);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }

    /**
     * Saved receipt: chest placement order 905 recorded a carried baseline of
     * a custom travel chest plus one plain chest, and has fetched nothing yet.
     * Its placement needs plain chests above that plain baseline, so
     * furnishing may spend neither carried chest.
     */
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "furnish_receipt_placement")
    public static void placementReceiptKeepsPlainBaseline(GameTestHelper h) {
        site(h, 3);
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 10), policy(FURNISH));
        var bot = Folks.get(name);
        ItemStack travel = travel();
        CompoundTag travelTag = travel.getTag().copy();
        bot.getInventory().setItem(0, travel);
        bot.getInventory().add(new ItemStack(Items.CHEST, 1));
        h.startSequence()
            .thenExecuteAfter(3, () -> WayfolkTests.lua(name, setup(h, false,
                "{id=905,kind='place_chests',status='blocked',retryAt=900000000,sender='ReceiptFixture',message='saved receipt fixture: place a double chest',"
                + "count=2,target=" + abs(h, new BlockPos(5, 1, 4)) + ",chestBaseline=2,chestPlainBaseline=1,chestFetched=0,chestConsumed=0}")
                + "memory.set('go',true)"))
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "furnishing unfinished"); })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                String l = ledger(h, name, 4);
                LOG.info("receipt placement-baseline ledger: {}", l);
                boolean travelKept = false;
                for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(Items.CHEST) && s.hasTag() && travelTag.equals(s.getTag())) travelKept = true;
                h.assertTrue(c[0] == 2 && c[1] == 0, "shed cells not furnished with plain chests: " + l);
                h.assertTrue(c[4] == 1 && c[5] == 1 && travelKept, "furnishing spent order 905's carried baseline: " + l);
                h.assertTrue(c[2] == 2 && c[3] == 2 && c[0] + c[2] + c[4] - 4 == 1, "expected one reused and one crafted chest: " + l);
                h.assertTrue("true".equals(WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests')) do if r.id==905 then "
                    + "return r.status=='blocked' and r.chestBaseline==2 and r.chestPlainBaseline==1 and r.chestConsumed==0 end end")),
                    "order 905's receipt was rewritten: " + l);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }

    /**
     * Furniture repair: after maintenance records the furnished shed, one
     * chest disappears without a human edit. The bot carries a custom travel
     * chest in hotbar slot 0 and one plain chest, both inside saved receipt
     * 906's baseline. The repair must place a plain chest from the stored
     * surplus, keep 906's reservation in storage and spend no carried copy.
     */
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "furnish_receipt_repair")
    public static void furnitureRepairKeepsCustomAndReceiptBaseline(GameTestHelper h) {
        repairFurniture(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "furnish_repair_changed_slot")
    public static void furnitureRepairRechecksItsOrdinaryChestAfterTheApproach(GameTestHelper h) {
        repairFurniture(h, true);
    }

    private static void repairFurniture(GameTestHelper h, boolean changeSlot) {
        site(h, 3);
        h.setBlock(CELL_A, Blocks.CHEST);
        h.setBlock(CELL_B, Blocks.CHEST);
        String name = WayfolkTests.spawn(h, new BlockPos(6, 1, 10), policy(MAINTAIN));
        var bot = Folks.get(name);
        ItemStack travel = travel();
        CompoundTag travelTag = travel.getTag().copy();
        bot.getInventory().setItem(0, travel);
        bot.getInventory().add(new ItemStack(Items.CHEST, 1));
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        var replacement = new ItemStack(Items.CHEST);
        replacement.setHoverName(Component.literal("Keep the late replacement"));
        int[] changed = {-1};
        String lateEdit = "";
        if (changeSlot) {
            bot.getInventory().setItem(20, replacement.copy());
            lateEdit = """
                memory.set('storage',nil)
                local originalPlace=placeAt
                placeAt=function(site,x,y,z,pattern,options)
                  if pattern=='^chest$' and options and options.slot and not memory.get('repair_changed_slot') then
                    memory.set('repair_changed_slot',options.slot)
                    waitTicks(2)
                  end
                  return originalPlace(site,x,y,z,pattern,options)
                end
                """;
            h.onEachTick(() -> {
                if (changed[0] < 0) {
                    String selected = WayfolkTests.lua(name, "memory.get('repair_changed_slot')");
                    if (selected.matches("[0-8]")) {
                        int slot = Integer.parseInt(selected);
                        var inv = bot.getInventory();
                        var ordinary = inv.getItem(slot);
                        h.assertTrue(ordinary.is(Items.CHEST) && !ordinary.hasTag() &&
                            ItemStack.matches(inv.getItem(20), replacement), "fixture could not exchange the selected ordinary stack");
                        inv.setItem(slot, replacement.copy());
                        inv.setItem(20, ordinary);
                        changed[0] = slot;
                    }
                }
                if (changed[0] >= 0) h.assertTrue(ItemStack.matches(bot.getInventory().getItem(changed[0]), replacement),
                    "furniture repair consumed the named replacement chest");
            });
        }
        String repair = lateEdit + "memory.set('done',nil); memory.set('go',true)";
        h.startSequence()
            .thenExecuteAfter(3, () -> WayfolkTests.lua(name, setup(h, false,
                receipt(906, ",craftTarget=4,planDelivered=0")) + "memory.set('go',true)"))
            // The first maintenance pass records the furnished baseline.
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "baseline unfinished"); })
            .thenExecute(() -> {
                h.assertTrue(!"nil".equals(WayfolkTests.lua(name, "memory.get('building_baseline')." + ID)), "no maintenance baseline");
                h.setBlock(CELL_A, Blocks.AIR);
                WayfolkTests.lua(name, repair);
            })
            .thenWaitUntil(() -> { failIfFailed(h, name); h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('done')")), "repair unfinished"); })
            .thenExecute(() -> {
                int[] c = chests(h, name);
                String l = ledger(h, name, 5);
                // The fixture removed one of six initial plain chests before repair.
                LOG.info("receipt furniture-repair ledger: {}", l);
                boolean travelKept = false;
                for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(Items.CHEST) && s.hasTag() && travelTag.equals(s.getTag())) travelKept = true;
                h.assertTrue(h.getBlockState(CELL_A).is(Blocks.CHEST), "the missing furniture chest was not repaired: " + l);
                h.assertTrue(c[1] == 0, "repair placed a custom-named chest: " + l);
                h.assertTrue((!changeSlot || changed[0] >= 0) && c[5] == (changeSlot ? 2 : 1) && travelKept && c[4] == 1,
                    "repair spent the carried custom chest or receipt 906's baseline: " + l);
                h.assertTrue(c[2] == 2 && c[3] == 2 && c[0] + c[2] + c[4] == 5, "repair crafted or moved reserved/custom stock: " + l);
                h.assertTrue("blocked:nil".equals(status(name, 906)), "receipt 906 changed during repair");
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }
}
