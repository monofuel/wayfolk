package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Skill tests: each builds a small scene in an empty arena, spawns a folk,
 * runs a Lua task, and checks the world (not the folk's own report).
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class WayfolkTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;

    private static void floor(GameTestHelper h) {
        String prefix = "T" + Long.toString(RUN, 36);
        for (String name : Folks.names().toArray(new String[0])) {
            FolkPlayer folk = Folks.get(name);
            Vec3 relative = h.relativeVec(folk.position());
            if (name.startsWith(prefix) && folk.serverLevel() == h.getLevel()
                    && relative.x >= -2 && relative.x <= 18 && relative.z >= -2 && relative.z <= 18
                    && relative.y >= -4 && relative.y <= 18) {
                Folks.despawn(h.getLevel().getServer(), name);
            }
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);
        for (int x = 0; x < 16; x++) {
            for (int z = 0; z < 16; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
            }
        }
    }

    /** A policy that runs `body` once as a task and records the result in `done`. */
    private static String taskPolicy(String body) {
        return "local started = false\n"
            + "function update()\n"
            + "  if not started then\n"
            + "    started = true\n"
            + "    task('test', function()\n" + body + "\n    end)\n"
            + "  end\n"
            + "  tasks.step()\n"
            + "end\n"
            + "function on_task_done(name, ok) done = ok end\n";
    }

    private static String jobPolicy(String kind, String body) {
        return "jobs.register('" + kind + "', function(payload, progress)\n" + body + "\nend)\n"
            + "function update() if not memory.get('done') and not tasks.current() then jobs.start('" + kind + "') end tasks.step() end\n"
            + "function on_task_done(name, ok) memory.set('done', ok) end\n";
    }

    private static boolean reloaded(GameTestHelper h, FolkPlayer folk, int before) {
        var status = dev.monofuel.wayfolk.ReloadCoordinator.status();
        String phase = status.get("phase").getAsString();
        if (phase.equals("rejected") || phase.equals("rolled_back")) h.fail("reload: " + status.get("reason").getAsString());
        if (dev.monofuel.wayfolk.ReloadCoordinator.detached()) h.assertTrue(folk.inputsNeutral(), "paused bot kept movement inputs");
        return phase.equals("committed") && dev.monofuel.wayfolk.ReloadCoordinator.generation() > before;
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_rejection")
    public static void luaReloadRejectsEveryBot(GameTestHelper h) {
        floor(h);
        String a = spawn(h, new BlockPos(3,1,3), "counter=0; function update() counter=counter+1 end");
        String b = spawn(h, new BlockPos(5,1,3),
            "if memory.get('reject_reload') then error('fixture rejects bootstrap') end; function update() end");
        int generation = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> {
                lua(a,"sentinel=9217");
                lua(b,"memory.set('reject_reload',true)");
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue("rejected".equals(dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString()),"rejection pending"))
            .thenExecute(() -> {
                h.assertTrue(generation==dev.monofuel.wayfolk.ReloadCoordinator.generation(),"failed bundle changed generation");
                h.assertTrue(Integer.parseInt(lua(a,"counter"))>2,"valid bot was replaced by partial reload");
                h.assertTrue("9217".equals(lua(a,"sentinel")),"failed bundle discarded an active Lua state");
                despawn(h,a); despawn(h,b);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_persistence")
    public static void luaReloadSurvivesPersistenceFailure(GameTestHelper h) {
        floor(h);
        String name = spawn(h,new BlockPos(3,1,3),"counter=0; function update() counter=counter+1 end");
        java.nio.file.Path path=java.nio.file.Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir()).getParent().resolve("reloads/runtime.json");
        java.nio.file.Path backup=path.resolveSibling("test-runtime.json");
        int generation=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> {
                try {
                    java.nio.file.Files.createDirectories(path.getParent());
                    java.nio.file.Files.deleteIfExists(backup);
                    if(java.nio.file.Files.exists(path)) java.nio.file.Files.move(path,backup);
                    java.nio.file.Files.createDirectory(path);
                } catch(java.io.IOException e) { throw new IllegalStateException(e); }
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue("rejected".equals(dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString()),"persistence failure pending"))
            .thenExecute(() -> {
                try {
                    java.nio.file.Files.delete(path);
                    if(java.nio.file.Files.exists(backup)) java.nio.file.Files.move(backup,path);
                } catch(java.io.IOException e) { throw new IllegalStateException(e); }
                h.assertTrue(generation==dev.monofuel.wayfolk.ReloadCoordinator.generation(),"failed save changed generation");
                h.assertTrue(Integer.parseInt(lua(name,"counter"))>2,"failed save replaced running Lua state");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_house")
    public static void nativeReloadDuringHouse(GameTestHelper h) {
        floor(h);
        BlockPos a = h.absolutePos(new BlockPos(5, 0, 5));
        String name = spawn(h, new BlockPos(7, 1, 7), jobPolicy("house",
            "local plan = housePlan(" + a.getX() + "," + a.getZ() + "," + (a.getX()+4) + "," + (a.getZ()+4)
            + "," + a.getY() + ",'oak','west'); jobs.plan(plan); return buildHouse(plan,nil)"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 20));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR));
        folk.getInventory().add(new ItemStack(Items.DIRT, 8));
        boolean[] requested = {false};
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            if (!requested[0] && h.getBlockState(new BlockPos(6,1,5)).is(Blocks.OAK_PLANKS)) {
                requested[0] = true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h, folk, before), "native house reload pending");
            h.assertTrue(Folks.get(name) == folk, "reload replaced the player entity");
            for (int x=5; x<=9; x++) for (int z=5; z<=9; z++) {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x,4,z));
                for (int y=1; y<=3; y++) {
                    boolean edge = x==5 || x==9 || z==5 || z==9;
                    if (x==5 && z==7 && y<=2) h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(x,y,z));
                    else if (edge) h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(x,y,z));
                    else h.assertTrue(!h.getBlockState(new BlockPos(x,y,z)).is(Blocks.DIRT), "owned pillar left behind");
                }
            }
            h.assertTrue(count(name,Items.OAK_PLANKS)==13, "reload duplicated or lost house materials");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "house job did not finish");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_tree")
    public static void nativeReloadOnTreePillar(GameTestHelper h) {
        floor(h);
        for (int y=1; y<=7; y++) h.setBlock(8,y,8,Blocks.OAK_LOG);
        BlockPos base = h.absolutePos(new BlockPos(8,1,8));
        String name = spawn(h,new BlockPos(5,1,8),jobPolicy("wood",
            "if not memory.get('climbed') then\n"
            + "  toHotbar('^dirt$'); if not pillarStep() then return false end\n"
            + "  memory.set('climbed', true)\n"
            + "  while not reloadRequested do coroutine.yield() end\n"
            + "  jobs.checkpoint({phase='on_pillar'})\n"
            + "end\nchopTree("+xyz(base)+"); return true"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.STONE_AXE));
        folk.getInventory().add(new ItemStack(Items.DIRT,8));
        boolean[] requested = {false};
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            if (!requested[0] && h.getLevel().getBlockState(folk.blockPosition().below()).is(Blocks.DIRT) && folk.onGround()) {
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before), "native tree reload pending");
            for (int y=1; y<=7; y++) h.assertTrue(!h.getBlockState(new BlockPos(8,y,8)).is(Blocks.OAK_LOG),"tree logs remain");
            h.assertTrue(count(name,Items.OAK_LOG)>=7,"tree inventory lost across reload");
            for (int y=1; y<=6; y++) for (int x=5; x<=9; x++) for (int z=6; z<=10; z++)
                h.assertTrue(!h.getBlockState(new BlockPos(x,y,z)).is(Blocks.DIRT), "owned tree pillar remains");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"tree job did not finish");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_farm")
    public static void luaReloadDuringFarm(GameTestHelper h) {
        floor(h);
        for(int x=5;x<=7;x++) for(int z=5;z<=7;z++) h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
        BlockPos base=h.absolutePos(new BlockPos(5,0,5));
        String name=spawn(h,new BlockPos(5,1,6),jobPolicy("farm", "return beginFarm({x0="+base.getX()+",x1="+(base.getX()+2)
            +",z0="+base.getZ()+",z1="+(base.getZ()+2)+",floorY="+base.getY()+"})"));
        FolkPlayer folk=Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS,4));
        folk.getInventory().add(new ItemStack(Items.TORCH));
        boolean[] requested={false};
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            int crops=0;
            for(int x=5;x<=7;x++) for(int z=5;z<=7;z++) if(h.getBlockState(new BlockPos(x,1,z)).is(Blocks.WHEAT)) crops++;
            if(!requested[0] && crops>0) { requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("lua"); }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"Lua farm reload pending");
            h.assertTrue(crops==4 && count(name,Items.WHEAT_SEEDS)==0,"farm progress or seeds lost across reload");
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(6,1,6));
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"farm job did not finish");
            despawn(h,name);
        });
    }

    private static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        // Unique per run so saved player data and memory from earlier runs
        // can't leak into a test.
        String name = "T" + Long.toString(RUN, 36) + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) {
            h.fail("could not spawn " + name);
        }
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) {
            h.fail("policy: " + err);
        }
        return name;
    }

    private static void despawn(GameTestHelper h, String name) {
        Folks.despawn(h.getLevel().getServer(), name);
    }

    private static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    private static int count(String name, Item item) {
        FolkPlayer folk = Folks.get(name);
        int n = 0;
        for (ItemStack s : folk.getInventory().items) {
            if (s.is(item)) {
                n += s.getCount();
            }
        }
        return n;
    }

    private static String xyz(BlockPos p) {
        return p.getX() + ", " + p.getY() + ", " + p.getZ();
    }

    @GameTest(template = "empty16", timeoutTicks = 400, attempts = 3, requiredSuccesses = 2)
    public static void mineOneLog(GameTestHelper h) {
        floor(h);
        BlockPos log = new BlockPos(5, 1, 3);
        h.setBlock(log, Blocks.OAK_LOG);
        String name = spawn(h, new BlockPos(3, 1, 3),
            taskPolicy("return mineAt(" + xyz(h.absolutePos(log)) + ") and collectDrops(6)"));
        h.succeedWhen(() -> {
            h.assertBlockNotPresent(Blocks.OAK_LOG, log);
            h.assertTrue(count(name, Items.OAK_LOG) >= 1, "log not picked up");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 100)
    public static void findBlocks(GameTestHelper h) {
        floor(h);
        h.setBlock(14, 1, 2, Blocks.GOLD_BLOCK);
        String name = spawn(h, new BlockPos(1, 1, 2),
            taskPolicy("local r = findBlocks('gold_block', 20)\nfound = r and #r or -1\nreturn true"));
        h.succeedWhen(() -> {
            h.assertTrue("1".equals(lua(name, "found")), "gold block not found yet");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1200, attempts = 3, requiredSuccesses = 2)
    public static void chopTree(GameTestHelper h) {
        floor(h);
        for (int y = 1; y <= 4; y++) {
            h.setBlock(8, y, 8, Blocks.OAK_LOG);
        }
        for (int x = 7; x <= 9; x++) {
            for (int z = 7; z <= 9; z++) {
                for (int y = 4; y <= 5; y++) {
                    if (!(x == 8 && z == 8 && y == 4)) {
                        h.setBlock(x, y, z, Blocks.OAK_LEAVES);
                    }
                }
            }
        }
        BlockPos base = h.absolutePos(new BlockPos(8, 1, 8));
        String name = spawn(h, new BlockPos(5, 1, 8), taskPolicy("return chopTree(" + xyz(base) + ") >= 4"));
        h.succeedWhen(() -> {
            for (int y = 1; y <= 4; y++) {
                h.assertBlockNotPresent(Blocks.OAK_LOG, new BlockPos(8, y, 8));
            }
            h.assertTrue(count(name, Items.OAK_LOG) >= 4, "logs not collected");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2400, attempts = 3, requiredSuccesses = 2)
    public static void chopTallTree(GameTestHelper h) {
        floor(h);
        for (int y = 1; y <= 7; y++) {
            h.setBlock(8, y, 8, Blocks.OAK_LOG);
        }
        for (int x = 7; x <= 9; x++) {
            for (int z = 7; z <= 9; z++) {
                if (!(x == 8 && z == 8)) {
                    h.setBlock(x, 7, z, Blocks.OAK_LEAVES);
                }
            }
        }
        BlockPos base = h.absolutePos(new BlockPos(8, 1, 8));
        String name = spawn(h, new BlockPos(5, 1, 8), taskPolicy("return chopTree(" + xyz(base) + ") >= 7"));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.succeedWhen(() -> {
            for (int y = 1; y <= 7; y++) {
                h.assertBlockNotPresent(Blocks.OAK_LOG, new BlockPos(8, y, 8));
            }
            h.assertTrue(count(name, Items.OAK_LOG) >= 7, "logs not collected");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 400, attempts = 3, requiredSuccesses = 2)
    public static void depositLogs(GameTestHelper h) {
        floor(h);
        BlockPos chest = new BlockPos(6, 1, 3);
        h.setBlock(chest, Blocks.CHEST);
        String name = spawn(h, new BlockPos(3, 1, 3),
            taskPolicy("return depositInto(" + xyz(h.absolutePos(chest)) + ", '_log$')"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_LOG, 8));
        h.succeedWhen(() -> {
            Container c = (Container) h.getLevel().getBlockEntity(h.absolutePos(chest));
            h.assertTrue(c != null && c.countItem(Items.OAK_LOG) == 8, "chest doesn't hold 8 logs");
            h.assertTrue(count(name, Items.OAK_LOG) == 0, "folk still holds logs");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, attempts = 3, requiredSuccesses = 2)
    public static void craftWoodenAxe(GameTestHelper h) {
        floor(h);
        h.setBlock(6, 1, 3, Blocks.CRAFTING_TABLE);
        String name = spawn(h, new BlockPos(3, 1, 3), taskPolicy("return ensureAxe(nil)"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_LOG, 2));
        h.succeedWhen(() -> {
            h.assertTrue(count(name, Items.WOODEN_AXE) == 1, "no wooden axe crafted");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 400, attempts = 3, requiredSuccesses = 2)
    public static void takeAxeFromChest(GameTestHelper h) {
        floor(h);
        BlockPos chest = new BlockPos(6, 1, 3);
        h.setBlock(chest, Blocks.CHEST);
        ((Container) h.getLevel().getBlockEntity(h.absolutePos(chest))).setItem(4, new ItemStack(Items.STONE_AXE));
        BlockPos c = h.absolutePos(chest);
        String name = spawn(h, new BlockPos(3, 1, 3),
            taskPolicy("return ensureAxe({x = " + c.getX() + ", y = " + c.getY() + ", z = " + c.getZ() + "})"));
        h.succeedWhen(() -> {
            h.assertTrue(count(name, Items.STONE_AXE) == 1, "axe not taken");
            Container box = (Container) h.getLevel().getBlockEntity(c);
            h.assertTrue(box.countItem(Items.STONE_AXE) == 0, "axe still in the chest");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 200, attempts = 3, requiredSuccesses = 2)
    public static void placeBlock(GameTestHelper h) {
        floor(h);
        BlockPos target = new BlockPos(5, 1, 3);
        BlockPos t = h.absolutePos(target);
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        String name = spawn(h, new BlockPos(3, 1, 3), taskPolicy(
            "local site = Site.new()\n"
            + "if not site:scan(" + xyz(o) + ", " + (o.getX() + 15) + ", " + (o.getY() + 3) + ", " + (o.getZ() + 15) + ") then return false end\n"
            + "return placeAt(site, " + xyz(t) + ", '_planks$')"));
        // In the main inventory, not the hotbar: placeAt swaps it up.
        Folks.get(name).getInventory().items.set(20, new ItemStack(Items.OAK_PLANKS, 4));
        h.succeedWhen(() -> {
            h.assertBlockPresent(Blocks.OAK_PLANKS, target);
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, attempts = 2, requiredSuccesses = 1)
    public static void buildSmallHouse(GameTestHelper h) {
        floor(h);
        BlockPos a = h.absolutePos(new BlockPos(5, 0, 5));
        int x0 = a.getX(), z0 = a.getZ(), y0 = a.getY();
        String name = spawn(h, new BlockPos(7, 1, 7), taskPolicy(
            "local plan = housePlan(" + x0 + ", " + z0 + ", " + (x0 + 4) + ", " + (z0 + 4) + ", " + y0 + ", 'oak', 'west')\n"
            + "return buildHouse(plan, nil)"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS, 20));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_DOOR, 1));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.succeedWhen(() -> {
            for (int x = 5; x <= 9; x++) {
                for (int z = 5; z <= 9; z++) {
                    h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 4, z));
                    boolean edge = x == 5 || x == 9 || z == 5 || z == 9;
                    for (int y = 1; y <= 3; y++) {
                        BlockPos p = new BlockPos(x, y, z);
                        if (x == 5 && z == 7 && y <= 2) {
                            h.assertBlockPresent(Blocks.OAK_DOOR, p);
                        } else if (edge) {
                            h.assertBlockPresent(Blocks.OAK_PLANKS, p);
                        } else if (h.getBlockState(p).is(Blocks.DIRT)) {
                            h.fail("pillar left at " + xyz(p));
                        }
                    }
                }
            }
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 400, batch = "reload")
    public static void memorySurvivesReload(GameTestHelper h) {
        floor(h);
        String name = spawn(h, new BlockPos(3, 1, 3), "function update() end");
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, "memory.set('home', {x = 1, y = 2, z = 3})"))
            .thenExecute(() -> dev.monofuel.wayfolk.ReloadCoordinator.request("lua"))
            .thenWaitUntil(() -> h.assertTrue("committed".equals(
                dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString()), "Lua reload still pending"))
            .thenExecute(() -> {
                h.assertTrue("3".equals(lua(name, "memory.get('home').z")), "memory lost across reload");
                despawn(h, name);
            })
            .thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 10000)
    public static void buildAroundChestAndBench(GameTestHelper h) {
        floor(h);
        for (int x = 3; x <= 13; x++) {
            for (int z = 3; z <= 13; z++) {
                h.setBlock(x, 1, z, Blocks.SNOW);
            }
        }
        BlockPos chest = new BlockPos(8, 1, 8);
        BlockPos bench = new BlockPos(8, 1, 9);
        h.setBlock(chest, Blocks.CHEST);
        h.setBlock(bench, Blocks.CRAFTING_TABLE);
        Container storage = (Container) h.getLevel().getBlockEntity(h.absolutePos(chest));
        storage.setItem(0, new ItemStack(Items.OAK_LOG, 48));
        BlockPos base = h.absolutePos(new BlockPos(5, 0, 5));
        BlockPos storagePos = h.absolutePos(chest);
        String name = spawn(h, new BlockPos(8, 1, 7), taskPolicy(
            "local plan = housePlan(" + base.getX() + ", " + base.getZ() + ", "
            + (base.getX() + 6) + ", " + (base.getZ() + 6) + ", " + base.getY() + ", 'oak', 'west')\n"
            + "return buildHouse(plan, {x = " + storagePos.getX() + ", y = " + storagePos.getY()
            + ", z = " + storagePos.getZ() + "})"));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.succeedWhen(() -> {
            h.assertBlockPresent(Blocks.CHEST, chest);
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, bench);
            h.assertTrue(storage.countItem(Items.OAK_LOG) == 16, "unused logs were not returned to storage");
            for (int x = 5; x <= 11; x++) {
                for (int z = 5; z <= 11; z++) {
                    h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 4, z));
                    for (int y = 1; y <= 3; y++) {
                        if (x == 5 && z == 8 && y <= 2) {
                            h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(x, y, z));
                        } else if (x == 5 || x == 11 || z == 5 || z == 11) {
                            h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, y, z));
                        } else {
                            h.assertBlockNotPresent(Blocks.DIRT, new BlockPos(x, y, z));
                        }
                    }
                }
            }
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 350)
    public static void walkAroundWall(GameTestHelper h) {
        floor(h);
        for (int x = 6; x <= 9; x++) {
            for (int z = 5; z <= 6; z++) {
                for (int y = 1; y <= 3; y++) {
                    h.setBlock(x, y, z, Blocks.STONE);
                }
            }
        }
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 1, 10)));
        String name = spawn(h, new BlockPos(8, 1, 3),
            taskPolicy("return goTo(" + goal.x + ", " + goal.z + ", 0.5, 300)"));
        h.succeedWhen(() -> {
            FolkPlayer folk = Folks.get(name);
            double dx = folk.getX() - goal.x, dz = folk.getZ() - goal.z;
            h.assertTrue(dx * dx + dz * dz < 0.5 * 0.5, "did not walk around the wall");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 300)
    public static void climbSteps(GameTestHelper h) {
        floor(h);
        for (int z = 5; z <= 9; z++) {
            for (int x = 6; x <= 10; x++) {
                for (int y = 1; y <= Math.min(3, z - 4); y++) {
                    h.setBlock(x, y, z, Blocks.STONE);
                }
            }
        }
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 4, 8)));
        String name = spawn(h, new BlockPos(8, 1, 3),
            taskPolicy("return goTo(" + goal.x + ", " + goal.z + ", 0.5, 250)"));
        h.succeedWhen(() -> {
            FolkPlayer folk = Folks.get(name);
            h.assertTrue(folk.position().distanceToSqr(goal) < 0.5 * 0.5, "did not climb the steps");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 150)
    public static void stopAtUnclimbableWall(GameTestHelper h) {
        floor(h);
        for (int x = 0; x < 16; x++) {
            for (int y = 1; y <= 3; y++) {
                h.setBlock(x, y, 5, Blocks.STONE);
            }
        }
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 1, 10)));
        String name = spawn(h, new BlockPos(8, 1, 3),
            taskPolicy("return goTo(" + goal.x + ", " + goal.z + ", 0.5, 600, " + goal.y + ")"));
        h.succeedWhen(() -> {
            h.assertTrue("false".equals(lua(name, "tostring(done)")), "did not report the blocked route");
            h.assertTrue(Folks.get(name).onGround(), "still jumping at the wall");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600)
    public static void startSnowyFarm(GameTestHelper h) {
        floor(h);
        for (int x = 5; x <= 7; x++) {
            for (int z = 5; z <= 7; z++) {
                h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
                h.setBlock(x, 1, z, Blocks.SNOW);
            }
        }
        BlockPos base = h.absolutePos(new BlockPos(5, 0, 5));
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 1, 6)));
        String name = spawn(h, new BlockPos(5, 1, 6), taskPolicy(
            "if not beginFarm({x0=" + base.getX() + ",x1=" + (base.getX() + 2)
            + ",z0=" + base.getZ() + ",z1=" + (base.getZ() + 2) + ",floorY=" + base.getY() + "}) then return false end\n"
            + "return surveyRouteTo(" + goal.x + "," + goal.z + ",0.2,tick+300)"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 4));
        folk.getInventory().add(new ItemStack(Items.TORCH));
        h.succeedWhen(() -> {
            h.assertBlockPresent(Blocks.TORCH, new BlockPos(6, 1, 6));
            int crops = 0;
            for (int x = 5; x <= 7; x++) {
                for (int z = 5; z <= 7; z++) {
                    if (h.getLevel().getBlockState(h.absolutePos(new BlockPos(x, 1, z))).is(Blocks.WHEAT)) {
                        h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(x, 0, z));
                        crops++;
                    }
                }
            }
            h.assertTrue(crops == 4, "did not plant all four seeds");
            h.assertTrue("true".equals(lua(name, "tostring(done)")), "did not walk off the planted farmland");
            h.assertTrue(folk.position().distanceToSqr(goal) < 0.5 * 0.5, "did not finish the farm route");
            despawn(h, name);
        });
    }
}
