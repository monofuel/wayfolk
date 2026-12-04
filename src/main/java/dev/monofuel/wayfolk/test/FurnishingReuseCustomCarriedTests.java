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
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Requested-building furnishing beside carried custom chests and a live ordinary chest order. */
@GameTestHolder("wayfolk_furnish_reuse")
@PrefixGameTestTemplate(false)
public final class FurnishingReuseCustomCarriedTests {
    private static final org.slf4j.Logger LOG = org.slf4j.LoggerFactory.getLogger("WayfolkFurnishReuse");

    private static int plainCarried(String name) {
        int n = 0;
        for (ItemStack s : Folks.get(name).getInventory().items) if (s.is(Items.CHEST) && !s.hasTag()) n += s.getCount();
        return n;
    }

    /**
     * The bot carries a custom-named chest in hotbar slot 0 when a normal
     * requested cobblestone shed needs two chests. Stone & Building holds two
     * custom-named chests ahead of three plain ones. While the shed is being
     * built, the player asks for two chests through normal chat, so that
     * accepted order reserves two stored chests. Furnishing must take one
     * plain stored chest, craft only the one-chest deficit, place only plain
     * chests and keep the ledger across a Lua reload. The order then makes two
     * new chests and delivers them; no stock is counted as its production.
     */
    @GameTest(template = "empty16", timeoutTicks = 14000, batch = "furnishing_custom_carried")
    public static void requestedShedKeepsCarriedCustomChestBesideBusyChestOrder(GameTestHelper h) {
        WayfolkTests.floor(h);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        for (int z = 3; z <= 8; z++) for (int x = 8; x <= 9; x++) h.setBlock(x, 0, z, Blocks.OAK_SLAB);
        for (int x = 9; x <= 11; x++) for (int z = 7; z <= 8; z++) h.setBlock(x, 0, z, Blocks.OAK_SLAB);
        BlockPos wood = new BlockPos(7, 1, 2), stone = new BlockPos(7, 1, 4), food = new BlockPos(7, 1, 6),
            tools = new BlockPos(7, 1, 8), metals = new BlockPos(7, 1, 10), table = new BlockPos(6, 1, 2);
        BlockPos[] storageChests = {wood, stone, food, tools, metals};
        for (BlockPos p : storageChests) h.setBlock(p, Blocks.CHEST);
        FurnishingReceiptBoundaryTests.labelDelivery(h, stone);
        h.setBlock(table, Blocks.CRAFTING_TABLE);
        Container woodChest = (Container) h.getBlockEntity(wood), stoneChest = (Container) h.getBlockEntity(stone);
        woodChest.setItem(0, new ItemStack(Items.OAK_LOG, 16));
        woodChest.setItem(1, new ItemStack(Items.OAK_PLANKS, 64));
        woodChest.setItem(2, new ItemStack(Items.OAK_DOOR, 3));
        woodChest.setItem(3, new ItemStack(Items.OAK_SIGN, 2));
        ItemStack keepsake = new ItemStack(Items.CHEST, 2);
        keepsake.setHoverName(Component.literal("Keepsake chest"));
        stoneChest.setItem(0, keepsake);
        stoneChest.setItem(1, new ItemStack(Items.TORCH, 32));
        stoneChest.setItem(2, new ItemStack(Items.DIRT, 32));
        for (int slot = 3; slot < 6; slot++) stoneChest.setItem(slot, new ItemStack(Items.COBBLESTONE, 64));
        stoneChest.setItem(6, new ItemStack(Items.COBBLESTONE, 32));
        stoneChest.setItem(7, new ItemStack(Items.CHEST, 3));
        ((Container) h.getBlockEntity(food)).setItem(0, new ItemStack(Items.WHEAT_SEEDS, 32));
        ((Container) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.COAL, 16));
        var storedTag = stoneChest.getItem(0).getTag().copy();

