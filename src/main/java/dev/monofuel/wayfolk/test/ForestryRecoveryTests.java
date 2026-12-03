package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Sustainable forestry recovery: felling needs carried replant saplings,
 * natural sapling drops are gathered at recent stumps, and stumps the world
 * now occupies are paid by an observed same-species replacement nearby or
 * stay explicitly blocked. Dropped saplings here are fixtures; they stand in
 * for leaf decay and do not show real sapling yield.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class ForestryRecoveryTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;

    private static void floor(GameTestHelper h) {
        String prefix = "Fr" + Long.toString(RUN, 36);
        for (String name : Folks.names().toArray(new String[0])) {
            FolkPlayer folk = Folks.get(name);
            Vec3 relative = h.relativeVec(folk.position());
            if (name.startsWith(prefix) && folk.serverLevel() == h.getLevel()
                    && relative.x >= -2 && relative.x <= 18 && relative.z >= -2 && relative.z <= 18) {
                Folks.despawn(h.getLevel().getServer(), name);
            }
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);
        for (ItemEntity drop : h.getLevel().getEntitiesOfClass(ItemEntity.class, arena(h))) drop.discard();
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            if (x == -1 || x == 16 || z == -1 || z == 16) for (int y = 0; y <= 8; y++) h.setBlock(x, y, z, Blocks.BEDROCK);
        }
    }

    private static AABB arena(GameTestHelper h) {
        return new AABB(h.absolutePos(new BlockPos(0, -1, 0)), h.absolutePos(new BlockPos(16, 10, 16)));
    }

    private static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        String name = "Fr" + Long.toString(RUN, 36) + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) h.fail("could not spawn " + name);
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) h.fail("policy: " + err);
        return name;
    }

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
            + "function update() if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('" + kind + "') end tasks.step() end\n"
            + "function on_task_done(name, ok) memory.set('done', ok) end\n";
    }

    private static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    private static void failOn(GameTestHelper h, String name) {
        String failure = lua(name, "memory.get('failure')");
        if (!failure.equals("nil")) h.fail(failure);
    }

    private static int count(String name, Item item) {
        int n = 0;
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(item)) n += s.getCount();
        return n;
    }

    private static int blocks(GameTestHelper h, Block block) {
        int n = 0;
        for (int x = 0; x < 16; x++) for (int y = 1; y <= 8; y++) for (int z = 0; z < 16; z++)
            if (h.getBlockState(new BlockPos(x, y, z)).is(block)) n++;
        return n;
    }

    private static BlockPos find(GameTestHelper h, Block block) {
        for (int x = 0; x < 16; x++) for (int y = 1; y <= 8; y++) for (int z = 0; z < 16; z++)
            if (h.getBlockState(new BlockPos(x, y, z)).is(block)) return new BlockPos(x, y, z);
        return null;
    }

    private static int droppedSaplings(GameTestHelper h) {
        int n = 0;
        for (ItemEntity drop : h.getLevel().getEntitiesOfClass(ItemEntity.class, arena(h)))
            if (drop.getItem().is(Items.OAK_SAPLING)) n += drop.getItem().getCount();
        return n;
    }

    private static void dropSapling(GameTestHelper h, double x, double z) {
        Vec3 at = h.absoluteVec(new Vec3(x, 1.1, z));
        ItemEntity drop = new ItemEntity(h.getLevel(), at.x, at.y, at.z, new ItemStack(Items.OAK_SAPLING));
        drop.setDeltaMovement(Vec3.ZERO);
        drop.setDefaultPickUpDelay();
        h.getLevel().addFreshEntity(drop);
    }

    private static final org.slf4j.Logger TRACE = com.mojang.logging.LogUtils.getLogger();

    /**
     * Log-only telemetry for the dropped-sapling case. It records the spawn
     * baseline once, then every tick on which the Java world or the bot's Lua
     * snapshot changes: bot position, carried saplings, every sapling entity
     * in the snapshot's 16-block query (nearest-first index, pickup delay and
     * entity ticking), and Lua's drop list, carried count and receipts.
     */
    private static void traceSapling(GameTestHelper h, String name) {
        FolkPlayer folk = Folks.get(name);
        StringBuilder base = new StringBuilder("inventory=");
        for (ItemStack s : folk.getInventory().items) if (!s.isEmpty()) base.append(s).append(';');
        for (ItemStack s : folk.getInventory().offhand) if (!s.isEmpty()) base.append("offhand:").append(s).append(';');
        for (ItemEntity e : h.getLevel().getEntitiesOfClass(ItemEntity.class, folk.getBoundingBox().inflate(16)))
            base.append(" entity=").append(e.getUUID()).append(':').append(e.getItem()).append('@').append(h.relativeVec(e.position()))
                .append(" age=").append(e.getAge()).append(" delay=").append(e.hasPickUpDelay());
        TRACE.info("wayfolk-trace forestry_drop {} baseline t={} {} memory={}", name, h.getTick(), base,
            lua(name, "return tostring(memory.get('forestry_scavenge'))..' '..tostring(memory.get('forestry_ledger'))"));
        String[] last = {""};
        h.onEachTick(() -> {
            FolkPlayer bot = Folks.get(name);
            if (bot == null) return;
            Vec3 p = h.relativeVec(bot.position());
            StringBuilder s = new StringBuilder(String.format("bot=%.2f,%.2f,%.2f ground=%s carried=%d", p.x, p.y, p.z,
                bot.onGround(), count(name, Items.OAK_SAPLING)));
            var nearby = h.getLevel().getEntitiesOfClass(ItemEntity.class, bot.getBoundingBox().inflate(16), ItemEntity::isAlive);
            nearby.sort(java.util.Comparator.comparingDouble(bot::distanceToSqr));
            s.append(" items=").append(nearby.size());
            for (int i = 0; i < nearby.size(); i++) {
                ItemEntity e = nearby.get(i);
                if (!e.getItem().is(Items.OAK_SAPLING)) continue;
                Vec3 d = h.relativeVec(e.position());
                s.append(String.format(" sapling#%d=%.2f,%.2f,%.2f n=%d delay=%s ticking=%s", i, d.x, d.y, d.z,
                    e.getItem().getCount(), e.hasPickUpDelay(), h.getLevel().isPositionEntityTicking(e.blockPosition())));
            }
            s.append(" lua=").append(lua(name, "local s='' for i,d in ipairs(drops) do if d.item=='oak_sapling' then "
                + "s=s..i..'@'..string.format('%.2f,%.2f,%.2f',d.x,d.y,d.z)..' ' end end "
                + "local r=memory.get('forestry_scavenge') local l=memory.get('forestry_ledger') or {} "
                + "return 'drops='..#drops..' saplings='..s..'carried='..countItem('_sapling$')..' receipt='..(r and tostring(r.last) or '-')"
                + "..' gathered='..tostring(l.gathered)..' planted='..tostring(l.planted)..' done='..tostring(done)"));
            String state = s.toString();
            if (!state.equals(last[0]) || h.getTick() % 200 == 0) {
                last[0] = state;
                TRACE.info("wayfolk-trace forestry_drop {} t={} luaTick={} {}", name, h.getTick(), lua(name, "tick"), state);
            }
        });
    }

    private static String xyz(GameTestHelper h, int x, int y, int z) {
        BlockPos p = h.absolutePos(new BlockPos(x, y, z));
        return p.getX() + "," + p.getY() + "," + p.getZ();
    }

    /** A Lua stump record at a relative cell; `recent` marks it felled now. */
    private static String stump(GameTestHelper h, int x, int z, String species, boolean recent) {
        BlockPos p = h.absolutePos(new BlockPos(x, 1, z));
        return "{x=" + p.getX() + ",y=" + p.getY() + ",z=" + p.getZ() + ",species='" + species
            + "',pass='old',tick=0,state='owed',reason='need " + species + "_sapling'"
            + (recent ? ",felled=tick" : "") + "}";
    }

    /** Lua expression for the record at a relative stump cell. */
    private static String record(GameTestHelper h, int x, int z) {
        BlockPos p = h.absolutePos(new BlockPos(x, 1, z));
        return "(function() for _,r in ipairs(forestry.records()) do if r.x==" + p.getX() + " and r.z==" + p.getZ()
            + " then return r end end end)()";
    }

    private static void tree(GameTestHelper h, int x0, int z0, int width, Block log, Block leaves) {
        var canopy = leaves.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true);
        for (int x = x0; x < x0 + width; x++) for (int z = z0; z < z0 + width; z++) {
            h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
            for (int y = 1; y <= 4; y++) h.setBlock(x, y, z, log);
        }
        for (int x = x0 - 1; x <= x0 + width; x++) for (int z = z0 - 1; z <= z0 + width; z++) h.setBlock(x, 5, z, canopy);
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "forestry_gate")
    public static void missingSaplingsPreventUnrenewedFelling(GameTestHelper h) {
        missingSaplingsPreventUnrenewedFelling(h, false);
    }

    static void missingSaplingsPreventUnrenewedFelling(GameTestHelper h, boolean namedOak) {
        floor(h);
        tree(h, 3, 3, 1, Blocks.OAK_LOG, Blocks.OAK_LEAVES);
        tree(h, 10, 10, 2, Blocks.DARK_OAK_LOG, Blocks.DARK_OAK_LEAVES);
        String name = spawn(h, new BlockPos(7, 1, 7), taskPolicy(
            "local oak, why = forestry.inspect(" + xyz(h, 3, 1, 3) + ", 'gate')\n"
            + "local dark, darkWhy = forestry.inspect(" + xyz(h, 10, 1, 10) + ", 'gate')\n"
            + "if not oak or not dark then memory.set('failure', tostring(why) .. ' / ' .. tostring(darkWhy)); return false end\n"
            + "local a, ra, sa = forestry.fell(oak, 'gate')\n"
            + "local b, rb, sb = forestry.fell(dark, 'gate')\n"
            + "memory.set('gate', {oak = a, dark = b, oakShort = sa == true, darkShort = sb == true, oakReason = ra, darkReason = rb})\n"
            + "if not waitUntil(function() return memory.get('go') end, 2000) then return false end\n"
            + "local c, rc = forestry.fell(oak, 'gate')\n"
            + "if rc then memory.set('failure', rc) end\n"
            + "return c > 0 and rc == nil"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.STONE_AXE));
        folk.getInventory().add(new ItemStack(Items.DARK_OAK_SAPLING, 3));
        var custom = new ItemStack(Items.OAK_SAPLING);
        custom.setHoverName(net.minecraft.network.chat.Component.literal("Keep my oak sapling"));
        if (namedOak) folk.getInventory().add(custom.copy());
        h.startSequence()
            .thenWaitUntil(() -> {
                failOn(h, name);
                h.assertTrue(!lua(name, "memory.get('gate')").equals("nil"), "gate checks pending");
            })
            .thenExecute(() -> {
                h.assertTrue("true".equals(lua(name, "local g=memory.get('gate'); return g.oak==0 and g.dark==0 and g.oakShort and g.darkShort")),
                    "a tree was felled without its replant saplings");
                h.assertTrue("true".equals(lua(name, "local g=memory.get('gate'); return g.oakReason:find('oak_sapling carried',1,true)~=nil "
                    + "and g.darkReason:find('need 4 dark_oak_sapling',1,true)~=nil")), "supply blocker is not explicit");
                for (int y = 1; y <= 4; y++) {
                    h.assertBlockPresent(Blocks.OAK_LOG, new BlockPos(3, y, 3));
                    for (int x = 10; x <= 11; x++) for (int z = 10; z <= 11; z++) h.assertBlockPresent(Blocks.DARK_OAK_LOG, new BlockPos(x, y, z));
                }
                h.assertTrue(count(name, Items.DARK_OAK_SAPLING) == 3, "refused felling spent saplings");
                h.assertTrue("0".equals(lua(name, "#forestry.records()")), "refused felling recorded stump debt");
                folk.getInventory().add(new ItemStack(Items.OAK_SAPLING));
                lua(name, "memory.set('go', true)");
            })
            .thenWaitUntil(() -> {
                failOn(h, name);
                h.assertTrue("true".equals(lua(name, "done")), "supplied felling pending");
            })
            .thenExecute(() -> {
                for (int y = 1; y <= 4; y++) h.assertBlockNotPresent(Blocks.OAK_LOG, new BlockPos(3, y, 3));
                h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(3, 1, 3));
                h.assertTrue(count(name, Items.OAK_LOG) == 4 && count(name, Items.OAK_SAPLING) == (namedOak ? 1 : 0),
                    "felled logs or sapling not conserved");
                if (namedOak) {
                    h.assertTrue(folk.getInventory().items.stream().anyMatch(stack -> ItemStack.matches(stack, custom)),
                        "felling spent the named sapling");
                    System.out.println("PASS named-only felling refused; one ordinary sapling then enabled four logs and one real replant");
                }
                h.assertBlockPresent(Blocks.DARK_OAK_LOG, new BlockPos(10, 1, 10));
                h.assertTrue(count(name, Items.DARK_OAK_SAPLING) == 3, "dark oak saplings were spent");
                h.assertTrue("true".equals(lua(name, "local l=memory.get('forestry_ledger'); return l.felled==1 and l.planted==1")),
                    "felling ledger missing");
                h.assertTrue("true".equals(lua(name, "return " + record(h, 3, 3) + ".state=='planted'")), "replant not recorded");
                Folks.despawn(h.getLevel().getServer(), name);
            })
            .thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_drop")
    public static void droppedSaplingIsGatheredForOwedStump(GameTestHelper h) {
        floor(h);
        h.setBlock(5, 0, 5, Blocks.GRASS_BLOCK);
        dropSapling(h, 8.5, 7.5);
        String name = spawn(h, new BlockPos(2, 1, 2), taskPolicy(
            "memory.set('planted_trees', {" + stump(h, 5, 5, "oak", true) + "})\n"
            + "local gathered = forestry.scavenge('drop', 200)\n"
            + "local ok, why = forestry.settle('drop', 4)\n"
            + "if not ok then memory.set('failure', tostring(why)) end\n"
            + "return ok and gathered == 1"));
        traceSapling(h, name);
        h.succeedWhen(() -> {
            failOn(h, name);
            h.assertTrue("true".equals(lua(name, "done")), "sapling gathering pending");
            h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(5, 1, 5));
            h.assertTrue(droppedSaplings(h) == 0 && count(name, Items.OAK_SAPLING) == 0, "dropped sapling not used exactly once");
            h.assertTrue(blocks(h, Blocks.OAK_SAPLING) == 1, "extra saplings planted");
            h.assertTrue("true".equals(lua(name, "local l=memory.get('forestry_ledger'); return l.gathered==1 and l.planted==1")),
                "gathered sapling not recorded");
            h.assertTrue("true".equals(lua(name, "return " + record(h, 5, 5) + ".state=='planted'")), "owed stump still unpaid");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_replace")
    public static void blockedStumpGetsObservedSafeReplacement(GameTestHelper h) {
        floor(h);
        for (int x = 2; x <= 12; x++) for (int z = 2; z <= 12; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        h.setBlock(7, 1, 7, Blocks.OAK_PLANKS);
        BlockPos f0 = h.absolutePos(new BlockPos(1, 0, 6)), f1 = h.absolutePos(new BlockPos(3, 0, 8));
        String name = spawn(h, new BlockPos(12, 1, 2), taskPolicy(
            "memory.set('farm', {x0=" + f0.getX() + ",x1=" + f1.getX() + ",z0=" + f0.getZ() + ",z1=" + f1.getZ() + ",floorY=" + f0.getY() + "})\n"
            + "memory.set('planted_trees', {" + stump(h, 7, 7, "oak", false) + "})\n"
            + "local ok, why = forestry.settle('replace', 4)\n"
            + "if not ok then memory.set('failure', tostring(why)) end\n"
            + "return ok"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_SAPLING, 2));
        h.succeedWhen(() -> {
            failOn(h, name);
            h.assertTrue("true".equals(lua(name, "done")), "replacement pending");
            h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(7, 1, 7));
            h.assertTrue(blocks(h, Blocks.OAK_SAPLING) == 1 && count(name, Items.OAK_SAPLING) == 1, "replacement saplings not conserved");
            BlockPos planted = find(h, Blocks.OAK_SAPLING);
            int dx = planted.getX() - 7, dz = planted.getZ() - 7;
            h.assertTrue(dx * dx + dz * dz <= 16 && Math.max(Math.abs(dx), Math.abs(dz)) >= 2, "replacement too far or adjoins the human block");
            h.assertTrue(planted.getX() > 5, "replacement entered the farm buffer");
            BlockPos abs = h.absolutePos(planted);
            String r = record(h, 7, 7);
            h.assertTrue("true".equals(lua(name, "local r=" + r + "; return r.state=='replaced' and r.to.x==" + abs.getX()
                + " and r.to.y==" + abs.getY() + " and r.to.z==" + abs.getZ() + " and r.y==" + h.absolutePos(new BlockPos(7, 1, 7)).getY()
                + " and r.cause:find('occupied by oak_planks',1,true)~=nil")), "origin and replacement not remembered");
            h.assertTrue("true".equals(lua(name, "local l=memory.get('forestry_ledger'); return l.replaced==1 and l.planted==1 and next(forestry.owed())==nil")),
                "replacement not recorded as paid once");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "forestry_blocked")
    public static void unpayableStumpStaysBlockedWhileOtherIsPaid(GameTestHelper h) {
        floor(h);
        h.setBlock(3, 1, 3, Blocks.COBBLESTONE);
        h.setBlock(12, 0, 12, Blocks.GRASS_BLOCK);
        String name = spawn(h, new BlockPos(8, 1, 8), taskPolicy(
            "memory.set('planted_trees', {" + stump(h, 3, 3, "oak", false) + "," + stump(h, 12, 12, "oak", false) + "})\n"
            + "local ok, why = forestry.settle('blocked', 4)\n"
            + "memory.set('first', {ok = ok, why = why})\n"
            + "local again = forestry.settle('blocked', 4)\n"
            + "return ok and again"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_SAPLING, 2));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name, "done")), "settling pending");
            h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(12, 1, 12));
            h.assertBlockPresent(Blocks.COBBLESTONE, new BlockPos(3, 1, 3));
            h.assertTrue(blocks(h, Blocks.OAK_SAPLING) == 1 && count(name, Items.OAK_SAPLING) == 1, "blocked stump spent a sapling");
            String r = record(h, 3, 3);
            h.assertTrue("true".equals(lua(name, "local r=" + r + "; return r.state=='blocked' and r.tries==1 and r.retryAt>tick "
                + "and r.reason:find('no safe replacement',1,true)~=nil and r.reason:find('cobblestone',1,true)~=nil")),
                "unpayable debt is not explicit or was retried before its delay");
            h.assertTrue("true".equals(lua(name, "return " + record(h, 12, 12) + ".state=='planted'")), "independent stump unpaid");
            h.assertTrue("true".equals(lua(name, "local due, waiting, reason = forestry.debt(); return due==0 and waiting==1 and reason~=nil")),
                "blocked debt missing from the summary");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_forestry")
    public static void forestryRecoveryResumesAcrossReloadWithoutDuplicates(GameTestHelper h) {
        floor(h);
        for (int x = 2; x <= 8; x++) for (int z = 2; z <= 8; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        h.setBlock(5, 1, 5, Blocks.OAK_PLANKS);
        h.setBlock(12, 0, 12, Blocks.GRASS_BLOCK);
        dropSapling(h, 13.5, 10.5);
        String name = spawn(h, new BlockPos(10, 1, 3), jobPolicy("forest",
            "if not memory.get('forest_ready') then\n"
            + "  memory.set('planted_trees', {" + stump(h, 5, 5, "oak", false) + "," + stump(h, 12, 12, "oak", true) + "})\n"
            + "  memory.set('forest_ready', true)\n"
            + "end\n"
            + "forestry.scavenge('reload', 200)\n"
            + "local ok, why = forestry.settle('reload', 4)\n"
            + "if not ok then memory.set('failure', tostring(why)) end\n"
            + "return ok"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.OAK_SAPLING));
        boolean[] requested = {false};
        int before = ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            failOn(h, name);
            if (!requested[0] && blocks(h, Blocks.OAK_SAPLING) > 0) {
                requested[0] = true;
                ReloadCoordinator.request("native");
            }
            var status = ReloadCoordinator.status();
            String phase = status.get("phase").getAsString();
            if (phase.equals("rejected") || phase.equals("rolled_back")) h.fail("reload: " + status.get("reason").getAsString());
            h.assertTrue(requested[0] && phase.equals("committed") && ReloadCoordinator.generation() > before, "forestry reload pending");
            h.assertTrue(Folks.get(name) == folk, "reload replaced the player entity");
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "forestry job unfinished");
            h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(5, 1, 5));
            h.assertBlockPresent(Blocks.OAK_SAPLING, new BlockPos(12, 1, 12));
            h.assertTrue(blocks(h, Blocks.OAK_SAPLING) == 2 && count(name, Items.OAK_SAPLING) == 0 && droppedSaplings(h) == 0,
                "reload duplicated or lost saplings");
            h.assertTrue("true".equals(lua(name, "local l=memory.get('forestry_ledger'); return l.gathered==1 and l.planted==2 and l.replaced==1")),
                "reload duplicated the sapling ledger");
            h.assertTrue("true".equals(lua(name, "return " + record(h, 5, 5) + ".state=='replaced' and " + record(h, 12, 12) + ".state=='planted'")),
                "stump records not settled once");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }
}
