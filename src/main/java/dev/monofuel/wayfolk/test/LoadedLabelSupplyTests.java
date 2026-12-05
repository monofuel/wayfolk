package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.BlockStateProperties;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_label_supply")
@PrefixGameTestTemplate(false)
public class LoadedLabelSupplyTests {
    private static String labelPolicy(String wood) {
        return WayfolkTests.normalPolicy("wait") + """
            jobs.register('label_source_fixture',function()
              local p=memory.get('label_target')
              local house={wood='%s'}
              local ok,why
              if p.bulk then ok,why=labelStorage(house) else ok,why=labelStorage(house,p) end
              assert(ok,why)
              memory.set('label_source_done',true)
              return true
            end)
            function update()
              if memory.get('label_target') and not memory.get('label_source_done')
                and not memory.get('label_source_failure') and not tasks.current() then jobs.start('label_source_fixture') end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('label_source_failure',tostring(result)) end
            end
            """.formatted(wood);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 3600)
    public static void labelsExactChestUsingAnOrdinarySignFromUnlabeledStock(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated world");
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 2; x <= 39; x++) for (int z = 3; z <= 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 4; y++) {
                boolean edge = x == 2 || x == 39 || z == 3 || z == 12 || y == 4;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var start = new BlockPos(5, 1, 8);
        var target = new BlockPos(8, 1, 8);
        var neighbor = new BlockPos(8, 1, 5);
        var source = new BlockPos(36, 1, 8);
        for (var pos : new BlockPos[]{target, neighbor, source}) h.setBlock(pos, Blocks.CHEST);
        NewOwnerWoodTests.label(h, neighbor, "Keep my label");
        var stock = (Container) h.getBlockEntity(source);
        var namedStock = new ItemStack(Items.OAK_SIGN, 2);
        namedStock.setHoverName(Component.literal("Keep the stored signs"));
        stock.setItem(0, namedStock.copy());
        stock.setItem(1, new ItemStack(Items.OAK_SIGN, 5));
        var name = WayfolkTests.spawn(h, start, labelPolicy("oak"));
        var bot = Folks.get(name);
        var namedCarried = new ItemStack(Items.OAK_SIGN);
        namedCarried.setHoverName(Component.literal("Keep the carried sign"));
        bot.getInventory().setItem(0, namedCarried.copy());
        bot.getInventory().setItem(1, new ItemStack(Items.OAK_SIGN));
        var at = h.absolutePos(target);
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            local deadline=wallClock()+1800
            memory.set('fixture_label_deadline',deadline)
            memory.set('requests',{{id=71,kind='craft',status='blocked',actor='other',recipient='other',
              blockedAt=tick,retryClock=deadline,retryAt=tick+36000,retryClockTick=tick+36000,
              outputs={{item='oak_sign',count=1,delivered=0}}}})
            memory.set('label_target',{category='wood',x=%d,y=%d,z=%d})
            return true
            """.formatted(at.getX(), at.getY(), at.getZ()))), "fixture initialization failed"));
        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(stock.getItem(0), namedStock)
                && bot.getInventory().items.stream().anyMatch(s -> ItemStack.matches(s, namedCarried)),
                "the label executor consumed a named sign; ordinary source=" + stock.getItem(1).getCount());
            String failure = WayfolkTests.lua(name, "memory.get('label_source_failure')");
            if (!failure.equals("nil") && !failure.startsWith("error:"))
                h.fail("the exact label task failed: " + failure);
            if (generation[0] < 0 && stock.getItem(1).getCount() == 4) {
                h.assertTrue(!hasLabel(h, target, "Wood"), "sign placed before source-boundary reload");
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload did not start");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(generation[0] >= 0 && WayfolkTests.reloaded(h, bot, generation[0])
                && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return memory.get('label_source_done') and not tasks.current() and not memory.get('__transfer')
                  and r.status=='blocked' and r.retryClock==memory.get('fixture_label_deadline')
                  and r.outputs[1].count==1 and r.outputs[1].delivered==0
                  and #(memory.get('shared_storage') or {})==0
                """)), "label work or exact reserve did not survive reload");
            h.assertTrue(stock.getItem(1).getCount()==4 && WayfolkTests.count(name, Items.OAK_SIGN)==2
                && hasLabel(h,target,"Wood") && hasLabel(h,neighbor,"Keep my label"),
                "ordinary source, original target label, neighbor or carried reserve did not reconcile");
            WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2500, batch = "craft_ordinary_label")
    public static void craftsTheActualLabelWhenNoFinishedSignIsStored(GameTestHelper h) {
        WayfolkTests.floor(h);
        var target = new BlockPos(8, 1, 8);
        h.setBlock(target, Blocks.CHEST);
        h.setBlock(new BlockPos(5, 1, 5), Blocks.CRAFTING_TABLE);
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), labelPolicy("birch"));
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.BIRCH_PLANKS, 6));
        bot.getInventory().add(new ItemStack(Items.STICK));
        var at = h.absolutePos(target);
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('label_target',{category='wood',x=%d,y=%d,z=%d})
            return true
            """.formatted(at.getX(), at.getY(), at.getZ()))), "fixture initialization failed"));
        h.onEachTick(() -> {
            String failure = WayfolkTests.lua(name, "memory.get('label_source_failure')");
            if (!failure.equals("nil") && !failure.startsWith("error:"))
                h.fail("the crafting-table label task failed: " + failure);
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('label_source_done') and not tasks.current()")),
                "the exact requested label was not finished");
            h.assertTrue(hasLabel(h,target,"Wood") && WayfolkTests.count(name, Items.BIRCH_SIGN)==2
                && WayfolkTests.count(name, Items.BIRCH_PLANKS)==0 && WayfolkTests.count(name, Items.STICK)==0,
                "the vanilla recipe inputs, finished label or two surplus signs did not reconcile");
            WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2000, batch = "planned_label")
    public static void bulkLabelsFollowPlannedFurnitureNotHistoricalStock(GameTestHelper h) {
        WayfolkTests.floor(h);
        var planned = new BlockPos(8, 1, 8);
        var unrelated = new BlockPos(4, 1, 8);
        h.setBlock(planned, Blocks.CHEST);
        h.setBlock(unrelated, Blocks.CHEST);
        NewOwnerWoodTests.label(h, unrelated, "Family papers");
        var unrelatedStock = (Container) h.getBlockEntity(unrelated);
        var named = new ItemStack(Items.PAPER, 7);
        named.setHoverName(Component.literal("Family correspondence"));
        unrelatedStock.setItem(0, named.copy());
        var at = h.absolutePos(planned);
        var old = h.absolutePos(unrelated);
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 8), labelPolicy("oak"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_SIGN, 2));
        h.runAfterDelay(3, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            local target={x=%d,y=%d,z=%d,item='chest',category='tools'}
            local old={x=%d,y=%d,z=%d}
            local current=settlement.get()
            current.buildings.label_fixture={id='label_fixture',state='complete',furniture={target}}
            memory.set('settlement',current)
            memory.set('storage',{food={old}})
            memory.set('label_target',{bulk=true})
            return true
            """.formatted(at.getX(), at.getY(), at.getZ(), old.getX(), old.getY(), old.getZ()))), "fixture initialization failed"));
        h.succeedWhen(() -> {
            var failure = WayfolkTests.lua(name, "memory.get('label_source_failure')");
            if (!failure.equals("nil") && !failure.startsWith("error:")) h.fail(failure);
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.get('label_source_done')")), "bulk labeling did not finish");
            boolean plannedLabel = hasLabel(h, planned, "Tools");
            boolean extraLabel = hasLabel(h, unrelated, "Food &");
            h.assertTrue(plannedLabel && !extraLabel, "planned Tools label=" + plannedLabel
                + ", extra Food label on unrelated chest=" + extraLabel);
            h.assertTrue(hasLabel(h, unrelated, "Family papers") && ItemStack.matches(unrelatedStock.getItem(0), named)
                && WayfolkTests.count(name, Items.OAK_SIGN) == 1, "the user's own label, stock or spent sign changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return #memory.get('storage').food==1 and memory.get('storage').tools==nil
                  and next(storage.labelQueue())==nil
                """)), "the historical storage record was changed");
            WayfolkTests.despawn(h, name);
        });
    }

    private static boolean hasLabel(GameTestHelper h, BlockPos chest, String text) {
        for (var direction : Direction.Plane.HORIZONTAL) {
            var position = chest.relative(direction);
            if (h.getBlockEntity(position) instanceof SignBlockEntity sign
                    && h.getBlockState(position).hasProperty(BlockStateProperties.HORIZONTAL_FACING)
                    && h.getBlockState(position).getValue(BlockStateProperties.HORIZONTAL_FACING)==direction
                    && sign.getFrontText().getMessage(0, false).getString().equals(text)) return true;
        }
        return false;
    }
}
