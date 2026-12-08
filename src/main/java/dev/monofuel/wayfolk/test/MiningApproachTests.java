package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Queries;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.AABB;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_mining_approach")
@PrefixGameTestTemplate(false)
public class MiningApproachTests {
    @GameTest(template = "empty16", timeoutTicks = 600, batch = "ore_pickup_stance")
    public static void collectsOreFromBesideAOneBlockHighPocket(GameTestHelper h) {
        WayfolkTests.floor(h);
        var pocket = new BlockPos(8, 1, 8);
        var roof = pocket.above();
        h.setBlock(roof, Blocks.STONE);
        var at = h.absolutePos(pocket);
        var ore = new ItemEntity(h.getLevel(), at.getX() + .5, at.getY(), at.getZ() + .5, new ItemStack(Items.RAW_IRON));
        ore.setDeltaMovement(Vec3.ZERO);
        h.getLevel().addFreshEntity(ore);
        var outside = fixtureLogDrop(h, 14.5, 14.5, 1);
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 8), WayfolkTests.normalPolicy("wait") + """
            local reached=nativePickupStanceReached
            nativePickupStanceReached=function(actor,spot)
              local ok=reached(actor,spot)
              if ok then memory.set('fixture_grounded_stance',spot) end
              return ok
            end
            jobs.register('fixture_ore_pocket',function()
              local finished=mining.collect({x=%d,y=%d,z=%d},{raw_iron=true})
              memory.set('fixture_ore_pocket',finished and 'complete' or 'incomplete')
              return finished
            end)
            function update()
              if not tasks.current() and not memory.get('fixture_ore_pocket') then jobs.start('fixture_ore_pocket') end
              tasks.step()
            end
            """.formatted(at.getX(), at.getY(), at.getZ()));
        h.onEachTick(() -> {
            var result = WayfolkTests.lua(name, "return memory.get('fixture_ore_pocket')");
            if (!result.equals("complete") && !result.equals("incomplete")) return;
            h.assertTrue(result.equals("complete") && !ore.isAlive() && WayfolkTests.count(name, Items.RAW_IRON) == 1,
                "the real ore under the low ceiling was not collected");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('fixture_grounded_stance')~=nil")),
                "the low pocket did not exercise the alternative grounded stance");
            h.assertTrue(outside.isAlive() && outside.getItem().getCount() == 1, "pickup moved unrelated stock");
            h.assertBlockPresent(Blocks.STONE, roof);
            h.assertBlockPresent(Blocks.AIR, pocket);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    @GameTest(templateNamespace = "wayfolk_drop_pickup", template = "empty16", timeoutTicks = 560)
    public static void collectsReachableLogsWhenTheNearestDropIsSealed(GameTestHelper h) {
        WayfolkTests.floor(h);
        var center = new BlockPos(6, 1, 8);
        for (int x = 5; x <= 7; x++) for (int z = 7; z <= 9; z++) for (int y = 1; y <= 4; y++) {
            if (x != 6 || z != 8 || y == 4) h.setBlock(x, y, z, Blocks.STONE);
        }
        var enclosed = fixtureLogDrop(h, 6.5, 8.5, 2);
        var reachable = fixtureLogDrop(h, 10.125, 4.55, 2);
        var outside = fixtureLogDrop(h, 14.5, 14.5, 1);
        var source = h.absolutePos(center);
        var name = WayfolkTests.spawn(h, new BlockPos(2, 1, 8), WayfolkTests.normalPolicy("wait") + """
            jobs.register('fixture_pickup',function()
              local finished=collectDrops(7,200,{oak_log=true},{x=%d+.5,z=%d+.5})
              memory.set('fixture_pickup_result',finished and 'complete' or 'incomplete')
              return finished
            end)
            function update()
              if not tasks.current() and not memory.get('fixture_pickup_result') then jobs.start('fixture_pickup') end
              tasks.step()
            end
            """.formatted(source.getX(), source.getZ()));
        h.onEachTick(() -> {
            var result = WayfolkTests.lua(name, "return memory.get('fixture_pickup_result')");
            if (!result.equals("complete") && !result.equals("incomplete")) return;
            var logs = WayfolkTests.count(name, Items.OAK_LOG);
            org.slf4j.LoggerFactory.getLogger(MiningApproachTests.class).info(
                "pickup fixture native={} result={} carried={} sealed={} reachable={} distant={}",
                ReloadCoordinator.status().get("buildId").getAsString(), result, logs,
                enclosed.isAlive(), reachable.isAlive(), outside.isAlive());
            h.assertTrue(!reachable.isAlive() && logs == 2,
                "the sealed drop prevented collection of the reachable logs, carried=" + logs);
            h.assertTrue(result.equals("incomplete") && enclosed.isAlive() && enclosed.getItem().getCount() == 2
                && outside.isAlive() && outside.getItem().getCount() == 1,
                "pickup claimed completion or moved the sealed or distant logs");
            h.assertBlockPresent(Blocks.STONE, center.west());
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    @GameTest(templateNamespace = "wayfolk_drop_pickup", template = "empty16", timeoutTicks = 560)
    public static void goesForOtherLogsWhenAReachedDropCannotBePickedUp(GameTestHelper h) {
        WayfolkTests.floor(h);
        var stationary = fixtureLogDrop(h, 5.5, 8.5, 1);
        stationary.setPickUpDelay(Short.MAX_VALUE);
        var reachable = fixtureLogDrop(h, 10.654, 8.948, 2);
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 8), WayfolkTests.normalPolicy("wait") + """
            jobs.register('fixture_stationary_pickup',function()
              local x,z=me.x,me.z
              local complete=collectDrops(8,200,{oak_log=true},{x=x,z=z})
              memory.set('fixture_stationary_pickup',complete and 'complete' or 'incomplete')
              return complete
            end)
            function update()
              if not tasks.current() and not memory.get('fixture_stationary_pickup') then jobs.start('fixture_stationary_pickup') end
              tasks.step()
            end
            """);
        h.onEachTick(() -> {
            var result = WayfolkTests.lua(name, "return memory.get('fixture_stationary_pickup')");
            if (!result.equals("complete") && !result.equals("incomplete")) return;
            int count = WayfolkTests.count(name, Items.OAK_LOG);
            h.assertTrue(result.equals("incomplete") && count == 2 && !reachable.isAlive()
                && stationary.isAlive() && stationary.getItem().getCount() == 1,
                "reached an uncollectible log and left reachable wood behind; carried=" + count + "; result=" + result);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    @GameTest(templateNamespace = "wayfolk_crowded_pickup", template = "empty16", timeoutTicks = 560)
    public static void aCrowdedSnapshotDoesNotHideTheRequestedLooseLogs(GameTestHelper h) {
        WayfolkTests.floor(h);
        var litter = putPickupClutter(h, 3.5, 5.5);
        var recovered = fixtureLogDrop(h, 10.654, 8.948, 2);
        var outside = fixtureLogDrop(h, 14.5, 14.5, 1);
        var source = h.absolutePos(new BlockPos(8, 1, 8));
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 8), WayfolkTests.normalPolicy("wait") + """
            jobs.register('fixture_crowded_pickup',function()
              if dropsComplete then return false end
              for _,drop in ipairs(drops) do assert(drop.item~='oak_log','fixture log is already visible') end
              local finished=collectDrops(4,200,{oak_log=true},{x=%d+.5,z=%d+.5})
              memory.set('fixture_crowded_pickup',finished and 'complete' or 'incomplete')
              return finished
            end)
            function update()
              if not tasks.current() and not memory.get('fixture_crowded_pickup') then jobs.start('fixture_crowded_pickup') end
              tasks.step()
            end
            """.formatted(source.getX(), source.getZ()));
        h.onEachTick(() -> {
            var result = WayfolkTests.lua(name, "return memory.get('fixture_crowded_pickup')");
            if (!result.equals("complete") && !result.equals("incomplete")) return;
            var count = WayfolkTests.count(name, Items.OAK_LOG);
            h.assertTrue(result.equals("complete") && count == 2 && !recovered.isAlive(),
                "crowded pickup returned " + result + " with " + count + " of 2 logs recovered");
            h.assertTrue(outside.isAlive() && outside.getItem().getCount() == 1
                && litter.stream().allMatch(ItemEntity::isAlive)
                && WayfolkTests.count(name, Items.STICK) == 0, "pickup moved unrelated items");
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    static java.util.List<ItemEntity> putPickupClutter(GameTestHelper h, double x, double z) {
        var litter = new java.util.ArrayList<ItemEntity>();
        for (int i = 0; i < 18; i++) {
            var at = h.absoluteVec(new Vec3(x + .1 * (i % 3), 1, z + .1 * (i / 3)));
            var stack = new ItemStack(Items.STICK);
            stack.setHoverName(Component.literal("Fixture marker " + i));
            var drop = new ItemEntity(h.getLevel(), at.x, at.y, at.z, stack);
            drop.setDeltaMovement(Vec3.ZERO);
            drop.setNoGravity(true);
            drop.setPickUpDelay(Short.MAX_VALUE);
            h.getLevel().addFreshEntity(drop);
            litter.add(drop);
        }
        return litter;
    }

    private static ItemEntity fixtureLogDrop(GameTestHelper h, double x, double z, int count) {
        var point = h.absoluteVec(new Vec3(x, 1, z));
        var drop = new ItemEntity(h.getLevel(), point.x, point.y, point.z, new ItemStack(Items.OAK_LOG, count));
        drop.setDeltaMovement(Vec3.ZERO);
        drop.setNoGravity(true);
        h.getLevel().addFreshEntity(drop);
        return drop;
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "local_walking_recovery")
    public static void localRecoveryWalksAroundAWallAndUpToSnow(GameTestHelper h) {
        walkAroundWallToSnow(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "surveyed_walking_recovery")
    public static void surveyedRecoveryWalksAroundAWallAndUpToSnow(GameTestHelper h) {
        walkAroundWallToSnow(h, true);
    }

    private static void walkAroundWallToSnow(GameTestHelper h, boolean surveyed) {
        WayfolkTests.floor(h);
        for (int x = 2; x <= 10; x++) for (int z = 4; z <= 12; z++) {
            for (int y = 1; y <= 4; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int z = 7; z <= 9; z++) for (int y = 1; y <= 2; y++) h.setBlock(5, y, z, Blocks.STONE);
        for (int x = 6; x <= 9; x++) for (int z = 6; z <= 10; z++) h.setBlock(x, 1, z, Blocks.STONE);
        var snow = new BlockPos(8, 2, 8);
        h.setBlock(snow, Blocks.SNOW);
        var target = h.absolutePos(snow);
        String action = surveyed ? """
              local reached=surveyRouteTo(%d+.5,%d+.5,.2,tick+380)
              memory.set('fixture_walk_result',reached and 'reached' or 'blocked')
              return reached
            """.formatted(target.getX(), target.getZ()) : """
              local x,z=%d+.5,%d+.5
              local waypoint
              for _=1,380 do
                if distanceTo(x,z)<.28 and me.onGround and me.y>=%d then
                  memory.set('fixture_walk_result','reached')
                  return true
                end
                local moving
                moving,waypoint=stepAlong(x,z,waypoint)
                if not moving then break end
                coroutine.yield()
              end
              memory.set('fixture_walk_result','blocked')
              return false
            """.formatted(target.getX(), target.getZ(), target.getY());
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 8), WayfolkTests.normalPolicy("wait") + """
            jobs.register('fixture_local_walk',function()
            %s
            end)
            function update()
              if not tasks.current() and not memory.get('fixture_walk_result') then jobs.start('fixture_local_walk') end
              tasks.step()
            end
            """.formatted(action));
        var actor = Folks.get(name);
        int firstWallZ = h.absolutePos(new BlockPos(5, 1, 7)).getZ();
        boolean[] detoured = {false};
        h.onEachTick(() -> detoured[0] |= actor.getZ() < firstWallZ || actor.getZ() > firstWallZ + 3);
        h.succeedWhen(() -> {
            var result = WayfolkTests.lua(name, "memory.get('fixture_walk_result')");
            if (result.equals("blocked")) h.fail("local recovery could not reach the snow-covered ledge from " + actor.position());
            h.assertTrue(result.equals("reached") && detoured[0] && actor.onGround()
                && actor.blockPosition().equals(target), "the actor did not actually detour and reach the ledge");
            if (surveyed) {
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local m=memory.get('navigation_metrics')
                    return m and m.surveys==1 and m.lastRawSteps>m.lastLegs and m.lastLegs>1
                    """)), "walking the observed route did not combine its straight runs");
            }
            h.assertBlockPresent(Blocks.STONE, new BlockPos(5, 2, 8));
            h.assertBlockPresent(Blocks.SNOW, snow);
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=2200)
    public static void privateIronGoalDetoursAndResumes(GameTestHelper h) {
        ironGoal(h, false);
    }

    @GameTest(template="empty16",timeoutTicks=2200,batch="named_mine_delivery")
    public static void privateIronGoalUsesTheExactLabeledChest(GameTestHelper h) {
        ironGoal(h, true);
    }

    @GameTest(templateNamespace="wayfolk_explicit_mining_tool",template="empty16",timeoutTicks=2500)
    public static void explicitMineCraftsItsPickWithoutSpendingAnotherRequestsStock(GameTestHelper h) {
        explicitMineWithToolPreparation(h, false, false);
    }

    @GameTest(templateNamespace="wayfolk_explicit_mining_tool",template="empty16",timeoutTicks=4600,batch="explicit_quarry")
    public static void explicitMineQuarriesStoneForItsPickAndReturns(GameTestHelper h) {
        explicitMineWithToolPreparation(h, true, false);
    }

    @GameTest(templateNamespace="wayfolk_explicit_mining_tool",template="empty16",timeoutTicks=3000,batch="explicit_mine_old_stock")
    public static void explicitMineKeepsLooseOreSeparateFromFreshOre(GameTestHelper h) {
        explicitMineWithToolPreparation(h, false, true);
    }

    private static void explicitMineWithToolPreparation(GameTestHelper h, boolean quarry, boolean oldGround) {
        WayfolkTests.floor(h);
        var ore = new BlockPos(10,1,8);
        var destination = new BlockPos(5,1,10);
        var stone = new BlockPos(10,1,12);
        if (quarry) for (int y = 0; y < 3; y++) h.setBlock(stone.above(y), Blocks.STONE);
        h.setBlock(ore, Blocks.IRON_ORE);
        h.setBlock(new BlockPos(6,1,7), Blocks.CRAFTING_TABLE);
        h.setBlock(destination, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Blue Crate");
        var at = h.absolutePos(ore);
        ItemEntity oldDrop = null;
        if (oldGround) {
            oldDrop = new ItemEntity(h.getLevel(), at.getX() + 3.5, at.getY(), at.getZ() + .5,
                new ItemStack(Items.RAW_IRON, 3));
            oldDrop.setDeltaMovement(Vec3.ZERO);
            oldDrop.setNoGravity(true);
            h.getLevel().addFreshEntity(oldDrop);
        }
        var looseOre = oldDrop;
        String message = "Mine one raw iron at %d %d %d and put it in Blue Crate.".formatted(at.getX(), at.getY(), at.getZ());
        String ownerName = quarry ? "QuarryToolOwner" : oldGround ? "LooseIronOwner" : "MineToolOwner";
        var owner = NewOwnerWoodTests.player(h, ownerName, new BlockPos(3,1,9));
        String actor = owner.getUUID().toString();
        var name = WayfolkTests.spawn(h, new BlockPos(4,1,7), OrdinaryCraftSupplyTests.requestPolicy("mine_ore",
            "{items={{item='raw_iron',count=1}},destination='Blue Crate'}"));
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        inventory.setItem(0, new ItemStack(Items.COBBLESTONE, quarry ? 2 : 5));
        inventory.setItem(1, new ItemStack(Items.STICK, quarry ? 6 : 4));
        if (quarry) inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, 3));
        var named = new ItemStack(Items.COBBLESTONE, 2);
        named.setHoverName(Component.literal("Keepsake cobblestone"));
        inventory.setItem(2, named.copy());
        BlockPos[] returnSupport = {null};
        boolean[] observedOldGround = {false};
        h.runAfterDelay(3, () -> {
            var server = h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
            WayfolkTests.lua(name, """
                local clock=wallClock()+5000;memory.set('fixture_clock',clock);memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',actor='%s',recipient='%s',
                  blockedAt=tick,retryAt=tick+100000,retryClock=clock,retryClockTick=tick+100000,
                  outputs={{item='stone_hoe',count=1,delivered=0,ingredientReserve={cobblestone=2,stick=2}}}}})
                """.formatted(actor, actor));
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });
        h.onEachTick(() -> {
            if (looseOre != null && !observedOldGround[0] && "true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[2];local p=r and r.active
                return p and p.phase=='preexisting' and p.expected.raw_iron==3 or false
                """))) {
                h.assertTrue(looseOre.isAlive() && looseOre.getItem().getCount() == 3,
                    "the pre-existing receipt did not observe the original three loose iron");
                observedOldGround[0] = true;
            }
            if (quarry && returnSupport[0] == null) {
                String[] position = WayfolkTests.lua(name, """
                    local r=(memory.get('requests') or {})[2]
                    local t=r and r.toolPreparation
                    local p=t and t.toolAcquisition and t.toolAcquisition.returnTo
                    return p and (math.floor(p.x)..','..(math.floor(p.y+.05)-1)..','..math.floor(p.z))
                    """).split(",");
                if (position.length == 3) {
                    returnSupport[0] = new BlockPos(Integer.parseInt(position[0]), Integer.parseInt(position[1]),
                        Integer.parseInt(position[2]));
                }
            }
            if ("blocked".equals(WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status"))) {
                h.fail("explicit mining request is blocked: " + WayfolkTests.lua(name, "return memory.get('requests')[2].error")
                    + "; ore intact=" + h.getBlockState(ore).is(Blocks.IRON_ORE)
                    + "; stone picks=" + WayfolkTests.count(name, Items.STONE_PICKAXE)
                    + "; observed quarry untouched=" + h.getBlockState(stone.above()).is(Blocks.STONE));
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests') or {};local other,r=rows[1],rows[2]
                if not r or r.status~='done' then return false end
                local reserve=other.outputs[1].ingredientReserve
                return r.id==2 and not r.autoDiscover and r.actor=='%s' and r.recipient=='%s'
                  and r.target.x==%d and r.target.y==%d and r.target.z==%d and r.count==1
                  and r.requestedDestination=='Blue Crate' and r.minedBlocks==1 and r.stored.raw_iron==1
                  and other.status=='blocked' and other.retryClock==memory.get('fixture_clock')
                  and reserve.cobblestone==2 and reserve.stick==2 and other.outputs[1].delivered==0
                """.formatted(actor, actor, at.getX(), at.getY(), at.getZ()))), "the original explicit order or waiting receipt did not finish correctly");
            h.assertBlockPresent(Blocks.AIR, ore);
            h.assertTrue(WayfolkTests.stored(h, destination, Items.RAW_IRON) == 1, "the named destination did not receive one fresh iron");
            if (looseOre != null) {
                h.assertTrue(observedOldGround[0] && !looseOre.isAlive() && WayfolkTests.count(name, Items.RAW_IRON) == 3,
                    "the three pre-existing iron did not remain carried separately");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[2]
                    return r.original.raw_iron==0 and r.preexisting.raw_iron==3 and r.yield.raw_iron==1
                        and #r.cells==1 and r.active==nil
                    """)), "old loose stock added a cut or changed the fresh yield");
                System.out.println("PASS three old loose raw iron retained separately and one fresh iron delivered to Blue Crate");
            }
            h.assertTrue(inventory.items.stream().anyMatch(stack -> stack.is(Items.STONE_PICKAXE) && stack.getDamageValue() == 1),
                "the new stone pick did not make the physical cut");
            if (quarry) {
                h.assertTrue(returnSupport[0] != null && h.getLevel().getBlockState(returnSupport[0]).is(Blocks.STONE),
                    "the quarry removed the mine's original return floor");
                h.assertTrue(inventory.items.stream().anyMatch(stack -> stack.is(Items.WOODEN_PICKAXE) && stack.getDamageValue() == 3)
                    && WayfolkTests.count(name, Items.OAK_PLANKS) == 0,
                    "the wooden tool did not extract three fresh stone blocks for the original mine");
            }
            h.assertTrue(WayfolkTests.count(name, Items.COBBLESTONE) == 4 && WayfolkTests.count(name, Items.STICK) == 2
                && ItemStack.matches(inventory.getItem(2), named), "named or reserved recipe stock changed");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    private static void ironGoal(GameTestHelper h, boolean named) {
        WayfolkTests.floor(h);
        for(int x=4;x<=10;x++) for(int y=1;y<=3;y++) {
            h.setBlock(x,y,5,Blocks.STONE);
            h.setBlock(x,y,7,Blocks.STONE);
        }
        var ore=new BlockPos(7,1,6);
        var nearest=new BlockPos(2,1,4);
        var chestAt=named ? new BlockPos(12,1,4) : nearest;
        var protectedFloor=new BlockPos(4,0,6);
        h.setBlock(ore,Blocks.IRON_ORE);
        h.setBlock(chestAt,Blocks.CHEST);
        if (named) {
            h.setBlock(nearest,Blocks.CHEST);
            NewOwnerWoodTests.label(h,chestAt,"Blue Crate");
        }
        h.setBlock(protectedFloor,Blocks.POLISHED_ANDESITE);
        var chest=(Container)h.getBlockEntity(chestAt);
        chest.setItem(0,new ItemStack(Items.OAK_PLANKS,8));
        var owner=NewOwnerWoodTests.player(h,"Mr"+Long.toString(System.nanoTime()%1000000,36),new BlockPos(1,1,9));
        String message=named ? "Mine one raw iron and put it in the chest labeled Blue Crate." : "Mine one raw iron";
        String policy=OrdinaryCraftSupplyTests.requestPolicy("mine_ore",
            "{items={{item='raw_iron',count=1}},destination='" + (named ? "Blue Crate" : "") + "'}");
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,6),policy);
        var folk=Folks.get(name);
        var personal=new ItemStack(Items.RAW_IRON,2);personal.setHoverName(Component.literal("Keep personal raw iron"));
        folk.getInventory().setItem(0,new ItemStack(Items.RAW_IRON,2));
        folk.getInventory().setItem(1,personal.copy());
        folk.getInventory().setItem(9,new ItemStack(Items.IRON_PICKAXE));
        var personalPick = new ItemStack(Items.IRON_PICKAXE);
        personalPick.setHoverName(Component.literal("Keep this personal pickaxe"));
        if (named) {
            for (int slot = 2; slot < 8; slot++) folk.getInventory().setItem(slot, new ItemStack(Items.DIRT));
            folk.getInventory().setItem(8, personalPick.copy());
        }
        var target=h.absolutePos(ore);
        var pastOre=h.absolutePos(new BlockPos(10,1,6));
        String actor=owner.getUUID().toString();
        boolean[] sent={false},detoured={false},reachedEast={false},reload={false};
        int generation=ReloadCoordinator.generation();
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var unrestricted=path(folk,pastOre,null);
            h.assertTrue(standsOn(unrestricted,target),"the short vanilla path did not exercise the ore step");
            var excluded=path(folk,pastOre,target);
            h.assertTrue(!standsOn(excluded,target),"the calculated detour still stands on the ore");
            var chestPos=h.absolutePos(chestAt);
            var floorPos=h.absolutePos(protectedFloor);
            WayfolkTests.lua(name,(named ? "" : StorageMemoryFixture.hint("metals", chestPos))+
                "memory.set('settlement',{schema=1,roads={},buildings={existing={footprint={x0="+floorPos.getX()+",x1="+floorPos.getX()+
                ",z0="+floorPos.getZ()+",z1="+floorPos.getZ()+"}}}});"+
                "local clock=wallClock()+5000;memory.set('fixture_clock',clock);memory.set('request_sequence',34);"+
                "memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+
                "',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=clock,retryClockTick=tick+100000,"+
                "outputs={{item='oak_planks',count=8,delivered=0}}}})");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),message,actor);
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0]) return;
            h.assertTrue(!(folk.onGround() && folk.blockPosition().below().equals(target)),"the companion stood on its mining target");
            if(h.getLevel().getBlockState(target).is(Blocks.IRON_ORE)) {
                var relative=h.relativeVec(folk.position());
                detoured[0]|=Math.abs(relative.z-6.5)>1.5;
                reachedEast[0]|=relative.x>8 && Math.abs(relative.z-6.5)<0.4;
            }
            var state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked")) h.fail("ordinary raw iron goal blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            var cutStage = WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[2];local s=r and r.discovery and r.discovery.step
                local cut=s and s.cut
                if cut and cut.stage=='breaking' and me.mining>0 and cut.toolSlot==2 then return 'live_swing' end
                return cut and cut.stage
                """);
            if (!reload[0] && cutStage.equals(named ? "pickup" : "live_swing")) {
                if (named) {
                    var fresh = h.getLevel().getEntitiesOfClass(ItemEntity.class, new AABB(target).inflate(2),
                        item -> item.getItem().is(Items.RAW_IRON) && item.getItem().getCount() == 1);
                    h.assertTrue(h.getLevel().getBlockState(target).isAir() && fresh.size() == 1
                        && WayfolkTests.count(name, Items.RAW_IRON) == 4, "reload did not catch the real uncollected ore");
                } else {
                    h.assertBlockPresent(Blocks.IRON_ORE, ore);
                    var cuttingPick = folk.getInventory().getItem(2);
                    h.assertTrue(cuttingPick.is(Items.IRON_PICKAXE) && cuttingPick.getDamageValue() == 0,
                        "the original bag pick was changed before the interrupted swing");
                }
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),
                    "mining recovery reload did not start");
                reload[0] = true;
            }
        });
        h.succeedWhen(()->{
            h.assertTrue(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status=='done' or false").equals("true"),
                "private iron goal unfinished");
            h.assertTrue(detoured[0]&&reachedEast[0]&&reload[0]&&WayfolkTests.reloaded(h,folk,generation),"actual detour, east stance or reload missing");
            int sentElsewhere=named ? WayfolkTests.stored(h,nearest,Items.RAW_IRON) : 0;
            h.assertTrue(chest.countItem(Items.RAW_IRON)==1 && chest.countItem(Items.OAK_PLANKS)==8 && sentElsewhere==0,
                "selected chest got "+chest.countItem(Items.RAW_IRON)+" raw iron; the nearer unrelated chest got "+sentElsewhere);
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,personal)).mapToInt(ItemStack::getCount).sum()==2
                && WayfolkTests.count(name,Items.RAW_IRON)==4,"original plain or named raw iron changed");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&s.getDamageValue()==1),"single observed tool use missing");
            var tool = folk.getInventory().getItem(named ? 8 : 2);
            h.assertTrue(tool.is(Items.IRON_PICKAXE) && !tool.hasCustomHoverName() && tool.getDamageValue() == 1,
                "the physical cut did not use the ordinary bag pick in the expected hotbar slot");
            h.assertTrue(named ? ItemStack.matches(folk.getInventory().getItem(9), personalPick)
                : folk.getInventory().getItem(9).isEmpty(), "the bag did not retain the exact hotbar swap result");
            h.assertBlockPresent(Blocks.AIR,ore);
            h.assertBlockPresent(Blocks.POLISHED_ANDESITE,protectedFloor);
            h.assertTrue(WayfolkTests.lua(name,"""
                local other,r=table.unpack(memory.get('requests'))
                local a=r.discovery
                return r.id==35 and r.autoDiscover and r.item=='raw_iron' and r.count==1
                  and r.source.text=='%s' and r.original.raw_iron==2
                  and r.minedBlocks==1 and r.yield.raw_iron==1 and r.stored.raw_iron==1
                  and a.returned and a.step.cut==nil and memory.get('__transfer')==nil
                  and other.retryClock==memory.get('fixture_clock') and other.outputs[1].delivered==0
                """.formatted(message)).equals("true"),"goal, custody or other request clock changed");
            h.assertTrue(WayfolkTests.lua(name,"return memory.get('requests')[2].recipient").equals(actor),"private recipient changed");
            var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var saved = signals.getAsJsonArray("requests").get(1).getAsJsonObject();
            var discovery = saved.getAsJsonObject("discovery");
            h.assertTrue(saved.get("recipient").getAsString().equals(actor)
                && saved.getAsJsonObject("stored").get("raw_iron").getAsInt() == 1
                && discovery.get("returned").getAsBoolean()
                && discovery.getAsJsonObject("step").get("breaks").getAsInt() == 1
                && discovery.getAsJsonObject("travel").getAsJsonObject("edges").size() > 0,
                "typed observation lost the actual mined receipt or confirmed route");
            if (named) {
                var p=saved.getAsJsonObject("destinations").getAsJsonObject("raw_iron");
                var at=h.absolutePos(chestAt);
                h.assertTrue(saved.has("requestedDestination") && saved.get("requestedDestination").getAsString().equals("Blue Crate")
                    && p.get("x").getAsInt()==at.getX() && p.get("y").getAsInt()==at.getY() && p.get("z").getAsInt()==at.getZ(),
                    "the exact destination is missing from the typed receipt");
                System.out.println("PASS fresh raw iron recovered after post-cut native reload and delivered to Blue Crate");
            } else {
                System.out.println("PASS actual mid-cut native reload with the ordinary bag pick and one delivered iron");
            }
            System.out.println("PASS companion private iron detour, actual reload, exact fresh break and storage, protected floor and old stock retained");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }

    private static JsonObject path(FolkPlayer folk,BlockPos target,BlockPos excluded) {
        var args=new JsonObject();
        args.addProperty("x",target.getX()+0.5);args.addProperty("z",target.getZ()+0.5);
        args.addProperty("targetY",target.getY());args.addProperty("radius",0.2);
        if(excluded!=null) {
            var support=new JsonObject();
            support.addProperty("x",excluded.getX());support.addProperty("y",excluded.getY());support.addProperty("z",excluded.getZ());
            args.add("avoidSupport",support);
        }
        var result=JsonParser.parseString(Queries.walkingPath(folk,args.toString())).getAsJsonObject();
        if(!result.get("ok").getAsBoolean()||!result.get("reached").getAsBoolean()) throw new AssertionError("fixture path unavailable: "+result);
        return result;
    }

    private static boolean standsOn(JsonObject path,BlockPos ore) {
        for(var entry:path.getAsJsonArray("nodes")) {
            var node=entry.getAsJsonObject();
            if(node.get("x").getAsDouble()==ore.getX()+0.5 && node.get("y").getAsDouble()==ore.getY()+1
                && node.get("z").getAsDouble()==ore.getZ()+0.5) return true;
        }
        return false;
    }
}
