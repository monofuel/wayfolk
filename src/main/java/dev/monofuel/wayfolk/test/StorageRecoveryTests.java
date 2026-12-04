package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.ListTag;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.BlockStateProperties;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Storage expansion recovery: label failures, obstructed or abandoned sites,
 * managed furniture cells and cold restarts around chest placement. Every
 * test drives the real storage code inside the default policy and checks
 * blocks, container contents and item NBT in the world.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class StorageRecoveryTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;
    private static final String PREFIX = "S" + Long.toString(RUN, 36);

    private static void floor(GameTestHelper h) {
        for (String name : Folks.names().toArray(new String[0])) {
            FolkPlayer folk = Folks.get(name);
            Vec3 relative = h.relativeVec(folk.position());
            if (name.startsWith(PREFIX) && folk.serverLevel() == h.getLevel()
                    && relative.x >= -2 && relative.x <= 18 && relative.z >= -2 && relative.z <= 18
                    && relative.y >= -4 && relative.y <= 18) {
                Folks.despawn(h.getLevel().getServer(), name);
            }
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);
        var bounds = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0, -4, 0)), h.absolutePos(new BlockPos(16, 16, 16)));
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, bounds)) drop.discard();
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            if (x == -1 || x == 16 || z == -1 || z == 16) for (int y = 0; y <= 8; y++) h.setBlock(x, y, z, Blocks.BEDROCK);
        }
    }

    /** Plank walls from (1,1) to (12,12) with a west door at (1,6): the bot's remembered home. */
    private static void house(GameTestHelper h) {
        for (int x = 1; x <= 12; x++) for (int z = 1; z <= 12; z++) if (x == 1 || x == 12 || z == 1 || z == 12)
            for (int y = 1; y <= 3; y++) h.setBlock(x, y, z, Blocks.OAK_PLANKS);
        var door = Blocks.OAK_DOOR.defaultBlockState().setValue(DoorBlock.FACING, Direction.WEST);
        h.setBlock(1, 1, 6, door);
        h.setBlock(1, 2, 6, door.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER));
    }

    private static String houseMemory(GameTestHelper h) {
        BlockPos o = h.absolutePos(BlockPos.ZERO);
        return "memory.set('house',{x0=" + (o.getX() + 1) + ",x1=" + (o.getX() + 12) + ",z0=" + (o.getZ() + 1)
            + ",z1=" + (o.getZ() + 12) + ",floorY=" + o.getY() + ",wood='oak',door='west'})\n";
    }

    private static String abs(GameTestHelper h, int x, int y, int z) {
        BlockPos p = h.absolutePos(new BlockPos(x, y, z));
        return "{x=" + p.getX() + ",y=" + p.getY() + ",z=" + p.getZ() + "}";
    }

    private static String register(GameTestHelper h, String category, int x, int z) {
        return "storage.register('" + category + "'," + abs(h, x, 1, z) + ")\n";
    }

    /**
     * The default policy plus a resumable test job whose body runs inside
     * `storage_test`. The job restarts after cold startup through the same
     * policy text, records completion in `done` and a Lua error in `failure`.
     */
    private static String policy(String body) {
        String policy;
        try {
            policy = java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        } catch (java.io.IOException e) {
            throw new IllegalStateException("default policy is unavailable", e);
        }
        return policy + "\n"
            + "jobs.register('storage_test', function()\n" + body + "\nend)\n"
            + "function update()\n"
            + "  if memory.get('done') == nil and not memory.get('failure') and not tasks.current() then jobs.start('storage_test') end\n"
            + "  tasks.step()\n"
            + "end\n"
            + "function on_task_done(name, ok, result)\n"
            + "  if name == 'storage_test' then memory.set('done', ok); if not ok and not memory.get('failure') then memory.set('failure', tostring(result)) end end\n"
            + "end\n";
    }

    private static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        String name = PREFIX + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) h.fail("could not spawn " + name);
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) h.fail("policy: " + err);
        return name;
    }

    private static void restartNative(GameTestHelper h, String name, String policy) {
        ReloadCoordinator.stop();
        Folks.attach(h.getLevel().getServer());
        ReloadCoordinator.start();
        String error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        h.assertTrue(error.isEmpty(), "cold policy restoration: " + error);
    }

    private static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    private static void despawn(GameTestHelper h, String name) {
        Folks.despawn(h.getLevel().getServer(), name);
    }

    private static void assertNoFailure(GameTestHelper h, String name) {
        String failure = lua(name, "memory.get('failure')");
        if (!failure.equals("nil")) h.fail(failure);
    }

    private static int count(String name, Item item) {
        int n = 0;
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(item)) n += s.getCount();
        return n;
    }

    private static void removeCarried(String name, Item item) {
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(item)) { s.shrink(1); return; }
        throw new IllegalStateException("bot does not carry " + item);
    }

    private static int stored(GameTestHelper h, BlockPos pos, Item item) {
        Container container = (Container) h.getBlockEntity(pos);
        int n = 0;
        for (int i = 0; i < container.getContainerSize(); i++) if (container.getItem(i).is(item)) n += container.getItem(i).getCount();
        return n;
    }

    private static ListTag items(GameTestHelper h, BlockPos pos) {
        return ((ChestBlockEntity) h.getBlockEntity(pos)).saveWithoutMetadata().getList("Items", 10).copy();
    }

    /** Fills every slot of a chest with full stacks and names the first one. */
    private static ListTag fill(GameTestHelper h, BlockPos pos, Item item) {
        h.setBlock(pos, Blocks.CHEST);
        var chest = (ChestBlockEntity) h.getBlockEntity(pos);
        for (int slot = 0; slot < 27; slot++) chest.setItem(slot, new ItemStack(item, item.getMaxStackSize()));
        chest.getItem(0).setHoverName(Component.literal("Keep this " + item));
        return items(h, pos);
    }

    /** A wall sign hung on the given side of a chest with player-written text. */
    private static SignBlockEntity playerSign(GameTestHelper h, BlockPos chest, Direction side, String text) {
        BlockPos at = chest.relative(side);
        h.setBlock(at, Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(BlockStateProperties.HORIZONTAL_FACING, side));
        var sign = (SignBlockEntity) h.getBlockEntity(at);
        sign.setText(sign.getFrontText().setMessage(0, Component.literal(text)), true);
        return sign;
    }

    private static boolean labeled(GameTestHelper h, BlockPos chest, String first, String second) {
        for (var side : Direction.Plane.HORIZONTAL) {
            BlockPos at = chest.relative(side);
            var state = h.getBlockState(at);
            if (state.getBlock() instanceof WallSignBlock && state.getValue(BlockStateProperties.HORIZONTAL_FACING) == side
                    && h.getBlockEntity(at) instanceof SignBlockEntity sign) {
                for (boolean front : new boolean[]{true, false}) {
                    if (sign.getText(front).getMessage(0, false).getString().equals(first)
                            && sign.getText(front).getMessage(1, false).getString().equals(second)) return true;
                }
            }
        }
        return false;
    }

    /**
     * The relative position of the one registered chest in a category that
     * is not among the fixture's chests. The registry list is reordered by
     * distance, so positions are matched rather than indexed.
     */
    private static BlockPos added(GameTestHelper h, String name, String category, BlockPos... known) {
        String list = lua(name, "local out={} for _,c in ipairs(memory.get('storage')." + category + ") do out[#out+1]=c.x..','..c.y..','..c.z end return table.concat(out,';')");
        BlockPos found = null;
        for (String entry : list.split(";")) {
            String[] c = entry.split(",");
            // These fixtures use Rotation.NONE. GameTestHelper.relativePos
            // rotates by 180 degrees for that case in 1.20.1.
            BlockPos pos = new BlockPos(Integer.parseInt(c[0]), Integer.parseInt(c[1]), Integer.parseInt(c[2]))
                .subtract(h.absolutePos(BlockPos.ZERO));
            if (!java.util.Arrays.asList(known).contains(pos)) {
                h.assertTrue(found == null, "more than one new " + category + " chest registered");
                found = pos;
            }
        }
        h.assertTrue(found != null, "no new " + category + " chest registered");
        return found;
    }

    private static int chestsInHouse(GameTestHelper h) {
        int n = 0;
        for (int x = 2; x <= 11; x++) for (int z = 2; z <= 11; z++) if (h.getBlockState(new BlockPos(x, 1, z)).is(Blocks.CHEST)) n++;
        return n;
    }

    private static String fixtureItems(String pattern, int count) {
        return "assert(waitUntil(function() return countItem('" + pattern + "')>=" + count + " end,200),'fixture items missing')\n";
    }

    /**
     * A placed chest whose label cannot be attached (every side holds a
     * player's sign or block) still takes deposits, and another full
     * category still expands. The label waits in the retry queue until the
     * normal labels chore finds a freed side, without touching player signs.
     */
    @GameTest(template = "empty16", timeoutTicks = 9000, batch = "storage_label_retry")
    public static void blockedLabelWaitsWithoutWedgingDeposits(GameTestHelper h) {
        floor(h); house(h);
        BlockPos full = new BlockPos(5, 1, 3), added = new BlockPos(2, 1, 10), food = new BlockPos(8, 1, 3), wood = new BlockPos(9, 1, 9);
        ListTag metals = fill(h, full, Items.RAW_COPPER);
        fill(h, food, Items.POTATO);
        h.setBlock(added, Blocks.CHEST);
        SignBlockEntity note = playerSign(h, added, Direction.NORTH, "Monofuel's notes");
        h.setBlock(added.east(), Blocks.BOOKSHELF);
        h.setBlock(added.south(), Blocks.FLOWER_POT);
        h.setBlock(wood, Blocks.CHEST);
        var woodChest = (Container) h.getBlockEntity(wood);
        woodChest.setItem(0, new ItemStack(Items.OAK_LOG, 4)); woodChest.setItem(1, new ItemStack(Items.OAK_SIGN, 16));
        h.setBlock(7, 1, 5, Blocks.CRAFTING_TABLE);
        String body = "if not memory.get('fixture') then " + houseMemory(h)
            + register(h, "metals", 5, 3) + register(h, "metals", 2, 10) + register(h, "food", 8, 3) + register(h, "wood", 9, 9)
            + "memory.set('crafting_table'," + abs(h, 7, 1, 5) + ")\n"
            + "local b=" + abs(h, 2, 1, 10) + "; memory.set('storage_expansion',{schema=1,category='metals',building='home',x=b.x,y=b.y,z=b.z,phase='placed'})\n"
            + "memory.set('fixture',true) end\n"
            + "if not memory.get('stage1') then\n"
            + fixtureItems("^wheat$", 8) + fixtureItems("^iron_ingot$", 8)
            + "  local ok,reason=storage.put('metals','^iron_ingot$',8)\n"
            + "  if not ok then memory.set('failure','metals: '..tostring(reason)); return false end\n"
            + "  ok,reason=storage.put('food','^wheat$',8)\n"
            + "  if not ok then memory.set('failure','food: '..tostring(reason)); return false end\n"
            + "  memory.set('stage1',true)\n"
            + "end\n"
            + "while not memory.get('unblocked') do waitTicks(10) end\n"
            + "local ok,reason=upkeep.run('labels')\n"
            + "if not ok then memory.set('failure','labels: '..tostring(reason)); return false end\n"
            + "return true";
        String name = spawn(h, new BlockPos(6, 1, 5), policy(body));
        Folks.get(name).getInventory().add(new ItemStack(Items.IRON_INGOT, 8));
        Folks.get(name).getInventory().add(new ItemStack(Items.WHEAT, 8));
        String chestKey = "local b=" + abs(h, 2, 1, 10) + "; local k=b.x..','..b.y..','..b.z; ";
        boolean[] unblocked = {false};
        h.succeedWhen(() -> {
            assertNoFailure(h, name);
            if (!unblocked[0]) {
                h.assertTrue("true".equals(lua(name, "memory.get('stage1')")), "deposits with a pending label unfinished");
                h.assertTrue(stored(h, added, Items.IRON_INGOT) == 8 && count(name, Items.IRON_INGOT) == 0, "placed chest did not take metal deposits");
                h.assertTrue("2".equals(lua(name, "#memory.get('storage').food")), "food capacity was wedged by the metals label");
                h.assertTrue(stored(h, added(h, name, "food", food), Items.WHEAT) == 8 && count(name, Items.WHEAT) == 0, "food overflow lost or duplicated");
                h.assertTrue("true".equals(lua(name, chestKey + "return (memory.get('storage_label_retry') or {})[k]~=nil")), "failed label left the retry queue");
                h.assertTrue("true".equals(lua(name, "memory.get('storage_expansion')==nil and memory.get('storage_labeled')==nil")), "label work was erased");
                h.assertBlockPresent(Blocks.BOOKSHELF, added.east());
                unblocked[0] = true;
                h.setBlock(added.east(), Blocks.AIR);
                lua(name, "memory.set('unblocked',true)");
                h.assertTrue(false, "labels chore pending");
            }
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "labels chore unfinished");
            h.assertTrue(labeled(h, added, "Ores &", "Metals"), "freed side did not receive the label");
            h.assertTrue(note.getFrontText().getMessage(0, false).getString().equals("Monofuel's notes"), "player sign was overwritten");
            h.assertBlockPresent(Blocks.FLOWER_POT, added.south());
            h.assertTrue(metals.equals(items(h, full)), "full chest contents or NBT changed");
            h.assertTrue("true".equals(lua(name, "next(memory.get('storage_label_retry') or {})==nil and memory.get('storage_labeled')==true")), "retry queue not finished");
            despawn(h, name);
        });
    }

    /**
     * A planned site whose standing cells were blocked after planning is
     * released and replanned in the same deposit. An unplaced plan for an
     * unrelated category is released when metals fill, keeping its capacity
     * request.
     */
    @GameTest(template = "empty16", timeoutTicks = 9000, batch = "storage_stale_site")
    public static void obstructedPlanIsReplannedAndOtherCategoriesProceed(GameTestHelper h) {
        floor(h); house(h);
        BlockPos full = new BlockPos(5, 1, 3), food = new BlockPos(8, 1, 3), wood = new BlockPos(9, 1, 9);
        BlockPos stale = new BlockPos(2, 1, 9), stonePlan = new BlockPos(6, 1, 8);
        ListTag metals = fill(h, full, Items.RAW_COPPER);
        ListTag potatoes = fill(h, food, Items.POTATO);
        h.setBlock(wood, Blocks.CHEST);
        var woodChest = (Container) h.getBlockEntity(wood);
        woodChest.setItem(0, new ItemStack(Items.OAK_LOG, 8)); woodChest.setItem(1, new ItemStack(Items.OAK_SIGN, 4));
        h.setBlock(7, 1, 5, Blocks.CRAFTING_TABLE);
        for (BlockPos blocked : new BlockPos[]{stale.east(), stale.north(), stale.south()}) h.setBlock(blocked, Blocks.BOOKSHELF);
        BlockPos a = h.absolutePos(stale), s = h.absolutePos(stonePlan);
        String body = "if not memory.get('fixture') then " + houseMemory(h)
            + register(h, "metals", 5, 3) + register(h, "food", 8, 3) + register(h, "wood", 9, 9)
            + "memory.set('crafting_table'," + abs(h, 7, 1, 5) + ")\n"
            + "memory.set('storage_expansion',{schema=1,category='food',building='home',x=" + a.getX() + ",y=" + a.getY() + ",z=" + a.getZ()
            + ",stand={x=" + (a.getX() + 1) + ",z=" + a.getZ() + "},floor='stone',phase='planned'})\n"
            + "memory.set('fixture',true) end\n"
            + fixtureItems("^wheat$", 8) + fixtureItems("^iron_ingot$", 8)
            + "local ok,reason=storage.put('food','^wheat$',8)\n"
            + "if not ok then memory.set('failure','food: '..tostring(reason)); return false end\n"
            + "memory.set('storage_expansion',{schema=1,category='stone',building='home',x=" + s.getX() + ",y=" + s.getY() + ",z=" + s.getZ()
            + ",stand={x=" + (s.getX() + 1) + ",z=" + s.getZ() + "},floor='stone',phase='planned'})\n"
            + "ok,reason=storage.put('metals','^iron_ingot$',8)\n"
            + "if not ok then memory.set('failure','metals: '..tostring(reason)); return false end\n"
            + "return true";
        String name = spawn(h, new BlockPos(6, 1, 5), policy(body));
        Folks.get(name).getInventory().add(new ItemStack(Items.IRON_INGOT, 8));
        Folks.get(name).getInventory().add(new ItemStack(Items.WHEAT, 8));
        h.succeedWhen(() -> {
            assertNoFailure(h, name);
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "stale-site deposits unfinished");
            h.assertBlockPresent(Blocks.AIR, stale);
            h.assertBlockPresent(Blocks.AIR, stonePlan);
            for (BlockPos blocked : new BlockPos[]{stale.east(), stale.north(), stale.south()}) h.assertBlockPresent(Blocks.BOOKSHELF, blocked);
            h.assertTrue("2".equals(lua(name, "#memory.get('storage').food")) && "2".equals(lua(name, "#memory.get('storage').metals")),
                "capacity was not added exactly once per category");
            h.assertTrue(stored(h, added(h, name, "food", food), Items.WHEAT) == 8, "food overflow was not stored");
            h.assertTrue(stored(h, added(h, name, "metals", full), Items.IRON_INGOT) == 8, "metal overflow was not stored");
            h.assertTrue(count(name, Items.WHEAT) == 0 && count(name, Items.IRON_INGOT) == 0 && count(name, Items.CHEST) == 0, "items or crafted chests left behind");
            h.assertTrue(metals.equals(items(h, full)) && potatoes.equals(items(h, food)), "full chest contents or NBT changed");
            h.assertTrue("true".equals(lua(name, "memory.get('storage_expansion')==nil and memory.get('storage_capacity_needed').stone==true")),
                "released plan lost its capacity request");
            despawn(h, name);
        });
    }

    /**
     * Missing station, furniture and Drop Off cells are never taken by new
     * storage, and a station keeps its only open side.
     */
    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "storage_missing_station")
    public static void expansionSkipsMissingStationsAndKeepsAccess(GameTestHelper h) {
        floor(h); house(h);
        BlockPos full = new BlockPos(5, 1, 3), wood = new BlockPos(9, 1, 9);
        BlockPos table = new BlockPos(2, 1, 4), furnace = new BlockPos(2, 1, 7), dropA = new BlockPos(2, 1, 9), dropB = new BlockPos(3, 1, 9);
        ListTag metals = fill(h, full, Items.RAW_COPPER);
        h.setBlock(wood, Blocks.CHEST);
        ((Container) h.getBlockEntity(wood)).setItem(0, new ItemStack(Items.OAK_SIGN, 2));
        h.setBlock(table.east(), Blocks.BOOKSHELF); h.setBlock(table.north(), Blocks.BOOKSHELF);
        BlockPos d = h.absolutePos(dropA);
        String body = "if not memory.get('fixture') then " + houseMemory(h)
            + register(h, "metals", 5, 3) + register(h, "wood", 9, 9)
            + "memory.set('crafting_table'," + abs(h, 2, 1, 4) + ")\n"
            + "memory.set('drop_off',{x=" + d.getX() + ",x2=" + (d.getX() + 1) + ",y=" + d.getY() + ",z=" + d.getZ() + ",state='complete'})\n"
            + "local r=settlement.get(); local f=" + abs(h, 2, 1, 7) + "; f.item='furnace'; r.buildings.home.furniture={f}; memory.set('settlement',r)\n"
            + "memory.set('fixture',true) end\n"
            + fixtureItems("^chest$", 1) + fixtureItems("^iron_ingot$", 8)
            + "local ok,reason=storage.put('metals','^iron_ingot$',8)\n"
            + "if not ok then memory.set('failure',tostring(reason)); return false end\n"
            + "return true";
        String name = spawn(h, new BlockPos(6, 1, 5), policy(body));
        Folks.get(name).getInventory().add(new ItemStack(Items.IRON_INGOT, 8));
        Folks.get(name).getInventory().add(new ItemStack(Items.CHEST));
        h.succeedWhen(() -> {
            assertNoFailure(h, name);
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "capacity with missing stations unfinished");
            for (BlockPos cell : new BlockPos[]{table, table.south(), furnace, dropA, dropB}) h.assertBlockPresent(Blocks.AIR, cell);
            BlockPos added = added(h, name, "metals", full);
            for (BlockPos cell : new BlockPos[]{dropA, dropB})
                for (var side : Direction.Plane.HORIZONTAL) h.assertTrue(!added.equals(cell.relative(side)), "new chest would join the Drop Off site");
            h.assertTrue(stored(h, added, Items.IRON_INGOT) == 8 && count(name, Items.CHEST) == 0, "deposit or carried chest not used");
            h.assertTrue(chestsInHouse(h) == 3, "unexpected chest placement");
            h.assertTrue(metals.equals(items(h, full)), "full chest contents or NBT changed");
            despawn(h, name);
        });
    }

    private enum Placement { APPLIED, UNAPPLIED, HUMAN }

    /**
     * Interrupts storage placement at its persisted "placing" receipt, then
     * restarts native code cold. The world is changed exactly as a completed
     * survival placement would (APPLIED), left alone (UNAPPLIED), or given a
     * human's chest at the cell with the bot's chests untouched (HUMAN). A
     * second cold restart reruns the job to check idempotence.
     */
    private static void coldPlacement(GameTestHelper h, Placement mode) {
        floor(h); house(h);
        BlockPos full = new BlockPos(5, 1, 3), wood = new BlockPos(9, 1, 9), cell = new BlockPos(2, 1, 4), food = new BlockPos(8, 1, 3);
        ListTag metals = fill(h, full, Items.RAW_COPPER);
        h.setBlock(wood, Blocks.CHEST);
        var woodChest = (Container) h.getBlockEntity(wood);
        woodChest.setItem(0, new ItemStack(Items.OAK_LOG, 2)); woodChest.setItem(1, new ItemStack(Items.OAK_SIGN, 2));
        h.setBlock(food, Blocks.CHEST);
        BlockPos c = h.absolutePos(cell);
        String body = "if not memory.get('fixture') then " + houseMemory(h)
            + register(h, "metals", 5, 3) + register(h, "wood", 9, 9) + register(h, "food", 8, 3)
            + fixtureItems("^chest$", 1) + fixtureItems("^iron_ingot$", 8)
            + "memory.set('storage_expansion',{schema=1,category='metals',building='home',x=" + c.getX() + ",y=" + c.getY() + ",z=" + c.getZ()
            + ",stand={x=" + (c.getX() + 1) + ",z=" + c.getZ() + "},floor='stone',phase='placing',beforeChests=countItem('^chest$')})\n"
            + "jobs.intent({kind='storage expansion placement',x=" + c.getX() + ",y=" + c.getY() + ",z=" + c.getZ() + "})\n"
            + "memory.set('fixture',true)\n"
            + "while true do waitTicks(20) end end\n"
            + "local ok,reason=storage.put('metals','^iron_ingot$')\n"
            + "memory.set('put_ok',ok); memory.set('put_reason',reason)\n"
            + "if ok then ok,reason=storage.expand('metals'); memory.set('expand_ok',ok); memory.set('expand_reason',reason) end\n"
            + "assert(storage.put('food','^wheat$'),'unrelated deposit failed')\n"
            + "memory.set('runs',(memory.get('runs') or 0)+1)\n"
            + "return true";
        String policy = policy(body);
        String name = spawn(h, new BlockPos(6, 1, 5), policy);
        Folks.get(name).getInventory().add(new ItemStack(Items.IRON_INGOT, 8));
        Folks.get(name).getInventory().add(new ItemStack(Items.WHEAT, 4));
        Folks.get(name).getInventory().add(new ItemStack(Items.CHEST));
        ItemStack keepsake = new ItemStack(Items.DIAMOND);
        keepsake.setHoverName(Component.literal("Monofuel's keepsake"));
        ListTag[] human = {null};
        int[] restarts = {0};
        h.succeedWhen(() -> {
            assertNoFailure(h, name);
            if (restarts[0] == 0) {
                h.assertTrue("true".equals(lua(name, "memory.get('fixture')==true")), "placement receipt pending");
                if (mode == Placement.APPLIED) {
                    h.setBlock(cell, Blocks.CHEST);
                    removeCarried(name, Items.CHEST);
                } else if (mode == Placement.HUMAN) {
                    h.setBlock(cell, Blocks.CHEST);
                    ((Container) h.getBlockEntity(cell)).setItem(13, keepsake.copy());
                    human[0] = items(h, cell);
                }
                restarts[0] = 1;
                restartNative(h, name, policy);
                h.assertTrue(false, "awaiting the first snapshot after cold startup");
            }
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "recovered job unfinished");
            if (restarts[0] == 1) {
                restarts[0] = 2;
                restartNative(h, name, policy);
                h.assertTrue(false, "awaiting the second cold startup");
            }
            if (restarts[0] == 2) {
                restarts[0] = 3;
                lua(name, "memory.set('done',nil)");
                h.assertTrue(false, "awaiting the idempotence rerun");
            }
            h.assertTrue("2".equals(lua(name, "memory.get('runs')")), "idempotence rerun pending");
            h.assertTrue(metals.equals(items(h, full)), "full chest contents or NBT changed");
            h.assertTrue(stored(h, food, Items.WHEAT) == 4, "unrelated deposits were blocked");
            h.assertTrue("true".equals(lua(name, "memory.get('storage_expansion')==nil and memory.get('__job')==nil")), "placement receipt or job left pending");
            h.assertTrue(stored(h, wood, Items.OAK_LOG) == 2, "recovery crafted another chest");
            if (mode == Placement.HUMAN) {
                h.assertTrue(human[0].equals(items(h, cell)), "ambiguous human chest contents or NBT changed");
                h.assertTrue("1".equals(lua(name, "#memory.get('storage').metals")), "an unconfirmed chest was registered");
                h.assertTrue("true".equals(lua(name, "memory.get('put_ok')==false and memory.get('storage_expansion_unresolved').metals~=nil")),
                    "ambiguous placement was not kept explicit");
                h.assertTrue(count(name, Items.CHEST) == 1 && count(name, Items.IRON_INGOT) == 8, "bot spent or lost items around an ambiguous chest");
                h.assertTrue(!labeled(h, cell, "Ores &", "Metals"), "ambiguous chest was labeled as managed storage");
                h.assertTrue(chestsInHouse(h) == 4, "ambiguous placement was duplicated");
            } else {
                h.assertTrue("2".equals(lua(name, "#memory.get('storage').metals")), "placement adopted zero or several times");
                h.assertTrue(added(h, name, "metals", full).equals(cell), "adopted chest is not the intended cell");
                h.assertTrue(stored(h, cell, Items.IRON_INGOT) == 8 && count(name, Items.IRON_INGOT) == 0, "overflow lost or duplicated");
                h.assertTrue(count(name, Items.CHEST) == 0 && chestsInHouse(h) == 4, "storage construction duplicated");
                h.assertTrue(labeled(h, cell, "Ores &", "Metals"), "recovered chest has no label");
                h.assertTrue("1".equals(lua(name, "local c=" + abs(h, 2, 1, 4) + "; local n=0; for _,f in ipairs(settlement.get().buildings.home.furniture or {}) do if f.x==c.x and f.y==c.y and f.z==c.z then n=n+1 end end; return n")),
                    "furniture record duplicated");
            }
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "storage_cold_applied")
    public static void coldRestartAdoptsAppliedStoragePlacementOnce(GameTestHelper h) {
        coldPlacement(h, Placement.APPLIED);
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "storage_cold_unapplied")
    public static void coldRestartRetriesUnappliedStoragePlacement(GameTestHelper h) {
        coldPlacement(h, Placement.UNAPPLIED);
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "storage_cold_human")
    public static void coldRestartPreservesAmbiguousHumanChest(GameTestHelper h) {
        coldPlacement(h, Placement.HUMAN);
    }

    /** A full Drop Off holding sortable loot asks for sorting, not more capacity. */
    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "storage_sortable_drop_off")
    public static void sortableDropOffDoesNotAddCapacity(GameTestHelper h) {
        floor(h); house(h);
        BlockPos inbox = new BlockPos(5, 1, 3);
        h.setBlock(inbox, Blocks.CHEST);
        NewOwnerWoodTests.label(h, inbox, "Drop Off");
        var chest = (ChestBlockEntity) h.getBlockEntity(inbox);
        for (int slot = 0; slot < 26; slot++) chest.setItem(slot, new ItemStack(Items.BONE, 64));
        chest.setItem(26, new ItemStack(Items.OAK_LOG, 64));
        ListTag before = items(h, inbox);
        String body = houseMemory(h) + register(h, "inbox", 5, 3) + fixtureItems("^chest$", 1)
            + "local seen=assert(storage.inboxState()); assert(seen.known==64)\n"
            + "memory.set('pending_category',storage.pendingCategory() or 'none')\n"
            + "local ok,reason=storage.expand('inbox'); memory.set('expand_ok',ok); memory.set('expand_reason',reason)\n"
            + "return true";
        String name = spawn(h, new BlockPos(6, 1, 5), policy(body));
        Folks.get(name).getInventory().add(new ItemStack(Items.CHEST));
        h.succeedWhen(() -> {
            assertNoFailure(h, name);
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "Drop Off capacity check unfinished");
            h.assertTrue("none".equals(lua(name, "memory.get('pending_category')")), "sortable Drop Off requested capacity");
            h.assertTrue("true".equals(lua(name, "memory.get('expand_ok')==false and memory.get('expand_reason'):find('sort',1,true)~=nil")), "sortable Drop Off was expanded");
            h.assertTrue(before.equals(items(h, inbox)) && count(name, Items.CHEST) == 1 && chestsInHouse(h) == 1, "Drop Off contents or chests changed");
            despawn(h, name);
        });
    }

    /** A multi-item deposit never asks a chest for more of one item than is carried. */
    @GameTest(template = "empty16", timeoutTicks = 1200, batch = "storage_multi_item_put")
    public static void multiItemPutDoesNotFlagCapacity(GameTestHelper h) {
        floor(h);
        BlockPos wood = new BlockPos(5, 1, 3);
        h.setBlock(wood, Blocks.CHEST);
        String body = register(h, "wood", 5, 3) + fixtureItems("_log$", 8)
            + "assert(storage.put('wood','_log$'))\n"
            + "assert((memory.get('storage_capacity_needed') or {}).wood==nil,'deposit flagged free storage as full')\n"
            + "return true";
        String name = spawn(h, new BlockPos(5, 1, 5), policy(body));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_LOG, 4));
        Folks.get(name).getInventory().add(new ItemStack(Items.SPRUCE_LOG, 4));
        h.succeedWhen(() -> {
            assertNoFailure(h, name);
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "multi-item deposit unfinished");
            h.assertTrue(stored(h, wood, Items.OAK_LOG) == 4 && stored(h, wood, Items.SPRUCE_LOG) == 4, "logs were not stored exactly");
            despawn(h, name);
        });
    }
}
