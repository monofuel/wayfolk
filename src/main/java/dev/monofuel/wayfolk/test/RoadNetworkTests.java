package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.ChunkPos;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * A requested building beyond the home survey range, beside a completed
 * two-wide road that already connects to home. A closer recorded road that
 * starts elsewhere and loose slabs are decoys. Without a connected road in
 * range the request must stay blocked without building any road.
 */
@GameTestHolder("wayfolk_road")
@PrefixGameTestTemplate(false)
public final class RoadNetworkTests {
    private static final int LX = -4, HX = 50, LZ = -4, HZ = 24, COBBLE = 224;
    private static final String MESSAGE = "wayfarer can you make us a storage building out of cobblestone?";
    private static final String NO_CONNECTED = "no completed road connected to home comes within the local survey range of the destination";
    private static final String ID = "requested_store_1";
    private static final String CONNECTED = "home:old_house:", DECOY = "home:outpost:";

    private static boolean oldHouse(int x, int z) { return x >= 28 && x <= 32 && z >= 1 && z <= 5; }

    private static java.util.Set<ChunkPos> terrain(GameTestHelper h) {
        var forced = new java.util.HashSet<ChunkPos>();
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) {
            var chunk = new ChunkPos(h.absolutePos(new BlockPos(x, 0, z)));
            if (forced.add(chunk)) h.getLevel().setChunkForced(chunk.x, chunk.z, true);
        }
        var area = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(LX, -2, LZ)), h.absolutePos(new BlockPos(HX + 1, 11, HZ + 1)));
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, area)) drop.discard();
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) {
            boolean ring = x == LX || x == HX || z == LZ || z == HZ;
            // A stone wall and ceiling keep the arena's aquifer water out.
            for (int y = 11; y >= 1; y--) h.setBlock(x, y, z, ring || y == 11 ? Blocks.STONE : Blocks.AIR);
            h.setBlock(x, -1, z, Blocks.DIRT);
            h.setBlock(x, 0, z, ring ? Blocks.STONE : Blocks.GRASS_BLOCK);
        }
        // Irrigated mature wheat that no recorded farm protects.
        h.setBlock(37, 0, 7, Blocks.WATER);
        for (int[] c : new int[][]{{36, 7}, {38, 7}, {37, 6}, {37, 8}}) {
            h.setBlock(c[0], 0, c[1], Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE, 7));
            h.setBlock(c[0], 1, c[1], Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7));
        }
        // Loose, unrecorded slabs closer to the destination than the network.
        h.setBlock(35, 0, 10, Blocks.OAK_SLAB);
        h.setBlock(36, 0, 10, Blocks.OAK_SLAB);
        // Replacing containers left by an earlier run drops their contents.
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, area)) drop.discard();
        return forced;
    }

    private static int water(GameTestHelper h) {
        int n = 0;
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) if (h.getBlockState(new BlockPos(x, 0, z)).is(Blocks.WATER)) n++;
        return n;
    }

    private static int slabs(GameTestHelper h) {
        int n = 0;
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) for (int y = -1; y <= 2; y++)
            if (h.getBlockState(new BlockPos(x, y, z)).is(Blocks.OAK_SLAB)) n++;
        return n;
    }

    private static int cobblestone(GameTestHelper h, String name) {
        int n = WayfolkTests.count(name, Items.COBBLESTONE);
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) for (int y = -1; y <= 10; y++) {
            BlockPos p = new BlockPos(x, y, z);
            if (h.getBlockState(p).is(Blocks.COBBLESTONE)) n++;
            if (h.getLevel().getBlockEntity(h.absolutePos(p)) instanceof Container c)
                for (int i = 0; i < c.getContainerSize(); i++) if (c.getItem(i).is(Items.COBBLESTONE)) n += c.getItem(i).getCount();
        }
        return n;
    }

    private static void cleanup(GameTestHelper h, java.util.Set<ChunkPos> forced) {
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) for (int y = -1; y <= 10; y++)
            if (h.getLevel().getBlockEntity(h.absolutePos(new BlockPos(x, y, z))) instanceof Container c) c.clearContent();
        for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++)
            if (h.getBlockState(new BlockPos(x, 0, z)).is(Blocks.WATER)) h.setBlock(x, 0, z, Blocks.STONE);
        for (var chunk : forced) h.getLevel().setChunkForced(chunk.x, chunk.z, false);
    }

    private static String pos(GameTestHelper h, int x, int y, int z) {
        BlockPos a = h.absolutePos(new BlockPos(x, y, z));
        return a.getX() + "," + a.getY() + "," + a.getZ();
    }

    private static String point(GameTestHelper h, int x, int y, int z) {
        BlockPos a = h.absolutePos(new BlockPos(x, y, z));
        return "{x=" + a.getX() + ",y=" + a.getY() + ",z=" + a.getZ() + "}";
    }

    /** Lua that records an existing building whose west door faces (x0-1, z). */
    private static String building(GameTestHelper h, String id, String purpose, int x0, int z0) {
        BlockPos a = h.absolutePos(new BlockPos(x0, 0, z0));
        int ax = a.getX(), az = a.getZ(), fy = a.getY();
        return "do local v=settlement.get(); local p=housePlan(" + ax + "," + az + "," + (ax + 4) + "," + (az + 4) + "," + fy + ",'oak','west'); "
            + "v.buildings['" + id + "']={id='" + id + "',purpose='" + purpose + "',plan=p,state='existing',"
            + "footprint={x0=" + ax + ",x1=" + (ax + 4) + ",z0=" + az + ",z1=" + (az + 4) + ",y0=" + fy + ",y1=" + (fy + 4) + "},"
            + "entrance=" + point(h, x0 - 1, 1, z0 + 2) + "}; memory.set('settlement',v) end\n";
    }

    /**
     * Places and records a completed two-wide recessed slab road along z and
     * z+1 from x0 to x1, ending at the destination entrance (x1+1, z).
     */
    private static String road(GameTestHelper h, String destination, int[] source, int x0, int x1, int z) {
        return road(h, destination, source, x0, x1, z, 0);
    }

    /**
     * At y=-1 the road is sunken: recorded double slabs one block below the
     * grass, open above, so walkers step down onto it and jump back out.
     */
    private static String road(GameTestHelper h, String destination, int[] source, int x0, int x1, int z, int y) {
        var route = new java.util.ArrayList<String>();
        var shoulder = new java.util.ArrayList<String>();
        var steps = new StringBuilder();
        for (int x = x0; x <= x1; x++) route.add(pos(h, x, y, z) + ",oak_slab");
        for (int x = x0; x <= x1 + 1; x++) shoulder.add(pos(h, x, y, z + 1) + ",oak_slab");
        shoulder.add(pos(h, x1 + 1, y, z) + ",oak_slab");
        var slab = y < 0 ? Blocks.OAK_SLAB.defaultBlockState().setValue(SlabBlock.TYPE, SlabType.DOUBLE) : Blocks.OAK_SLAB.defaultBlockState();
        for (int x = x0; x <= x1 + 1; x++) for (int dz = 0; dz <= 1; dz++) {
            h.setBlock(x, y, z + dz, slab);
            for (int above = y + 1; above <= 0; above++) h.setBlock(x, above, z + dz, Blocks.AIR);
            if (y < 0) steps.append("['").append(pos(h, x, y, z + dz)).append("']=true,");
        }
        String src = point(h, source[0], y + 1, source[1]), dst = point(h, x1 + 1, y + 1, z);
        String id = "home:" + destination + ":" + pos(h, source[0], y + 1, source[1]) + ":" + pos(h, x1 + 1, y + 1, z);
        return "do local v=settlement.get(); v.roads['" + id + "']={id='" + id + "',source=" + src + ",target=" + dst
            + ",destination='" + destination + "',recessed=true,label='" + destination + "',surface='boardwalk',block='oak_slab',"
            + "route='" + String.join(";", route) + "',shoulder='" + String.join(";", shoulder) + "',retained='',"
            + "progress=" + (route.size() + shoulder.size()) + ",state='complete',width=2,widthPlan=2,offset={x=1,z=1},"
            + "networkRouting=2,endpointPaved=true,stepsPlanned=true,steps={" + steps + "},levelled=true,lit=true}; memory.set('settlement',v) end\n";
    }

    private static java.util.List<BlockPos> roadCells(int x0, int x1, int z) {
        var cells = new java.util.ArrayList<BlockPos>();
        for (int x = x0; x <= x1 + 1; x++) { cells.add(new BlockPos(x, 0, z)); cells.add(new BlockPos(x, 0, z + 1)); }
        cells.add(new BlockPos(35, 0, 10));
        cells.add(new BlockPos(36, 0, 10));
        return cells;
    }

    private static void assertSlabs(GameTestHelper h, java.util.List<BlockPos> cells, String what) {
        for (BlockPos p : cells) {
            var state = h.getBlockState(p);
            h.assertTrue(state.is(Blocks.OAK_SLAB) && state.getValue(SlabBlock.TYPE) == SlabType.BOTTOM, what + " changed at " + p + ": " + state);
        }
    }

    private static int bricks(GameTestHelper h) {
        int n = 0;
        for (int x = 28; x <= 32; x++) for (int z = 1; z <= 5; z++) for (int y = 1; y <= 3; y++)
            if (h.getBlockState(new BlockPos(x, y, z)).is(Blocks.STONE_BRICKS)) n++;
        return n;
    }

    private static void assertWheat(GameTestHelper h) {
        h.assertBlockPresent(Blocks.WATER, new BlockPos(37, 0, 7));
        for (int[] c : new int[][]{{36, 7}, {38, 7}, {37, 6}, {37, 8}}) {
            h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(c[0], 0, c[1]));
            var crop = h.getBlockState(new BlockPos(c[0], 1, c[1]));
            h.assertTrue(crop.is(Blocks.WHEAT) && crop.getValue(CropBlock.AGE) == 7, "mature wheat changed at " + c[0] + "," + c[1]);
        }
    }

    /** Seeds home, storage, the staged network and the request; returns the folk name. */
    private static String start(GameTestHelper h, net.minecraft.server.level.ServerPlayer visitor, boolean connected) {
        return start(h, visitor, connected, "");
    }

    private static String start(GameTestHelper h, net.minecraft.server.level.ServerPlayer visitor, boolean connected, String staged) {
        BlockPos wood = new BlockPos(12, 1, 8), stone = new BlockPos(14, 1, 8), food = new BlockPos(16, 1, 8), tools = new BlockPos(18, 1, 8), metals = new BlockPos(20, 1, 8);
        for (BlockPos p : new BlockPos[]{wood, stone, food, tools, metals}) h.setBlock(p, Blocks.CHEST);
        ((Container) h.getBlockEntity(wood)).setItem(0, new ItemStack(Items.OAK_LOG, 64));
        ((Container) h.getBlockEntity(wood)).setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
        ((Container) h.getBlockEntity(wood)).setItem(2, new ItemStack(Items.OAK_DOOR, 3));
        ((Container) h.getBlockEntity(stone)).setItem(0, new ItemStack(Items.COBBLESTONE, 32));
        for (int slot = 3; slot < 6; slot++) ((Container) h.getBlockEntity(stone)).setItem(slot, new ItemStack(Items.COBBLESTONE, 64));
        ((Container) h.getBlockEntity(stone)).setItem(1, new ItemStack(Items.TORCH, 32));
        ((Container) h.getBlockEntity(stone)).setItem(2, new ItemStack(Items.DIRT, 32));
        ((Container) h.getBlockEntity(food)).setItem(0, new ItemStack(Items.WHEAT_SEEDS, 32));
        ((Container) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.COAL, 16));
        h.setBlock(10, 1, 8, Blocks.CRAFTING_TABLE);
        Vec3 target = h.absoluteVec(new Vec3(30.5, 1, 14.5));
        visitor.teleportTo(h.getLevel(), target.x, target.y, target.z, 0, 0);
        String policy = WayfolkTests.normalPolicy("wait") + """
            local normalUpdate = update
            local nextTurn
            agentTurn=function(key,_,_,actions)
              assert(actions.build_storage)
              nextTurn=key
              return true
            end
            function update()
              if nextTurn then
                local key=nextTurn
                nextTurn=nil
                on_agent_action(key,'build_storage',{name='',items={{item='cobblestone',count=1}}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            decide=function() error('road and upkeep planning do not require a model') end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(22, 1, 10), policy);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        bot.getInventory().add(new ItemStack(Items.TORCH, 4));
        BlockPos origin = h.absolutePos(BlockPos.ZERO);
        // Home occupies x0..6, z0..6 with its east entrance at (7,1,3). The
        // recorded outpost road starts at a trailhead, not at home.
        StringBuilder network = new StringBuilder(building(h, "outpost", "outpost", 43, 12)).append(road(h, "outpost", new int[]{36, 14}, 36, 41, 14));
        if (connected) {
            for (int x = 28; x <= 32; x++) for (int z = 1; z <= 5; z++) for (int y = 1; y <= 3; y++)
                if ((x == 28 || x == 32 || z == 1 || z == 5) && !(x == 28 && z == 3 && y <= 2)) h.setBlock(x, y, z, Blocks.STONE_BRICKS);
            network.append(building(h, "old_house", "old house", 28, 1)).append(road(h, "old_house", new int[]{7, 3}, 7, 26, 3));
        }
        network.append(staged);
        var server = h.getLevel().getServer();
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, "memory.set('house',{x0=" + origin.getX() + ",x1=" + (origin.getX() + 6) + ",z0=" + origin.getZ() + ",z1=" + (origin.getZ() + 6)
            + ",floorY=" + origin.getY() + ",wood='oak',door='east'}); " + network
            + WayfolkTests.legacyChestHint(h, "wood", wood) + WayfolkTests.legacyChestHint(h, "stone", stone) + WayfolkTests.legacyChestHint(h, "food", food)
            + WayfolkTests.legacyChestHint(h, "tools", tools) + WayfolkTests.legacyChestHint(h, "metals", metals)
            + "memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); memory.set('job','homestead'); jobs.start('homestead')"));
        h.runAfterDelay(6, () -> server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(), "tell " + name + " " + MESSAGE));
        return name;
    }

    private static net.minecraft.server.level.ServerPlayer visitor(GameTestHelper h, String label) {
        var server = h.getLevel().getServer();
        var visitor = new net.minecraft.server.level.ServerPlayer(server, h.getLevel(), new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(), label));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(), visitor);
        return visitor;
    }

    private static String roadState(String name) {
        return WayfolkTests.lua(name, "for _,r in pairs(settlement.get().roads) do if r.destination=='" + ID + "' then "
            + "return r.id..'|'..r.source.x..','..r.source.y..','..r.source.z..'|'..r.target.x..','..r.target.y..','..r.target.z..'|'..tostring(r.sourceRoad)..'|'..r.state..'|'..tostring(r.width)..'|'..(r.progress or 0) end end return ''");
    }

    @GameTest(template = "empty16", timeoutTicks = 24000, batch = "road_network_branch")
    public static void farRequestedStorageBranchesFromConnectedRoadAcrossReload(GameTestHelper h) {
        WayfolkTests.floor(h);
        var forced = terrain(h);
        var visitor = visitor(h, "RoadAsker");
        String name = start(h, visitor, true);
        int waterBefore = water(h), bricksBefore = bricks(h);
        var oldCells = roadCells(7, 26, 3);
        oldCells.addAll(roadCells(36, 41, 14));
        String[] planned = {""};
        int[] generation = {0};
        org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger("WayfolkRoad");
        h.startSequence()
          .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests'); return r and r[1] and r[1].target~=nil")), "speaker position not captured"))
          .thenExecute(() -> { Vec3 away = h.absoluteVec(new Vec3(20.5, 1, 12.5)); visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0); })
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            String road = roadState(name);
            h.assertTrue(!road.isEmpty() && Integer.parseInt(road.substring(road.lastIndexOf('|') + 1)) >= 2, "branch road not started");
          })
          .thenExecute(() -> {
            planned[0] = roadState(name);
            String[] r = planned[0].split("\\|");
            log.info("branch road before reload: {}", planned[0]);
            String entrance = WayfolkTests.lua(name, "local e=settlement.get().buildings['" + ID + "'].entrance; return e.x..','..e.y..','..e.z");
            h.assertTrue(r[2].equals(entrance), "road destination is not the new entrance: " + planned[0] + " vs " + entrance);
            String[] home = pos(h, 7, 1, 3).split(","), e = entrance.split(",");
            h.assertTrue(Math.abs(Integer.parseInt(home[0]) - Integer.parseInt(e[0])) > 24, "fixture destination is within the home survey range");
            h.assertTrue(r[3].startsWith(CONNECTED), "branch did not start from the home-connected road: " + planned[0]);
            String[] s = r[1].split(",");
            BlockPos origin = h.absolutePos(BlockPos.ZERO);
            BlockPos source = new BlockPos(Integer.parseInt(s[0]) - origin.getX(), Integer.parseInt(s[1]) - 1 - origin.getY(), Integer.parseInt(s[2]) - origin.getZ());
            h.assertTrue(roadCells(7, 26, 3).subList(0, 2 * 21).contains(source), "source is not a recorded connected lane tile: " + source);
            generation[0] = dev.monofuel.wayfolk.ReloadCoordinator.generation();
            dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
          })
          .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, Folks.get(name), generation[0]), "road reload pending"))
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            h.assertTrue(state.equals("done"), "requested storage and its branch road unfinished");
          })
          .thenExecute(() -> {
            String done = roadState(name);
            log.info("branch road after reload: {}", done);
            String[] before = planned[0].split("\\|"), after = done.split("\\|");
            for (int i = 0; i < 4; i++) h.assertTrue(before[i].equals(after[i]), "road identity changed across reload: " + planned[0] + " -> " + done);
            h.assertTrue(after[4].equals("complete") && after[5].equals("2"), "branch road is not a completed two-wide road: " + done);
            String endpoint = WayfolkTests.lua(name, "local r=settlement.get().roads['" + after[0] + "']; "
                + "if r.endpointPaved and r.stepsPlanned then for _,n in ipairs(settlement.recordedRoadNodes(r)) do "
                + "if n.x==r.target.x and n.y==r.target.y-1 and n.z==r.target.z then return n.block end end end return ''");
            h.assertTrue(endpoint.equals("oak_slab"), "finished road lost the paved destination in its saved plan");
            String[] target = after[2].split(",");
            var belowEntrance = new BlockPos(Integer.parseInt(target[0]), Integer.parseInt(target[1]) - 1, Integer.parseInt(target[2]));
            h.assertTrue(h.getLevel().getBlockState(belowEntrance).is(Blocks.OAK_SLAB),
                "the road did not reach the actual entrance of the requested storage building");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests')[1]; local b=settlement.get().buildings[r.buildingId]; "
                + "return r.error==nil and r.phase=='complete' and r.buildingId=='" + ID + "' and b.state=='complete' and b.plan.material=='cobblestone'")),
                "request lost its building or phase");
            h.assertTrue("2".equals(WayfolkTests.lua(name, "local n=0; for id,r in pairs(settlement.get().roads) do if id:match('^home:old_house:') or id:match('^home:outpost:') then "
                + "if r.state=='complete' and r.width==2 and r.sourceRoad==nil then n=n+1 end end end return n")), "staged road records changed");
            assertSlabs(h, oldCells, "preexisting road or loose slab");
            assertWheat(h);
            h.assertTrue(water(h) == waterBefore, "water changed: " + waterBefore + " -> " + water(h));
            h.assertTrue(bricks(h) == bricksBefore, "old house walls changed: " + bricksBefore + " -> " + bricks(h));
            int cobble = cobblestone(h, name);
            log.info("branch road ledger: cobblestone {} of {}; water {}; bricks {}", cobble, COBBLE, waterBefore, bricksBefore);
            h.assertTrue(cobble == COBBLE, "cobblestone lost or duplicated: " + cobble + " of " + COBBLE);
            h.getLevel().getServer().getPlayerList().remove(visitor);
            WayfolkTests.despawn(h, name);
            cleanup(h, forced);
          }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "road_network_unconnected")
    public static void farRequestedStorageWithoutConnectedRoadStaysBlocked(GameTestHelper h) {
        WayfolkTests.floor(h);
        var forced = terrain(h);
        var visitor = visitor(h, "RoadAlone");
        String name = start(h, visitor, false);
        int waterBefore = water(h);
        var decoyCells = roadCells(36, 41, 14);
        int[] slabsBefore = {0};
        long[] blockedAt = {0};
        org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger("WayfolkRoad");
        h.startSequence()
          .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests'); return r and r[1] and r[1].target~=nil")), "speaker position not captured"))
          .thenExecute(() -> {
            Vec3 away = h.absoluteVec(new Vec3(20.5, 1, 12.5));
            visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0);
            slabsBefore[0] = slabs(h);
          })
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status..'|'..tostring(r.phase)");
            h.assertTrue(!state.startsWith("done"), "far request without a connected road was completed");
            h.assertTrue(state.equals("blocked|connecting road"), "request has not reached its road blocker: " + state);
          })
          .thenExecute(() -> {
            String error = WayfolkTests.lua(name, "return memory.get('requests')[1].error");
            log.info("unconnected road blocker: {}", error);
            h.assertTrue(error.equals(NO_CONNECTED), "road blocker changed: " + error);
            blockedAt[0] = h.getTick();
          })
          .thenWaitUntil(() -> h.assertTrue(h.getTick() >= blockedAt[0] + 700, "observing the blocked road through a retry"))
          .thenExecute(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status..'|'..r.error");
            h.assertTrue(state.equals("blocked|" + NO_CONNECTED), "blocked request changed after retry: " + state);
            h.assertTrue(roadState(name).isEmpty(), "a road record was created without a connected source: " + roadState(name));
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return settlement.get().buildings['" + ID + "'].state=='complete' and memory.get('road_source_choice')==nil")),
                "building progress was lost or a source was chosen");
            h.assertTrue(slabs(h) == slabsBefore[0], "slabs changed without a connected source: " + slabsBefore[0] + " -> " + slabs(h));
            assertSlabs(h, decoyCells, "unconnected road or loose slab");
            assertWheat(h);
            h.assertTrue(water(h) == waterBefore, "water changed: " + waterBefore + " -> " + water(h));
            int cobble = cobblestone(h, name);
            log.info("unconnected road ledger: cobblestone {} of {}; slabs {}", cobble, COBBLE, slabsBefore[0]);
            h.assertTrue(cobble == COBBLE, "cobblestone lost or duplicated: " + cobble + " of " + COBBLE);
            h.getLevel().getServer().getPlayerList().remove(visitor);
            WayfolkTests.despawn(h, name);
            cleanup(h, forced);
          }).thenSucceed();
    }

    private static final String MILL = "home:mill:";

    /** Lua returning the mill road's record, including its step count. */
    private static String millRecord(String id) {
        return "local r=settlement.get().roads['" + id + "']; local n=0; for _ in pairs(r.steps) do n=n+1 end "
            + "return r.route..'|'..r.shoulder..'|'..r.retained..'|'..r.state..'|'..r.progress..'|'..tostring(r.levelled)..'|'..tostring(r.grade)..'|'..n";
    }

    /**
     * Asserts the 92 sunken mill cells keep their slab shape with air above:
     * all full slabs, or bottom slabs in even columns when they have changed.
     */
    private static void assertMillCells(GameTestHelper h, boolean changed) {
        for (int x = -3; x <= 42; x++) for (int z = 9; z <= 10; z++) {
            SlabType type = changed && Math.floorMod(x, 2) == 0 ? SlabType.BOTTOM : SlabType.DOUBLE;
            var state = h.getBlockState(new BlockPos(x, -1, z));
            h.assertTrue(state.is(Blocks.OAK_SLAB) && state.getValue(SlabBlock.TYPE) == type && !state.getValue(SlabBlock.WATERLOGGED),
                "shared lower road changed at " + x + "," + z + ": " + state);
            h.assertBlockPresent(Blocks.AIR, new BlockPos(x, 0, z));
        }
    }

    /**
     * A recorded road sunken one block below the grass crosses the arena
     * between home, its connected road and the new entrance. Its recorded
     * full-slab steps already reach the connector's walking height, so the
     * normal request builds across them: the shared steps keep their height in
     * both records, nothing is graded and both lanes are walked across a reload.
     */
    @GameTest(template = "empty16", timeoutTicks = 24000, batch = "road_network_shared_lower")
    public static void farRequestedStorageReusesSharedLowerSteps(GameTestHelper h) {
        WayfolkTests.floor(h);
        var forced = terrain(h);
        var visitor = visitor(h, "RoadLower");
        String lower = road(h, "mill", new int[]{-3, 9}, -3, 41, 9, -1);
        String lowerId = MILL + pos(h, -3, 0, 9) + ":" + pos(h, 42, 0, 9);
        // Reproduce the retained corridor where vanilla full slabs separate the walk from lava.
        var coveredLava = java.util.List.of(new BlockPos(32, -2, 9), new BlockPos(33, -2, 10),
            new BlockPos(35, -2, 9));
        for (BlockPos cell : coveredLava) h.setBlock(cell, Blocks.LAVA);
        String name = start(h, visitor, true, lower);
        int waterBefore = water(h), bricksBefore = bricks(h);
        var oldCells = roadCells(7, 26, 3);
        oldCells.addAll(roadCells(36, 41, 14));
        // The sunken road replaces the loose slabs at z=10.
        oldCells.removeIf(p -> p.getZ() == 10);
        // Shared mill tiles in the new record: kept at the mill height as steps, or moved.
        String profile = "local mill={} for _,n in ipairs(settlement.recordedRoadNodes(settlement.get().roads['" + lowerId + "'])) do mill[n.x..','..n.z]=n.y end "
            + "for _,r in pairs(settlement.get().roads) do if r.destination=='" + ID + "' then local kept,moved,g=0,0,0 "
            + "for _,n in ipairs(settlement.recordedRoadNodes(r)) do local y=mill[n.x..','..n.z] if y then if n.y==y and n.double then kept=kept+1 else moved=moved+1 end end end "
            + "for _ in pairs(r.grade or {}) do g=g+1 end return kept..'|'..moved..'|'..g..'|'..tostring(r.levelled) end end return ''";
        String nodes = "for _,r in pairs(settlement.get().roads) do if r.destination=='" + ID + "' then local t={} "
            + "for _,n in ipairs(settlement.recordedRoadNodes(r)) do t[#t+1]=n.x..','..n.y..','..n.z..','..tostring(n.double) end return table.concat(t,';') end end return ''";
        String[] seen = {"", "", ""};
        var slabsBefore = new java.util.HashSet<BlockPos>();
        int[] generation = {0};
        org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger("WayfolkRoad");
        h.startSequence()
          .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests'); return r and r[1] and r[1].target~=nil and settlement.get().roads['" + lowerId + "']~=nil")), "speaker position not captured"))
          .thenExecute(() -> {
            Vec3 away = h.absoluteVec(new Vec3(14.5, 1, 18.5));
            visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0);
            seen[0] = WayfolkTests.lua(name, millRecord(lowerId));
            h.assertTrue(seen[0].endsWith("|complete|92|true|nil|92"), "shared lower road was not staged: " + seen[0]);
            for (int x = LX; x <= HX; x++) for (int z = LZ; z <= HZ; z++) for (int y = -1; y <= 2; y++)
                if (h.getBlockState(new BlockPos(x, y, z)).is(Blocks.OAK_SLAB)) slabsBefore.add(new BlockPos(x, y, z));
          })
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            String road = roadState(name);
            h.assertTrue(!road.isEmpty() && Integer.parseInt(road.substring(road.lastIndexOf('|') + 1)) >= 2, "connector road not started");
          })
          .thenExecute(() -> {
            seen[1] = roadState(name);
            seen[2] = WayfolkTests.lua(name, profile);
            log.info("shared step road before reload: {}; profile {}", seen[1], seen[2]);
            String[] p = seen[2].split("\\|");
            h.assertTrue(Integer.parseInt(p[0]) > 0 && p[1].equals("0") && p[2].equals("0") && p[3].equals("true"),
                "connector did not keep the shared steps at their height without grading: " + seen[2]);
            String[] r = seen[1].split("\\|");
            h.assertTrue(r[3].startsWith(CONNECTED) || r[1].equals(pos(h, 7, 1, 3)), "road did not start from home or the home-connected road: " + seen[1]);
            h.assertTrue(WayfolkTests.lua(name, millRecord(lowerId)).equals(seen[0]), "shared lower road record changed: " + WayfolkTests.lua(name, millRecord(lowerId)));
            assertMillCells(h, false);
            generation[0] = dev.monofuel.wayfolk.ReloadCoordinator.generation();
            dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
          })
          .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, Folks.get(name), generation[0]), "road reload pending"))
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            h.assertTrue(state.equals("done"), "requested storage and its connector road unfinished");
          })
          .thenExecute(() -> {
            String done = roadState(name);
            String after = WayfolkTests.lua(name, profile);
            log.info("shared step road after reload: {}; profile {}", done, after);
            String[] before = seen[1].split("\\|"), now = done.split("\\|");
            for (int i = 0; i < 4; i++) h.assertTrue(before[i].equals(now[i]), "road identity changed across reload: " + seen[1] + " -> " + done);
            h.assertTrue(now[4].equals("complete") && now[5].equals("2"), "connector is not a completed two-wide road: " + done);
            h.assertTrue(after.equals(seen[2]), "shared step profile changed across reload: " + seen[2] + " -> " + after);
            for (BlockPos cell : coveredLava) h.assertBlockPresent(Blocks.LAVA, cell);
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests')[1]; local b=settlement.get().buildings[r.buildingId]; "
                + "return r.error==nil and r.phase=='complete' and r.buildingId=='" + ID + "' and b.state=='complete' and b.plan.material=='cobblestone'")),
                "request lost its building or phase");
            h.assertTrue(WayfolkTests.lua(name, millRecord(lowerId)).equals(seen[0]), "shared lower road record changed: " + WayfolkTests.lua(name, millRecord(lowerId)));
            assertMillCells(h, false);
            // Every recorded tile has its planned slab shape; only tiles that were
            // not already slabs consumed one, so no slab sits on a kept step.
            BlockPos origin = h.absolutePos(BlockPos.ZERO);
            int placed = 0;
            for (String row : WayfolkTests.lua(name, nodes).split(";")) {
                String[] c = row.split(",");
                BlockPos p = new BlockPos(Integer.parseInt(c[0]) - origin.getX(), Integer.parseInt(c[1]) - origin.getY(), Integer.parseInt(c[2]) - origin.getZ());
                var state = h.getBlockState(p);
                SlabType type = c[3].equals("true") ? SlabType.DOUBLE : SlabType.BOTTOM;
                h.assertTrue(state.is(Blocks.OAK_SLAB) && state.getValue(SlabBlock.TYPE) == type, "connector tile is not a " + type + " slab at " + p + ": " + state);
                if (!slabsBefore.contains(p)) placed++;
            }
            for (BlockPos p : slabsBefore) h.assertTrue(h.getBlockState(p).is(Blocks.OAK_SLAB), "an earlier slab was removed at " + p);
            h.assertTrue(slabs(h) == slabsBefore.size() + placed, "slabs placed outside the connector: " + slabsBefore.size() + " + " + placed + " -> " + slabs(h));
            h.assertTrue("2".equals(WayfolkTests.lua(name, "local n=0; for id,r in pairs(settlement.get().roads) do if id:match('^home:old_house:') or id:match('^home:outpost:') then "
                + "if r.state=='complete' and r.width==2 and r.sourceRoad==nil then n=n+1 end end end return n")), "staged road records changed");
            assertSlabs(h, oldCells, "preexisting road");
            assertWheat(h);
            h.assertTrue(water(h) == waterBefore, "water changed: " + waterBefore + " -> " + water(h));
            h.assertTrue(bricks(h) == bricksBefore, "old house walls changed: " + bricksBefore + " -> " + bricks(h));
            int cobble = cobblestone(h, name);
            log.info("shared step road ledger: cobblestone {} of {}; slabs {} + {} placed", cobble, COBBLE, slabsBefore.size(), placed);
            h.assertTrue(cobble == COBBLE, "cobblestone lost or duplicated: " + cobble + " of " + COBBLE);
            h.getLevel().getServer().getPlayerList().remove(visitor);
            WayfolkTests.despawn(h, name);
            cleanup(h, forced);
          }).thenSucceed();
    }

    /**
     * The same sunken mill road where every other column of recorded steps has
     * become bottom slabs. The full slabs still let walkers cross, but any
     * two-wide crossing includes a changed step that no longer reaches the
     * walking height, so levelling would have to replace it: the request stays blocked and the shared road, its record
     * and the materials stay unchanged.
     */
    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "road_network_shared_changed")
    public static void farRequestedStorageKeepsChangedSharedLowerRoad(GameTestHelper h) {
        WayfolkTests.floor(h);
        var forced = terrain(h);
        var visitor = visitor(h, "RoadChanged");
        String lower = road(h, "mill", new int[]{-3, 9}, -3, 41, 9, -1);
        for (int x = -2; x <= 42; x += 2) for (int z = 9; z <= 10; z++) h.setBlock(x, -1, z, Blocks.OAK_SLAB);
        String lowerId = MILL + pos(h, -3, 0, 9) + ":" + pos(h, 42, 0, 9);
        String name = start(h, visitor, true, lower);
        int waterBefore = water(h), bricksBefore = bricks(h);
        var oldCells = roadCells(7, 26, 3);
        oldCells.addAll(roadCells(36, 41, 14));
        oldCells.removeIf(p -> p.getZ() == 10);
        String grading = "for _,r in pairs(settlement.get().roads) do if r.destination=='" + ID + "' then return tostring(r.grade)..'|'..tostring(r.levelled) end end return ''";
        String[] seen = {"", "", ""};
        int[] slabsBefore = {0};
        long[] blockedAt = {0};
        org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger("WayfolkRoad");
        Runnable lowerIntact = () -> {
            assertMillCells(h, true);
            h.assertTrue(WayfolkTests.lua(name, millRecord(lowerId)).equals(seen[0]), "shared lower road record changed: " + WayfolkTests.lua(name, millRecord(lowerId)));
            h.assertTrue(slabs(h) == slabsBefore[0], "slabs changed: " + slabsBefore[0] + " -> " + slabs(h));
            h.assertTrue(WayfolkTests.count(name, Items.OAK_SLAB) == 0, "the bot recovered road slabs");
        };
        h.startSequence()
          .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests'); return r and r[1] and r[1].target~=nil and settlement.get().roads['" + lowerId + "']~=nil")), "speaker position not captured"))
          .thenExecute(() -> {
            Vec3 away = h.absoluteVec(new Vec3(14.5, 1, 18.5));
            visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0);
            seen[0] = WayfolkTests.lua(name, millRecord(lowerId));
            h.assertTrue(seen[0].endsWith("|complete|92|true|nil|92"), "shared lower road was not staged: " + seen[0]);
            slabsBefore[0] = slabs(h);
          })
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status..'|'..tostring(r.phase)");
            h.assertTrue(!state.startsWith("done"), "road was completed across the changed shared road: " + roadState(name));
            if (state.startsWith("blocked|") && !state.equals("blocked|connecting road")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            h.assertTrue(state.equals("blocked|connecting road"), "request has not reached its road blocker: " + state);
          })
          .thenExecute(() -> {
            seen[1] = WayfolkTests.lua(name, "return memory.get('requests')[1].error");
            seen[2] = roadState(name);
            log.info("changed shared road blocker: {}; road {}", seen[1], seen[2]);
            var cell = java.util.regex.Pattern.compile("^levelling the road would replace another road's tile at (-?\\d+), (-?\\d+); preserving it$").matcher(seen[1]);
            h.assertTrue(cell.matches(), "road blocker is not the shared grade: " + seen[1]);
            BlockPos origin = h.absolutePos(BlockPos.ZERO);
            int x = Integer.parseInt(cell.group(1)) - origin.getX(), z = Integer.parseInt(cell.group(2)) - origin.getZ();
            h.assertTrue(x >= -3 && x <= 42 && z >= 9 && z <= 10, "blocked grade cell is not on the shared lower road: " + x + "," + z);
            String[] r = seen[2].split("\\|");
            h.assertTrue(r[3].startsWith(CONNECTED) || r[1].equals(pos(h, 7, 1, 3)), "road did not start from home or the home-connected road: " + seen[2]);
            h.assertTrue("nil|nil".equals(WayfolkTests.lua(name, grading)), "grade state was saved: " + WayfolkTests.lua(name, grading));
            lowerIntact.run();
            blockedAt[0] = h.getTick();
          })
          .thenWaitUntil(() -> h.assertTrue(h.getTick() >= blockedAt[0] + 700, "observing the blocked road through a retry"))
          .thenExecute(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status..'|'..r.phase..'|'..r.error");
            h.assertTrue(state.equals("blocked|connecting road|" + seen[1]), "blocked request changed after retry: " + state);
            h.assertTrue(roadState(name).equals(seen[2]), "road record changed while blocked: " + seen[2] + " -> " + roadState(name));
            h.assertTrue("nil|nil".equals(WayfolkTests.lua(name, grading)), "grade state was saved after retry: " + WayfolkTests.lua(name, grading));
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return settlement.get().buildings['" + ID + "'].state=='complete'")), "building progress was lost");
            lowerIntact.run();
            assertSlabs(h, oldCells, "preexisting road or loose slab");
            assertWheat(h);
            h.assertTrue(water(h) == waterBefore, "water changed: " + waterBefore + " -> " + water(h));
            h.assertTrue(bricks(h) == bricksBefore, "old house walls changed: " + bricksBefore + " -> " + bricks(h));
            int cobble = cobblestone(h, name);
            log.info("changed shared road ledger: cobblestone {} of {}; slabs {}", cobble, COBBLE, slabsBefore[0]);
            h.assertTrue(cobble == COBBLE, "cobblestone lost or duplicated: " + cobble + " of " + COBBLE);
            h.getLevel().getServer().getPlayerList().remove(visitor);
            WayfolkTests.despawn(h, name);
            cleanup(h, forced);
          }).thenSucceed();
    }
}
