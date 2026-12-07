package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

// Run on its own so the stocked and depleted phases see only this world's wheat.
@GameTestHolder("wayfolk_farm_route")
@PrefixGameTestTemplate(false)
public class FarmRouteUpkeepTests {
    @GameTest(template = "empty64x16", timeoutTicks = 1800, batch = "loaded_crop_read")
    public static void observedGrowingWheatNeedsNoPhysicalTrip(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 64; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        var growing = new BlockPos(39, 1, 7);
        var crop = Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 2);
        h.setBlock(growing.below(), Blocks.FARMLAND);
        h.setBlock(growing.below().north(), Blocks.WATER);
        h.setBlock(growing, crop);
        var cell = h.absolutePos(growing);
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), """
            jobs.register('read_growing_crop',function()
              local plot={x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d}
              local x,z=me.x,me.z
              local view=inspectBlock(plot.x0,plot.floorY+1,plot.z0)
              assert(view and view.block=='wheat' and view.age==2 and distanceTo(plot.x0,plot.z0)>24,
                'growing wheat was not observed from outside the former local range')
              local ok,why=maintainFarm(plot,true,false)
              memory.set('quiet_crop', {ok=ok,why=why,distance=distanceTo(x,z)})
              return ok
            end)
            local started=false
            function update()
              if not started then started=true;jobs.start('read_growing_crop') end
              tasks.step()
            end
            """.formatted(cell.getX(), cell.getX(), cell.getZ(), cell.getZ(), cell.getY() - 1));
        h.succeedWhen(() -> {
            String status = WayfolkTests.lua(name, "local r=memory.get('quiet_crop');return r and (r.ok and 'read' or r.why)..'/'..r.distance");
            h.assertTrue(status.startsWith("read/") && Double.parseDouble(status.substring(5)) < .1,
                "observing intact growing wheat caused a physical trip: " + status);
            h.assertTrue(h.getBlockState(growing).equals(crop) && WayfolkTests.count(name, Items.WHEAT) == 0,
                "a read of a growing crop changed the block or credited a harvest");
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4800, batch = "farm_outbound_stock")
    public static void returnsFromDistantStorageToReplantAndSupplyWheat(GameTestHelper h) throws Exception {
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 64; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.STONE);
        var timber = new BlockPos(46, 1, 7);
        var furnace = new BlockPos(46, 1, 9);
        var water = new BlockPos(8, 0, 6);
        var gap = new BlockPos(8, 1, 7);
        var ripe = Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE, 7);
        h.setBlock(water, Blocks.WATER);
        h.setBlock(8, 1, 8, Blocks.TORCH);
        for (int x = 7; x <= 9; x++) {
            h.setBlock(x, 0, 7, Blocks.FARMLAND);
            if (x != 8) h.setBlock(x, 1, 7, ripe);
        }
        h.setBlock(furnace, Blocks.FURNACE);
        h.setBlock(timber, Blocks.CHEST);
        NewOwnerWoodTests.label(h, timber, "Food & Seeds");
        var chest = (ChestBlockEntity) h.getBlockEntity(timber);
        chest.setItem(0, new ItemStack(Items.OAK_LOG, 64));
        chest.setItem(1, new ItemStack(Items.OAK_PLANKS, 32));
        chest.setItem(2, new ItemStack(Items.TORCH, 32));
        chest.setItem(3, new ItemStack(Items.WHEAT_SEEDS, 16));
        chest.setItem(4, new ItemStack(Items.CHARCOAL, 8));
        chest.setItem(5, new ItemStack(Items.WHEAT, 64));
        chest.setItem(6, new ItemStack(Items.WHEAT, 64));
        var field = h.absolutePos(new BlockPos(7, 1, 7));
        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name = WayfolkTests.spawn(h, new BlockPos(44, 1, 7), policy + "\n" + """
            bestTool=function() return {item='iron_axe'} end
            tools.upkeepNeeds=function() return {},'healthy fixture tools' end
            survival.needsSupplies=function() return false end
            farmExpansionDue=function() return false end
            jobs.register('farm_route',function(payload)
              local x,z=me.x,me.z
              if payload.pass==1 then
                local plot=memory.get('farm')
                local loaded=inspectWheatPlot({x0=plot.x0,x1=plot.x0+16,z0=plot.z0,z1=plot.z1,floorY=plot.floorY})
                assert(loaded and loaded.mature==2 and loaded.empty==15,
                  'the two loaded crop windows did not contain two mature and fifteen empty cells')
                local unseen,why=inspectWheatPlot({x0=200000,x1=200000,z0=200000,z1=200000,floorY=math.floor(me.y)-1})
                assert(not unseen and why=='part of the wheat plot is in an unloaded chunk',
                  'unloaded crop observation fabricated an empty plot')
              end
              local logs,choice,why=observeBaseWork()
              assert(choice=='farm',tostring(choice)..': '..tostring(why))
              assert(distanceTo(x,z)<0.5,'the loaded inventory census walked to a chest')
              local ok,error=runChore(choice, logs)
              assert(ok,error)
              memory.set('farm_route_completed',payload.pass)
              return true
            end)
            function update() tasks.step() end
            function on_task_done(_,ok,result) if not ok then memory.set('farm_route_failure',tostring(result)) end end
            """);
        var folk = Folks.get(name);
        var retained = new ItemStack(Items.PAPER, 1);
        retained.setHoverName(Component.literal("Retained player note"));
        var namedSeeds = new ItemStack(Items.WHEAT_SEEDS, 2);
        namedSeeds.setHoverName(Component.literal("Retained seed sample"));
        folk.getInventory().setItem(0, namedSeeds.copy());
        folk.getInventory().setItem(1, retained.copy());
        folk.getInventory().setItem(2, new ItemStack(Items.WHEAT_SEEDS, 8));
        boolean[] started = {false}, consumed = {false};
        h.onEachTick(() -> {
            if (WayfolkTests.lua(name, "tick").startsWith("error:")) return;
            if (!started[0]) {
                var oven = h.absolutePos(furnace);
                String setup = "memory.set('storage_labeled',true);memory.set('storage_label_style','wall');memory.set('drop_off',{state='complete'});"
                    + "memory.set('settlement',{schema=1,buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}});"
                    + "memory.set('farm',{x0=" + field.getX() + ",x1=" + (field.getX() + 2) + ",z0=" + field.getZ() + ",z1=" + field.getZ() + ",floorY=" + (field.getY() - 1) + "});"
                    + "memory.set('furnace',{x=" + oven.getX() + ",y=" + oven.getY() + ",z=" + oven.getZ() + "});"
                    + "jobs.start('farm_route',{pass=1})";
                h.assertTrue(!WayfolkTests.lua(name, setup).startsWith("error:"), "farm route fixture setup failed");
                started[0] = true;
            }
            String failure = WayfolkTests.lua(name, "memory.get('farm_route_failure')");
            h.assertTrue("nil".equals(failure), "farm route failed: " + failure
                + "; named seed slot=" + folk.getInventory().getItem(0).getCount()
                + "; stored wheat=" + WayfolkTests.stored(h, timber, Items.WHEAT)
                + "; carried wheat=" + WayfolkTests.count(name, Items.WHEAT));
            if (!consumed[0] && "true".equals(WayfolkTests.lua(name, "memory.get('farm_route_completed')==1 and not tasks.current()"))) {
                h.assertTrue(folk.blockPosition().distSqr(field) < 25,
                    "the bot did not return from distant storage to the farm");
                h.assertBlockPresent(Blocks.WHEAT, gap);
                h.assertTrue(WayfolkTests.count(name, Items.WHEAT_SEEDS) == 9, "the empty cell did not use exactly one seed");
                h.assertTrue(h.getBlockState(new BlockPos(7, 1, 7)).equals(ripe)
                    && h.getBlockState(new BlockPos(9, 1, 7)).equals(ripe), "the stocked farm harvested ripe crops unnecessarily");
                h.assertTrue(WayfolkTests.stored(h, timber, Items.WHEAT) == 128, "stocked wheat changed unexpectedly");
                // An external consumer empties the shared wheat reserve between jobs.
                chest.setItem(5, ItemStack.EMPTY);
                chest.setItem(6, ItemStack.EMPTY);
                h.assertTrue(!WayfolkTests.lua(name, "jobs.start('farm_route',{pass=2})").startsWith("error:"), "second farm job failed to start");
                consumed[0] = true;
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(consumed[0] && "true".equals(WayfolkTests.lua(name, "memory.get('farm_route_completed')==2 and not tasks.current()")),
                "farm route has not completed both passes");
            h.assertTrue(WayfolkTests.stored(h, timber, Items.WHEAT) == 2, "two fresh wheat were not delivered from the depleted farm pass");
            for (int x = 7; x <= 9; x++) {
                var pos = new BlockPos(x, 1, 7);
                h.assertBlockPresent(Blocks.WHEAT, pos);
                h.assertTrue(h.getBlockState(pos).getValue(CropBlock.AGE) == 0, "the farm ground was not replanted");
            }
            h.assertBlockPresent(Blocks.WATER, water);
            h.assertTrue(WayfolkTests.stored(h, timber, Items.OAK_LOG) == 64 && WayfolkTests.stored(h, timber, Items.CHARCOAL) == 8,
                "farm work altered unrelated stock");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s -> ItemStack.isSameItemSameTags(s, retained)), "named personal item moved");
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(0), namedSeeds), "farm work spent named seeds");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return #((memory.get('storage') or {}).food or {})==0 and #(memory.get('shared_storage') or {})==0 and memory.get('__transfer')==nil
                """)), "wheat delivery required remembered storage or left a transfer pending");
            System.out.println("PASS no stock survey travel; returned from distant storage to replant, then stocked two fresh wheat.");
            WayfolkTests.despawn(h, name);
        });
    }
}
