package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_structure_bootstrap")
@PrefixGameTestTemplate(false)
public class StructureBootstrapTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void privatePyramidMakesItsFirstToolAndMinesItsOwnStone(GameTestHelper h) {
        privatePyramid(h, false);
    }

    @GameTest(templateNamespace = "wayfolk_crowded_quarry", template = "empty64x16", timeoutTicks = 6000)
    public static void privatePyramidStillMinesFreshStoneAroundUnrelatedDrops(GameTestHelper h) {
        privatePyramid(h, false, true);
    }

    static void privatePyramid(GameTestHelper h, boolean fromStorage) {
        privatePyramid(h, fromStorage, false);
    }

    private static void privatePyramid(GameTestHelper h, boolean fromStorage, boolean crowded) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        // Keep the isolated fixture dry even when the surrounding terrain
        // contains fluid. The perimeter is outside the work and walking area.
        for (int x = -1; x <= 27; x++) for (int z = -1; z <= 16; z++) {
            boolean edge = x == -1 || x == 27 || z == -1 || z == 16;
            h.setBlock(x, 0, z, edge ? Blocks.BEDROCK : Blocks.GRASS_BLOCK);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, edge || y == 8 ? Blocks.BEDROCK : Blocks.AIR);
        }
        var quarry = new ArrayList<BlockPos>();
        for (int x = 2; x <= 11; x++) for (int z = 2; z <= 5; z++) for (int y = 1; y <= 2; y++) {
            var cell = new BlockPos(x, y, z);
            quarry.add(cell);
            h.setBlock(cell, Blocks.STONE);
        }
        var litter = crowded ? MiningApproachTests.putPickupClutter(h, 10.5, 6.1)
            : List.<ItemEntity>of();
        var root = new BlockPos(11, 1, 12);
        var supply = new BlockPos(8, 1, 11);
        var namedPlanks = new ItemStack(Items.OAK_PLANKS, 4);
        namedPlanks.setHoverName(Component.literal("Keep this labeled stack"));
        var namedSticks = new ItemStack(Items.STICK, 3);
        namedSticks.setHoverName(Component.literal("Keep these sticks"));
        if (fromStorage) {
            h.setBlock(supply, Blocks.CHEST);
            var chest = (Container) h.getBlockEntity(supply);
            chest.setItem(0, namedPlanks.copy());
            chest.setItem(1, new ItemStack(Items.OAK_PLANKS, 12));
            chest.setItem(2, new ItemStack(Items.STICK, 2));
            chest.setItem(3, namedSticks.copy());
        } else {
            for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
            for (int x = -1; x <= 1; x++) for (int z = -1; z <= 1; z++) {
                if (x != 0 || z != 0) h.setBlock(root.offset(x, 3, z), Blocks.OAK_LEAVES);
            }
            h.setBlock(root.above(4), Blocks.OAK_LEAVES);
        }
        var name = WayfolkTests.spawn(h, new BlockPos(12, 1, 8), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.build_structure)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending
                pending=nil
                on_agent_action(key,'build_structure',{items={{item='cobblestone',count=1}},
                  structure={shape='pyramid',width=5,height=3,depth=5}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var named = new ItemStack(Items.COBBLESTONE, 2);
        named.setHoverName(Component.literal("Keep this cobble"));
        inventory.setItem(0, named.copy());
        if (!fromStorage) inventory.setItem(1, new ItemStack(Items.OAK_SAPLING));
        inventory.setItem(2, new ItemStack(Items.IRON_INGOT, 2));
        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "BootstrapCheck"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var site = h.absoluteVec(new Vec3(13.5, 1, 8.5));
        owner.teleportTo(h.getLevel(), site.x, site.y, site.z, 0, 0);
        String message = "Build a cobblestone pyramid here.";
        h.runAfterDelay(3, () -> {
            WayfolkTests.lua(name, """
                local deadline=wallClock()+2400
                memory.set('fixture_other_deadline',deadline)
                memory.set('requests', {{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryClock=deadline,retryAt=tick+48000,retryClockTick=tick+48000,
                  outputs={{item='iron_shovel',count=1,ingredientReserve={iron_ingot=2%s}}}}})
                memory.set('request_sequence',1)
                """.formatted(fromStorage ? ",oak_planks=2" : ""));
            var stone = h.absolutePos(new BlockPos(11, 2, 5));
            WayfolkTests.lua(name, """
                jobs.register('fixture_bootstrap_observation',function()
                  local home={x=me.x,y=me.y,z=me.z}
                  local reached=goTo(%s,%s,.2,200,nil,%s)
                  local v=reached and inspectBlock(%d,%d,%d)
                  local observed=v and v.visible and goalSkills.resourceMatches('cobblestone',v,true)
                  local returned=goTo(home.x,home.z,.2,200,nil,home.y)
                  memory.set('fixture_bootstrap_observed',observed and returned and 'true' or
                    ('approach='..tostring(reached)..', visible='..tostring(v and v.visible)..
                      ', block='..tostring(v and v.block)..', return='..tostring(returned)))
                  return true
                end)
                jobs.start('fixture_bootstrap_observation',{})
                """.formatted(stone.getX()+.5, stone.getZ()+1.5, stone.getY()-1,
                    stone.getX(), stone.getY(), stone.getZ()));
        });
        boolean[] sent = {false};
        boolean[] restedBetweenBatches = {false};
        boolean[] retainedRouteRefusal = {false};
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (!sent[0]) {
                var proof = WayfolkTests.lua(name, "local v=memory.get('fixture_bootstrap_observed');return v==nil and 'pending' or tostring(v)");
                if (proof.equals("pending") || proof.equals("error: no snapshot yet")) return;
                h.assertTrue(proof.equals("true"), "the stone face must be observed and reachable: " + proof);
                server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " " + message);
                sent[0] = true;
                return;
            }
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (phase.equals("blocked")) {
                var reason = WayfolkTests.lua(name, "return memory.get('requests')[2].error");
                boolean batchRest = reason.equals("some cobblestone is ready at the building site; more exposed stone is still needed");
                boolean routeRefusal = reason.equals("the retained route endpoint was not actually reached");
                if (!batchRest && !routeRefusal) {
                    h.fail("private pyramid blocked: " + reason + "; fresh stone cuts=" +
                        quarry.stream().filter(p -> h.getBlockState(p).isAir()).count() +
                        "; root=" + h.getBlockState(root));
                }
                if ((batchRest && !restedBetweenBatches[0]) || (routeRefusal && !retainedRouteRefusal[0])) {
                    h.assertTrue("true".equals(WayfolkTests.lua(name, """
                        local r=memory.get('requests')[2]
                        local m=r.materials.cobblestone
                        return r.retryAt-r.blockedAt==600 and type(r.retryClock)=='number'
                          and m.mined>0 and m.mined<35 and (%s)
                        """.formatted(batchRest ? "m.structureAcquisition.returned" :
                        "m.structureAcquisition.step.sourceApproach ~= nil"))),
                        "the accepted job must retain its partial stone, route or return, and normal retry");
                    if (batchRest) restedBetweenBatches[0] = true;
                    if (routeRefusal) retainedRouteRefusal[0] = true;
                }
                return;
            }
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[2]
                local m=r and r.materials and r.materials.cobblestone
                local a=m and m.structureAcquisition
                return a and (m.mined or 0)>0 and not a.returned and not a.step.cut
                """))) {
                generation[0] = ReloadCoordinator.generation();
                server.saveEverything(true, false, true);
                ReloadCoordinator.request("native");
                return;
            }
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, folk, generation[0])) return;
            if (!phase.equals("done")) return;
            h.assertTrue(litter.stream().allMatch(ItemEntity::isAlive),
                "the structure request moved unrelated quarry items");
            h.assertTrue(generation[0] >= 0, "the same request must recover from an in-progress quarry reload");
            h.assertTrue(restedBetweenBatches[0], "expected the normal quarry work boundary before completing all 35");
            for (int y = 0; y < 3; y++) for (int x = 0; x < 5; x++) for (int z = 0; z < 5; z++) {
                var cell = new BlockPos(15+x, 1+y, 6+z);
                if (x >= y && x < 5-y && z >= y && z < 5-y) h.assertBlockPresent(Blocks.COBBLESTONE, cell);
                else h.assertBlockNotPresent(Blocks.COBBLESTONE, cell);
            }
            if (!fromStorage) {
                h.assertBlockPresent(Blocks.OAK_SAPLING, root);
                for (int y = 1; y < 4; y++) h.assertBlockNotPresent(Blocks.OAK_LOG, root.above(y));
            }
            var table = WayfolkTests.lua(name, """
                local p=memory.get('crafting_table')
                return p and p.x..','..p.y..','..p.z
                """).split(",");
            h.assertTrue(table.length == 3, "the crafted field table should be recorded");
            var tableCell = new BlockPos(Integer.parseInt(table[0]), Integer.parseInt(table[1]), Integer.parseInt(table[2]));
            var near = h.absolutePos(new BlockPos(14, 1, 5));
            var far = h.absolutePos(new BlockPos(20, 1, 11));
            h.assertTrue(tableCell.getX() < Math.min(near.getX(), far.getX()) || tableCell.getX() > Math.max(near.getX(), far.getX()) ||
                tableCell.getZ() < Math.min(near.getZ(), far.getZ()) || tableCell.getZ() > Math.max(near.getZ(), far.getZ()),
                "the crafted table must stay outside the accepted structure and approach boundary");
            h.assertTrue(h.getLevel().getBlockState(tableCell).is(Blocks.CRAFTING_TABLE), "the recorded field table must exist");
            int quarryCuts = (int) quarry.stream().filter(p -> h.getBlockState(p).isAir()).count();
            int pickWear = 0;
            for (int i = 0; i < 36; i++) {
                var stack = inventory.getItem(i);
                if (stack.is(Items.WOODEN_PICKAXE) && !stack.hasCustomHoverName()) pickWear += stack.getDamageValue();
            }
            h.assertTrue(quarryCuts == 35 && pickWear == 35, "expected 35 fresh quarry cuts and matching wooden pick wear, got " + quarryCuts + "/" + pickWear);
            h.assertTrue(ItemStack.matches(inventory.getItem(0), named) &&
                WayfolkTests.count(name, Items.COBBLESTONE) == 2 &&
                WayfolkTests.count(name, Items.IRON_INGOT) == 2, "named or reserved stock changed");
            if (fromStorage) {
                var chest = (Container) h.getBlockEntity(supply);
                h.assertTrue(ItemStack.matches(chest.getItem(0), namedPlanks) && ItemStack.matches(chest.getItem(3), namedSticks),
                    "the exact protected stacks must stay in the unlabeled chest");
                int carriedPlanks = WayfolkTests.count(name, Items.OAK_PLANKS);
                h.assertTrue(carriedPlanks >= 2 && carriedPlanks + chest.getItem(1).getCount() == 5 &&
                    WayfolkTests.count(name, Items.STICK) == 0 && chest.getItem(2).isEmpty(),
                    "the field table and pick must spend seven ordinary planks and exactly two sticks");
            } else {
                h.assertTrue(4 * WayfolkTests.count(name, Items.OAK_LOG) + WayfolkTests.count(name, Items.OAK_PLANKS) == 7 &&
                    WayfolkTests.count(name, Items.STICK) == 2, "the four logs must fund exactly one table and one wooden pick");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests')
                local o,r=rows[1],rows[2]
                local m=r.materials.cobblestone
                return #rows==2 and o.id==1 and o.status=='blocked' and o.outputs[1].ingredientReserve.iron_ingot==2
                  %s
                  and o.retryClock==memory.get('fixture_other_deadline')
                  and r.id==2 and r.material=='cobblestone' and r.structure.shape=='pyramid'
                  and r.structure.width==5 and r.structure.height==3 and r.structure.depth==5
                  and r.structurePlan.placed==35 and m.needed==35 and m.used==35 and m.fetched==0 and m.mined==35
                  and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s' and memory.get('__transfer')==nil
                """.formatted(fromStorage ? "and o.outputs[1].ingredientReserve.oak_planks==2" : "",
                    owner.getUUID(), owner.getUUID(), message))), "original private request or custody receipt changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkStructureBootstrap").info(
                "PASS private pyramid prepared wood from {}, crafted its first pick, mined and placed all 35 stones after reload (route refusal observed={})",
                fromStorage ? "unlabeled stock" : "a harvested and replanted oak", retainedRouteRefusal[0]);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
