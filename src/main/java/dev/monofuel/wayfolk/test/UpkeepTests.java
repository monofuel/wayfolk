package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Base upkeep: sustainable wood, in-place repair of managed buildings and the
 * workshop fuel floor. Each test runs the default policy's real homestead
 * chore through a resumable job and checks blocks and items in the world.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class UpkeepTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;
    private static final String PREFIX = "U" + Long.toString(RUN, 36);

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

    /**
     * The default policy plus a resumable test job. The job starts once the
     * fixture sets `go`, survives reloads through its registered resumer and
     * records the result in `done`. Log deposits are counted, not altered.
     */
    private static String upkeepPolicy(String body) {
        String policy;
        try {
            policy = java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        } catch (java.io.IOException e) {
            throw new IllegalStateException("default policy is unavailable", e);
        }
        return policy + "\n"
            + "jobs.register('upkeep_test', function()\n" + body + "\nend)\n"
            + "function update()\n"
            + "  if memory.get('go') and memory.get('done') == nil and not memory.get('failure') and not tasks.current() then jobs.start('upkeep_test') end\n"
            + "  tasks.step()\n"
            + "end\n"
            + "function on_task_done(name, ok, result) if name == 'upkeep_test' then memory.set('done', ok); memory.set('done_stage',memory.get('stage') or 1); "
            + "if not ok and not memory.get('failure') then memory.set('failure', tostring(result)) end end end\n";
    }

    private static final String RUN_CHORE =
        "local ok, reason = upkeep.run(memory.get('chore'))\n"
        + "if not ok then memory.set('failure', tostring(reason)); return false end\n"
        + "return true";

    private static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        String name = PREFIX + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) h.fail("could not spawn " + name);
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) h.fail("policy: " + err);
        return name;
    }

    private static String lua(String name, String code) {
        String result=dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
        if(result.startsWith("error:")) throw new net.minecraft.gametest.framework.GameTestAssertException("upkeep fixture Lua failed: "+result+" code="+code);
        return result;
    }

    private static void despawn(GameTestHelper h, String name) {
        Folks.despawn(h.getLevel().getServer(), name);
    }

    private static int count(String name, Item item) {
        int n = 0;
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(item)) n += s.getCount();
        return n;
    }

    private static int stored(GameTestHelper h, BlockPos pos, Item item) {
        Container container = (Container) h.getBlockEntity(pos);
        int n = 0;
        for (int i = 0; i < container.getContainerSize(); i++) if (container.getItem(i).is(item)) n += container.getItem(i).getCount();
        return n;
    }

    private static String abs(GameTestHelper h, int x, int y, int z) {
        BlockPos p = h.absolutePos(new BlockPos(x, y, z));
        return "{x=" + p.getX() + ",y=" + p.getY() + ",z=" + p.getZ() + "}";
    }

    private static boolean reloaded(GameTestHelper h, FolkPlayer folk, int before) {
        var status = ReloadCoordinator.status();
        String phase = status.get("phase").getAsString();
        if (phase.equals("rejected") || phase.equals("rolled_back")) h.fail("reload: " + status.get("reason").getAsString());
        if (ReloadCoordinator.detached()) h.assertTrue(folk.inputsNeutral(), "paused bot kept movement inputs");
        return phase.equals("committed") && ReloadCoordinator.generation() > before;
    }

    private static void assertDone(GameTestHelper h, String name) {
        String failure = lua(name, "memory.get('failure')");
        if (!failure.equals("nil")) h.fail(failure);
        h.assertTrue("true".equals(lua(name, "memory.get('done')")), "upkeep chore unfinished");
    }

    private static void assertDoneStage(GameTestHelper h,String name,int stage) {
        assertDone(h,name);
        h.assertTrue(Integer.toString(stage).equals(lua(name,"memory.get('done_stage')")),"completion belongs to a different forestry stage");
    }

    /** A rooted oak: grass soil, a straight trunk and a persistent canopy. */
    private static void tree(GameTestHelper h, int x, int z, int height, Block soil) {
        var leaves = Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true);
        h.setBlock(x, 0, z, soil);
        for (int y = 1; y <= height; y++) h.setBlock(x, y, z, Blocks.OAK_LOG);
        for (int dx = -2; dx <= 2; dx++) for (int dz = -2; dz <= 2; dz++) for (int y = height - 1; y <= height + 1; y++) {
            if ((dx != 0 || dz != 0 || y > height) && h.getBlockState(new BlockPos(x + dx, y, z + dz)).isAir()) h.setBlock(x + dx, y, z + dz, leaves);
        }
    }

    private static boolean trunkStanding(GameTestHelper h, int x, int z, int height) {
        for (int y = 1; y <= height; y++) if (!h.getBlockState(new BlockPos(x, y, z)).is(Blocks.OAK_LOG)) return false;
        return true;
    }

    private static boolean trunkGone(GameTestHelper h, int x, int z, int height) {
        for (int y = 1; y <= height; y++) if (h.getBlockState(new BlockPos(x, y, z)).is(Blocks.OAK_LOG)) return false;
        return true;
    }

    @GameTest(template = "empty16", timeoutTicks = 9000, batch = "upkeep_wood_protected")
    public static void woodReplantsNaturalStumpAndSkipsProtectedOrBuiltLogs(GameTestHelper h) {
        floor(h);
        // Dirt stays stable beneath the opaque fixture trunk; grass can decay
        // through vanilla random ticks before the bot reaches it.
        tree(h, 5, 5, 5, Blocks.DIRT);
        // A log pillar standing on stone beside planks is architecture, not a tree.
        tree(h, 11, 4, 4, Blocks.STONE);
        h.setBlock(12, 1, 4, Blocks.OAK_PLANKS);
        // A natural tree within the farm buffer stays.
        tree(h, 12, 12, 5, Blocks.GRASS_BLOCK);
        h.setBlock(2, 1, 12, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(2, 1, 12))).setItem(0, new ItemStack(Items.OAK_SAPLING, 2));
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        String name = spawn(h, new BlockPos(2, 1, 8), upkeepPolicy(
            "log('wood regression stage '..tostring(memory.get('stage')))\nif memory.get('stage') == 2 then\n"
            + "  local record = forestry.records()[1]\n"
            + "  local before = countItem('_log$')\n"
            + "  upkeep.chopRound(before + 64, record.pass)\n"
            + "  memory.set('regrowth_cut', countItem('_log$') - before)\n"
            + "  return true\n"
            + "end\n" + RUN_CHORE));
        Folks.get(name).getInventory().add(new ItemStack(Items.STONE_AXE));
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name,
                StorageMemoryFixture.hint("wood", abs(h, 2, 1, 12)) + " memory.set('stock_targets',{logs=64}); "
                + "memory.set('farm',{x0=" + (o.getX() + 14) + ",x1=" + (o.getX() + 14) + ",z0=" + (o.getZ() + 11)
                + ",z1=" + (o.getZ() + 13) + ",floorY=" + o.getY() + "}); memory.set('chore','wood'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDoneStage(h, name,1))
            .thenExecute(() -> {
                h.assertTrue(trunkGone(h, 5, 5, 5), "natural tree was not chopped");
                h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(5, 1, 5));
                h.assertBlockPresent(Blocks.DIRT, new BlockPos(5, 0, 5));
                h.assertTrue(trunkStanding(h, 11, 4, 4), "built log pillar was cut");
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(12, 1, 4));
                h.assertTrue(trunkStanding(h, 12, 12, 5), "tree inside the farm buffer was cut");
                h.assertTrue(stored(h, new BlockPos(2, 1, 12), Items.OAK_LOG) + count(name, Items.OAK_LOG) == 5, "chopped logs were lost or duplicated");
                h.assertTrue(stored(h, new BlockPos(2, 1, 12), Items.OAK_SAPLING) + count(name, Items.OAK_SAPLING) >= 1, "spare sapling was lost");
                BlockPos stump = h.absolutePos(new BlockPos(5, 1, 5));
                h.assertTrue((stump.getX() + "," + stump.getY() + "," + stump.getZ() + ",oak,planted").equals(lua(name,
                    "local r=forestry.records()[1]; return r.x..','..r.y..','..r.z..','..r.species..','..r.state")), "planted tree was not remembered");
                // The replacement grows during the same pass: it must not be cut again.
                for (int y = 1; y <= 5; y++) h.setBlock(5, y, 5, Blocks.OAK_LOG);
                lua(name, "memory.set('stage',2); memory.set('done',nil)");
            })
            .thenWaitUntil(() -> assertDoneStage(h, name,2))
            .thenExecute(() -> {
                h.assertTrue("0".equals(lua(name, "memory.get('regrowth_cut')")) && trunkStanding(h, 5, 5, 5), "same-pass regrowth was cut");
                lua(name, "memory.set('stage',3); memory.set('done',nil)");
            })
            .thenWaitUntil(() -> assertDoneStage(h, name,3))
            .thenExecute(() -> {
                h.assertTrue(trunkGone(h, 5, 5, 5), "a later pass did not harvest the regrown tree");
                h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(5, 1, 5));
                h.assertTrue(trunkStanding(h, 11, 4, 4) && trunkStanding(h, 12, 12, 5), "protected logs were cut on a later pass");
                int loose=h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,new net.minecraft.world.phys.AABB(h.absolutePos(BlockPos.ZERO),h.absolutePos(new BlockPos(16,9,16)))).stream().filter(drop->drop.getItem().is(Items.OAK_LOG)).mapToInt(drop->drop.getItem().getCount()).sum();
                h.assertTrue(stored(h, new BlockPos(2, 1, 12), Items.OAK_LOG) + count(name, Items.OAK_LOG) == 10, "regrown logs were lost or duplicated: stored="+stored(h,new BlockPos(2,1,12),Items.OAK_LOG)+", carried="+count(name,Items.OAK_LOG)+", loose="+loose+", stage="+lua(name,"memory.get('stage')")+", completedStage="+lua(name,"memory.get('done_stage')")+", generation="+ReloadCoordinator.generation());
                despawn(h, name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "upkeep_wood_target_reload")
    public static void woodTripStopsAtTargetAndDepositsOnceAcrossReload(GameTestHelper h) {
        woodTrip(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "upkeep_wood_cut_reload")
    public static void woodTripResumesAnInterruptedCutBeforeChoosingAnotherTree(GameTestHelper h) {
        woodTrip(h, true);
    }

    private static void woodTrip(GameTestHelper h, boolean interruptCut) {
        floor(h);
        tree(h, 4, 4, 5, Blocks.GRASS_BLOCK);
        tree(h, 8, 11, 5, Blocks.GRASS_BLOCK);
        tree(h, 12, 4, 5, Blocks.GRASS_BLOCK);
        h.setBlock(2, 1, 14, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(2, 1, 14))).setItem(0, new ItemStack(Items.OAK_SAPLING, 3));
        String name = spawn(h, new BlockPos(2, 1, 8), upkeepPolicy(RUN_CHORE));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.STONE_AXE));
        boolean[] requested = {false};
        int before = ReloadCoordinator.generation();
        int[] observedLogs={0},confirmedDeposits={0};
        h.onEachTick(()->{
            int current=stored(h,new BlockPos(2,1,14),Items.OAK_LOG);
            if(current>observedLogs[0]) confirmedDeposits[0]++;
            observedLogs[0]=current;
        });
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name,
                StorageMemoryFixture.hint("wood", abs(h, 2, 1, 14)) + " memory.set('stock_targets',{logs=10}); memory.set('chore','wood'); memory.set('go',true)"))
            .thenWaitUntil(() -> {
                // Storage preparation changes which tree is nearest. Trigger
                // at the first confirmed replant, whichever safe tree it was.
                boolean replanted = h.getBlockState(new BlockPos(4,1,4)).is(Blocks.OAK_SAPLING)
                    || h.getBlockState(new BlockPos(8,1,11)).is(Blocks.OAK_SAPLING)
                    || h.getBlockState(new BlockPos(12,1,4)).is(Blocks.OAK_SAPLING);
                boolean trigger = replanted;
                if (interruptCut && !requested[0]) {
                    trigger = false;
                    String row = lua(name, "local c=forestry.pendingCut(); if not c or c.phase~='cutting' or #forestry.records()==0 then return '' end "
                        + "return c.x..','..c.y..','..c.z..','..c.height");
                    if (!row.isEmpty()) {
                        String[] c = row.split(",");
                        int x=Integer.parseInt(c[0]), y=Integer.parseInt(c[1]), z=Integer.parseInt(c[2]), height=Integer.parseInt(c[3]);
                        int remaining=0;
                        for(int dy=0;dy<height;dy++) if(h.getLevel().getBlockState(new BlockPos(x,y+dy,z)).is(Blocks.OAK_LOG)) remaining++;
                        trigger=remaining>0 && remaining<height;
                    }
                }
                if (!requested[0] && trigger) {
                    requested[0] = true;
                    ReloadCoordinator.request("native");
                }
                h.assertTrue(requested[0] && reloaded(h, folk, before), "wood reload pending");
                assertDone(h, name);
            })
            .thenExecute(() -> {
                int cut = 0;
                int[][] trees = {{4, 4}, {8, 11}, {12, 4}};
                for (int[] t : trees) {
                    if (trunkGone(h, t[0], t[1], 5)) {
                        cut++;
                        h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(t[0], 1, t[1]));
                    } else h.assertTrue(trunkStanding(h, t[0], t[1], 5), "a tree was partly cut");
                }
                h.assertTrue(cut == 2, "wood trip did not stop at the ten-log target: " + cut + " trees cut");
                h.assertTrue(stored(h, new BlockPos(2, 1, 14), Items.OAK_LOG) == 10 && count(name, Items.OAK_LOG) == 0, "logs were not deposited together");
                h.assertTrue(confirmedDeposits[0]==1,"the trip did not make exactly one confirmed log delivery: "+confirmedDeposits[0]);
                h.assertTrue("true".equals(lua(name, "memory.get('wood_pass')==nil and memory.get('forestry_cut')==nil and next(forestry.owed())==nil")), "the trip left owed replanting or an unfinished cut");
                despawn(h, name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "upkeep_raised_drop")
    public static void collectRaisedDropFromRecessedPathByJumping(GameTestHelper h) {
        floor(h);
        h.setBlock(6,0,6,Blocks.OAK_SLAB.defaultBlockState().setValue(
            net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM));
        h.setBlock(7,1,6,Blocks.BRICKS); h.setBlock(7,2,6,Blocks.BRICKS);
        String name=spawn(h,new BlockPos(6,1,6),upkeepPolicy("assert(collectDrops(3,120)); return true"));
        Vec3 at=h.absoluteVec(new Vec3(7.5,3.1,6.5));
        var drop=new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),at.x,at.y,at.z,new ItemStack(Items.TORCH));
        drop.setDeltaMovement(Vec3.ZERO); drop.setDefaultPickUpDelay(); h.getLevel().addFreshEntity(drop);
        h.runAfterDelay(3,()->lua(name,"memory.set('go',true)"));
        h.succeedWhen(()->{
            assertDone(h,name);
            h.assertTrue(count(name,Items.TORCH)==1 && !drop.isAlive(),"raised torch was not actually collected");
            h.assertBlockPresent(Blocks.BRICKS,new BlockPos(7,2,6));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "upkeep_bank_recovery")
    public static void recoveryFromRaisedBankRestoresPitAndGrassCoveredTemporary(GameTestHelper h) {
        floor(h);
        for(int x=6;x<=12;x++) for(int z=5;z<=11;z++) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.STONE);
        h.setBlock(6,3,9,Blocks.AIR);
        h.setBlock(5,1,9,Blocks.STONE);
        h.setBlock(5,-1,8,Blocks.STONE); h.setBlock(5,0,8,Blocks.AIR);
        h.setBlock(4,-1,9,Blocks.STONE); h.setBlock(4,0,9,Blocks.GRASS_BLOCK);
        BlockPos root=h.absolutePos(new BlockPos(5,0,8)), pit=h.absolutePos(new BlockPos(4,0,9));
        BlockPos bank=h.absolutePos(new BlockPos(8,4,8));
        String name=spawn(h,new BlockPos(5,0,8),upkeepPolicy(
            "if not memory.get('bank_ready') then\n"
            + " assert(mineAt("+pit.getX()+","+pit.getY()+","+pit.getZ()+",100,'grass_block'))\n"
            + " jobs.confirmExcavation("+pit.getX()+","+pit.getY()+","+pit.getZ()+"); collectDrops(3,80)\n"
            + " assert(goTo("+(root.getX()+0.5)+","+(root.getZ()+0.5)+",0.15,400,"+root.getY()+"))\n"
            + " assert(pillarStep()); assert(goTo("+(pit.getX()+0.5)+","+(root.getZ()+0.5)+",0.15,400,"+(root.getY()+1)+")); assert(pillarStep())\n"
            + " assert(goTo("+(bank.getX()+0.5)+","+(bank.getZ()+0.5)+",0.15,800))\n"
            + " memory.set('bank_ready',true); while not reloadRequested do coroutine.yield() end\n"
            + " jobs.checkpoint({phase='on raised bank'})\nend\nreturn true"));
        FolkPlayer folk=Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        folk.getInventory().setItem(20,new ItemStack(Items.DIRT,8));
        h.runAfterDelay(2,()->lua(name,"memory.set('go',true)"));
        boolean[] requested={false}; int before=ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')");
            if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && "true".equals(lua(name,"memory.get('bank_ready')")) && folk.onGround()) {
                h.setBlock(5,0,8,Blocks.GRASS_BLOCK);
                requested[0]=true; ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"raised-bank recovery reload pending");
            assertDone(h,name);
            h.assertBlockPresent(Blocks.AIR,new BlockPos(5,0,8));
            h.assertBlockPresent(Blocks.AIR,new BlockPos(4,1,8));
            h.assertBlockPresent(Blocks.DIRT,new BlockPos(4,0,9));
            int dirt=count(name,Items.DIRT);
            var bounds=new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,-4,0)),h.absolutePos(new BlockPos(16,16,16)));
            for(var drop:h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,bounds))
                if(drop.getItem().is(Items.DIRT)) dirt+=drop.getItem().getCount();
            h.assertTrue(dirt==8,"temporary recovery and pit filling lost or duplicated dirt: "+dirt);
            h.assertTrue("true".equals(lua(name,"memory.get('__job')==nil")),"owned recovery remains pending");
            h.assertBlockPresent(Blocks.STONE,new BlockPos(8,3,8));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "upkeep_building_repair")
    public static void maintenanceRepairsWorkshopInPlaceAcrossReload(GameTestHelper h) {
        floor(h);
        for (int y = 1; y <= 4; y++) for (int x = 8; x <= 12; x++) for (int z = 8; z <= 12; z++) {
            boolean edge = x == 8 || x == 12 || z == 8 || z == 12;
            if (y == 4 || edge) h.setBlock(x, y, z, Blocks.OAK_PLANKS);
        }
        var lowerDoor = Blocks.OAK_DOOR.defaultBlockState()
            .setValue(net.minecraft.world.level.block.DoorBlock.FACING, net.minecraft.core.Direction.WEST)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF, net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER);
        h.setBlock(12, 1, 10, lowerDoor);
        h.setBlock(12, 2, 10, lowerDoor.setValue(net.minecraft.world.level.block.DoorBlock.HALF,
            net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        h.setBlock(9, 1, 9, Blocks.CRAFTING_TABLE);
        h.setBlock(10, 1, 9, Blocks.FURNACE);
        h.setBlock(11, 1, 9, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(11, 1, 9))).setItem(0, new ItemStack(Items.COBBLESTONE, 8));
        h.setBlock(9, 1, 10, Blocks.CHEST);
        h.setBlock(9, 1, 11, Blocks.TORCH);
        // Player changes already present when the baseline is observed: a
        // window, a block on the metals chest cell and a two-high doorway in
        // the north wall. None of them may be "repaired".
        h.setBlock(10, 2, 12, Blocks.GLASS);
        h.setBlock(11, 1, 11, Blocks.BRICKS);
        h.setBlock(10, 1, 8, Blocks.AIR);
        h.setBlock(10, 2, 8, Blocks.AIR);
        h.setBlock(3, 1, 10, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(3, 1, 10))).setItem(0, new ItemStack(Items.OAK_PLANKS, 24));
        ((Container) h.getBlockEntity(new BlockPos(3, 1, 10))).setItem(1, new ItemStack(Items.OAK_SIGN));
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        int ox = o.getX(), oy = o.getY(), oz = o.getZ();
        String name = spawn(h, new BlockPos(5, 1, 10), upkeepPolicy(
            "if memory.get('stage') == 'baseline' then\n"
            + "  local ok, reason = settlement.captureBaseline('workshop')\n"
            + "  if not ok then memory.set('failure', tostring(reason)); return false end\n"
            + "  return true\n"
            + "end\n"
            + RUN_CHORE.replace("return true", "memory.set('due_after', tostring(settlement.maintenanceDue())); return true")));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.DIRT, 8));
        boolean[] requested = {false};
        int before = ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name,
                "local plan=housePlan(" + (ox + 8) + "," + (oz + 8) + "," + (ox + 12) + "," + (oz + 12) + "," + oy + ",'oak','east')\n"
                + "local v=settlement.get()\n"
                + "v.buildings.workshop={id='workshop',purpose='communal workshop',plan=plan,state='complete',"
                + "footprint={x0=" + (ox + 8) + ",x1=" + (ox + 12) + ",z0=" + (oz + 8) + ",z1=" + (oz + 12) + ",y0=" + oy + ",y1=" + (oy + 4) + "},"
                + "entrance=" + abs(h, 13, 1, 10) + ",furniture={"
                + "{x=" + (ox + 9) + ",y=" + (oy + 1) + ",z=" + (oz + 9) + ",item='crafting_table'},"
                + "{x=" + (ox + 11) + ",y=" + (oy + 1) + ",z=" + (oz + 9) + ",item='chest',category='stone'},"
                + "{x=" + (ox + 11) + ",y=" + (oy + 1) + ",z=" + (oz + 11) + ",item='chest',category='metals'},"
                + "{x=" + (ox + 9) + ",y=" + (oy + 1) + ",z=" + (oz + 11) + ",item='torch'},"
                + "{x=" + (ox + 10) + ",y=" + (oy + 1) + ",z=" + (oz + 9) + ",item='furnace'}}}\n"
                + "memory.set('settlement',v)\n"
                + StorageMemoryFixture.hint("wood", abs(h, 3, 1, 10)) + " " + StorageMemoryFixture.hint("stone", abs(h, 11, 1, 9)) + "\n"
                + StorageMemoryFixture.hint("tools", abs(h,9,1,10)) + "\n"
                + "memory.set('crafting_table'," + abs(h, 9, 1, 9) + "); memory.set('chore','maintain_buildings')\n"
                + "memory.set('stage','baseline'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                // Recording the baseline reads the world only.
                h.assertBlockPresent(Blocks.FURNACE, new BlockPos(10, 1, 9));
                h.assertBlockPresent(Blocks.GLASS, new BlockPos(10, 2, 12));
                h.assertTrue(h.getBlockState(new BlockPos(10, 1, 8)).isAir(), "baseline capture changed the doorway");
                h.assertTrue(stored(h, new BlockPos(3, 1, 10), Items.OAK_PLANKS) == 24, "baseline capture used planks");
                h.assertTrue("true,nil".equals(lua(name,
                    "local s=settlement.maintenanceStatus()[1]; return tostring(s.baseline)..','..tostring(s.review)")), "workshop baseline was not recorded");
                // Controlled non-human damage after the baseline: a wall
                // plank, the furnace, the door and the registered Tools chest.
                h.setBlock(8, 2, 10, Blocks.AIR);
                h.setBlock(10, 1, 9, Blocks.AIR);
                h.setBlock(12, 2, 10, Blocks.AIR);
                h.setBlock(12, 1, 10, Blocks.AIR);
                h.setBlock(9, 1, 10, Blocks.AIR);
                // Removing a door half can drop the other half's item via
                // neighbor updates. This fixture requires a genuinely missing
                // door, so discard fixture drops before testing its crafting.
                var bounds = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,-4,0)),
                    h.absolutePos(new BlockPos(16,16,16)));
                for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,bounds)) drop.discard();
                lua(name, "memory.set('stage','repair'); memory.set('done',nil)");
            })
            .thenWaitUntil(() -> {
                if (!requested[0] && h.getBlockState(new BlockPos(8, 2, 10)).is(Blocks.OAK_PLANKS)
                        && !h.getBlockState(new BlockPos(10, 1, 9)).is(Blocks.FURNACE)) {
                    requested[0] = true;
                    ReloadCoordinator.request("native");
                }
                h.assertTrue(requested[0] && reloaded(h, folk, before), "maintenance reload pending");
                assertDone(h, name);
            })
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(8, 2, 10));
                h.assertBlockPresent(Blocks.FURNACE, new BlockPos(10, 1, 9));
                h.assertBlockPresent(Blocks.CHEST,new BlockPos(9,1,10));
                boolean labeled = false;
                for (var side : net.minecraft.core.Direction.Plane.HORIZONTAL) {
                    if (h.getBlockEntity(new BlockPos(9, 1, 10).relative(side)) instanceof
                            net.minecraft.world.level.block.entity.SignBlockEntity sign) {
                        labeled |= sign.getFrontText().getMessage(0, false).getString().equals("Tools");
                    }
                }
                h.assertTrue(labeled, "replacement Tools chest was not labeled");
                h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(12, 1, 10));
                h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(12, 2, 10));
                h.assertBlockPresent(Blocks.GLASS, new BlockPos(10, 2, 12));
                h.assertBlockPresent(Blocks.BRICKS, new BlockPos(11, 1, 11));
                h.assertTrue(h.getBlockState(new BlockPos(10, 1, 8)).isAir() && h.getBlockState(new BlockPos(10, 2, 8)).isAir(), "player doorway was walled up");
                h.assertBlockPresent(Blocks.CRAFTING_TABLE, new BlockPos(9, 1, 9));
                h.assertBlockPresent(Blocks.CHEST, new BlockPos(11, 1, 9));
                h.assertBlockPresent(Blocks.TORCH, new BlockPos(9, 1, 11));
                for (int x = 8; x <= 12; x++) for (int z = 8; z <= 12; z++) h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 4, z));
                for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) for (int y = 1; y <= 8; y++)
                    h.assertTrue(!h.getBlockState(new BlockPos(x, y, z)).is(Blocks.DIRT), "owned scaffold remains");
                h.assertTrue(stored(h, new BlockPos(3, 1, 10), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 9
                    && count(name, Items.OAK_DOOR) == 2, "repair did not conserve the wall, door and registered chest materials: planks="
                    + (stored(h,new BlockPos(3,1,10),Items.OAK_PLANKS)+count(name,Items.OAK_PLANKS))
                    + ", carried doors="+count(name,Items.OAK_DOOR));
                h.assertTrue(stored(h, new BlockPos(11, 1, 9), Items.COBBLESTONE) + count(name, Items.COBBLESTONE) == 0, "furnace materials were not consumed");
                h.assertTrue(count(name, Items.DIRT) == 8, "scaffold dirt was not recovered");
                h.assertTrue(("complete," + (ox + 13) + "," + (oy + 1) + "," + (oz + 10) + "," + (ox + 12)).equals(lua(name,
                    "local w=settlement.get().buildings.workshop; return w.state..','..w.entrance.x..','..w.entrance.y..','..w.entrance.z..','..w.plan.doorX")),
                    "workshop plan or entrance changed");
                h.assertTrue(((ox + 10) + "," + (oy + 1) + "," + (oz + 9)).equals(lua(name, "local f=memory.get('furnace'); return f.x..','..f.y..','..f.z")),
                    "restored furnace was not remembered");
                h.assertTrue("nil".equals(lua(name, "memory.get('due_after')")), "repaired workshop is still pending");
                despawn(h, name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 9000, batch = "upkeep_fuel_floor")
    public static void fuelFloorSmeltsCharcoalWithoutTorchDemandAcrossReload(GameTestHelper h) {
        fuelFloor(h, true);
    }

    @GameTest(template = "empty16", timeoutTicks = 9000, batch = "upkeep_fuel_prepare")
    public static void fuelFloorPreparesEveryStickBatchFromSharedPlanks(GameTestHelper h) {
        fuelFloor(h, false);
    }

    private static void fuelFloor(GameTestHelper h, boolean preparedSticks) {
        floor(h);
        h.setBlock(4, 1, 3, Blocks.CHEST);
        h.setBlock(8, 1, 3, Blocks.CHEST);
        NewOwnerWoodTests.label(h, new BlockPos(8, 1, 3), "Ores & Metals");
        h.setBlock(10, 1, 3, Blocks.CHEST);
        h.setBlock(6, 1, 4, Blocks.FURNACE);
        Container wood = (Container) h.getBlockEntity(new BlockPos(4, 1, 3));
        wood.setItem(0, new ItemStack(Items.OAK_LOG, 16));
        wood.setItem(1, new ItemStack(preparedSticks ? Items.STICK : Items.OAK_PLANKS, preparedSticks ? 20 : 10));
        ((Container) h.getBlockEntity(new BlockPos(10, 1, 3))).setItem(0, new ItemStack(Items.TORCH, 32));
        String name = spawn(h, new BlockPos(5, 1, 5), upkeepPolicy(
            "if memory.get('fuel_before') == nil then memory.set('fuel_before', upkeep.fuelWanted()) end\n"
            + "local ok, reason = upkeep.run('fuel')\n"
            + "if not ok then memory.set('failure', tostring(reason)); return false end\n"
            + "memory.set('fuel_after', upkeep.fuelWanted())\n"
            + "ok, reason = upkeep.run('fuel')\n"
            + "if not ok then memory.set('failure', 'second pass: ' .. tostring(reason)); return false end\n"
            + "return true"));
        FolkPlayer folk = Folks.get(name);
        boolean[] requested = {false};
        int before = ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name,
                "memory.set('house',{wood='oak'}); memory.set('furnace'," + abs(h, 6, 1, 4) + ")\n"
                + StorageMemoryFixture.hint("wood", abs(h, 4, 1, 3)) + " " + StorageMemoryFixture.hint("metals", abs(h, 8, 1, 3)) + " "
                + StorageMemoryFixture.hint("stone", abs(h, 10, 1, 3)) + " memory.set('go',true)"))
            .thenWaitUntil(() -> {
                if (!requested[0] && "true".equals(lua(name, "local b=memory.get('charcoal_batch'); return b~=nil and (b.inputRemaining or 0)==0 and b.remaining>0"))) {
                    requested[0] = true;
                    ReloadCoordinator.request("native");
                }
                h.assertTrue(requested[0] && reloaded(h, folk, before), "charcoal reload pending");
                assertDone(h, name);
            })
            .thenExecute(() -> {
                h.assertTrue("8".equals(lua(name, "memory.get('fuel_before')")), "an empty fuel floor was not offered while torches were stocked");
                h.assertTrue("0".equals(lua(name, "memory.get('fuel_after')")), "the fuel floor was still short after storing charcoal");
                h.assertTrue(stored(h, new BlockPos(8, 1, 3), Items.CHARCOAL) == 8 && count(name, Items.CHARCOAL) == 0, "charcoal was not stored at the target");
                h.assertTrue(stored(h, new BlockPos(4, 1, 3), Items.OAK_LOG) + count(name, Items.OAK_LOG) == 8, "the second pass smelted more logs");
                h.assertTrue(stored(h, new BlockPos(4, 1, 3), Items.STICK) + count(name, Items.STICK) == (preparedSticks ? 4 : 0), "charcoal fuel used incorrect sticks");
                if (!preparedSticks) h.assertTrue(stored(h,new BlockPos(4,1,3),Items.OAK_PLANKS)+count(name,Items.OAK_PLANKS)==2,
                    "sixteen sticks did not consume exactly eight shared planks");
                h.assertTrue(stored(h, new BlockPos(10, 1, 3), Items.TORCH) == 32 && count(name, Items.TORCH) == 0, "fuel upkeep made torches");
                Container furnace = (Container) h.getBlockEntity(new BlockPos(6, 1, 4));
                h.assertTrue(furnace.getItem(0).isEmpty() && furnace.getItem(2).isEmpty(), "a second charcoal batch was started");
                h.assertTrue("true".equals(lua(name, "memory.get('charcoal_batch')==nil")), "charcoal batch receipt remained");
                ((Container)h.getBlockEntity(new BlockPos(8, 1, 3))).clearContent();
                wood.clearContent();
                despawn(h, name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 1200, batch = "upkeep_fuel_metal")
    public static void fuelFloorLeavesPendingMetalBatchFurnaceAlone(GameTestHelper h) {
        floor(h);
        h.setBlock(4, 1, 3, Blocks.CHEST);
        h.setBlock(8, 1, 3, Blocks.CHEST);
        h.setBlock(6, 1, 4, Blocks.FURNACE);
        ((Container) h.getBlockEntity(new BlockPos(4, 1, 3))).setItem(0, new ItemStack(Items.OAK_LOG, 16));
        ((Container) h.getBlockEntity(new BlockPos(6, 1, 4))).setItem(0, new ItemStack(Items.RAW_IRON, 4));
        String name = spawn(h, new BlockPos(5, 1, 5), upkeepPolicy(
            "memory.set('fuel_wanted', upkeep.fuelWanted())\n"
            + "local ok, reason = upkeep.run('fuel')\n"
            + "memory.set('fuel_result', tostring(ok) .. ':' .. tostring(reason))\n"
            + "return true"));
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name,
                "memory.set('house',{wood='oak'}); local f=" + abs(h, 6, 1, 4) + "; memory.set('furnace',f)\n"
                + StorageMemoryFixture.hint("wood", abs(h, 4, 1, 3)) + " " + StorageMemoryFixture.hint("metals", abs(h, 8, 1, 3)) + "\n"
                + "memory.set('metal_batch',{furnace=f,input='raw_iron',output='iron_ingot',remaining=4,inputRemaining=0,fuel='coal',fuelRemaining=1,collected=0})\n"
                + "memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue("0".equals(lua(name, "memory.get('fuel_wanted')")), "fuel floor was offered while a metal batch owns the furnace");
                h.assertTrue(lua(name, "memory.get('fuel_result')").startsWith("false:the furnace is reserved"), "fuel upkeep did not refuse the metal furnace");
                Container furnace = (Container) h.getBlockEntity(new BlockPos(6, 1, 4));
                h.assertTrue(furnace.getItem(0).is(Items.RAW_IRON) && furnace.getItem(0).getCount() == 4, "metal batch input was disturbed");
                h.assertTrue(stored(h, new BlockPos(4, 1, 3), Items.OAK_LOG) == 16 && count(name, Items.OAK_LOG) == 0, "logs were taken for charcoal");
                h.assertTrue("true".equals(lua(name, "memory.get('metal_batch')~=nil")), "metal batch receipt was dropped");
                despawn(h, name);
            }).thenSucceed();
    }
}
