package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.stats.Stats;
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
        farm(h, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 10000, batch = "nearby_distinct_farms")
    public static void keepsTheSecondRequestedFarmAtItsOwnSite(GameTestHelper h) {
        farm(h, true);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 1800, batch = "requested_farm_blocker")
    public static void reportsTheRealBlockOccupyingTheRequestedFarm(GameTestHelper h) {
        WayfolkTests.floor(h);
        var server = h.getLevel().getServer();
        var site = new BlockPos(9,1,8);
        for (int x=8;x<=10;x++) for (int z=7;z<=9;z++) {
            h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
            for (int y=1;y<=4;y++) h.setBlock(x,y,z,Blocks.AIR);
            h.setBlock(x,5,z,Blocks.GLASS);
        }
        h.setBlock(site,Blocks.GRAVEL);
        var supplies = new BlockPos(5,1,6);
        h.setBlock(supplies,Blocks.CHEST);
        var stock = (Container) h.getBlockEntity(supplies);
        stock.setItem(0,new ItemStack(Items.WHEAT_SEEDS,8));
        stock.setItem(1,new ItemStack(Items.WOODEN_HOE));
        var inbox = new RemoteInboxTests.Witness();
        var owner = RemoteInboxTests.human(server,"GravelFarm",inbox);
        var actor = owner.getStringUUID();
        var obstruction = h.absolutePos(site);
        owner.teleportTo(h.getLevel(),obstruction.getX()+.5,obstruction.getY()+5,obstruction.getZ()+.5,0,0);
        var name = WayfolkTests.spawn(h,new BlockPos(5,1,8),
            OrdinaryCraftSupplyTests.requestPolicy("build_farm","{name='',items={}}"));
        String location = obstruction.getX()+", "+obstruction.getY()+", "+obstruction.getZ();
        h.runAfterDelay(3,()->{
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),"GravelFarm",
                "Build a farm at "+location+".",actor);
        });
        h.onEachTick(()->{
            String state = WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status");
            if (!state.equals("blocked")) return;
            String blocker = WayfolkTests.lua(name,"return memory.get('requests')[1].error");
            h.assertTrue(blocker.contains("gravel") && blocker.contains(location),
                "the blocked request omitted the actual gravel cell: "+blocker);
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.recipient=='"+actor
                +"' and r.target.x=="+obstruction.getX()+" and r.target.y=="+obstruction.getY()
                +" and r.target.z=="+obstruction.getZ()+" and not memory.get('farm_plots') and not memory.get('__transfer')")),
                "obstructed farm changed its accepted target, receipt or recipient");
            h.assertBlockPresent(Blocks.GRAVEL,site);
            h.assertBlockPresent(Blocks.GRASS_BLOCK,site.below());
            h.assertTrue(stock.getItem(0).getCount()==8 && stock.getItem(1).is(Items.WOODEN_HOE)
                && stock.getItem(1).getDamageValue()==0,"obstructed farm consumed construction supplies");
            if (inbox.lines.stream().noneMatch(line->line.contains(blocker))) return;
            WayfolkTests.despawn(h,name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }

    private static void farm(GameTestHelper h, boolean anotherFarm) {
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 64; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, -1, z, Blocks.DIRT);
            h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        }
        var field = new BlockPos(43, 1, 9);
        var secondField = field.east(4);
        // Keep generated falling gravel out of the intended boardwalk corridor.
        for (int x = 19; x <= secondField.getX() + 1; x++) for (int z = 4; z <= 8; z++) {
            for (int y = 1; y <= 6; y++) h.setBlock(x, y, z, Blocks.AIR);
            h.setBlock(x, 7, z, Blocks.GLASS);
        }
        // The isolated open-field setup can overlap generated falling gravel.
        // Prepare the original crop cells and shield their headroom before dispatch.
        for (int x=field.getX()-1;x<=secondField.getX()+1;x++) for (int z=field.getZ()-1;z<=field.getZ()+1;z++) {
            for (int y=1;y<=6;y++) h.setBlock(x,y,z,Blocks.AIR);
            h.setBlock(x,7,z,Blocks.GLASS);
        }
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
        var lightStock = (Container) h.getBlockEntity(stone);
        var storedTorch = new ItemStack(Items.TORCH, 2);
        storedTorch.setHoverName(Component.literal("Keep the named torch stock"));
        if (!anotherFarm) lightStock.setItem(0, storedTorch.copy());
        lightStock.setItem(1, new ItemStack(Items.TORCH, 24));
        var namedSeeds = new ItemStack(Items.WHEAT_SEEDS, 3);
        namedSeeds.setHoverName(Component.literal("Keep the named seeds"));
        var seedChest = (Container) h.getBlockEntity(food);
        seedChest.setItem(0, namedSeeds.copy());
        seedChest.setItem(1, new ItemStack(Items.WHEAT_SEEDS, 12));
        ((Container) h.getBlockEntity(tools)).setItem(0, new ItemStack(Items.WOODEN_HOE));
        var named = new ItemStack(Items.DIAMOND, 2);
        named.setHoverName(Component.literal("Keep the owner's diamonds"));
        ((Container) h.getBlockEntity(nearby)).setItem(0, named.copy());

        var owner = NewOwnerWoodTests.player(h, anotherFarm ? "NearbyFarms" : "FarFarmOwner", field);
        var actor = owner.getUUID().toString();
        var name = WayfolkTests.spawn(h, new BlockPos(26, 1, 6),
            OrdinaryCraftSupplyTests.requestPolicy("build_farm", "{name='',items={}}"));
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        var carriedTorch = new ItemStack(Items.TORCH, 4);
        if (!anotherFarm) carriedTorch.setHoverName(Component.literal("Keep the carried torches"));
        bot.getInventory().add(carriedTorch.copy());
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
        boolean[] secondSent = {false};
        boolean[] firstChecked = {false};
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            String setup = "memory.set('house',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,wood='oak',door='east'});"
                .formatted(home.getX(), home.getX() + 6, home.getZ(), home.getZ() + 6, home.getY())
                + WayfolkTests.legacyChestHint(h, "wood", wood)
                + WayfolkTests.legacyChestHint(h, "stone", stone)
                + WayfolkTests.legacyChestHint(h, "tools", tools)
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
            if (!anotherFarm) h.assertTrue(ItemStack.matches(lightStock.getItem(0), storedTorch)
                && bot.getInventory().items.stream().anyMatch(s -> ItemStack.matches(s, carriedTorch)),
                "the farm used the named torch stock");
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
            if (anotherFarm && restored[0] && !secondSent[0]) {
                var at = h.absoluteVec(new net.minecraft.world.phys.Vec3(
                    secondField.getX()+.5,secondField.getY(),secondField.getZ()+.5));
                owner.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
                ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                    "Please build another farm here", actor);
                secondSent[0] = true;
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(restored[0], "the original job did not restore after the seed withdrawal");
            if (firstChecked[0]) {
                var site = h.absolutePos(secondField);
                String next = WayfolkTests.lua(name, """
                    local rows=memory.get('requests') or {}; local r=rows[3]
                    if not r then return 'missing second request' end
                    if r.id~=2 or r.kind~='farm_building' or r.actor~='%s' or r.recipient~=r.actor or
                      math.floor(r.target.x)~=%d or r.target.y~=%d or math.floor(r.target.z)~=%d then
                      return 'second request changed site or custody'
                    end
                    return r.status=='blocked' and ('blocked: '..tostring(r.error)) or r.status
                    """.formatted(actor,site.getX(),site.getY(),site.getZ()));
                if (next.equals("missing second request") || next.startsWith("blocked:"))
                    h.fail("the nearby farm did not retain and complete its own request: "+next);
                h.assertTrue(next.equals("done"),"the nearby farm did not retain and complete its own request: "+next);
                for (int dx=-1;dx<=1;dx++) for (int dz=-1;dz<=1;dz++) {
                    h.assertBlockPresent(dx==0 && dz==0 ? Blocks.TORCH : Blocks.WHEAT,secondField.offset(dx,0,dz));
                    h.assertBlockPresent(dx==0 && dz==0 ? Blocks.TORCH : Blocks.WHEAT,field.offset(dx,0,dz));
                }
                int picked = bot.getStats().getValue(Stats.ITEM_PICKED_UP.get(Items.WHEAT_SEEDS));
                int planted = bot.getStats().getValue(Stats.ITEM_USED.get(Items.WHEAT_SEEDS));
                h.assertTrue(ItemStack.matches(seedChest.getItem(0),namedSeeds) && planted == 16 &&
                    seedChest.getItem(1).getCount()+WayfolkTests.count(name,Items.WHEAT_SEEDS)==7+picked,
                    "the two independent farms did not conserve the sixteen ordinary planted seeds");
                System.out.println("PASS nearby private farms: two distinct sites and eight physical plants at each site.");
                WayfolkTests.despawn(h,name);
                owner.connection.disconnect(Component.literal("isolated test complete"));
                return;
            }
            String receipt = WayfolkTests.lua(name, first + "return " + contract + """
                and r.status=='done' and r.error==nil and not memory.get('__transfer')
                and #((memory.get('storage') or {}).food or {})==0
                and rows[1].retryClock==memory.get('fixture_seed_deadline')
                and rows[1].materials.wheat_seeds.needed==2 and rows[1].materials.wheat_seeds.used==0
                """);
            h.assertTrue("true".equals(receipt), "the requested farm receipt did not reconcile: " + receipt);
            if (!anotherFarm) h.assertTrue("true".equals(WayfolkTests.lua(name,
                "return #memory.get('requests')==2 and #memory.get('farm_plots')==1")),
                "the single farm request created other work");
            for (int dx = -1; dx <= 1; dx++) for (int dz = -1; dz <= 1; dz++) {
                var cell = field.offset(dx, 0, dz);
                h.assertBlockPresent(dx == 0 && dz == 0 ? Blocks.TORCH : Blocks.WHEAT, cell);
                if (dx != 0 || dz != 0) h.assertBlockPresent(Blocks.FARMLAND, cell.below());
            }
            h.assertBlockPresent(Blocks.WATER, water);
            if (!anotherFarm) h.assertTrue(ItemStack.matches(lightStock.getItem(1), new ItemStack(Items.TORCH, 23))
                && WayfolkTests.count(name, Items.TORCH) == 4,
                "the farm must use exactly one ordinary torch from the unlabeled chest");
            int picked = bot.getStats().getValue(Stats.ITEM_PICKED_UP.get(Items.WHEAT_SEEDS));
            int planted = bot.getStats().getValue(Stats.ITEM_USED.get(Items.WHEAT_SEEDS));
            h.assertTrue(planted == 8 && seedChest.getItem(1).getCount()+WayfolkTests.count(name,Items.WHEAT_SEEDS)==7+picked,
                "eight seeds were not conserved across reload and " + picked + " vanilla pickups");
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
            if (anotherFarm) {
                firstChecked[0] = true;
                seedChest.getItem(1).grow(8);
                seedChest.setChanged();
                h.assertTrue(false,"first farm complete; observing the independent second goal");
            }
            WayfolkTests.despawn(h, name);
            owner.connection.disconnect(Component.literal("isolated test complete"));
        });
    }
}