        var server = h.getLevel().getServer();
        var visitor = new net.minecraft.server.level.ServerPlayer(server, h.getLevel(),
            new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(), "CarryVisitor"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(), visitor);
        Vec3 target = h.absoluteVec(new Vec3(11.5, 1, 11.5));
        visitor.teleportTo(h.getLevel(), target.x, target.y, target.z, 0, 0);
        String policy = WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              local craft=memory.get('test_intent')=='craft'
              local action=craft and 'craft_items' or 'build_storage'
              assert(actions[action])
              pending={key=key,action=action,details=craft and
                {name='Receipt Order',items={{item='chest',count=2}}} or {items={{item='cobblestone',count=1}}}}
              return true
            end
            function update()
              if pending then
                local turn=pending;pending=nil
                on_agent_action(turn.key,turn.action,turn.details)
                on_agent_reply(turn.key,{text=''})
              end
              return normalUpdate()
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(8, 1, 4), policy);
        var bot = Folks.get(name);
        ItemStack carried = new ItemStack(Items.CHEST, 1);
        carried.setHoverName(Component.literal("Travel chest"));
        bot.getInventory().setItem(0, carried);
        var carriedTag = carried.getTag().copy();
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        bot.getInventory().add(new ItemStack(Items.TORCH, 4));
        BlockPos origin = h.absolutePos(BlockPos.ZERO);
        String id = "requested_store_1";
        int[] generation = {0};
        int[] carriedAtReload = {-1};
        String[] customSlotAtFurnish = {"?"};
        String crafted = "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='craft' then return ";

        h.startSequence().thenExecuteAfter(3, () -> WayfolkTests.lua(name,
                "memory.set('house',{x0=" + origin.getX() + ",x1=" + (origin.getX() + 6) + ",z0=" + origin.getZ() + ",z1=" + (origin.getZ() + 6)
                + ",floorY=" + origin.getY() + ",wood='oak',door='east'}); "
                + WayfolkTests.chestRegistration(h, "wood", wood) + WayfolkTests.chestRegistration(h, "stone", stone)
                + WayfolkTests.chestRegistration(h, "food", food) + WayfolkTests.chestRegistration(h, "tools", tools)
                + WayfolkTests.chestRegistration(h, "metals", metals)
                + "memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); "
                + "memory.set('job','homestead'); jobs.start('homestead')"))
            .thenExecuteAfter(3, () -> server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),
                "tell " + name + " Please build a storage building out of cobblestone here"))
            .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name,
                "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='storage_building' and r.target and r.status=='working' then return true end end; return false")),
                "requested shed not started"))
            .thenExecute(() -> {
                Vec3 away = h.absoluteVec(new Vec3(3.5, 1, 13.5));
                visitor.teleportTo(h.getLevel(), away.x, away.y, away.z, 0, 0);
                WayfolkTests.lua(name, "memory.set('test_intent','craft')");
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),
                    "tell " + name + " please craft two chests and deliver them to Receipt Order");
            })
            // The ordinary order is accepted while the shed is still unfinished.
            .thenWaitUntil(() -> h.assertTrue("true".equals(WayfolkTests.lua(name, crafted
                + "r.status=='queued' and r.outputs[1].item=='chest' and r.outputs[1].count==2 and r.outputs[1].craftTarget==nil end end; return false")),
                "busy chest order not queued"))
            .thenExecute(() -> h.assertTrue("true".equals(WayfolkTests.lua(name,
                "for _,r in ipairs(memory.get('requests')) do if r.kind=='storage_building' then return r.status=='working' end end")),
                "chest order arrived after the shed stopped working"))
            // Reload while the furnishing batch is carried but not yet placed.
            .thenWaitUntil(() -> h.assertTrue(plainCarried(name) >= 1, "plain furnishing chest not yet carried"))
            .thenExecute(() -> {
                carriedAtReload[0] = plainCarried(name);
                customSlotAtFurnish[0] = String.valueOf(Folks.get(name).getInventory().getItem(0).getHoverName().getString());
                generation[0] = dev.monofuel.wayfolk.ReloadCoordinator.generation();
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue(WayfolkTests.reloaded(h, Folks.get(name), generation[0]), "furnishing reload pending"))
            .thenWaitUntil(() -> {
                String state = WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='storage_building' then return r.status end end");
                if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='storage_building' then return r.error end end"));
                h.assertTrue(state.equals("done"), "requested shed and its road unfinished");
                String order = WayfolkTests.lua(name, crafted + "r.status end end");
                if (order.equals("blocked")) h.fail("chest order blocked: " + WayfolkTests.lua(name, crafted + "tostring(r.error) end end"));
                h.assertTrue(order.equals("done"), "busy chest order unfinished");
            })
            .thenExecute(() -> {
                var folk = Folks.get(name);
                h.assertTrue("true".equals(WayfolkTests.lua(name,
                    "for _,r in pairs(settlement.get().roads) do if r.destination=='" + id + "' then return r.state=='complete' and r.width==2 end end; return false")),
                    "shed completed without its two-lane road");
                h.assertTrue("true".equals(WayfolkTests.lua(name,
                    "local b=settlement.get().buildings['" + id + "']; return b.state=='complete' and b.plan.material=='cobblestone'")),
                    "shed was not finished as cobblestone");

                // Each planned furniture chest: a plain chest with its category label sign.
                String cells = WayfolkTests.lua(name, "local out,signs={},memory.get('storage_signs') or {}; for _,c in ipairs(settlement.get().buildings['" + id
                    + "'].furniture) do if c.item=='chest' then local p=signs[c.x..','..c.y..','..c.z] or {x=0,y=-999,z=0}; "
                    + "out[#out+1]=table.concat({c.x,c.y,c.z,p.x,p.y,p.z,c.category},',') end end; return table.concat(out,';')");
                int placed = 0;
                for (String key : cells.split(";")) {
                    String[] p = key.split(",");
                    BlockPos at = new BlockPos(Integer.parseInt(p[0]), Integer.parseInt(p[1]), Integer.parseInt(p[2]));
                    h.assertTrue(h.getLevel().getBlockState(at).is(Blocks.CHEST), "planned furniture chest missing at " + key);
                    h.assertTrue(!((ChestBlockEntity) h.getLevel().getBlockEntity(at)).hasCustomName(),
                        "a custom-named chest item was placed as furniture at " + key);
                    BlockPos signAt = new BlockPos(Integer.parseInt(p[3]), Integer.parseInt(p[4]), Integer.parseInt(p[5]));
                    String expected = p[6].equals("stone") ? "Stone &" : "Wood";
                    h.assertTrue(h.getLevel().getBlockEntity(signAt) instanceof SignBlockEntity sign
                        && sign.getFrontText().getMessage(0, false).getString().equals(expected), "furniture chest " + key + " lacks its label");
                    placed++;
                }
                h.assertTrue(placed == 2, "shed planned " + placed + " chests instead of two");

                int storedPlain = 0, storedCustom = 0, carriedPlain = 0, carriedCustom = 0, customSlot = -1;
                for (BlockPos p : storageChests) {
                    Container c = (Container) h.getBlockEntity(p);
                    for (int i = 0; i < c.getContainerSize(); i++) {
                        ItemStack s = c.getItem(i);
                        if (!s.is(Items.CHEST)) continue;
                        if (s.hasTag()) storedCustom += s.getCount(); else storedPlain += s.getCount();
                    }
                }
                var items = folk.getInventory().items;
                for (int i = 0; i < items.size(); i++) {
                    ItemStack s = items.get(i);
                    if (!s.is(Items.CHEST)) continue;
                    if (s.hasTag()) {
                        carriedCustom += s.getCount();
                        if (carriedTag.equals(s.getTag())) customSlot = i;
                    } else carriedPlain += s.getCount();
                }
                // Three plain chests existed; the order delivered two new ones.
                int craftedTotal = placed + storedPlain + carriedPlain - 3;
                int rawLeft = 4 * (WayfolkTests.stored(h, wood, Items.OAK_LOG) + WayfolkTests.count(name, Items.OAK_LOG))
                    + WayfolkTests.stored(h, wood, Items.OAK_PLANKS) + WayfolkTests.count(name, Items.OAK_PLANKS);
                String delivered = WayfolkTests.lua(name, crafted + "tostring(r.outputs[1].delivered) end end");
                String workstation = WayfolkTests.lua(name, "return tostring((memory.get('crafting_metrics') or {}).workstationVisits or 0)");
                String ledger = "chests placed=" + placed + " storedPlain=" + storedPlain + " carriedPlain=" + carriedPlain
                    + " craftedTotal=" + craftedTotal + " orderDelivered=" + delivered
                    + " custom stored/carried=" + storedCustom + "/" + carriedCustom + " carriedCustomSlot=" + customSlot
                    + " slot0AtReload=" + customSlotAtFurnish[0] + " plainCarriedAtReload=" + carriedAtReload[0]
                    + "; raw plank-equivalents left=" + rawLeft + "/128 used=" + (128 - rawLeft)
                    + " signs=" + (WayfolkTests.count(name, Items.OAK_SIGN) + WayfolkTests.stored(h, wood, Items.OAK_SIGN))
                    + " doors=" + (WayfolkTests.count(name, Items.OAK_DOOR) + WayfolkTests.stored(h, wood, Items.OAK_DOOR))
                    + " workstationVisits=" + workstation;
                LOG.info("furnishing custom-carried ledger: {}", ledger);

                h.assertTrue("Travel chest".equals(customSlotAtFurnish[0]), "the custom chest was not first in the hotbar during furnishing: " + ledger);
                h.assertTrue(carriedCustom == 1 && customSlot >= 0, "the carried custom chest or its NBT changed: " + ledger);
                h.assertTrue(storedCustom == 2 && stoneChest.getItem(0).is(Items.CHEST) && stoneChest.getItem(0).getCount() == 2
                    && storedTag.equals(stoneChest.getItem(0).getTag()), "stored custom chests moved or changed: " + ledger);
                h.assertTrue("2".equals(delivered) && craftedTotal == 3,
                    "expected one furnishing deficit chest plus two new ordered chests: " + ledger);
                h.assertTrue(storedPlain == 4 && carriedPlain == 0,
                    "the order's reserved stock or its two new chests are not in storage: " + ledger);
                for (Item tool : new Item[]{Items.STONE_AXE, Items.STONE_PICKAXE, Items.STONE_SHOVEL, Items.WOODEN_HOE})
                    h.assertTrue(WayfolkTests.count(name, tool) == 1, "working tool " + tool + " left the bot: " + ledger);
                server.getPlayerList().remove(visitor);
                WayfolkTests.despawn(h, name);
            }).thenSucceed();
    }
}
