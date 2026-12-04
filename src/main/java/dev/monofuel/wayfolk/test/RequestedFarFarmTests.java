package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_requested_far_farm")
@PrefixGameTestTemplate(false)
public class RequestedFarFarmTests {
    @GameTest(template = "empty64x16", timeoutTicks = 10000)
    public static void privateFarmReturnsFromDistantSuppliesAfterReload(GameTestHelper h) {
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 64; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, -1, z, Blocks.DIRT);
            h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        }
        var field = new BlockPos(43, 1, 9);
        var water = new BlockPos(45, 0, 9);
        var wood = new BlockPos(7, 1, 2);
        var stone = new BlockPos(7, 1, 4);
        var food = new BlockPos(7, 1, 6);
        var tools = new BlockPos(7, 1, 8);
        var nearby = new BlockPos(46, 1, 12);
        for (var chest : new BlockPos[]{wood, stone, food, tools, nearby}) h.setBlock(chest, Blocks.CHEST);
        h.setBlock(water, Blocks.WATER);
        h.setBlock(25, 1, 3, Blocks.CRAFTING_TABLE);
        ((Container) h.getBlockEntity(wood)).setItem(0, new ItemStack(Items.OAK_PLANKS, 64));
        ((Container) h.getBlockEntity(stone)).setItem(0, new ItemStack(Items.TORCH, 24));
        var namedSeeds = new ItemStack(Items.WHEAT_SEEDS, 3);
        namedSeeds.setHoverName(Component.literal("Keep the named seeds"));
        var seedChest = (Container) h.getBlockEntity(food);
        seedChest.setItem(0, namedSeeds.copy());
        seedChest.setItem(1, new ItemStack(Items.WHEAT_SEEDS, 12));
        ((Container) h.getBlockEntity(tools)).setItem(0, new ItemStack(Items.WOODEN_HOE));
        var named = new ItemStack(Items.DIAMOND, 2);
        named.setHoverName(Component.literal("Keep the owner's diamonds"));
        ((Container) h.getBlockEntity(nearby)).setItem(0, named.copy());

        var owner = NewOwnerWoodTests.player(h, "FarFarmOwner", field);
        var actor = owner.getUUID().toString();
        var name = WayfolkTests.spawn(h, new BlockPos(26, 1, 6),
            OrdinaryCraftSupplyTests.requestPolicy("build_farm", "{name='',items={}}"));
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.TORCH, 4));
        var carriedNamed = new ItemStack(Items.WHEAT_SEEDS);
        carriedNamed.setHoverName(Component.literal("Keep this carried seed"));
        bot.getInventory().add(carriedNamed.copy());
        bot.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 2));
        var home = h.absolutePos(new BlockPos(19, 0, 3));
        var target = h.absolutePos(field);
        String first = "local rows=memory.get('requests') or {};local r=rows[2]; ";
        String contract = """
            r and r.kind=='farm_building' and r.id==1 and r.actor=='%s' and r.recipient=='%s'
              and math.abs(r.target.x-(%s))<.01 and math.abs(r.target.y-(%d))<.01 and math.abs(r.target.z-(%s))<.01
            """.formatted(actor, actor, target.getX() + 0.5, target.getY(), target.getZ() + 0.5);
        String[] job = {null};
        int[] generation = {-1};
        boolean[] restored = {false};
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            String setup = "memory.set('house',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,wood='oak',door='east'});"
                .formatted(home.getX(), home.getX() + 6, home.getZ(), home.getZ() + 6, home.getY())
                + WayfolkTests.chestRegistration(h, "wood", wood)
                + WayfolkTests.chestRegistration(h, "stone", stone)
                + WayfolkTests.chestRegistration(h, "tools", tools)
                + """
                memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
                local due=wallClock()+1800
                memory.set('fixture_seed_deadline',due)
                memory.set('requests',{{id=71,kind='pasture',status='blocked',actor='other',recipient='other',
                  blockedAt=tick,retryClock=due,retryAt=tick+36000,retryClockTick=tick+36000,
                  materials={wheat_seeds={needed=2,used=0,baseline=0}}}})
                return true
                """;
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "fixture storage setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Please build a farm here", actor);
        });
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(seedChest.getItem(0), namedSeeds)
                && bot.getInventory().items.stream().anyMatch(s -> ItemStack.matches(s, carriedNamed)),
                "named seed stock moved or was planted");
            String state = WayfolkTests.lua(name, first + "return r and r.status");
            if ("blocked".equals(state)) h.fail("far farm blocked: " + WayfolkTests.lua(name, first + "return r.error")
                + "; ordinary source stock=" + seedChest.getItem(1).getCount());
            if (generation[0] == -1 && WayfolkTests.count(name, Items.WHEAT_SEEDS) == 11
                && WayfolkTests.count(name, Items.WOODEN_HOE) == 1
                && Math.abs(bot.getX() - target.getX() - 0.5) > 24) {
                h.assertTrue("true".equals(WayfolkTests.lua(name, first + "return " + contract
                    + "and (memory.get('farm_plots') or {})[1].state=='reserved'")), "request or plot changed on supply trip");
                job[0] = WayfolkTests.lua(name, "memory.get('__job').id");
                h.assertTrue(job[0].startsWith(name + ":"), "missing active request checkpoint");
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
            if (generation[0] >= 0 && !restored[0] && WayfolkTests.reloaded(h, bot, generation[0])) {
                h.assertTrue(job[0].equals(WayfolkTests.lua(name, "memory.get('__job').id")),
                    "reload changed the work checkpoint");
                h.assertTrue("true".equals(WayfolkTests.lua(name, first + "return " + contract)),
                    "reload changed the private farm request");
                restored[0] = true;
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(restored[0], "the original job did not restore after the seed withdrawal");
            String receipt = WayfolkTests.lua(name, first + "return " + contract + """
                and r.status=='done' and r.error==nil and not memory.get('__transfer')
                and #rows==2 and #memory.get('farm_plots')==1 and #storage.chests('food')==0
                and rows[1].retryClock==memory.get('fixture_seed_deadline')
                and rows[1].materials.wheat_seeds.needed==2 and rows[1].materials.wheat_seeds.used==0
                """);
            h.assertTrue("true".equals(receipt), "the requested farm receipt did not reconcile: " + receipt);
            for (int dx = -1; dx <= 1; dx++) for (int dz = -1; dz <= 1; dz++) {
                var cell = field.offset(dx, 0, dz);
                h.assertBlockPresent(dx == 0 && dz == 0 ? Blocks.TORCH : Blocks.WHEAT, cell);
                if (dx != 0 || dz != 0) h.assertBlockPresent(Blocks.FARMLAND, cell.below());
            }
            h.assertBlockPresent(Blocks.WATER, water);
            h.assertTrue(seedChest.getItem(1).getCount() == 4
                && WayfolkTests.count(name, Items.WHEAT_SEEDS) == 3, "eight ordinary seeds were not conserved across reload");
            h.assertTrue(WayfolkTests.stored(h, tools, Items.WOODEN_HOE) == 0
                && bot.getInventory().items.stream().anyMatch(stack -> stack.is(Items.WOODEN_HOE) && stack.getDamageValue() == 8),
                "the single stored hoe did not till the eight crop cells");
            var other = ((Container) h.getBlockEntity(nearby)).getItem(0);
            h.assertTrue(ItemStack.isSameItemSameTags(other, named) && other.getCount() == 2, "unrelated chest changed");
            String road = WayfolkTests.lua(name, """
                for _,r in pairs(settlement.get().roads) do
                  if r.destination=='requested_farm_1' and r.state=='complete' and r.width==2
                    and not r.sourceRoad and r.surface=='boardwalk' then
                    local cells={}
                    for _,c in ipairs(settlement.recordedRoadNodes(r)) do cells[#cells+1]=c.x..','..c.y..','..c.z end
                    return table.concat(cells,';')
                  end
                end
                return ''
                """);
            h.assertTrue(road.split(";").length >= 28, "no two-lane road from the home entrance");
            for (String cell : road.split(";")) {
                var xyz = cell.split(",");
                var pos = new BlockPos(Integer.parseInt(xyz[0]), Integer.parseInt(xyz[1]), Integer.parseInt(xyz[2]));
                h.assertTrue(h.getLevel().getBlockState(pos).is(Blocks.OAK_SLAB), "missing actual road slab at " + pos);
            }
            System.out.println("PASS distant private requested farm: same reload checkpoint, eight crops and two-lane road; "
                + road.split(";").length + " verified slab cells.");
            WayfolkTests.despawn(h, name);
            owner.connection.disconnect(Component.literal("isolated test complete"));
        });
    }
}
