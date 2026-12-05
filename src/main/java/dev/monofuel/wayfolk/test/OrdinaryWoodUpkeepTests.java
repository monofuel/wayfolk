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

@GameTestHolder("wayfolk_ordinary_wood_upkeep")
@PrefixGameTestTemplate(false)
public final class OrdinaryWoodUpkeepTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3600)
    public static void harvestsReplantsAndStoresOrdinaryWoodWithoutRegistration(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 1; x < 39; x++) for (int z = 2; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 7; y++) {
                boolean edge = x == 1 || x == 38 || z == 2 || z == 11 || y == 7;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }

        var root = new BlockPos(11, 1, 7);
        var source = new BlockPos(35, 1, 7);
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

        var owner = NewOwnerWoodTests.player(h, "WoodUpkeep", new BlockPos(3, 1, 9));
        var ownerId = owner.getUUID().toString();
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7),
            OrdinaryCraftSupplyTests.requestPolicy("maintain_base", "{}") + """
            local chooseRoutine=chooseHomesteadChore
            chooseHomesteadChore=function(options)
              if options.wood then return 'wood' end
              return chooseRoutine(options)
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, new ItemStack(Items.IRON_AXE));
        bot.getInventory().setItem(1, namedLog.copy());

        h.runAfterDelay(5, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "memory.set('stock_targets',{logs=4});return true")),
                "fixture stock target setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Please keep the existing base supplied with wood.", ownerId);
        });
        int[] reload = {-1};
        h.onEachTick(() -> {
            if (reload[0] >= 0 || h.getBlockState(root).is(Blocks.OAK_LOG) || !h.getBlockState(root.above(3)).is(Blocks.OAK_LOG)) return;
            reload[0] = ReloadCoordinator.generation();
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload was not admitted");
        });

        h.succeedWhen(() -> {
            int stored = WayfolkTests.stored(h, depot, Items.OAK_LOG);
            h.assertTrue(stored == 4, "ordinary logs stored " + stored + ", " + WayfolkTests.lua(name, "memory.get('homestead_status')"));
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            for (int i = 1; i < 4; i++) h.assertBlockPresent(Blocks.AIR, root.above(i));
            h.assertTrue(reload[0] >= 0 && WayfolkTests.reloaded(h, bot, reload[0]), "initial cut did not resume through a native reload");
            h.assertTrue(supplies.getItem(1).isEmpty() && ItemStack.matches(supplies.getItem(0), namedSeed)
                && ItemStack.matches(bot.getInventory().getItem(1), namedLog) && bot.getInventory().getItem(0).getDamageValue() == 4
                && WayfolkTests.count(name, Items.OAK_LOG) == 2, "the harvest, exact sapling or named stock did not conserve");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return #((memory.get('storage') or {}).wood or {})==0 and memory.get('__transfer')==nil")),
                "ordinary forestry depended on creating a chest registration");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }
}
