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
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Nonexact building requests on a base island beside a lake. The speaker
 * stands at the low, home-protected base; the only clear level ground is an
 * off-axis grass plateau two blocks higher, reached by one-block steps.
 */
@GameTestHolder("wayfolk_site")
@PrefixGameTestTemplate(false)
public final class RequestedSiteTests {
    private static final int LO = -8, HI = 28, COBBLE = 224;

    private static boolean island(int x, int z) { return x >= 0 && x <= 13 && z >= 0 && z <= 10; }
    private static boolean strip(int x, int z) { return x >= 10 && x <= 15 && z >= 9 && z <= 12; }
    private static boolean landing(int x, int z) { return x >= 10 && x <= 15 && z >= 13 && z <= 14; }
    private static boolean plateau(int x, int z) { return x >= 12 && x <= 20 && z >= 15 && z <= 23; }

    private static java.util.Set<ChunkPos> terrain(GameTestHelper h) {
        var forced = new java.util.HashSet<ChunkPos>();
        for (int x = LO; x <= HI; x++) for (int z = LO; z <= HI; z++) {
            var chunk = new ChunkPos(h.absolutePos(new BlockPos(x, 0, z)));
            if (forced.add(chunk)) h.getLevel().setChunkForced(chunk.x, chunk.z, true);
        }
        var area = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(LO, -2, LO)), h.absolutePos(new BlockPos(HI + 1, 11, HI + 1)));
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, area)) drop.discard();
        for (int x = LO; x <= HI; x++) for (int z = LO; z <= HI; z++) {
            boolean ring = x == LO || x == HI || z == LO || z == HI;
            // Test arenas sit inside deepslate with aquifers; a stone wall and
            // ceiling keep outside water from pouring onto the fixture.
            for (int y = 11; y >= 1; y--) h.setBlock(x, y, z, ring || y == 11 ? Blocks.STONE : Blocks.AIR);
            h.setBlock(x, -1, z, Blocks.DIRT);
            h.setBlock(x, 0, z, ring ? Blocks.STONE : island(x, z) || strip(x, z) ? Blocks.GRASS_BLOCK
                : landing(x, z) || plateau(x, z) ? Blocks.DIRT : Blocks.WATER);
            if (landing(x, z)) h.setBlock(x, 1, z, Blocks.GRASS_BLOCK);
            if (plateau(x, z)) { h.setBlock(x, 1, z, Blocks.DIRT); h.setBlock(x, 2, z, Blocks.GRASS_BLOCK); }
        }
        return forced;
    }

    private static int water(GameTestHelper h) {
        int n = 0;
        for (int x = LO; x <= HI; x++) for (int z = LO; z <= HI; z++) if (h.getBlockState(new BlockPos(x, 0, z)).is(Blocks.WATER)) n++;
        return n;
    }

    private static int cobblestone(GameTestHelper h, String name) {
        int n = WayfolkTests.count(name, Items.COBBLESTONE);
        for (int x = LO; x <= HI; x++) for (int z = LO; z <= HI; z++) for (int y = -1; y <= 10; y++) {
            BlockPos p = new BlockPos(x, y, z);
            if (h.getBlockState(p).is(Blocks.COBBLESTONE)) n++;
            if (h.getLevel().getBlockEntity(h.absolutePos(p)) instanceof Container c)
                for (int i = 0; i < c.getContainerSize(); i++) if (c.getItem(i).is(Items.COBBLESTONE)) n += c.getItem(i).getCount();
        }
        return n;
    }

    private static void cleanup(GameTestHelper h, java.util.Set<ChunkPos> forced) {
        // Later tests may reuse this arena; leave no flowing water behind.
        for (int x = LO; x <= HI; x++) for (int z = LO; z <= HI; z++)
            if (h.getBlockState(new BlockPos(x, 0, z)).is(Blocks.WATER)) h.setBlock(x, 0, z, Blocks.STONE);
        for (var chunk : forced) h.getLevel().setChunkForced(chunk.x, chunk.z, false);
    }

    /** Seeds the base and sends the request through normal chat; returns the folk name. */
    private static String start(GameTestHelper h, String message, net.minecraft.server.level.ServerPlayer visitor,
            Vec3 target, BlockPos spawn) {
        BlockPos wood = new BlockPos(7, 1, 2), stone = new BlockPos(7, 1, 4), food = new BlockPos(7, 1, 6), tools = new BlockPos(7, 1, 8), metals = new BlockPos(7, 1, 10);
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
        h.setBlock(6, 1, 2, Blocks.CRAFTING_TABLE);
        visitor.teleportTo(h.getLevel(), target.x, target.y, target.z, 0, 0);
        String policy = OrdinaryCraftSupplyTests.requestPolicy("build_storage",
            "{name='',items={{item='cobblestone',count=1}}}");
        String name = WayfolkTests.spawn(h, spawn, policy);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        bot.getInventory().add(new ItemStack(Items.TORCH, 4));
        BlockPos origin = h.absolutePos(BlockPos.ZERO);
        var server = h.getLevel().getServer();
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, "memory.set('house',{x0=" + origin.getX() + ",x1=" + (origin.getX() + 6) + ",z0=" + origin.getZ() + ",z1=" + (origin.getZ() + 6)
            + ",floorY=" + origin.getY() + ",wood='oak',door='east'}); "
            + WayfolkTests.legacyChestHint(h, "wood", wood) + WayfolkTests.legacyChestHint(h, "stone", stone) + WayfolkTests.legacyChestHint(h, "food", food)
            + WayfolkTests.legacyChestHint(h, "tools", tools) + WayfolkTests.legacyChestHint(h, "metals", metals)
            + "memory.set('storage_labeled',true); memory.set('storage_label_style','wall')"));
        h.runAfterDelay(6, () -> server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(), "tell " + name + " " + message));
        return name;
    }

    private static net.minecraft.server.level.ServerPlayer visitor(GameTestHelper h, String label) {
        var server = h.getLevel().getServer();
        var visitor = new net.minecraft.server.level.ServerPlayer(server, h.getLevel(), new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(), label));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(), visitor);
        return visitor;
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "site_observed")
    public static void nonexactCobblestoneStorageUsesObservedRaisedSite(GameTestHelper h) {
        buildAtObservedSite(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "site_observed_farther")
    public static void nonexactCobblestoneStorageUsesFartherObservedSite(GameTestHelper h) {
        buildAtObservedSite(h, true);
    }

    private static void buildAtObservedSite(GameTestHelper h, boolean farther) {
        WayfolkTests.floor(h);
        var forced = terrain(h);
        int waterBefore = water(h);
        var visitor = visitor(h, "SiteAsker");
        // Keep the farther lot's doorway on the raised site's existing north approach.
        Vec3 localTarget = farther ? new Vec3(2.5, 1, 4.5) : new Vec3(9.5, 1, 9.5);
        Vec3 target = h.absoluteVec(localTarget);
        BlockPos origin = h.absolutePos(BlockPos.ZERO);
        BlockPos spawn = farther ? new BlockPos(0, 1, 2) : new BlockPos(8, 1, 4);
        String name = start(h, "wayfarer can you make us a storage building out of cobblestone?", visitor, target, spawn);
        String id = "requested_store_1";
        int[] generation = {0};
        org.slf4j.Logger log = org.slf4j.LoggerFactory.getLogger("WayfolkSite");
        h.startSequence()
          .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests'); return r and r[1] and r[1].target~=nil")), "speaker position not captured"))
          .thenExecute(() -> { Vec3 away = h.absoluteVec(new Vec3(2.5, 1, 9.5)); visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0); })
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local b=settlement.get().buildings['" + id + "']; return b~=nil and b.state=='building'")), "observed site not reserved and started");
          })
          .thenExecute(() -> {
            String plan = WayfolkTests.lua(name, "local p=settlement.get().buildings['" + id + "'].plan; return p.x0..','..p.z0..','..p.floorY..','..tostring(p.material)");
            log.info("reserved observed site plan x0,z0,floorY,material={} origin={}", plan, origin);
            String[] p = plan.split(",");
            int x0 = Integer.parseInt(p[0]) - origin.getX(), z0 = Integer.parseInt(p[1]) - origin.getZ();
            int dx = x0 + 2 - (int) localTarget.x, dz = z0 + 2 - (int) localTarget.z;
            h.assertTrue(Integer.parseInt(p[2]) == origin.getY() + 2 && p[3].equals("cobblestone"), "site did not use the observed raised elevation and material: " + plan);
            h.assertTrue(plateau(x0 - 1, z0 - 1) && plateau(x0 + 5, z0 + 5), "site is not on the clear plateau: " + plan);
            if (farther) {
                double fromActorX = x0 + 2 - (spawn.getX() + 0.5), fromActorZ = z0 + 2 - (spawn.getZ() + 0.5);
                h.assertTrue(fromActorX * fromActorX + fromActorZ * fromActorZ > 20 * 20,
                    "fixture site is inside the former actor-distance filter");
            } else {
                h.assertTrue(dx != 0 && dz != 0 && Math.abs(dx) != Math.abs(dz), "fixture site lies on an old fixed spoke");
            }
            generation[0] = dev.monofuel.wayfolk.ReloadCoordinator.generation();
            dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
          })
          .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, Folks.get(name), generation[0]), "construction reload pending"))
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.status");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            h.assertTrue(state.equals("done"), "requested storage and its road unfinished");
          })
          .thenExecute(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests')[1]; local b=settlement.get().buildings[r.buildingId]; "
                + "return r.siteStrict==false and r.material=='cobblestone' and r.error==nil and r.buildingId=='" + id + "' and b.state=='complete' and b.plan.material=='cobblestone' and b.plan.floorY==" + (origin.getY() + 2))),
                "request lost its nonexact site, material or completed plan across reload");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "for _,r in pairs(settlement.get().roads) do if r.destination=='" + id + "' then return r.state=='complete' and r.width==2 end end; return false")),
                "construction completed without a usable connected road");
            String[] p = WayfolkTests.lua(name, "local p=settlement.get().buildings['" + id + "'].plan; return p.x0..','..p.z0..','..p.x1..','..p.z1").split(",");
            int x0 = Integer.parseInt(p[0]) - origin.getX(), z0 = Integer.parseInt(p[1]) - origin.getZ(), x1 = Integer.parseInt(p[2]) - origin.getX(), z1 = Integer.parseInt(p[3]) - origin.getZ();
            for (int x : new int[]{x0, x1}) for (int z : new int[]{z0, z1}) for (int y = 3; y <= 6; y++) h.assertBlockPresent(Blocks.COBBLESTONE, new BlockPos(x, y, z));
            h.assertBlockPresent(Blocks.CHEST, new BlockPos(x0 + 1, 3, z0 + 1));
            h.assertBlockPresent(Blocks.CHEST, new BlockPos(x1 - 1, 3, z0 + 1));
            h.assertBlockPresent(Blocks.TORCH, new BlockPos(x0 + 1, 3, z1 - 1));
            for (int x = 12; x <= 20; x++) for (int z = 15; z <= 23; z++) h.assertBlockPresent(Blocks.DIRT, new BlockPos(x, 1, z));
            for (int x = 0; x <= 10; x++) for (int z = 0; z <= 10; z++) for (int y = 1; y <= 6; y++)
                h.assertTrue(!h.getBlockState(new BlockPos(x, y, z)).is(Blocks.COBBLESTONE), "built at the protected low anchor");
            h.assertTrue(water(h) == waterBefore, "lake changed: " + waterBefore + " -> " + water(h));
            int cobble = cobblestone(h, name);
            log.info("observed site ledger: cobblestone {} of {}; water {}", cobble, COBBLE, waterBefore);
            h.assertTrue(cobble == COBBLE, "cobblestone lost or duplicated: " + cobble + " of " + COBBLE);
            h.getLevel().getServer().getPlayerList().remove(visitor);
            WayfolkTests.despawn(h, name);
            cleanup(h, forced);
          }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "site_strict")
    public static void exactHereRequestOnProtectedSiteStaysBlocked(GameTestHelper h) {
        WayfolkTests.floor(h);
        var forced = terrain(h);
        var visitor = visitor(h, "SiteHere");
        Vec3 target = h.absoluteVec(new Vec3(9.5, 1, 9.5));
        String name = start(h, "wayfarer can you make us a storage building out of cobblestone here?", visitor, target,
            new BlockPos(8, 1, 4));
        long[] blockedAt = {0};
        h.startSequence()
          .thenWaitUntil(() -> {
            String state = WayfolkTests.lua(name, "local r=memory.get('requests'); return r and r[1] and r[1].status or ''");
            h.assertTrue(!state.equals("done"), "exact protected site was silently completed");
            h.assertTrue(state.equals("blocked"), "exact request has not reported its blocker");
          })
          .thenExecute(() -> {
            String error = WayfolkTests.lua(name, "return memory.get('requests')[1].error");
            org.slf4j.LoggerFactory.getLogger("WayfolkSite").info("exact site blocker: {}", error);
            h.assertTrue(error.contains("protected home"), "exact site blocker changed: " + error);
            blockedAt[0] = h.getTick();
          })
          .thenWaitUntil(() -> h.assertTrue(h.getTick() >= blockedAt[0] + 300, "observing blocked request"))
          .thenExecute(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests')[1]; return r.siteStrict==true and r.material=='cobblestone' and settlement.get().buildings[r.buildingId]==nil")),
                "exact request relocated or lost its constraints");
            for (int x = 12; x <= 20; x++) for (int z = 15; z <= 23; z++) h.assertBlockPresent(Blocks.AIR, new BlockPos(x, 3, z));
            h.assertTrue(WayfolkTests.stored(h, new BlockPos(7, 1, 4), Items.COBBLESTONE) == COBBLE, "exact blocked request moved cobblestone");
            h.getLevel().getServer().getPlayerList().remove(visitor);
            WayfolkTests.despawn(h, name);
            cleanup(h, forced);
          }).thenSucceed();
    }
}
