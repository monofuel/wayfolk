package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_torch_upkeep")
@PrefixGameTestTemplate(false)
public class TorchUpkeepTests {
    private static ItemStack named(Item item, int count) {
        var stack = new ItemStack(item, count);
        stack.setHoverName(Component.literal("Kept " + item));
        return stack;
    }

    private static int plain(Container inventory, Item item) {
        int count = 0;
        for (int i = 0; i < inventory.getContainerSize(); i++) {
            var stack = inventory.getItem(i);
            if (stack.is(item) && !stack.hasTag()) count += stack.getCount();
        }
        return count;
    }

    @GameTest(template = "empty16", timeoutTicks = 3600)
    public static void torchUpkeepPreservesNamedAndReservedStock(GameTestHelper h) {
        torchUpkeep(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "ordinary_torch_delivery")
    public static void torchDeliveryUsesAnUnlabeledChest(GameTestHelper h) {
        WayfolkTests.coldTorchDelivery(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "retained_torch_destination")
    public static void torchDeliveryKeepsItsRetainedChest(GameTestHelper h) {
        WayfolkTests.coldTorchDelivery(h, true);
    }

    static void torchUpkeep(GameTestHelper h, boolean distant) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var wood = new BlockPos(3, 1, 5);
        var metals = new BlockPos(distant ? 34 : 8, 1, 5);
        var stone = new BlockPos(11, 1, 7);
        if (distant) {
            for (int x = 1; x < 39; x++) for (int z = 2; z < 12; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                for (int y = 1; y <= 4; y++) {
                    boolean edge = x == 1 || x == 38 || z == 2 || z == 11 || y == 4;
                    h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
                }
            }
        }
        for (var position : new BlockPos[] {wood, metals, stone}) h.setBlock(position, Blocks.CHEST);
        NewOwnerWoodTests.label(h, stone, "Stone & Building");
        var woodStock = (Container) h.getBlockEntity(wood);
        var metalsStock = (Container) h.getBlockEntity(metals);
        var stoneStock = (Container) h.getBlockEntity(stone);
        var keptPlanks = named(Items.OAK_PLANKS, 3);
        var keptCoal = named(Items.COAL, 2);
        var keptCharcoal = named(Items.CHARCOAL, 2);
        var keptStoredTorches = named(Items.TORCH, 2);
        woodStock.setItem(0, keptPlanks.copy());
        woodStock.setItem(1, new ItemStack(Items.OAK_PLANKS, 2));
        metalsStock.setItem(0, keptCoal.copy());
        metalsStock.setItem(1, new ItemStack(Items.COAL));
        metalsStock.setItem(2, keptCharcoal.copy());
        metalsStock.setItem(3, new ItemStack(Items.CHARCOAL));
        stoneStock.setItem(0, keptStoredTorches.copy());

        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 6), WayfolkTests.normalPolicy("wait") + """
            jobs.register('torch_upkeep',function()
              local ok,why=upkeep.run('torches')
              memory.set('fixture_result',{ok=ok,why=why or ''})
              return ok
            end)
            update=function()
              if memory.get('fixture_ready') and not memory.get('fixture_result') and not tasks.current() then
                jobs.start('torch_upkeep')
              end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        if (distant) h.assertTrue(bot.blockPosition().distSqr(h.absolutePos(metals)) > 24 * 24
                && h.getLevel().hasChunkAt(h.absolutePos(metals)),
            "ordinary fuel must start loaded outside the block inspection radius");
        var items = bot.getInventory();
        var carriedCoal = named(Items.COAL, 1);
        var carriedSticks = named(Items.STICK, 4);
        var carriedTorches = named(Items.TORCH, 4);
        items.setItem(0, carriedCoal.copy());
        items.setItem(1, carriedSticks.copy());
        items.setItem(2, carriedTorches.copy());
        items.setItem(3, new ItemStack(Items.TORCH, 4));
        items.setItem(4, new ItemStack(Items.STICK, 2));
        items.setItem(5, new ItemStack(Items.CHARCOAL));

        h.runAfterDelay(3, () -> {
            var setup = (distant ? "" : WayfolkTests.legacyChestHint(h, "wood", wood)
                + WayfolkTests.legacyChestHint(h, "metals", metals)
                + WayfolkTests.legacyChestHint(h, "stone", stone)) + """
                memory.set('stock_targets',{torches=8})
                local due=tick+20000
                local deadline=wallClock()+1000
                memory.set('fixture_clock',deadline)
                memory.set('requests',{{id=72,kind='craft',status='blocked',retryAt=due,retryClockTick=due,
                   retryClock=deadline,actor='prior-owner',recipient='prior-owner',
                   outputs={{item='chest',count=1,delivered=0,ingredientReserve={stick=2,charcoal=1}}}}})
                memory.set('fixture_ready',true)
                return true
                """;
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "fixture setup failed");
        });

        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(items.getItem(0), carriedCoal), "torch upkeep crafted using named coal");
            h.assertTrue(ItemStack.matches(items.getItem(1), carriedSticks), "torch upkeep crafted using named sticks");
            h.assertTrue(plain(items, Items.CHARCOAL) >= 1, "torch upkeep spent an accepted charcoal reserve");
            h.assertTrue(ItemStack.matches(items.getItem(2), carriedTorches), "torch upkeep stored named torches");
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, bot, generation[0])) return;
            if (generation[0] < 0 && plain(items, Items.TORCH) == 8) {
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
                return;
            }
            var result = WayfolkTests.lua(name, "local r=memory.get('fixture_result');return r and (r.ok and 'done' or r.why) or 'pending'");
            if (result.equals("pending") || result.equals("error: no snapshot yet")) return;
            h.assertTrue(result.equals("done"), "torch upkeep stopped: " + result);
            h.assertTrue(generation[0] >= 0, "first ordinary craft was not observed before reload");
            h.assertTrue(plain(stoneStock, Items.TORCH) == 8 && plain(items, Items.TORCH) == 4,
                "the exact ordinary stock floor and working torches were not preserved");
            h.assertTrue(plain(items, Items.STICK) == 4 && plain(items, Items.CHARCOAL) == 1,
                "wrong ordinary fuel or sticks used");
            h.assertTrue(woodStock.getItem(1).isEmpty() && metalsStock.getItem(1).isEmpty() && metalsStock.getItem(3).isEmpty(),
                "both ordinary fuels and the planned ordinary planks must be used");
            h.assertTrue(ItemStack.matches(woodStock.getItem(0), keptPlanks) && ItemStack.matches(metalsStock.getItem(0), keptCoal)
                && ItemStack.matches(metalsStock.getItem(2), keptCharcoal) && ItemStack.matches(stoneStock.getItem(0), keptStoredTorches),
                "shared named stock changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                local out=r.outputs[1]
                return r.id==72 and r.actor=='prior-owner' and r.recipient=='prior-owner'
                  and r.retryClock==memory.get('fixture_clock') and out.delivered==0
                  and out.ingredientReserve.stick==2 and out.ingredientReserve.charcoal==1
                  and memory.get('__transfer')==nil
                """)), "accepted request or transfer custody changed");
            if (distant) h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return #((memory.get('storage') or {}).metals or {})==0 and #((memory.get('storage') or {}).wood or {})==0
                  and #((memory.get('storage') or {}).stone or {})==0 and #(memory.get('shared_storage') or {})==0
                """)), "torch upkeep depended on registered storage");
            System.out.println("PASS eight ordinary torches stocked with both fuels across native reload; named stock, reserves and four working torches retained");
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
