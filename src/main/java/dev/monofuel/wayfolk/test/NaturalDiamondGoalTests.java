package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.ArrayList;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** A normal private mining order with real tool, furnace and ore work. */
@GameTestHolder("wayfolk_natural_diamond_goal")
@PrefixGameTestTemplate(false)
public class NaturalDiamondGoalTests {
    @GameTest(template = "empty64x16", timeoutTicks = 5200)
    public static void privateDiamondOrderMakesItsPickAndDeliversAllFour(GameTestHelper h) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x <= 22; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
            for (int y = 1; y <= 5; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        var iron = List.of(new BlockPos(8, 2, 3), new BlockPos(9, 2, 3), new BlockPos(10, 2, 3));
        var diamonds = List.of(new BlockPos(12, 2, 3), new BlockPos(13, 2, 3), new BlockPos(14, 2, 3), new BlockPos(15, 2, 3));
        var quarry = new ArrayList<BlockPos>();
        for (int x = 3; x <= 16; x++) for (int z = 2; z <= 3; z++) for (int y = 1; y <= 2; y++) {
            var cell = new BlockPos(x, y, z);
            if (iron.contains(cell)) h.setBlock(cell, Blocks.IRON_ORE);
            else if (diamonds.contains(cell)) h.setBlock(cell, Blocks.DIAMOND_ORE);
            else { h.setBlock(cell, Blocks.STONE); quarry.add(cell); }
        }
        var unstable = new BlockPos(17, 2, 3);
        h.setBlock(unstable, Blocks.DIAMOND_ORE);
        h.setBlock(unstable.above(), Blocks.SAND);
        var root = new BlockPos(11, 1, 9);
        for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
        for (int x = -1; x <= 1; x++) for (int z = -1; z <= 1; z++) {
            if (x != 0 || z != 0) h.setBlock(root.offset(x, 3, z), Blocks.OAK_LEAVES);
        }
        h.setBlock(root.above(4), Blocks.OAK_LEAVES);
        var destination = new BlockPos(5, 1, 11);
        h.setBlock(destination, Blocks.CHEST);
        var owner = NewOwnerWoodTests.player(h, "DiamondOwner", new BlockPos(4, 1, 12));
        String actor = owner.getUUID().toString();
        String message = "Mine four diamonds and put them in shared storage.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.mine_ore)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending
                pending=nil
                on_agent_action(key,'mine_ore',{name='',items={{item='diamond',count=4}}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var personal = new ItemStack(Items.DIAMOND, 2);
        personal.setHoverName(Component.literal("Keep named diamonds"));
        inventory.setItem(0, personal.copy());
        inventory.setItem(1, new ItemStack(Items.OAK_SAPLING));
        inventory.setItem(2, new ItemStack(Items.GOLD_INGOT, 2));
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            WayfolkTests.lua(name, """
                local deadline=wallClock()+2400
                memory.set('fixture_other_deadline',deadline)
                memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryAt=tick+48000,retryClock=deadline,retryClockTick=tick+48000,
                  outputs={{item='golden_sword',count=1,ingredientReserve={gold_ingot=2}}}}})
                """);
            var face = h.absolutePos(new BlockPos(10, 2, 3));
            var stone = h.absolutePos(new BlockPos(11, 2, 3));
            var gem = h.absolutePos(diamonds.get(0));
            WayfolkTests.lua(name, """
                jobs.register('fixture_diamond_observation',function()
                  local home={x=me.x,y=me.y,z=me.z}
                  local reached=goTo(%s,%s,.2,200,nil,%s)
                  local fe=reached and inspectBlock(%d,%d,%d)
                  local st=reached and inspectBlock(%d,%d,%d)
                  local gemFace=goTo(%s,%s,.2,200,nil,%s)
                  local di=gemFace and inspectBlock(%d,%d,%d)
                  local seen=fe and fe.visible and goalSkills.resourceMatches('raw_iron',fe,true)
                    and st and st.visible and goalSkills.resourceMatches('cobblestone',st,true)
                    and di and di.visible and goalSkills.resourceMatches('diamond',di,true)
                  local returned=goTo(home.x,home.z,.2,200,nil,home.y)
                  local function describe(v)
                    return v and v.block..'/'..tostring(v.visible)..'/'..
                      table.concat(v.oreKinds or {},',')..'/'..table.concat(v.oreDrops or {},',') or 'unavailable'
                  end
                  memory.set('fixture_diamond_observed',seen and returned and 'true' or
                    ('approach='..tostring(reached)..'; iron='..describe(fe)..'; stone='..describe(st)..
                      '; diamond='..describe(di)..'; return='..tostring(returned)))
                  return true
                end)
                jobs.start('fixture_diamond_observation',{})
                """.formatted(stone.getX()+.5, face.getZ()+1.5, face.getY()-1,
                    face.getX(), face.getY(), face.getZ(), stone.getX(), stone.getY(), stone.getZ(),
                    gem.getX()+.5, gem.getZ()+1.5, gem.getY()-1,
                    gem.getX(), gem.getY(), gem.getZ()));
        });
        boolean[] sent = {false};
        boolean[] sawHeldOre = {false};
        int[] cookingReload = {-1};
        int[] miningReload = {-1};
        h.onEachTick(() -> {
            if (!sent[0]) {
                var proof = WayfolkTests.lua(name, "local v=memory.get('fixture_diamond_observed');return v==nil and 'pending' or tostring(v)");
                if (proof.equals("pending") || proof.equals("error: no snapshot yet")) return;
                h.assertTrue(proof.equals("true"), "stone, iron and diamonds must all be visible on the ordinary reached face: " + proof);
                ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
                sent[0] = true;
                return;
            }
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            long stoneCuts = quarry.stream().filter(p -> h.getBlockState(p).isAir()).count();
            long ironCuts = iron.stream().filter(p -> h.getBlockState(p).isAir()).count();
            long diamondCuts = diamonds.stream().filter(p -> h.getBlockState(p).isAir()).count();
            if (phase.equals("blocked")) h.fail("private diamond mining blocked: " +
                WayfolkTests.lua(name, "local r=memory.get('requests')[2];return r.error") +
                "; physical cuts (stone/iron/diamond)=" + stoneCuts + "/" + ironCuts + "/" + diamondCuts);
            if (!sawHeldOre[0] && ironCuts > 0) {
                sawHeldOre[0] = "true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[2]
                    local w=r and r.toolPreparation
                    local a=w and w.toolAcquisition
                    return a and a.step.item=='raw_iron' and a.step.harvested>0 and not a.returned and w.reserve.raw_iron==3
                    """));
            }
            if (cookingReload[0] < 0) {
                var coordinates = WayfolkTests.lua(name, """
                    local b=storage.metalBatch('2:iron_pickaxe')
                    local f=b and b.owner==2 and b.remaining==3 and b.inputRemaining==0 and b.fuelRemaining==0 and b.furnace
                    if f then assert(b.fuel=='oak_planks' and b.fuelCount==2,'wrong ordinary field fuel') end
                    return f and (f.x..','..f.y..','..f.z)
                    """).split(",");
                if (coordinates.length == 3) {
                    var p = new BlockPos(Integer.parseInt(coordinates[0]), Integer.parseInt(coordinates[1]),
                        Integer.parseInt(coordinates[2]));
                    if (h.getLevel().getBlockEntity(p) instanceof FurnaceBlockEntity block &&
                        block.getItem(0).is(Items.RAW_IRON) && block.getItem(0).getCount() == 3 && block.getItem(2).isEmpty()) {
                        server.saveEverything(true, false, true);
                        cookingReload[0] = ReloadCoordinator.generation();
                        h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "cooking reload did not start");
                        return;
                    }
                }
            }
            if (cookingReload[0] >= 0 && !WayfolkTests.reloaded(h, folk, cookingReload[0])) return;
            if (miningReload[0] < 0 && "true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[2]
                local a=r and r.discovery
                return a and a.step.harvested==1 and not a.step.cut and not a.returned
                """))) {
                server.saveEverything(true, false, true);
                miningReload[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "mining reload did not start");
                return;
            }
            if (miningReload[0] >= 0 && !WayfolkTests.reloaded(h, folk, miningReload[0])) return;
            if (!phase.equals("done")) return;
            h.assertTrue(cookingReload[0] >= 0 && miningReload[0] > cookingReload[0], "both owned checkpoints must reload");
            h.assertTrue(sawHeldOre[0], "fresh prerequisite ore must stay reserved during its acquisition");
            h.assertTrue(stoneCuts == 11 && ironCuts == 3 && diamondCuts == 4, "the actual prerequisite and goal counts must match");
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            h.assertBlockPresent(Blocks.DIAMOND_ORE, unstable);
            h.assertBlockPresent(Blocks.SAND, unstable.above());
            h.assertTrue(WayfolkTests.stored(h, destination, Items.DIAMOND) == 4 &&
                ItemStack.matches(inventory.getItem(0), personal) && WayfolkTests.count(name, Items.DIAMOND) == 2 &&
                WayfolkTests.count(name, Items.GOLD_INGOT) == 2, "original diamond delivery or existing custody changed");
            h.assertTrue(inventory.items.stream().anyMatch(s ->
                s.is(Items.IRON_PICKAXE) && !s.hasCustomHoverName() && s.getDamageValue() == 4),
                "the newly crafted iron pick must account for all four diamond swings");
            var chest = h.absolutePos(destination);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local r=rows[2];local p=r.destinations.diamond
                return #rows==2 and rows[1].retryClock==memory.get('fixture_other_deadline')
                  and rows[1].outputs[1].ingredientReserve.gold_ingot==2
                  and r.kind=='mine_ore' and r.autoDiscover and r.item=='diamond' and r.count==4
                  and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and r.minedBlocks==4 and r.original.diamond==0 and r.yield.diamond==4 and r.stored.diamond==4
                  and r.discovery.returned and not r.discovery.step.cut and not r.toolPreparation
                  and p.x==%d and p.y==%d and p.z==%d
                  and not next(memory.get('storage') or {})
                  and not storage.metalBatch('2:iron_pickaxe') and not memory.get('metal_batch') and not memory.get('__transfer')
                """.formatted(actor, actor, message, chest.getX(), chest.getY(), chest.getZ()))), "accepted private order or receipts changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkNaturalDiamond").info(
                "PASS original private four-diamond mining order prepared wood, stone, iron and fuel and delivered after two reloads");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
