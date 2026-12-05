package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.FarmBlock;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Farm enlargement: a 3x3 wheat farm with a centre torch grows into observed,
 * unclaimed soil. Assertions read the world and inventories, not the bot's report.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class FarmExpansionTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;

    // Old farm x7..9, z6..8 at floor y=0; torch at (8,1,7); road arrives at (6,0,7).
    private static void arena(GameTestHelper h, boolean grass) {
        String prefix = "F" + Long.toString(RUN, 36);
        for (String name : Folks.names().toArray(new String[0])) {
            FolkPlayer folk = Folks.get(name);
            Vec3 relative = h.relativeVec(folk.position());
            if (name.startsWith(prefix) && folk.serverLevel() == h.getLevel()
                    && relative.x >= -2 && relative.x <= 18 && relative.z >= -2 && relative.z <= 18
                    && relative.y >= -4 && relative.y <= 18) Folks.despawn(h.getLevel().getServer(), name);
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);
        var bounds = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,-4,0)), h.absolutePos(new BlockPos(16,16,16)));
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, bounds)) drop.discard();
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, grass && x >= 3 && x <= 14 && z >= 3 && z <= 12 ? Blocks.GRASS_BLOCK : Blocks.STONE);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            if (x == -1 || x == 16 || z == -1 || z == 16) for (int y = 0; y <= 8; y++) h.setBlock(x, y, z, Blocks.BEDROCK);
        }
        for (int x = 7; x <= 9; x++) for (int z = 6; z <= 8; z++) {
            if (x == 8 && z == 7) { h.setBlock(x, 0, z, Blocks.GRASS_BLOCK); h.setBlock(x, 1, z, Blocks.TORCH); }
            else h.setBlock(x, 0, z, Blocks.FARMLAND.defaultBlockState().setValue(FarmBlock.MOISTURE, 7));
        }
        for (int x = 2; x <= 6; x++) h.setBlock(x, 0, 7, slab());
        h.setBlock(2, 1, 3, Blocks.CHEST);
    }

    private static BlockState slab() {
        return Blocks.OAK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.BOTTOM);
    }

    private static void plantOldWheat(GameTestHelper h) {
        for (int x = 7; x <= 9; x++) for (int z = 6; z <= 8; z++) if (x != 8 || z != 7)
            h.setBlock(x, 1, z, Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, (x + z) % 3));
    }

    /** Lua that registers storage, the old farm and its road once, then enlarges the farm. */
    private static String fixture(GameTestHelper h) {
        return fixture(h, false);
    }

    private static String fixture(GameTestHelper h, boolean loadedSeeds) {
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        BlockPos chest = h.absolutePos(new BlockPos(2, 1, 3));
        int X = o.getX(), Y = o.getY(), Z = o.getZ();
        StringBuilder nodes = new StringBuilder();
        for (int x = 2; x <= 6; x++) nodes.append(nodes.length() == 0 ? "" : ";").append(X + x).append(',').append(Y).append(',').append(Z + 7).append(",oak_slab");
        return "if not memory.get('fixture') then\n"
            + (loadedSeeds ? "" : StorageMemoryFixture.hint("food", chest) + "\n")
            + "memory.set('farm',{x0=" + (X + 7) + ",x1=" + (X + 9) + ",z0=" + (Z + 6) + ",z1=" + (Z + 8) + ",floorY=" + Y + "})\n"
            + "local v=settlement.get()\n"
            + "v.buildings.shed={id='shed',purpose='storage shed',state='existing',footprint={x0=" + (X + 7) + ",x1=" + (X + 11)
            + ",z0=" + Z + ",z1=" + (Z + 2) + ",y0=" + Y + ",y1=" + (Y + 4) + "},entrance={x=" + (X + 9) + ",y=" + (Y + 1) + ",z=" + (Z + 3) + "}}\n"
            + "v.roads.farm={id='farm',source={x=" + (X + 2) + ",y=" + (Y + 1) + ",z=" + (Z + 7) + "},target={x=" + (X + 6) + ",y=" + (Y + 1) + ",z=" + (Z + 7)
            + "},destination='farm',route='" + nodes + "',block='oak_slab',surface='boardwalk',state='complete',progress=5}\n"
            + "memory.set('settlement',v)\n"
            + "memory.set('protected_before',settlement.protected({x0=" + (X + 13) + ",x1=" + (X + 13) + ",z0=" + (Z + 7) + ",z1=" + (Z + 7) + "}))\n"
            + "memory.set('fixture',true)\n"
            + "end\n"
            + "local ok,reason=expandFarm(); if not ok then memory.set('failure',reason); return false end; return true";
    }

    private static String jobPolicy(String kind, String body) {
        return "jobs.register('" + kind + "', function(payload, progress)\n" + body + "\nend)\n"
            + "function update() if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('" + kind + "') end tasks.step() end\n"
            + "function on_task_done(name, ok) memory.set('done', ok) end\n";
    }

    private static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        String name = "F" + Long.toString(RUN, 36) + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) h.fail("could not spawn " + name);
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) h.fail("policy: " + err);
        return name;
    }

    private static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    private static int count(String name, Item item) {
        int n = 0;
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(item)) n += s.getCount();
        return n;
    }

    private static ItemStack hoe(String name) {
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(Items.WOODEN_HOE)) return s;
        return ItemStack.EMPTY;
    }

    private static int stored(GameTestHelper h, BlockPos pos, Item item) {
        Container chest = (Container) h.getBlockEntity(pos);
        int n = 0;
        for (int i = 0; i < chest.getContainerSize(); i++) if (chest.getItem(i).is(item)) n += chest.getItem(i).getCount();
        return n;
    }

    private static boolean reloaded(GameTestHelper h, FolkPlayer folk, int before) {
        var status = dev.monofuel.wayfolk.ReloadCoordinator.status();
        String phase = status.get("phase").getAsString();
        if (phase.equals("rejected") || phase.equals("rolled_back")) h.fail("reload: " + status.get("reason").getAsString());
        if (dev.monofuel.wayfolk.ReloadCoordinator.detached()) h.assertTrue(folk.inputsNeutral(), "paused bot kept movement inputs");
        return phase.equals("committed") && dev.monofuel.wayfolk.ReloadCoordinator.generation() > before;
    }

    private static void assertOldFarmKept(GameTestHelper h) {
        for (int x = 7; x <= 9; x++) for (int z = 6; z <= 8; z++) if (x != 8 || z != 7) {
            h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(x, 0, z));
            h.assertBlockPresent(Blocks.WHEAT, new BlockPos(x, 1, z));
        }
        h.assertBlockPresent(Blocks.TORCH, new BlockPos(8, 1, 7));
        for (int x = 2; x <= 6; x++) h.assertTrue(h.getBlockState(new BlockPos(x, 0, 7)).equals(slab()), "road slab changed");
    }

    private static String farmBounds(String name) {
        return lua(name, "local f=memory.get('farm'); return f.x0..','..f.x1..','..f.z0..','..f.z1");
    }

    /**
     * Irrigation at (12,0,7) hydrates x8..16 only, so the north and south rows
     * (which would include dry x=7) stay grass; the road endpoint blocks the west.
     * The farm grows east by two columns, including a snow-covered cell.
     */
    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "farm_expansion")
    public static void enlargeIrrigatedFarmAcrossReload(GameTestHelper h) {
        runExpansion(h, false);
    }

    /** Same real farm/conservation checks, with reload forced after the domain
     * callback returns but before its post-work cleanup can retire the job. */
    public static void runExpansion(GameTestHelper h, boolean lateCleanup) {
        runExpansion(h, lateCleanup, false);
    }

    static void runExpansion(GameTestHelper h, boolean lateCleanup, boolean loadedSeeds) {
        runExpansion(h, lateCleanup, loadedSeeds, false);
    }

    static void runExpansion(GameTestHelper h, boolean lateCleanup, boolean loadedSeeds, boolean playerEdit) {
        arena(h, true);
        h.setBlock(12, 0, 7, Blocks.WATER);
        for (int x = 7; x <= 11; x++) for (int z = 0; z <= 2; z++) if (x == 7 || x == 11 || z == 0 || z == 2)
            for (int y = 1; y <= 3; y++) h.setBlock(x, y, z, Blocks.BRICKS);
        h.setBlock(11, 1, 7, Blocks.SNOW);
        h.setBlock(13, 1, 9, Blocks.POPPY);
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        String expected = (o.getX() + 7) + "," + (o.getX() + 11) + "," + (o.getZ() + 6) + "," + (o.getZ() + 8);
        String[] name = {null};
        boolean[] requested = {false};
        boolean[] reservedFirst = {false};
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        var namedSeeds = new ItemStack(Items.WHEAT_SEEDS);
        namedSeeds.setHoverName(Component.literal("Keep these seeds"));
        h.runAfterDelay(5, () -> {
            plantOldWheat(h);
            var source = (Container) h.getBlockEntity(new BlockPos(2, 1, 3));
            source.setItem(0, new ItemStack(Items.WHEAT_SEEDS, 8));
            if (loadedSeeds) source.setItem(1, namedSeeds.copy());
            String body = fixture(h, loadedSeeds);
            String policy = jobPolicy("farm_expansion", body);
            if (lateCleanup) {
                body = "memory.set('domain_runs',(memory.get('domain_runs') or 0)+1)\n"
                    + body.replace("return true", "memory.set('domain_finished',true); return true");
                policy = jobPolicy("farm_expansion", body)
                    + "local reconcile=jobs.reconcile\n"
                    + "jobs.reconcile=function(record,depth)\n"
                    + " if memory.get('domain_finished') and not memory.get('cleanup_released') then\n"
                    + "  if not memory.get('late_cleanup') then\n"
                    + "   local function size(t) local n=0; for _ in pairs(t or {}) do n=n+1 end; return n end\n"
                    + "   local j=memory.get('__job'); memory.set('late_cleanup',true)\n"
                    + "   log('farm forced late cleanup: plan='..memory.get('farm_expansion').state..'; kind='..j.kind..'; phase='..j.phase..'; temporary='..size(j.temporary)..'; excavations='..size(j.excavations)..'; pending='..tostring(j.pending~=nil)..'; transfer='..tostring(memory.get('__transfer')~=nil)..'; completion='..tostring(j.completion~=nil))\n"
                    + "  end\n"
                    + "  while not memory.get('cleanup_released') do jobs.checkpoint({phase='completed farm cleanup boundary'}); waitTicks(1) end\n"
                    + " end\n"
                    + " return reconcile(record,depth)\nend\n";
            }
            name[0] = spawn(h, new BlockPos(4, 1, 5), policy);
            var inventory = Folks.get(name[0]).getInventory();
            inventory.add(new ItemStack(Items.WOODEN_HOE));
            if (loadedSeeds) inventory.add(namedSeeds.copy());
            inventory.add(new ItemStack(Items.WHEAT_SEEDS, 2));
        });
        h.succeedWhen(() -> {
            h.assertTrue(name[0] != null, "farm bot not started");
            String failure = lua(name[0], "memory.get('failure')");
            if (!failure.equals("nil")) h.fail(failure);
            boolean added = false;
            for (int x = 10; x <= 11; x++) for (int z = 6; z <= 8; z++) added |= h.getBlockState(new BlockPos(x, 1, z)).is(Blocks.WHEAT);
            if (!requested[0] && added) {
                reservedFirst[0] |= expected.equals(farmBounds(name[0]))
                    && "true".equals(lua(name[0], "memory.get('farm_expansion').state=='reserved'"));
                if (playerEdit) h.setBlock(11, 2, 8, Blocks.GLASS);
            }
            if (!requested[0] && (lateCleanup
                    ? "true".equals(lua(name[0], "memory.get('late_cleanup')")) : added)) {
                requested[0] = true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h, Folks.get(name[0]), before), "farm expansion reload pending");
            if (lateCleanup) {
                lua(name[0], "memory.set('cleanup_released',true)");
                h.assertTrue("1".equals(lua(name[0], "memory.get('domain_runs')")), "completed farm domain callback repeated after late cleanup reload");
            }
            h.assertTrue(reservedFirst[0], "farm bounds were not reserved before planting");
            h.assertTrue("true".equals(lua(name[0], "memory.get('done')")), "farm expansion unfinished");
            h.assertTrue(expected.equals(farmBounds(name[0])), "unexpected enlarged farm bounds " + farmBounds(name[0]));
            h.assertTrue("true".equals(lua(name[0], "memory.get('farm_expansion').state=='complete'")), "expansion not marked complete");
            h.assertTrue("true".equals(lua(name[0], "local f=memory.get('farm'); return f.torchX==" + (o.getX() + 8) + " and f.torchZ==" + (o.getZ() + 7))), "torch cell not remembered");
            assertOldFarmKept(h);
            int crops = 0;
            for (int x = 7; x <= 11; x++) for (int z = 6; z <= 8; z++) if (h.getBlockState(new BlockPos(x, 1, z)).is(Blocks.WHEAT)) crops++;
            int expectedCrops = playerEdit ? 13 : 14;
            h.assertTrue(crops == expectedCrops, "expected " + expectedCrops + " wheat crops, found " + crops);
            for (int x = 10; x <= 11; x++) for (int z = 6; z <= 8; z++) {
                if (playerEdit && x == 11 && z == 8) {
                    h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(x, 0, z));
                    h.assertBlockPresent(Blocks.AIR, new BlockPos(x, 1, z));
                    h.assertBlockPresent(Blocks.GLASS, new BlockPos(x, 2, z));
                    continue;
                }
                h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(x, 0, z));
                h.assertBlockPresent(Blocks.WHEAT, new BlockPos(x, 1, z));
            }
            for (int x = 7; x <= 11; x++) for (int z : new int[]{4, 5, 9, 10}) {
                h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(x, 0, z));
                h.assertBlockNotPresent(Blocks.WHEAT, new BlockPos(x, 1, z));
            }
            h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(6, 0, 6));
            h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(12, 0, 6));
            h.assertBlockPresent(Blocks.WATER, new BlockPos(12, 0, 7));
            h.assertBlockPresent(Blocks.POPPY, new BlockPos(13, 1, 9));
            for (int x = 7; x <= 11; x++) for (int z = 0; z <= 2; z++) if (x == 7 || x == 11 || z == 0 || z == 2)
                for (int y = 1; y <= 3; y++) h.assertBlockPresent(Blocks.BRICKS, new BlockPos(x, y, z));
            int seeds = count(name[0], Items.WHEAT_SEEDS) + stored(h, new BlockPos(2, 1, 3), Items.WHEAT_SEEDS);
            if (loadedSeeds) {
                var source = (Container) h.getBlockEntity(new BlockPos(2, 1, 3));
                h.assertTrue(source.getItem(0).is(Items.WHEAT_SEEDS) && source.getItem(0).getCount() == 4
                    && ItemStack.matches(source.getItem(1), namedSeeds)
                    && Folks.get(name[0]).getInventory().items.stream().anyMatch(stack -> ItemStack.matches(stack, namedSeeds))
                    && "true".equals(lua(name[0], "return #((memory.get('storage') or {}).food or {})==0 and #(memory.get('shared_storage') or {})==0")),
                    "ordinary seed withdrawal or named seed custody changed");
                seeds -= 2;
            }
            h.assertTrue(seeds == 18 - expectedCrops, "seeds were lost or duplicated: " + seeds + " remain");
            int damage = hoe(name[0]).getDamageValue();
            int tilled = expectedCrops - 8;
            h.assertTrue(!hoe(name[0]).isEmpty() && damage >= tilled && damage <= tilled + 1,
                "hoe use did not match the planted cells: " + damage);
            h.assertTrue("false".equals(lua(name[0], "memory.get('protected_before')")), "fixture probe was already protected");
            h.assertTrue("true".equals(lua(name[0], "settlement.protected({x0=" + (o.getX() + 13) + ",x1=" + (o.getX() + 13)
                + ",z0=" + (o.getZ() + 7) + ",z1=" + (o.getZ() + 7) + "})")), "building planner does not avoid the enlarged farm");
            if (lateCleanup) {
                h.assertTrue("true".equals(lua(name[0], "memory.get('__job')==nil and memory.get('__transfer')==nil and memory.get('domain_runs')==1")), "late farm job/transfer was not retired exactly once");
                com.mojang.logging.LogUtils.getLogger().info("PASS late farm cleanup: one domain callback, six actual new crops, four seeds retained, hoe damage {}, native reload and job retirement", damage);
            }
            Folks.despawn(h.getLevel().getServer(), name[0]);
        });
    }

    /** A real queued human order interrupts enlargement at a safe checkpoint, then the crop job resumes. */
    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "farm_expansion_priority")
    public static void humanRequestPreemptsFarmExpansionAndResumes(GameTestHelper h) {
        arena(h,true);
        h.setBlock(12,0,7,Blocks.WATER);
        h.setBlock(2,1,5,Blocks.CHEST);
        BlockPos stone=h.absolutePos(new BlockPos(2,1,5));
        String context=fixture(h);
        String initialize=context.substring(0,context.indexOf("local ok,reason=expandFarm()"));
        String[] name={null}; boolean[] requested={false},priorityObserved={false};
        h.runAfterDelay(5,()->{
            plantOldWheat(h);
            ((Container)h.getBlockEntity(new BlockPos(2,1,3))).setItem(0,new ItemStack(Items.WHEAT_SEEDS,10));
            name[0]=spawn(h,new BlockPos(4,1,5),"");
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WOODEN_HOE));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.TORCH,8));
            h.runAfterDelay(2,()->{
                String result=lua(name[0],initialize+StorageMemoryFixture.hint("stone", stone) + " "
                    +"decide=function(key) captured=key; return true end; jobs.register('homestead',function() local ok,reason=expandFarm(); if not ok then memory.set('failure',reason); return false end; memory.set('job',nil); memory.set('done',true); return true end); memory.set('mode','idle'); memory.set('job','homestead')");
                h.assertTrue(!result.startsWith("error:"),result);
            });
        });
        h.succeedWhen(()->{
            h.assertTrue(name[0]!=null,"farm bot not started");
            String failure=lua(name[0],"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            boolean planted=false;
            for(int x=10;x<=11;x++) for(int z=6;z<=8;z++) planted|=h.getBlockState(new BlockPos(x,1,z)).is(Blocks.WHEAT);
            if(!requested[0] && planted) {
                requested[0]=true;
                lua(name[0],"on_chat(42,'monofuel','please make 4 torches'); on_decision(captured,'task'); on_decision(captured,'craft_torches',{items={{item='torch',count=4}}})");
            }
            if(stored(h,new BlockPos(2,1,5),Items.TORCH)==4 && !"true".equals(lua(name[0],"memory.get('done')"))) priorityObserved[0]=true;
            h.assertTrue(requested[0] && priorityObserved[0],"human delivery did not take priority over farm completion");
            h.assertTrue("true".equals(lua(name[0],"memory.get('done')")),"farm did not resume after the human order");
            h.assertTrue("done".equals(lua(name[0],"memory.get('requests')[1].status")),"human order did not finish");
            h.assertTrue(stored(h,new BlockPos(2,1,5),Items.TORCH)==4 && count(name[0],Items.TORCH)==4,"human order lost working torches or duplicated delivery");
            for(int x=10;x<=11;x++) for(int z=6;z<=8;z++) h.assertBlockPresent(Blocks.WHEAT,new BlockPos(x,1,z));
            h.assertTrue(count(name[0],Items.WHEAT_SEEDS)+stored(h,new BlockPos(2,1,3),Items.WHEAT_SEEDS)==4,"interruption lost or duplicated farm seeds");
            assertOldFarmKept(h);
            Folks.despawn(h.getLevel().getServer(),name[0]);
        });
    }

    /** Without a hoe or materials to craft one, nothing is reserved or tilled and seeds stay put. */
    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "farm_expansion_refusal")
    public static void farmExpansionNeedsAHoe(GameTestHelper h) {
        arena(h, true);
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        String original = (o.getX() + 7) + "," + (o.getX() + 9) + "," + (o.getZ() + 6) + "," + (o.getZ() + 8);
        String[] name = {null};
        h.runAfterDelay(5, () -> {
            plantOldWheat(h);
            name[0] = spawn(h, new BlockPos(4, 1, 5), jobPolicy("farm_expansion", fixture(h)));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 12));
        });
        h.succeedWhen(() -> {
            h.assertTrue(name[0] != null, "farm bot not started");
            h.assertTrue("true".equals(lua(name[0], "memory.get('failure')~=nil")), "missing hoe was not refused");
            h.assertTrue(original.equals(farmBounds(name[0])), "farm bounds changed without a hoe");
            h.assertTrue("nil".equals(lua(name[0], "memory.get('farm_expansion')")), "expansion reserved without a hoe");
            h.assertTrue(count(name[0], Items.WHEAT_SEEDS) == 12, "seeds were spent without a hoe");
            for (int x = 3; x <= 14; x++) for (int z = 3; z <= 12; z++)
                if ((x < 7 || x > 9 || z < 6 || z > 8) && !(z == 7 && x <= 6)) h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(x, 0, z));
            assertOldFarmKept(h);
            Folks.despawn(h.getLevel().getServer(), name[0]);
        });
    }

    /** Stone all around except two loose grass cells: no rectangle is safe, so nothing changes. */
    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "farm_expansion_refusal")
    public static void farmExpansionRefusesEnclosedFarm(GameTestHelper h) {
        arena(h, false);
        h.setBlock(10, 0, 6, Blocks.GRASS_BLOCK);
        h.setBlock(10, 0, 7, Blocks.GRASS_BLOCK);
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        String original = (o.getX() + 7) + "," + (o.getX() + 9) + "," + (o.getZ() + 6) + "," + (o.getZ() + 8);
        String[] name = {null};
        h.runAfterDelay(5, () -> {
            plantOldWheat(h);
            name[0] = spawn(h, new BlockPos(4, 1, 5), jobPolicy("farm_expansion", fixture(h)));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WOODEN_HOE));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 12));
        });
        h.succeedWhen(() -> {
            h.assertTrue(name[0] != null, "farm bot not started");
            h.assertTrue("true".equals(lua(name[0], "memory.get('failure')=='no safe open soil beside the farm'")),
                "enclosed farm was not refused: " + lua(name[0], "memory.get('failure')"));
            h.assertTrue(original.equals(farmBounds(name[0])), "farm bounds changed without safe soil");
            h.assertTrue("nil".equals(lua(name[0], "memory.get('farm_expansion')")), "expansion reserved without safe soil");
            h.assertTrue("true".equals(lua(name[0],
                "local f=memory.get('farm'); local now=tick; assert(not farmExpansionDue(f)); "
                + "memory.set('stock_targets',{logs=65}); assert(not farmExpansionDue(f)); "
                + "tick=now+5999; assert(not farmExpansionDue(f)); tick=now+6000; assert(farmExpansionDue(f)); "
                + "tick=now-100; assert(not farmExpansionDue(f)); "
                + "f.x1=f.x1+1; assert(farmExpansionDue(f)); tick=now; return true")),
                "structural farm retry delay did not survive resource changes or reset safely");
            h.assertTrue(count(name[0], Items.WHEAT_SEEDS) == 12 && hoe(name[0]).getDamageValue() == 0, "supplies were spent");
            h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(10, 0, 6));
            h.assertBlockPresent(Blocks.GRASS_BLOCK, new BlockPos(10, 0, 7));
            assertOldFarmKept(h);
            Folks.despawn(h.getLevel().getServer(), name[0]);
        });
    }
}
