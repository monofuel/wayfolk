package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_continuous_forestry")
@PrefixGameTestTemplate(false)
public final class ContinuousForestryTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3600)
    public static void savedForestryUsesLoadedChestsAndPreservesCarriedStock(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 1; x < 45; x++) for (int z = 2; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 7; y++) {
                boolean edge = x == 1 || x == 44 || z == 2 || z == 11 || y == 7;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }

        var root = new BlockPos(11, 1, 7);
        var source = new BlockPos(38, 1, 7);
        var depot = new BlockPos(6, 1, 8);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(depot, Blocks.CHEST);
        h.setBlock(root.below(), Blocks.GRASS_BLOCK);
        for (int i = 0; i < 4; i++) h.setBlock(root.above(i), Blocks.OAK_LOG);
        for (int dx = -1; dx <= 1; dx++) for (int dz = -1; dz <= 1; dz++)
            h.setBlock(root.offset(dx, 4, dz), Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true));
        var supplies = (Container) h.getBlockEntity(source);
        var namedSeed = new ItemStack(Items.OAK_SAPLING, 2);
        namedSeed.setHoverName(Component.literal("Display saplings"));
        supplies.setItem(0, namedSeed.copy());
        supplies.setItem(1, new ItemStack(Items.OAK_SAPLING));
        var namedLog = new ItemStack(Items.OAK_LOG, 2);
        namedLog.setHoverName(Component.literal("Keep these logs"));

        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), "");
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.IRON_AXE));
        bot.getInventory().setItem(1, namedLog.copy());
        bot.getInventory().setItem(2, new ItemStack(Items.OAK_LOG, 2));

        h.runAfterDelay(5, () -> h.assertTrue("true".equals(WayfolkTests.lua(name, """
            memory.set('job','wood')
            memory.set('requests',{{id=40,kind='craft',status='blocked',retryAt=tick+9000,
              outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_log=2}}}}})
            return storage.workshopReserve('oak_log')==2 and #((memory.get('storage') or {}).wood or {})==0
            """)), "saved work setup must have an independent material reserve and no registry"));

        int[] reload = {-1};
        h.onEachTick(() -> {
            if (reload[0] >= 0 || h.getBlockState(root).is(Blocks.OAK_LOG) || !h.getBlockState(root.above(3)).is(Blocks.OAK_LOG)) return;
            reload[0] = ReloadCoordinator.generation();
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload was not admitted");
        });

        h.succeedWhen(() -> {
            int stored = WayfolkTests.stored(h, depot, Items.OAK_LOG);
            h.assertTrue(stored == 4, "ordinary logs stored " + stored + ", job: " + WayfolkTests.lua(name, "memory.get('__job')"));
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            for (int i = 1; i < 4; i++) h.assertBlockPresent(Blocks.AIR, root.above(i));
            h.assertTrue(reload[0] >= 0 && WayfolkTests.reloaded(h, bot, reload[0]), "initial cut did not resume through a native reload");
            h.assertTrue(supplies.getItem(1).isEmpty() && ItemStack.matches(supplies.getItem(0), namedSeed)
                && ItemStack.matches(bot.getInventory().getItem(1), namedLog) && bot.getInventory().getItem(0).getDamageValue() == 4
                && WayfolkTests.count(name, Items.OAK_LOG) == 4 && WayfolkTests.stored(h, source, Items.OAK_LOG) == 0,
                "the reserved, named, sourced and newly felled stock did not conserve");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.id==40 and r.status=='blocked' and r.outputs[1].delivered==0 and
                  storage.workshopReserve('oak_log')==2 and #((memory.get('storage') or {}).wood or {})==0 and memory.get('__transfer')==nil
                """)), "ordinary forestry changed the independent order or required a registry");
            WayfolkTests.despawn(h, name);
        });
    }
}
