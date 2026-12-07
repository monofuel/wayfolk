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
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_natural_iron_goal")
@PrefixGameTestTemplate(false)
public class NaturalIronGoalTests {
    @GameTest(template = "empty64x16", timeoutTicks = 5200)
    public static void privateIronPickBuildsStationsAndMinesItsIron(GameTestHelper h) {
        privateIronPick(h, true, false, true);
    }

    // Run in its own disposable world so it cannot borrow the other test's table.
    @GameTest(templateNamespace = "wayfolk_natural_iron_wood_fuel", template = "empty64x16",
        timeoutTicks = 5200, batch = "natural_iron_wood_fuel")
    public static void privateIronPickPreparesFuelFromHarvestedWood(GameTestHelper h) {
        privateIronPick(h, false, false);
    }

    static void privateIronPick(GameTestHelper h, boolean suppliedFuel, boolean suppliedStone) {
        privateIronPick(h, suppliedFuel, suppliedStone, false);
    }

    private static void privateIronPick(GameTestHelper h, boolean suppliedFuel, boolean suppliedStone, boolean sealedOre) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x <= 22; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
            // The template can sit in terrain with existing water above its floor.
            for (int y = 1; y <= 5; y++) h.setBlock(x, y, z, Blocks.AIR);
            if (suppliedStone || sealedOre) {
                // Keep the sealed-stock and supplied-stone tests isolated from ambient
                // template fluids entering their quarry and workstation during the request.
                for (int y = 1; y <= 12; y++) {
                    boolean edge = x == 0 || x == 22 || z == 0 || z == 15 || y == 12;
                    h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
                }
            }
        }
        var vein = List.of(new BlockPos(9, 2, 3), new BlockPos(10, 2, 3), new BlockPos(11, 2, 3));
        var quarry = new ArrayList<BlockPos>();
        for (int x = 3; x <= 14; x++) for (int z = 2; z <= 3; z++) for (int y = 1; y <= 2; y++) {
            var cell = new BlockPos(x, y, z);
            if (vein.contains(cell)) h.setBlock(cell, Blocks.IRON_ORE);
            else {
                h.setBlock(cell, Blocks.STONE);
                quarry.add(cell);
            }
        }
        var root = new BlockPos(11, 1, 9);
        for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
        for (int x = -1; x <= 1; x++) for (int z = -1; z <= 1; z++) {
            if (x != 0 || z != 0) h.setBlock(root.offset(x, 3, z), Blocks.OAK_LEAVES);
        }
        h.setBlock(root.above(4), Blocks.OAK_LEAVES);
        var destination = new BlockPos(5, 1, 11);
        h.setBlock(destination, Blocks.CHEST);
        var supply = new BlockPos(13, 1, 7);
        var namedStock = new ItemStack(Items.COBBLESTONE, 4);
        namedStock.setHoverName(Component.literal("Keep these stones"));
        if (suppliedStone) {
            h.setBlock(supply, Blocks.CHEST);
            var chest = (Container) h.getBlockEntity(supply);
            chest.setItem(0, namedStock.copy());
            chest.setItem(1, new ItemStack(Items.COBBLESTONE, 2));
        }
        var sealedCell = new BlockPos(16, 1, 6);
        final Container unreachableOre;
        final String observeRefusal;
        if (sealedOre) {
            h.setBlock(sealedCell, Blocks.CHEST);
            for (var face : net.minecraft.core.Direction.values()) h.setBlock(sealedCell.relative(face), Blocks.BEDROCK);
            unreachableOre = (Container) h.getBlockEntity(sealedCell);
            unreachableOre.setItem(0, new ItemStack(Items.RAW_IRON, 7));
            var at = h.absolutePos(sealedCell);
            observeRefusal = """
                local observedApproach=approachContainer
                approachContainer=function(x,y,z,...)
                  local ok=observedApproach(x,y,z,...)
                  if x==%d and y==%d and z==%d then memory.set('fixture_unreachable_ore',ok==false) end
                  return ok
                end
                """.formatted(at.getX(), at.getY(), at.getZ());
        } else {
            unreachableOre = null;
            observeRefusal = "";
        }
        var owner = NewOwnerWoodTests.player(h, suppliedFuel ? "NaturalIron" : "WoodFuelIron", new BlockPos(4, 1, 12));
        String actor = owner.getUUID().toString();
        String message = "Make one iron pickaxe and put it in shared storage.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local nextTurn
            agentTurn=function(key,_,_,actions)
              assert(actions.craft_items)
              nextTurn=key
              return true
            end
            function update()
              if nextTurn then
                local key=nextTurn;nextTurn=nil
                on_agent_action(key,'craft_items',{items={{item='iron_pickaxe',count=1}}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """ + observeRefusal);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var personal = new ItemStack(Items.COBBLESTONE, 8);
        personal.setHoverName(Component.literal("Keep named stone"));
        inventory.setItem(0, personal.copy());
        inventory.setItem(1, new ItemStack(Items.OAK_SAPLING));
        if (suppliedFuel) inventory.setItem(2, new ItemStack(Items.COAL));
        inventory.setItem(3, new ItemStack(Items.GOLD_INGOT, 2));
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            WayfolkTests.lua(name, WayfolkTests.legacyChestHint(h, "tools", destination) + """
                local deadline=wallClock()+2400
                memory.set('fixture_other_deadline',deadline)
                memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryAt=tick+48000,retryClock=deadline,retryClockTick=tick+48000,
                  outputs={{item='golden_sword',count=1,ingredientReserve={gold_ingot=2}}}}})
                """);
            var ore = h.absolutePos(vein.get(0));
            var stone = h.absolutePos(new BlockPos(8, 2, 3));
            WayfolkTests.lua(name, """
                jobs.register('fixture_natural_iron_observation',function()
                  local home={x=me.x,y=me.y,z=me.z}
                  local reached=goTo(%s,%s,.2,200,nil,%s)
                  local ore=reached and inspectBlock(%d,%d,%d)
                  local stone=reached and inspectBlock(%d,%d,%d)
                  local observed=ore and ore.visible and goalSkills.resourceMatches('raw_iron',ore,true)
                    and stone and stone.visible and goalSkills.resourceMatches('cobblestone',stone,true)
                  local returned=goTo(home.x,home.z,.2,200,nil,home.y)
                  memory.set('fixture_natural_iron_observed',observed and returned and true or false)
                  return true
                end)
                jobs.start('fixture_natural_iron_observation',{})
                """.formatted(ore.getX()+.5, ore.getZ()+2.5, ore.getY()-1,
                    ore.getX(), ore.getY(), ore.getZ(), stone.getX(), stone.getY(), stone.getZ()));
        });
        boolean[] sent = {false};
        int[] generation = {-1};
        BlockPos[] furnace = {null};
        h.onEachTick(() -> {
            if (!sent[0]) {
                var proof = WayfolkTests.lua(name, "local v=memory.get('fixture_natural_iron_observed');return v==nil and 'pending' or tostring(v)");
                if (proof.equals("pending") || proof.equals("error: no snapshot yet")) return;
                h.assertTrue(proof.equals("true"), "iron and stone must both be ordinarily visible on the reached face");
                ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
                sent[0] = true;
                return;
            }
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            long stoneCuts = quarry.stream().filter(p -> h.getBlockState(p).isAir()).count();
            long ironCuts = vein.stream().filter(p -> h.getBlockState(p).isAir()).count();
            if (phase.equals("blocked")) h.fail("private iron pick blocked: " + WayfolkTests.lua(name, """
                local r=memory.get('requests')[2];return r.error..'; '..tostring(r.outputs[1].preparationBlocker)
                """) + "; quarry cuts=" + stoneCuts + "; iron cuts=" + ironCuts +
                "; table site=" + h.getBlockState(new BlockPos(7, 1, 7)) +
                "; support=" + h.getBlockState(new BlockPos(7, 0, 7)));
            if (suppliedStone) {
                var chest = (Container) h.getBlockEntity(supply);
                h.assertTrue(ItemStack.matches(chest.getItem(0), namedStock), "named supply stone changed");
            }
            if (generation[0] < 0) {
                var coordinates = WayfolkTests.lua(name, """
                    local b=storage.metalBatch('2:iron_pickaxe')
                    local f=b and b.owner==2 and b.inputRemaining==0 and b.remaining==3 and b.fuelRemaining==0 and b.furnace
                    if f then assert(b.fuel=='%s' and b.fuelCount==%d,'wrong keyed field fuel') end
                    return f and (f.x..','..f.y..','..f.z)
                    """.formatted(suppliedFuel ? "coal" : "oak_planks", suppliedFuel ? 1 : 2)).split(",");
                if (coordinates.length == 3) {
                    var p = new BlockPos(Integer.parseInt(coordinates[0]), Integer.parseInt(coordinates[1]),
                        Integer.parseInt(coordinates[2]));
                    if (h.getLevel().getBlockEntity(p) instanceof FurnaceBlockEntity block &&
                        block.getItem(0).is(Items.RAW_IRON) && block.getItem(0).getCount() == 3 && block.getItem(2).isEmpty()) {
                        furnace[0] = p;
                        generation[0] = ReloadCoordinator.generation();
                        server.saveEverything(true, false, true);
                        h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "smelting reload did not start");
                        return;
                    }
                }
            }
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, folk, generation[0])) return;
            if (!phase.equals("done")) return;
            int expectedCuts = suppliedStone ? 9 : 11;
            h.assertTrue(generation[0] >= 0 && ironCuts == 3 && stoneCuts == expectedCuts,
                "expected three ore and " + expectedCuts + " ordinary stone cuts with an in-flight furnace reload");
            if (sealedOre) {
                h.assertTrue(unreachableOre.getItem(0).is(Items.RAW_IRON) && unreachableOre.getItem(0).getCount() == 7 &&
                    "true".equals(WayfolkTests.lua(name,"return memory.get('fixture_unreachable_ore')")),
                    "the unreachable chest's actual refusal and unchanged ordinary stock must be observed");
            }
            if (suppliedStone) {
                var chest = (Container) h.getBlockEntity(supply);
                h.assertTrue(chest.getItem(1).isEmpty(), "exactly two ordinary cobblestone should leave the unlabeled chest");
            }
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, new BlockPos(7, 1, 7));
            var oven = furnace[0];
            h.assertTrue(h.getLevel().getBlockEntity(oven) instanceof FurnaceBlockEntity block &&
                block.getItem(0).isEmpty() && block.getItem(2).isEmpty(),
                "the same physical furnace must finish cooking and give up its output");
            h.assertTrue(WayfolkTests.stored(h, destination, Items.IRON_PICKAXE) == 1 &&
                ItemStack.matches(inventory.getItem(0), personal) && WayfolkTests.count(name, Items.GOLD_INGOT) == 2 &&
                WayfolkTests.count(name, Items.COAL) == 0,
                "original pick delivery or reserved and named stock changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests')
                local r=rows[2];local output=r.outputs[1]
                local f=output.fieldFurnace.cell
                return #rows==2 and rows[1].retryClock==memory.get('fixture_other_deadline')
                  and rows[1].outputs[1].ingredientReserve.gold_ingot==2
                  and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and output.item=='iron_pickaxe' and output.count==1 and output.delivered==1
                  and f.x==%d and f.y==%d and f.z==%d
                  and not storage.metalBatch('2:iron_pickaxe') and not memory.get('metal_batch') and not memory.get('__transfer')
                """.formatted(actor, actor, message,
                    oven.getX(), oven.getY(), oven.getZ()))), "original private goal or durable custody changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkNaturalIron").info(
                "PASS original private iron pick used {} fresh stone, {} existing cobblestone, three fresh ore and {} across reload",
                expectedCuts, suppliedStone ? 2 : 0, suppliedFuel ? "one supplied coal" : "two planks from harvested timber");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            if (unreachableOre != null) unreachableOre.clearContent();
            h.succeed();
        });
    }
}
