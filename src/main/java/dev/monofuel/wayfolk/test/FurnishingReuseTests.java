package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Requested-building furnishing that reuses stored plain fixtures, selectable in its own namespace. */
@GameTestHolder("wayfolk_furnish_reuse")
@PrefixGameTestTemplate(false)
public final class FurnishingReuseTests {
    private static final org.slf4j.Logger LOG = org.slf4j.LoggerFactory.getLogger("WayfolkFurnishReuse");
    private static final String KEEPSAKE = "Keepsake chest";

    /**
     * A normal requested cobblestone shed needs two chests. Stone & Building
     * holds three plain chests behind two custom-named ones, and a pending
     * ordinary craft order still reserves two chests. Furnishing must place one
     * stored plain chest, craft only the single missing chest, leave the custom
     * and reserved chests in storage, and keep that ledger across a Lua reload.
     */
    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "furnishing_stock_reuse")
    public static void requestedShedPlacesStoredPlainChestsAndCraftsOnlyDeficit(GameTestHelper h) {
        WayfolkTests.floor(h);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        for (int z = 3; z <= 8; z++) for (int x = 8; x <= 9; x++) h.setBlock(x, 0, z, Blocks.OAK_SLAB);
        for (int x = 9; x <= 11; x++) for (int z = 7; z <= 8; z++) h.setBlock(x, 0, z, Blocks.OAK_SLAB);
        BlockPos wood = new BlockPos(7, 1, 2), stone = new BlockPos(7, 1, 4), food = new BlockPos(7, 1, 6),
            tools = new BlockPos(7, 1, 8), metals = new BlockPos(7, 1, 10), table = new BlockPos(6, 1, 2);
        BlockPos[] storageChests = {wood, stone, food, tools, metals};
        for (BlockPos p : storageChests) h.setBlock(p, Blocks.CHEST);
        h.setBlock(table, Blocks.CRAFTING_TABLE);
        Container woodChest = (Container) h.getBlockEntity(wood), stoneChest = (Container) h.getBlockEntity(stone);
        woodChest.setItem(0, new ItemStack(Items.OAK_LOG, 16));
        woodChest.setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
        woodChest.setItem(2, new ItemStack(Items.OAK_DOOR, 3));
        woodChest.setItem(3, new ItemStack(Items.OAK_SIGN, 2));
        ItemStack keepsake = new ItemStack(Items.CHEST, 2);
        keepsake.setHoverName(Component.literal(KEEPSAKE));
        stoneChest.setItem(0, keepsake);
        stoneChest.setItem(1, new ItemStack(Items.TORCH, 32));
        stoneChest.setItem(2, new ItemStack(Items.DIRT, 32));
        for (int slot = 3; slot < 6; slot++) stoneChest.setItem(slot, new ItemStack(Items.COBBLESTONE, 64));
        stoneChest.setItem(6, new ItemStack(Items.COBBLESTONE, 32));
        stoneChest.setItem(7, new ItemStack(Items.CHEST, 3));
        ((Container) h.getBlockEntity(food)).setItem(0, new ItemStack(Items.WHEAT_SEEDS, 32));
        ((Container) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.COAL, 16));
        var keepsakeTag = stoneChest.getItem(0).getTag().copy();

        var server = h.getLevel().getServer();
        var visitor = new net.minecraft.server.level.ServerPlayer(server, h.getLevel(),
            new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(), "ReuseVisitor"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(), visitor);
        Vec3 target = h.absoluteVec(new Vec3(11.5, 1, 11.5));
        visitor.teleportTo(h.getLevel(), target.x, target.y, target.z, 0, 0);
        String policy = WayfolkTests.normalPolicy("wait") + "\ndecide=function(key,instructions,options) "
            + "if key:match('^chat_route:') then on_decision(key,'task') "
            + "elseif key:match('^intent:') then on_decision(key,'build_storage',{name='',items={}}) "
            + "elseif key:match('^road_surface:') then on_decision(key,'boardwalk') "
            + "elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end; return true end\n";
        String name = WayfolkTests.spawn(h, new BlockPos(8, 1, 4), policy);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        bot.getInventory().add(new ItemStack(Items.TORCH, 4));
        BlockPos origin = h.absolutePos(BlockPos.ZERO);
        String id = "requested_store_1";

        // Physical trips: arrivals within reach after being clearly away.
        BlockPos[] watched = {h.absolutePos(stone), h.absolutePos(wood), h.absolutePos(table)};
        int[] visits = new int[watched.length];
        boolean[] near = new boolean[watched.length];
        boolean[] measuring = {false};
        h.onEachTick(() -> {
            var folk = Folks.get(name);
            if (!measuring[0] || folk == null) return;
            for (int i = 0; i < watched.length; i++) {
                double d = folk.position().distanceTo(Vec3.atCenterOf(watched[i]));
                if (!near[i] && d <= 3.0) { near[i] = true; visits[i]++; }
                else if (near[i] && d > 5.0) near[i] = false;
            }
        });
        int[] generation = {0};
        int[] carriedAtReload = {-1};

        h.startSequence().thenExecuteAfter(3, () -> WayfolkTests.lua(name,
                "memory.set('house',{x0=" + origin.getX() + ",x1=" + (origin.getX() + 6) + ",z0=" + origin.getZ() + ",z1=" + (origin.getZ() + 6)
                + ",floorY=" + origin.getY() + ",wood='oak',door='east'}); "
                + WayfolkTests.chestRegistration(h, "wood", wood) + WayfolkTests.chestRegistration(h, "stone", stone)
                + WayfolkTests.chestRegistration(h, "food", food) + WayfolkTests.chestRegistration(h, "tools", tools)
                + WayfolkTests.chestRegistration(h, "metals", metals)
                + "memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); "
                // An ordinary pending craft order for two chests, held blocked so it neither runs nor expires here.
                + "memory.set('requests',{{id=901,kind='craft',status='blocked',retryAt=900000000,message='craft two chests',"
                + "outputs={{item='chest',count=2,delivered=0}}}}); "
                + "memory.set('job','homestead'); jobs.start('homestead')"))
            .thenExecuteAfter(3, () -> {
                measuring[0] = true;
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),
                    "tell " + name + " Please build a storage building out of cobblestone here");
            })
            .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name,
                "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='storage_building' and r.target then return true end end; return false")),
                "speaker position not captured"))
            .thenExecute(() -> { Vec3 away = h.absoluteVec(new Vec3(3.5, 1, 13.5)); visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0); })
            // Reload while the furnishing batch is carried but not yet placed.
            .thenWaitUntil(() -> h.assertTrue(WayfolkTests.count(name, Items.CHEST) >= 1, "furnishing chest batch not yet carried"))
            .thenExecute(() -> {
                carriedAtReload[0] = WayfolkTests.count(name, Items.CHEST);
                generation[0] = dev.monofuel.wayfolk.ReloadCoordinator.generation();
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, Folks.get(name), generation[0]), "furnishing reload pending"))
            .thenWaitUntil(() -> {
                String state = WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='storage_building' then return r.status end end");
                if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='storage_building' then return r.error end end"));
                h.assertTrue(state.equals("done"), "requested shed and its road unfinished");
            })
            .thenExecute(() -> {
                measuring[0] = false;
                var folk = Folks.get(name);
                h.assertTrue("true".equals(WayfolkTests.lua(name,
                    "for _,r in pairs(settlement.get().roads) do if r.destination=='" + id + "' then return r.state=='complete' and r.width==2 end end; return false")),
                    "shed completed without its two-lane road");
                h.assertTrue("true".equals(WayfolkTests.lua(name,
                    "local b=settlement.get().buildings['" + id + "']; return b.state=='complete' and b.plan.material=='cobblestone'")),
                    "shed was not finished as cobblestone");
                for (int x : new int[]{9, 13}) for (int z : new int[]{9, 13}) for (int y = 1; y < 4; y++)
                    h.assertBlockPresent(Blocks.COBBLESTONE, new BlockPos(x, y, z));

                // Placed furniture chests: exactly the planned cells, all plain.
                String cells = WayfolkTests.lua(name, "local out={}; for _,c in ipairs(settlement.get().buildings['" + id
                    + "'].furniture) do if c.item=='chest' then out[#out+1]=c.x..','..c.y..','..c.z end end; return table.concat(out,';')");
                int placed = 0;
                for (String key : cells.split(";")) {
                    String[] p = key.split(",");
                    BlockPos at = new BlockPos(Integer.parseInt(p[0]), Integer.parseInt(p[1]), Integer.parseInt(p[2]));
                    h.assertTrue(h.getLevel().getBlockState(at).is(Blocks.CHEST), "planned furniture chest missing at " + key);
                    var entity = (ChestBlockEntity) h.getLevel().getBlockEntity(at);
                    h.assertTrue(!entity.hasCustomName(), "a custom-named chest item was placed as furniture at " + key);
                    placed++;
                }
                h.assertTrue(placed == 2, "shed planned " + placed + " chests instead of two");

                int storedPlain = 0, storedCustom = 0, carriedPlain = 0, carriedCustom = 0;
                for (BlockPos p : storageChests) {
                    Container c = (Container) h.getBlockEntity(p);
                    for (int i = 0; i < c.getContainerSize(); i++) {
                        ItemStack s = c.getItem(i);
                        if (!s.is(Items.CHEST)) continue;
                        if (s.hasTag()) storedCustom += s.getCount(); else storedPlain += s.getCount();
                    }
                }
                for (ItemStack s : folk.getInventory().items) if (s.is(Items.CHEST)) {
                    if (s.hasTag()) carriedCustom += s.getCount(); else carriedPlain += s.getCount();
                }
                int crafted = placed + storedPlain + carriedPlain - 3;
                int rawLeft = 4 * (WayfolkTests.stored(h, wood, Items.OAK_LOG) + WayfolkTests.count(name, Items.OAK_LOG))
                    + WayfolkTests.stored(h, wood, Items.OAK_PLANKS) + WayfolkTests.count(name, Items.OAK_PLANKS);
                int slabUnits = 0, fences = 0;
                for (int x = -3; x < 19; x++) for (int z = -3; z < 19; z++) for (int y = 0; y <= 3; y++) {
                    var state = h.getBlockState(new BlockPos(x, y, z));
                    if (state.is(Blocks.OAK_SLAB)) slabUnits += state.getValue(net.minecraft.world.level.block.SlabBlock.TYPE)
                        == net.minecraft.world.level.block.state.properties.SlabType.DOUBLE ? 2 : 1;
                    if (state.is(Blocks.OAK_FENCE)) fences++;
                }
                int heldSlabs = WayfolkTests.count(name, Items.OAK_SLAB) + WayfolkTests.stored(h, wood, Items.OAK_SLAB);
                int sticks = WayfolkTests.count(name, Items.STICK) + WayfolkTests.stored(h, wood, Items.STICK);
                int heldFences = WayfolkTests.count(name, Items.OAK_FENCE) + WayfolkTests.stored(h, wood, Items.OAK_FENCE);
                int signs = WayfolkTests.count(name, Items.OAK_SIGN) + WayfolkTests.stored(h, wood, Items.OAK_SIGN);
                int doors = WayfolkTests.count(name, Items.OAK_DOOR) + WayfolkTests.stored(h, wood, Items.OAK_DOOR);
                String workstation = WayfolkTests.lua(name, "return tostring((memory.get('crafting_metrics') or {}).workstationVisits or 0)");
                String ledger = "chests placed=" + placed + " storedPlain=" + storedPlain + " carriedPlain=" + carriedPlain
                    + " crafted=" + crafted + " custom stored/carried=" + storedCustom + "/" + carriedCustom
                    + "; carriedAtReload=" + carriedAtReload[0]
                    + "; trips stone=" + visits[0] + " wood=" + visits[1] + " table=" + visits[2] + " workstationVisits=" + workstation
                    + "; raw plank-equivalents left=" + rawLeft + "/128 used=" + (128 - rawLeft)
                    + " slabUnits(world, initial 18)=" + slabUnits + " heldSlabs=" + heldSlabs + " fences(world/held)=" + fences + "/" + heldFences
                    + " sticks=" + sticks + " signs=" + signs + " doors=" + doors;
                LOG.info("furnishing reuse ledger: {}", ledger);

                h.assertTrue(storedCustom == 2 && carriedCustom == 0, "custom-named chests moved: " + ledger);
                h.assertTrue(stoneChest.getItem(0).is(Items.CHEST) && keepsakeTag.equals(stoneChest.getItem(0).getTag())
                    && stoneChest.getItem(0).getCount() == 2, "custom chest stack or its NBT changed: " + ledger);
                h.assertTrue(crafted == 1, "furnishing crafted " + crafted + " chests instead of only the one-chest deficit: " + ledger);
                h.assertTrue(storedPlain == 2 && carriedPlain == 0, "reserved plain chests left storage or extras were carried: " + ledger);
                h.assertTrue("2".equals(WayfolkTests.lua(name, "return tostring(storage.requestedOutstanding('chest'))"))
                    && "true".equals(WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests')) do if r.id==901 then return r.status=='blocked' and r.outputs[1].delivered==0 end end; return false")),
                    "the ordinary craft order's reservation or receipts changed: " + ledger);
                for (Item tool : new Item[]{Items.STONE_AXE, Items.STONE_PICKAXE, Items.STONE_SHOVEL, Items.WOODEN_HOE})
                    h.assertTrue(WayfolkTests.count(name, tool) == 1, "working tool " + tool + " left the bot: " + ledger);
                h.assertTrue(signs == 0 && doors == 2, "existing signs/doors were not reused as finished stock: " + ledger);
                h.assertTrue(Integer.parseInt(workstation) <= 1, "furnishing repeatedly visited the workstation: " + ledger);
                server.getPlayerList().remove(visitor);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }
}
