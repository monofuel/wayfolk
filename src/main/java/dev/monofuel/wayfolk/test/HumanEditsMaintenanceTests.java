package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.server.network.ServerGamePacketListenerImpl;
import net.minecraft.world.Container;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameType;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Building maintenance preserves what was never there and what humans change.
 * Each building's baseline is recorded before any controlled non-human damage;
 * only cells observed present and later lost without a human edit are
 * repaired. Human edits travel through the real Forge break/place events
 * from a non-bot player; the bot's own edits are ignored.
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class HumanEditsMaintenanceTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;
    private static final String PREFIX = "E" + Long.toString(RUN, 36);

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
        discardDrops(h);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, -1, z, Blocks.STONE);
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            if (x == -1 || x == 16 || z == -1 || z == 16) for (int y = 0; y <= 8; y++) h.setBlock(x, y, z, Blocks.BEDROCK);
        }
    }

    private static void discardDrops(GameTestHelper h) {
        var bounds = new AABB(h.absolutePos(new BlockPos(0, -4, 0)), h.absolutePos(new BlockPos(16, 16, 16)));
        for (var drop : h.getLevel().getEntitiesOfClass(ItemEntity.class, bounds)) drop.discard();
    }

    /** A plank box house with a flat roof and an oak door in the east wall. */
    private static void shell(GameTestHelper h, int x0, int z0, int x1, int z1) {
        for (int y = 1; y <= 4; y++) for (int x = x0; x <= x1; x++) for (int z = z0; z <= z1; z++) {
            boolean edge = x == x0 || x == x1 || z == z0 || z == z1;
            if (y == 4 || edge) h.setBlock(x, y, z, Blocks.OAK_PLANKS);
        }
        int mz = (z0 + z1) / 2;
        var lower = Blocks.OAK_DOOR.defaultBlockState().setValue(DoorBlock.FACING, Direction.WEST)
            .setValue(DoorBlock.HALF, DoubleBlockHalf.LOWER);
        h.setBlock(x1, 1, mz, lower);
        h.setBlock(x1, 2, mz, lower.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER));
    }

    /** Lua registering a complete managed building whose door faces east. */
    private static String building(GameTestHelper h, String id, String purpose, int x0, int z0, int x1, int z1, String furniture) {
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        int ox = o.getX(), oy = o.getY(), oz = o.getZ();
        return "local plan=housePlan(" + (ox + x0) + "," + (oz + z0) + "," + (ox + x1) + "," + (oz + z1) + "," + oy + ",'oak','east')\n"
            + "local v=settlement.get()\n"
            + "v.buildings." + id + "={id='" + id + "',purpose='" + purpose + "',plan=plan,state='complete',"
            + "footprint={x0=" + (ox + x0) + ",x1=" + (ox + x1) + ",z0=" + (oz + z0) + ",z1=" + (oz + z1) + ",y0=" + oy + ",y1=" + (oy + 4) + "},"
            + "entrance=" + abs(h, x1 + 1, 1, (z0 + z1) / 2) + ",furniture={" + furniture + "}}\n"
            + "memory.set('settlement',v)\n";
    }

    /**
     * The default policy plus a resumable test job, started when `go` is set
     * and rerun whenever `done` is cleared. `body` runs as the job.
     */
    private static String policy(String body) {
        String policy;
        try {
            policy = java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        } catch (java.io.IOException e) {
            throw new IllegalStateException("default policy is unavailable", e);
        }
        return policy + "\n"
            + "jobs.register('edits_test', function()\n" + body + "\nend)\n"
            + "function update()\n"
            + "  if memory.get('go') and memory.get('done') == nil and not memory.get('failure') and not tasks.current() then jobs.start('edits_test') end\n"
            + "  tasks.step()\n"
            + "end\n"
            + "function on_task_done(name, ok) if name == 'edits_test' then memory.set('done', ok) end end\n";
    }

    private static final String MAINTAIN_WORKSHOP =
        "local ok, reason = settlement.maintain('workshop')\n"
        + "if not ok then memory.set('failure', tostring(reason)); return false end\n"
        + "memory.set('due_after', tostring(settlement.maintenanceDue()))\n"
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
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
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

    private static String key(GameTestHelper h, int x, int y, int z) {
        BlockPos p = h.absolutePos(new BlockPos(x, y, z));
        return p.getX() + "," + p.getY() + "," + p.getZ();
    }

    /** The recorded edit for a cell ("building|action|actor index"), or "nil". */
    private static String edit(String name, GameTestHelper h, int x, int y, int z) {
        return lua(name, "local e=memory.get('building_edits'); return tostring(e and e.cells and e.cells['" + key(h, x, y, z) + "'])");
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
        h.assertTrue("true".equals(lua(name, "memory.get('done')")), "maintenance step unfinished");
    }

    private static void rerun(String name, String stage) {
        lua(name, "memory.set('stage','" + stage + "'); memory.set('done',nil)");
    }

    /**
     * A creative human player that is not a bot or a Forge fake player. It
     * edits blocks through the vanilla game mode, so Forge posts the same
     * break and place events a connected player's edits produce.
     */
    private static ServerPlayer human(GameTestHelper h) {
        MinecraftServer server = h.getLevel().getServer();
        ServerPlayer player = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "WayfolkTester"));
        new ServerGamePacketListenerImpl(server, new FolkConnection(), player);
        // Facing south, so a placed bed extends toward +z.
        player.setYRot(0.0F);
        player.setGameMode(GameType.CREATIVE);
        return player;
    }

    private static void humanBreak(GameTestHelper h, ServerPlayer player, int x, int y, int z) {
        h.assertTrue(player.gameMode.destroyBlock(h.absolutePos(new BlockPos(x, y, z))), "human could not break " + x + "," + y + "," + z);
    }

    /** Place an item as the human by clicking the top face of a block. */
    private static void humanPlaceOnTop(GameTestHelper h, ServerPlayer player, Item item, int x, int y, int z) {
        player.setItemInHand(InteractionHand.MAIN_HAND, new ItemStack(item));
        BlockPos against = h.absolutePos(new BlockPos(x, y, z));
        var hit = new BlockHitResult(Vec3.atCenterOf(against).add(0, 0.5, 0), Direction.UP, against, false);
        h.assertTrue(player.gameMode.useItemOn(player, h.getLevel(), player.getMainHandItem(), InteractionHand.MAIN_HAND, hit).consumesAction(),
            "human could not place " + item);
    }

    private static boolean air(GameTestHelper h, int x, int y, int z) {
        return h.getBlockState(new BlockPos(x, y, z)).isAir();
    }

    private static void assertNoScaffold(GameTestHelper h) {
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) for (int y = 1; y <= 8; y++)
            h.assertTrue(!h.getBlockState(new BlockPos(x, y, z)).is(Blocks.DIRT), "owned scaffold remains");
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "human_edits_absent")
    public static void humanEditsWhileDespawnedSurviveRespawn(GameTestHelper h) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        String body = "if memory.get('stage') == 'baseline' then return settlement.captureBaseline('workshop') end\n"
            + MAINTAIN_WORKSHOP;
        String script = policy(body);
        String name = spawn(h, new BlockPos(5, 1, 10), script);
        ServerPlayer human = human(h);
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "communal workshop", 8, 8, 12, 12, "")
                + "memory.set('stage','baseline'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                Folks.despawn(h.getLevel().getServer(), name);
                humanBreak(h, human, 8, 2, 10);
            })
            .thenExecuteAfter(3, () -> {
                h.assertTrue(Folks.spawn(h.getLevel().getServer(), name), "respawn failed");
                h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, script).isEmpty(), "restore policy failed");
            })
            .thenWaitUntil(() -> {
                h.assertTrue("workshop|break|0".equals(edit(name, h, 8, 2, 10)), "absent edit was lost");
            })
            .thenExecute(() -> rerun(name, "repair"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue(air(h, 8, 2, 10), "absent human edit was repaired");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    static void inspectIntactBuildingFromHere(GameTestHelper h) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        String name = spawn(h, new BlockPos(1, 1, 1), policy(
            "assert(settlement.captureBaseline('workshop'))\n" + MAINTAIN_WORKSHOP));
        FolkPlayer folk = Folks.get(name);
        Vec3 start = folk.position();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "communal workshop", 8, 8, 12, 12, "")
                + "memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue(folk.position().distanceTo(start) < 0.5, "intact building inspection walked away");
                h.assertTrue("nil".equals(lua(name, "memory.get('due_after')")), "the verified survey stayed due");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    static void batchesLoadedIntactBuildingsAndLeavesRepairDue(GameTestHelper h) {
        floor(h);
        shell(h, 2, 2, 5, 5);
        shell(h, 9, 2, 12, 5);
        shell(h, 8, 9, 12, 12);
        String name = spawn(h, new BlockPos(6, 1, 7), policy("""
            if memory.get('stage') == 'baseline' then
              assert(settlement.captureBaseline('storage_shed'))
              assert(settlement.captureBaseline('workshop'))
              return settlement.captureBaseline('bulk_store')
            end
            return settlement.maintain()
            """));
        FolkPlayer folk = Folks.get(name);
        Vec3 start = folk.position();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name,
                building(h, "storage_shed", "shared shed", 2, 2, 5, 5, "")
                + building(h, "workshop", "communal workshop", 9, 2, 12, 5, "")
                + building(h, "bulk_store", "bulk store", 8, 9, 12, 12, "")
                + "memory.set('stage','baseline'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.setBlock(8, 2, 10, Blocks.AIR);
                rerun(name, "inspect");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue("true".equals(lua(name, "local v=memory.get('building_maintenance').inspected; "
                    + "return v.storage_shed~=nil and v.workshop~=nil")), "second loaded intact building was left due");
                h.assertTrue("bulk_store".equals(lua(name, "settlement.maintenanceDue()")), "damaged building was not left due");
                h.assertTrue(air(h, 8, 2, 10) && folk.position().distanceTo(start) < 0.5,
                    "read-only maintenance moved the bot or repaired the damaged building");
                System.out.println("PASS maintenance batch completed two intact inspections without walking and left the actual repair due.");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "human_edits_initial")
    public static void initialOpeningsAndEmptyFixtureSpotsArePreserved(GameTestHelper h) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        // Present before any baseline: a floor stairwell, a one-high window,
        // a 2x2 skylight and a registered crafting table spot left empty.
        h.setBlock(11, 0, 11, Blocks.AIR);
        h.setBlock(8, 2, 9, Blocks.AIR);
        for (int x = 9; x <= 10; x++) for (int z = 9; z <= 10; z++) h.setBlock(x, 4, z, Blocks.AIR);
        h.setBlock(3, 1, 10, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(3, 1, 10))).setItem(0, new ItemStack(Items.OAK_PLANKS, 16));
        BlockPos table = h.absolutePos(new BlockPos(9, 1, 11));
        String name = spawn(h, new BlockPos(5, 1, 10), policy(
            "local stage = memory.get('stage')\n"
            + "if stage == 'survey' then settlement.surveyBuildings(); return true end\n"
            + "if stage == 'repair' then\n" + MAINTAIN_WORKSHOP + "\nend\n"
            + "local ok, reason = upkeep.run('maintain_buildings')\n"
            + "if not ok then memory.set('failure', tostring(reason)); return false end\n"
            + "memory.set('due_after', tostring(settlement.maintenanceDue()))\n"
            + "return true"));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "communal workshop", 8, 8, 12, 12,
                    "{x=" + table.getX() + ",y=" + table.getY() + ",z=" + table.getZ() + ",item='crafting_table'}")
                + StorageMemoryFixture.hint("wood", abs(h, 3, 1, 10)) + "\n"
                + "memory.set('stage','survey'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue("false,6,1,0,90/96,0".equals(lua(name,
                    "local b=memory.get('building_survey').buildings[1]; return tostring(b.baseline)..','..b.openings..','.."
                    + "b.unclaimedFurniture..','..b.wouldRepair..','..b.present..'/'..b.total..','..b.foreign")),
                    "survey did not describe the initial openings: " + lua(name, "local b=memory.get('building_survey').buildings[1]; "
                    + "return b.openings..','..b.unclaimedFurniture..','..b.present..'/'..b.total..','..b.foreign"));
                h.assertTrue("nil".equals(lua(name, "memory.get('building_baseline')")), "the survey recorded a baseline");
                rerun(name, "baseline");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                // The first maintenance pass only records the baseline.
                h.assertTrue(air(h, 11, 0, 11) && air(h, 8, 2, 9) && air(h, 9, 4, 9) && air(h, 10, 4, 10) && air(h, 9, 1, 11),
                    "the baseline pass filled an original opening or fixture spot");
                h.assertTrue(stored(h, new BlockPos(3, 1, 10), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 16, "the baseline pass used planks");
                h.assertTrue("6,nil".equals(lua(name, "local c=memory.get('building_baseline').workshop.cells; "
                    + "return select(2, c:gsub('0',''))..','..tostring(memory.get('due_after'))")), "baseline openings were not recorded");
                // Controlled non-human damage after the baseline.
                h.setBlock(12, 3, 9, Blocks.AIR);
                h.setBlock(11, 4, 11, Blocks.AIR);
                rerun(name, "repair");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(12, 3, 9));
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(11, 4, 11));
                h.assertTrue(air(h, 11, 0, 11), "the floor stairwell was filled");
                h.assertTrue(air(h, 8, 2, 9), "the original window was filled");
                for (int x = 9; x <= 10; x++) for (int z = 9; z <= 10; z++) h.assertTrue(air(h, x, 4, z), "the skylight was roofed over");
                h.assertTrue(air(h, 9, 1, 11), "an empty fixture spot was furnished");
                h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(12, 1, 10));
                h.assertTrue(stored(h, new BlockPos(3, 1, 10), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 14,
                    "repair did not conserve exactly two planks");
                h.assertTrue(count(name, Items.DIRT) == 8, "scaffold dirt was not recovered");
                assertNoScaffold(h);
                h.assertTrue("nil".equals(lua(name, "memory.get('due_after')")), "the repaired workshop is still pending");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    static void preservesDrainedFloorOpening(GameTestHelper h) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        var opening = new BlockPos(10, 0, 11);
        var damagedWall = new BlockPos(12, 2, 9);
        h.setBlock(opening, Blocks.WATER);
        String name = spawn(h, new BlockPos(9, 1, 11), policy(MAINTAIN_WORKSHOP));
        Folks.get(name).getInventory().setItem(0, new ItemStack(Items.OAK_PLANKS, 8));
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "workshop", 8, 8, 12, 12, "")
                + "memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.WATER, opening);
                h.assertTrue("true".equals(lua(name, "memory.get('building_baseline').workshop~=nil")), "baseline missing");
                h.setBlock(opening, Blocks.AIR);
                h.setBlock(damagedWall, Blocks.AIR);
                rerun(name, "repair");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, damagedWall);
                h.assertBlockPresent(Blocks.AIR, opening);
                h.assertTrue(count(name, Items.OAK_PLANKS) == 7, "the original opening consumed an extra plank");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    static void lateDoorEditDuringRepairIsPreserved(GameTestHelper h) {
        lateDoorEditDuringRepairIsPreserved(h, false);
    }

    static void lateDoorEditDuringRepairIsPreserved(GameTestHelper h, boolean namedPlank) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        var supply = new BlockPos(3, 1, 10);
        h.setBlock(supply, Blocks.CHEST);
        ((Container) h.getBlockEntity(supply)).setItem(0, new ItemStack(Items.OAK_PLANKS, 16));
        String gate = """
            local normalPlace=placeAt
            placeAt=function(site,x,y,z,pattern,options)
              if pattern=='^oak_door$' and not memory.get('late_door_ready') then
                memory.set('late_door_ready',true)
                while not memory.get('late_door_edited') do coroutine.yield() end
              end
              return normalPlace(site,x,y,z,pattern,options)
            end
            """;
        String name = spawn(h, new BlockPos(5, 1, 10), policy(MAINTAIN_WORKSHOP) + "\n" + gate);
        FolkPlayer folk = Folks.get(name);
        ServerPlayer player = human(h);
        var keepsake = new ItemStack(Items.OAK_PLANKS);
        keepsake.setHoverName(Component.literal("Keep this plank"));
        if (namedPlank) folk.getInventory().setItem(0, keepsake.copy());
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR));
        folk.getInventory().add(new ItemStack(Items.DIRT, 8));
        int generation = ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "communal workshop", 8, 8, 12, 12, "")
                + (namedPlank ? "" : StorageMemoryFixture.hint("wood", abs(h, 3, 1, 10))) + "\n"
                + "memory.set('stage','baseline');memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.setBlock(12, 3, 11, Blocks.AIR);
                h.setBlock(12, 1, 10, Blocks.AIR);
                h.setBlock(12, 2, 10, Blocks.AIR);
                rerun(name, "repair");
            })
            .thenWaitUntil(() -> h.assertTrue("true".equals(lua(name, "memory.get('late_door_ready')")),
                "repair has not walked in to hang the door"))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(12, 3, 11));
                if (namedPlank) h.assertTrue(ItemStack.matches(keepsake, folk.getInventory().getItem(0)),
                    "wall repair spent the named plank instead of withdrawing one ordinary unlabeled plank");
                humanPlaceOnTop(h, player, Items.OAK_DOOR, 12, 0, 10);
                h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(12, 1, 10));
                humanBreak(h, player, 12, 1, 10);
                h.assertTrue(air(h, 12, 1, 10) && air(h, 12, 2, 10)
                    && "workshop|break|0".equals(edit(name, h, 12, 1, 10)), "late door removal was not recorded");
                lua(name, "memory.set('late_door_edited',true)");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue(air(h, 12, 1, 10) && air(h, 12, 2, 10), "late human doorway edit was overwritten");
                h.getLevel().getServer().saveEverything(true, false, true);
                ReloadCoordinator.request("native");
            })
            .thenWaitUntil(() -> h.assertTrue(reloaded(h, folk, generation), "door custody reload pending"))
            .thenExecute(() -> {
                h.assertTrue(air(h, 12, 1, 10) && air(h, 12, 2, 10)
                    && "workshop|break|0".equals(edit(name, h, 12, 1, 10)), "door opening or human edit lost after reload");
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(12, 3, 11));
                h.assertTrue(count(name, Items.OAK_DOOR) == 1 && count(name, Items.DIRT) == 8
                    && stored(h, supply, Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == (namedPlank ? 16 : 15),
                    "repair did not spend only the one eligible plank");
                if (namedPlank) {
                    h.assertTrue(ItemStack.matches(keepsake, folk.getInventory().getItem(0)),
                        "named plank changed across native reload");
                    h.assertTrue(stored(h, supply, Items.OAK_PLANKS) == 15,
                        "exactly one ordinary plank was not withdrawn from the unlabeled chest");
                }
                h.assertTrue("nil".equals(lua(name, "memory.get('due_after')")), "completed maintenance was left pending");
                assertNoScaffold(h);
                System.out.println("PASS performed the real wall repair and preserved the late player doorway edit and spare door after native reload");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    static void repairJoineryAcrossReload(GameTestHelper h) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        var supply = new BlockPos(3, 1, 10);
        var wall = new BlockPos(12, 3, 11);
        var door = new BlockPos(12, 1, 10);
        h.setBlock(supply, Blocks.CHEST);
        ((Container) h.getBlockEntity(supply)).setItem(0, new ItemStack(Items.OAK_PLANKS, 16));
        h.setBlock(9, 1, 9, Blocks.CRAFTING_TABLE);
        String gate = """
            local normalMake=crafting.makeMaterials
            crafting.makeMaterials=function(recipe,supply,keep)
              local made,why=normalMake(recipe,supply,keep)
              if made and recipe.item=='oak_door' and not memory.get('repair_door_crafted') then
                memory.set('repair_door_crafted',keep)
                while true do coroutine.yield() end
              end
              return made,why
            end
            """;
        String name = spawn(h, new BlockPos(5, 1, 10), policy(MAINTAIN_WORKSHOP) + "\n" + gate);
        FolkPlayer folk = Folks.get(name);
        var keepsake = new ItemStack(Items.OAK_PLANKS);
        keepsake.setHoverName(Component.literal("Keep this plank"));
        folk.getInventory().setItem(0, keepsake.copy());
        folk.getInventory().add(new ItemStack(Items.DIRT, 8));
        int generation = ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "communal workshop", 8, 8, 12, 12, "")
                + "memory.set('crafting_table'," + abs(h, 9, 1, 9) + "); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.setBlock(wall, Blocks.AIR);
                h.setBlock(door, Blocks.AIR);
                h.setBlock(door.above(), Blocks.AIR);
                rerun(name, "repair");
            })
            .thenWaitUntil(() -> {
                String failure = lua(name, "memory.get('failure')");
                if (!failure.equals("nil")) h.fail(failure);
                h.assertTrue("1".equals(lua(name, "memory.get('repair_door_crafted')")),
                    "the genuine door craft did not retain the wall plank");
            })
            .thenExecute(() -> {
                h.assertTrue(air(h, 12, 3, 11) && air(h, 12, 1, 10) && count(name, Items.OAK_DOOR) == 3,
                    "the door batch was not crafted before the repair edits");
                h.assertTrue(stored(h, supply, Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 11,
                    "the door recipe did not spend exactly six ordinary planks");
                lua(name, "memory.set('go',false);tasks.cancel()");
                h.getLevel().getServer().saveEverything(true, false, true);
                ReloadCoordinator.request("native");
            })
            .thenWaitUntil(() -> h.assertTrue(reloaded(h, folk, generation), "repair material reload pending"))
            .thenExecute(() -> lua(name, "memory.set('go',true);memory.set('done',nil)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, wall);
                h.assertBlockPresent(Blocks.OAK_DOOR, door);
                h.assertBlockPresent(Blocks.OAK_DOOR, door.above());
                h.assertTrue(count(name, Items.OAK_DOOR) == 2 && count(name, Items.DIRT) == 8
                    && stored(h, supply, Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 10,
                    "the resumed repair repeated the door batch or changed wall or scaffold custody");
                h.assertTrue(ItemStack.matches(keepsake, folk.getInventory().getItem(0)),
                    "the resumed repair changed the named plank");
                h.assertTrue("nil".equals(lua(name, "memory.get('due_after')")), "completed repair was left pending");
                assertNoScaffold(h);
                System.out.println("PASS real door and wall repair across reload after the exact door craft");
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "human_edits_events")
    public static void humanEditsAfterBaselineSurviveReloadWhileBotEditsAreRepaired(GameTestHelper h) {
        floor(h);
        shell(h, 8, 8, 12, 12);
        h.setBlock(9, 1, 9, Blocks.CRAFTING_TABLE);
        h.setBlock(3, 1, 10, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(3, 1, 10))).setItem(0, new ItemStack(Items.OAK_PLANKS, 16));
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        int ox = o.getX(), oy = o.getY(), oz = o.getZ();
        String name = spawn(h, new BlockPos(5, 1, 10), policy(
            "if memory.get('stage') == 'baseline' then\n"
            + "  local ok, reason = settlement.captureBaseline('workshop')\n"
            + "  if not ok then memory.set('failure', tostring(reason)); return false end\n"
            + "  return true\n"
            + "end\n" + MAINTAIN_WORKSHOP));
        FolkPlayer folk = Folks.get(name);
        ServerPlayer human = human(h);
        folk.getInventory().add(new ItemStack(Items.DIRT, 8));
        String actor = human.getUUID().toString();
        boolean[] requested = {false}, editedDuringReload = {false};
        int before = ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "workshop", "communal workshop", 8, 8, 12, 12,
                    "{x=" + (ox + 9) + ",y=" + (oy + 1) + ",z=" + (oz + 9) + ",item='crafting_table'}")
                + StorageMemoryFixture.hint("wood", abs(h, 3, 1, 10)) + " memory.set('crafting_table'," + abs(h, 9, 1, 9) + ")\n"
                + "memory.set('stage','baseline'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                // The bot breaks a wall plank itself: its event is not a human edit.
                h.assertTrue(folk.gameMode.destroyBlock(h.absolutePos(new BlockPos(12, 3, 11))), "bot could not break the wall");
                discardDrops(h);
                // Human renovations after the baseline.
                humanBreak(h, human, 8, 2, 10);
                humanBreak(h, human, 10, 2, 12);
                humanPlaceOnTop(h, human, Items.GLASS, 10, 1, 12);
                humanBreak(h, human, 11, 0, 9);
                humanBreak(h, human, 9, 4, 9);
                humanBreak(h, human, 9, 1, 9);
                humanBreak(h, human, 12, 1, 10);
                humanPlaceOnTop(h, human, Items.RED_BED, 9, 0, 10);
                // Controlled non-human damage.
                h.setBlock(10, 4, 11, Blocks.AIR);
                h.assertBlockPresent(Blocks.GLASS, new BlockPos(10, 2, 12));
                h.assertBlockPresent(Blocks.RED_BED, new BlockPos(9, 1, 10));
                h.assertBlockPresent(Blocks.RED_BED, new BlockPos(9, 1, 11));
                h.assertTrue(air(h, 12, 1, 10) && air(h, 12, 2, 10), "the human did not remove the door");
                h.assertTrue(("[\"" + actor + "\"]").equals(lua(name, "local a=memory.get('building_edits').actors; return '[\"'..table.concat(a,'\",\"')..'\"]'")),
                    "human actor was not recorded");
                h.assertTrue("workshop|break|0".equals(edit(name, h, 8, 2, 10)), "wall window edit missing: " + edit(name, h, 8, 2, 10));
                h.assertTrue("workshop|place|0".equals(edit(name, h, 10, 2, 12)), "glass placement missing");
                h.assertTrue("workshop|break|0".equals(edit(name, h, 11, 0, 9)), "floor stairwell edit missing");
                h.assertTrue("workshop|break|0".equals(edit(name, h, 9, 4, 9)), "skylight edit missing");
                h.assertTrue("workshop|break|0".equals(edit(name, h, 9, 1, 9)), "station removal missing");
                h.assertTrue("workshop|break|0".equals(edit(name, h, 12, 1, 10)), "door removal missing");
                h.assertTrue("workshop|place|0".equals(edit(name, h, 9, 1, 10)) && "workshop|place|0".equals(edit(name, h, 9, 1, 11)),
                    "both cells of the multi-block bed placement were not recorded");
                h.assertTrue("nil".equals(edit(name, h, 12, 3, 11)), "the bot's own break was recorded as a human edit");
                h.assertTrue("nil".equals(edit(name, h, 10, 4, 11)), "non-player damage was recorded as a human edit");
                requested[0] = true;
                ReloadCoordinator.request("native");
            })
            .thenWaitUntil(() -> {
                // An edit while the native side is detached waits in the Java queue.
                if (!editedDuringReload[0] && ReloadCoordinator.detached()) {
                    humanBreak(h, human, 8, 3, 9);
                    editedDuringReload[0] = true;
                }
                h.assertTrue(requested[0] && reloaded(h, folk, before), "reload pending");
                h.assertTrue(editedDuringReload[0], "no human edit was made while the reload was detached");
                h.assertTrue("workshop|break|0".equals(edit(name, h, 8, 3, 9)), "an edit queued during reload was lost");
            })
            .thenExecute(() -> {
                h.assertTrue("workshop|break|0".equals(edit(name, h, 8, 2, 10)), "human edits did not survive the reload");
                rerun(name, "repair");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(12, 3, 11));
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(10, 4, 11));
                h.assertTrue(air(h, 8, 2, 10) && air(h, 8, 3, 9), "a human window was walled up");
                h.assertBlockPresent(Blocks.GLASS, new BlockPos(10, 2, 12));
                h.assertTrue(air(h, 11, 0, 9), "the human stairwell was floored over");
                h.assertTrue(air(h, 9, 4, 9), "the human skylight was roofed over");
                h.assertTrue(air(h, 9, 1, 9), "the station the human removed was replaced");
                h.assertTrue(air(h, 12, 1, 10) && air(h, 12, 2, 10), "the door the human removed was rehung");
                h.assertBlockPresent(Blocks.RED_BED, new BlockPos(9, 1, 10));
                h.assertTrue(stored(h, new BlockPos(3, 1, 10), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 14
                    && count(name, Items.OAK_DOOR) == 0 && count(name, Items.CRAFTING_TABLE) == 0,
                    "repair did not conserve exactly two planks");
                h.assertTrue(count(name, Items.DIRT) == 8, "scaffold dirt was not recovered");
                assertNoScaffold(h);
                h.assertTrue("nil".equals(edit(name, h, 12, 3, 11)) && "nil".equals(edit(name, h, 10, 4, 11)),
                    "the bot's repairs were recorded as human edits");
                h.assertTrue(("complete," + (ox + 13) + "," + (oy + 1) + "," + (oz + 10) + "," + (ox + 12) + "," + (oz + 10)).equals(lua(name,
                    "local w=settlement.get().buildings.workshop; return w.state..','..w.entrance.x..','..w.entrance.y..','..w.entrance.z..','..w.plan.doorX..','..w.plan.doorZ")),
                    "workshop plan or entrance changed");
                h.assertTrue("nil,nil".equals(lua(name, "local s=settlement.maintenanceStatus()[1]; return tostring(s.review)..','..tostring(memory.get('due_after'))")),
                    "the workshop was left pending or under review");
                rerun(name, "again");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                // A second pass keeps every human change and spends nothing.
                h.assertTrue(air(h, 8, 2, 10) && air(h, 11, 0, 9) && air(h, 9, 4, 9) && air(h, 9, 1, 9) && air(h, 12, 1, 10),
                    "a later pass undid a human change");
                h.assertTrue(stored(h, new BlockPos(3, 1, 10), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 14, "a later pass used planks");
                human.getAdvancements().stopListening();
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "human_edits_review")
    public static void unexplainedLossAwaitsReviewWhileOtherBuildingsAreMaintained(GameTestHelper h) {
        floor(h);
        shell(h, 1, 1, 5, 5);
        shell(h, 9, 9, 13, 13);
        h.setBlock(7, 1, 14, Blocks.CHEST);
        ((Container) h.getBlockEntity(new BlockPos(7, 1, 14))).setItem(0, new ItemStack(Items.OAK_PLANKS, 16));
        String name = spawn(h, new BlockPos(7, 1, 7), policy(
            "local stage = memory.get('stage')\n"
            + "local function fail(reason) memory.set('failure', tostring(reason)); return false end\n"
            + "if stage == 'baseline' then\n"
            + "  for _, id in ipairs({'storage_shed', 'workshop'}) do\n"
            + "    local ok, reason = settlement.captureBaseline(id)\n"
            + "    if not ok then return fail(reason) end\n"
            + "  end\n"
            + "  return true\n"
            + "end\n"
            + "if stage == 'accept' then\n"
            + "  local ok, reason = settlement.acceptBuildingState('storage_shed')\n"
            + "  if not ok then return fail(reason) end\n"
            + "end\n"
            + "if stage == 'overflow' or stage == 'accept' then\n"
            + "  local ok, reason = settlement.maintain('storage_shed')\n"
            + "  if not ok then return fail(reason) end\n"
            + "  return true\n"
            + "end\n"
            + "for _ = 1, 4 do\n"
            + "  local id = settlement.maintenanceDue()\n"
            + "  if not id then break end\n"
            + "  local ok, reason = settlement.maintain(id)\n"
            + "  if not ok then return fail(id .. ': ' .. tostring(reason)) end\n"
            + "end\n"
            + "memory.set('due_after', tostring(settlement.maintenanceDue()))\n"
            + "return true"));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        String review = "local r={} for _,s in ipairs(settlement.maintenanceStatus()) do r[#r+1]=s.id..'='..tostring(s.review) end return table.concat(r,';')";
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, building(h, "storage_shed", "storage shed", 1, 1, 5, 5, "")
                + building(h, "workshop", "communal workshop", 9, 9, 13, 13, "")
                + StorageMemoryFixture.hint("wood", abs(h, 7, 1, 14)) + "\n"
                + "memory.set('stage','baseline'); memory.set('go',true)"))
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                // Unexplained loss beyond the safety bound in the workshop,
                // one ordinary missing plank in the shed.
                for (int x = 9; x <= 13; x++) for (int z = 9; z <= 13; z++) h.setBlock(x, 4, z, Blocks.AIR);
                for (int x = 9; x <= 13; x++) for (int z = 9; z <= 13; z++)
                    if (x == 9 || x == 13 || z == 9 || z == 13) h.setBlock(x, 3, z, Blocks.AIR);
                h.setBlock(1, 2, 3, Blocks.AIR);
                rerun(name, "maintain");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(1, 2, 3));
                for (int x = 9; x <= 13; x++) for (int z = 9; z <= 13; z++) h.assertTrue(air(h, x, 4, z), "the workshop under review was repaired");
                String reasons = lua(name, review);
                h.assertTrue(reasons.startsWith("storage_shed=nil;workshop=") && reasons.contains("missing without recorded human edits"),
                    "the review blocker is not visible: " + reasons);
                h.assertTrue("nil".equals(lua(name, "memory.get('due_after')")), "the review blocker keeps maintenance due");
                h.assertTrue(stored(h, new BlockPos(7, 1, 14), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 15, "shed repair did not use one plank");
                // Edits lost before reaching native code put every managed
                // building under review instead of permitting repairs.
                dev.monofuel.wayfolk.nim.Wayfolk.onBuildingEdit(name, "", 0, 0, 0, "overflow");
                h.setBlock(3, 2, 5, Blocks.AIR);
                rerun(name, "overflow");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                h.assertTrue(air(h, 3, 2, 5), "a building with overflowed edit records was repaired");
                h.assertTrue(lua(name, review).startsWith("storage_shed=more human edits"), "overflow did not require review: " + lua(name, review));
                rerun(name, "accept");
            })
            .thenWaitUntil(() -> assertDone(h, name))
            .thenExecute(() -> {
                // Accepting the reviewed state keeps the opening and clears only that building.
                h.assertTrue(air(h, 3, 2, 5), "accepting the reviewed state filled the opening");
                String reasons = lua(name, review);
                h.assertTrue(reasons.startsWith("storage_shed=nil;workshop=") && !reasons.endsWith("=nil"), "review state after acceptance: " + reasons);
                h.assertTrue("0".equals(lua(name, "return tostring(memory.get('building_edits').overflow.storage_shed or 0)")), "accepted overflow remained");
                h.assertTrue(stored(h, new BlockPos(7, 1, 14), Items.OAK_PLANKS) + count(name, Items.OAK_PLANKS) == 15, "review or acceptance used planks");
                assertNoScaffold(h);
                Folks.despawn(h.getLevel().getServer(), name);
            }).thenSucceed();
    }
}
