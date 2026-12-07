package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_supply_route")
@PrefixGameTestTemplate(false)
public class SupplyRouteTests {
    @GameTest(template = "empty64x16", timeoutTicks = 2400, batch = "distant_deposit_capacity")
    public static void skipsKnownFullLoadedChestBeyondTheOldReadDistance(GameTestHelper h) {
        for (int x = 0; x < 64; x++) {
            for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        }
        var first = new BlockPos(33, 1, 8);
        var spare = new BlockPos(45, 1, 8);
        h.setBlock(first, Blocks.CHEST);
        h.setBlock(spare, Blocks.CHEST);
        NewOwnerWoodTests.label(h, first, "Food");
        NewOwnerWoodTests.label(h, spare, "Food");
        var filled = (ChestBlockEntity) h.getBlockEntity(first);
        for (int slot = 0; slot < filled.getContainerSize(); slot++) {
            filled.setItem(slot, new ItemStack(Items.WHEAT, 64));
        }
        var custom = new ItemStack(Items.WHEAT, 60);
        custom.setHoverName(Component.literal("Keep the named wheat"));
        filled.setItem(0, custom.copy());
        var before = filled.saveWithoutMetadata().getList("Items", 10).copy();
        var fullAt = h.absolutePos(first);
        var spareAt = h.absolutePos(spare);
        String bot = WayfolkTests.spawn(h, new BlockPos(5, 1, 8), """
            jobs.register('distant_capacity',function()
              local first={x=%d,y=%d,z=%d}
              local spare={x=%d,y=%d,z=%d}
              local start=eyeDistance(first.x+.5,first.y+.5,first.z+.5)
              local seen=inspectBlock(first.x,first.y,first.z)
              assert(start>24 and seen and nativeOrdinaryChestRoom(seen,'wheat')==false,
                'the loaded full chest was not observed beyond 24 blocks')
              local approach,visits=approachContainer,{}
              approachContainer=function(x,y,z)
                visits[#visits+1]=x==first.x and 'full' or x==spare.x and 'spare' or 'other'
                return approach(x,y,z)
              end
              local ok,why=storage.put('food','^wheat$',8)
              approachContainer=approach
              memory.set('fixture_deposit', {ok=ok,reason=why,visits=table.concat(visits,',')})
              return ok
            end)
            function update()
              if not started then started=true;jobs.start('distant_capacity') end
              tasks.step()
            end
            """.formatted(fullAt.getX(), fullAt.getY(), fullAt.getZ(), spareAt.getX(), spareAt.getY(), spareAt.getZ()));
        var held = Folks.get(bot).getInventory();
        held.setItem(0, new ItemStack(Items.WHEAT, 8));
        var namedCarried = new ItemStack(Items.WHEAT, 2);
        namedCarried.setHoverName(Component.literal("Keep this carried batch"));
        held.setItem(1, namedCarried.copy());
        h.succeedWhen(() -> {
            String result = WayfolkTests.lua(bot, "local r=memory.get('fixture_deposit');return r and (r.ok and 'ok' or r.reason)..'/'..r.visits");
            h.assertTrue(result.equals("ok/spare"), "ordinary deposit used an unnecessary full-chest approach: " + result);
            h.assertTrue(WayfolkTests.stored(h, spare, Items.WHEAT) == 8 && held.getItem(0).isEmpty()
                && ItemStack.matches(held.getItem(1), namedCarried) && filled.saveWithoutMetadata().getList("Items", 10).equals(before),
                "deposit changed exact quantity, occupied chest contents or named custody");
            WayfolkTests.despawn(h, bot);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void privateCraftReadsLoadedSuppliesBeforeItsActualWithdrawalWalk(GameTestHelper h) {
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL, true);
        for (int x = 0; x < 64; x++) {
            for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        }
        var wood = new BlockPos(46, 1, 8);
        var woodPeer = wood.east();
        var farStone = new BlockPos(49, 1, 10);
        var removed = new BlockPos(49, 1, 12);
        var nearStone = new BlockPos(8, 1, 5);
        var food = new BlockPos(8, 1, 7);
        var metals = new BlockPos(8, 1, 9);
        var tools = new BlockPos(8, 1, 11);
        var farTools = new BlockPos(49, 1, 6);
        var table = new BlockPos(7, 1, 8);
        for (var chest : new BlockPos[]{wood, farStone, nearStone, food, metals, tools, farTools}) {
            h.setBlock(chest, Blocks.CHEST);
        }
        NewOwnerWoodTests.label(h,tools,"Tools");
        h.setBlock(table, Blocks.CRAFTING_TABLE);
        var woodState = h.getBlockState(wood).setValue(ChestBlock.FACING, net.minecraft.core.Direction.NORTH);
        h.setBlock(wood, woodState.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(woodPeer, woodState.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        var woodStock = (ChestBlockEntity) h.getBlockEntity(wood);
        woodStock.setItem(0, new ItemStack(Items.STICK, 1));
        var peerStock = (ChestBlockEntity) h.getBlockEntity(woodPeer);
        peerStock.setItem(0, new ItemStack(Items.STICK, 1));
        ((ChestBlockEntity) h.getBlockEntity(farStone)).setItem(0, new ItemStack(Items.COBBLESTONE, 16));
        var metalStock = (ChestBlockEntity) h.getBlockEntity(metals);
        var named = new ItemStack(Items.IRON_INGOT, 2);
        named.setHoverName(Component.literal("Keep these named ingots"));
        metalStock.setItem(0, named.copy());
        metalStock.setItem(1, new ItemStack(Items.IRON_INGOT, 3));
        metalStock.setItem(2, new ItemStack(Items.RAW_GOLD, 4));

        var owner = NewOwnerWoodTests.player(h, "SupplyRouteOwner", new BlockPos(4, 1, 14));
        String actor = owner.getUUID().toString();
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 8),
            OrdinaryCraftSupplyTests.requestPolicy("craft_items","{items={{item='iron_pickaxe',count=1}}}") + """
            survival.poll=function() end
            local census,approach=storage.loadedIngredients,approachContainer
            local surveying=false
            function approachContainer(...)
              if surveying then memory.set('fixture_walks',(memory.get('fixture_walks') or 0)+1) end
              return approach(...)
            end
            function storage.loadedIngredients(...)
              surveying=not memory.get('fixture_surveyed')
              local x,y,z=me.x,me.y,me.z
              local stock,why=census(...)
              if surveying then memory.set('fixture_surveyed',{sticks=stock.stick.count,stickSources=stock.stick.chests,
                iron=stock.iron_ingot.count,stood=me.onGround and math.abs(me.y-y)<.2 and distanceTo(x,z)<.3}) end
              surveying=false
              return stock,why
            end
            """);
        var bot = Folks.get(name);
        var departure = bot.position();
        double[] furthest = {0};
        h.onEachTick(() -> furthest[0] = Math.max(furthest[0], bot.position().distanceTo(departure)));
        h.runAfterDelay(3, () -> {
            var server = h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            var station = h.absolutePos(table);
            String setup = "memory.set('crafting_table',{x=%d,y=%d,z=%d});".formatted(station.getX(), station.getY(), station.getZ())
                + """
                local due=tick+20000
                memory.set('request_sequence',700)
                memory.set('requests',{{id=700,kind='craft',status='blocked',blockedAt=tick,retryAt=due,
                  retryClock=wallClock()+1000,retryClockTick=due,actor='%s',recipient='%s',
                  outputs={{item='raw_gold',count=4,delivered=0}}}})
                memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)
                """.formatted(actor, actor);
            h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "fixture storage setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Please make one iron pickaxe and put it into shared storage.", actor);
        });
        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if (state.equals("blocked")) h.fail("private craft blocked: " + WayfolkTests.lua(name, "memory.get('requests')[2].error"));
            h.assertTrue(state.equals("done"), "private pickaxe delivery has not completed");
            h.assertTrue(WayfolkTests.stored(h, tools, Items.IRON_PICKAXE) == 1 && WayfolkTests.count(name, Items.IRON_PICKAXE) == 0,
                "the one requested ordinary pickaxe was not stored");
            h.assertTrue(bot.onGround() && furthest[0] > 25, "no actual walk to the distant storage area");
            h.assertTrue(ItemStack.isSameItemSameTags(metalStock.getItem(0), named) && metalStock.getItem(0).getCount() == 2,
                "named ingots changed");
            h.assertTrue(metalStock.getItem(1).isEmpty() && metalStock.getItem(2).getCount() == 4 && woodStock.getItem(0).isEmpty() && peerStock.getItem(0).isEmpty(),
                "the actual recipe inputs or the other receipt's stock changed");
            var left = h.absolutePos(wood);
            var right = h.absolutePos(woodPeer);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local scan=memory.get('fixture_surveyed')
                local anchors={}
                for _,source in ipairs(scan.stickSources) do
                  anchors[source.x..','..source.y..','..source.z]=source.count
                end
                return scan.sticks==2 and #scan.stickSources==2
                  and anchors['%d,%d,%d']==1 and anchors['%d,%d,%d']==1
                """.formatted(left.getX(),left.getY(),left.getZ(),right.getX(),right.getY(),right.getZ()))),
                "the two real half inventories should contribute exactly one stick each");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local scan=memory.get('fixture_surveyed');local rs=memory.get('requests')
                return scan.sticks==2 and scan.iron==3 and scan.stood
                  and rs[1].id==700 and rs[1].retryClock==memory.get('fixture_other_clock')
                  and rs[1].outputs[1].delivered==0 and rs[2].id==701 and rs[2].recipient=='%s'
                  and memory.get('__transfer')==nil
                """.formatted(actor))), "supply knowledge, recipient or recovery receipt changed");
            String walks = WayfolkTests.lua(name, "memory.get('fixture_walks')");
            h.assertTrue("nil".equals(walks), "the loaded inventory read attempted a physical approach");
            h.assertBlockPresent(Blocks.AIR,removed);
            System.out.println("PASS loaded reads counted each half's stick once before the actual distant withdrawal and private pickaxe delivery.");
            WayfolkTests.despawn(h, name);
            owner.connection.disconnect(Component.literal("isolated test complete"));
        });
    }
}
