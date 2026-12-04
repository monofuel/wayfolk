package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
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

@GameTestHolder("wayfolk_field_station")
@PrefixGameTestTemplate(false)
public class FieldStationTests {
    private enum Scenario { STOCK, TIMBER, PROTECTED, SMELT, SHARED_METAL, TWO_BATCHES, REMOVED_INPUT }

    @GameTest(template = "empty64x16", timeoutTicks = 4000, batch = "field_station_supplied")
    public static void privateIronPickMakesItsOwnTable(GameTestHelper h) {
        request(h, Scenario.STOCK);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "field_station_timber")
    public static void privateIronPickObtainsTableWood(GameTestHelper h) {
        request(h, Scenario.TIMBER);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2000, batch = "field_station_protected")
    public static void privateIronPickKeepsProtectedGroundUntouched(GameTestHelper h) {
        request(h, Scenario.PROTECTED);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "field_station_smelting")
    public static void privateIronPickSmeltsRawIronWithoutBase(GameTestHelper h) {
        request(h, Scenario.SMELT);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "field_station_shared_metal")
    public static void privateIronPickFetchesAndSmeltsOrdinaryStock(GameTestHelper h) {
        request(h, Scenario.SHARED_METAL);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6500, batch = "field_station_two_batches")
    public static void privateIronPicksReuseTheSameFieldFurnace(GameTestHelper h) {
        request(h, Scenario.TWO_BATCHES);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 3500, batch = "field_station_removed_input")
    public static void privateIronPickKeepsChangedFurnaceBatch(GameTestHelper h) {
        request(h, Scenario.REMOVED_INPUT);
    }

    private static void request(GameTestHelper h, Scenario scenario) {
        boolean timber = scenario == Scenario.TIMBER;
        boolean protectedSite = scenario == Scenario.PROTECTED;
        boolean removedInput = scenario == Scenario.REMOVED_INPUT;
        boolean sharedMetal = scenario == Scenario.SHARED_METAL;
        boolean twoBatches = scenario == Scenario.TWO_BATCHES;
        boolean smelting = scenario == Scenario.SMELT || removedInput || sharedMetal || twoBatches;
        int goal = twoBatches ? 3 : 1;
        int firstBatch = twoBatches ? 8 : 3;
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(h);
        var delivery = new BlockPos(5, 1, 10);
        var root = new BlockPos(11, 1, 7);
        var unreachableWood = new BlockPos(17, 1, 8);
        var metals = new BlockPos(4, 1, 5);
        h.setBlock(delivery, Blocks.CHEST);
        if (sharedMetal) {
            NewOwnerWoodTests.label(h, delivery, "Tools");
            h.setBlock(metals, Blocks.CHEST);
            var stock = (net.minecraft.world.Container) h.getBlockEntity(metals);
            stock.setItem(0, new ItemStack(Items.RAW_IRON, 2));
            stock.setItem(1, new ItemStack(Items.COAL));
        }
        if (timber) {
            NewOwnerWoodTests.label(h, delivery, "Tool Order");
            h.setBlock(unreachableWood, Blocks.CHEST);
            var stored = (net.minecraft.world.Container) h.getBlockEntity(unreachableWood);
            stored.setItem(0, new ItemStack(Items.SPRUCE_LOG, 16));
            // Real geometry prevents the bot from opening or reaching either slot.
            for (var side : net.minecraft.core.Direction.Plane.HORIZONTAL)
                h.setBlock(unreachableWood.relative(side), Blocks.BEDROCK);
            h.setBlock(unreachableWood.above(), Blocks.BEDROCK);
            h.setBlock(root.below(), Blocks.GRASS_BLOCK);
            for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
            h.setBlock(root.above(4), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).north(), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).south(), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).east(), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).west(), Blocks.OAK_LEAVES);
        }
        String ownerName = switch (scenario) {
            case STOCK -> "FieldStock";
            case TIMBER -> "FieldTimber";
            case PROTECTED -> "FieldGround";
            case SMELT -> "FieldOre";
            case SHARED_METAL -> "FieldShared";
            case TWO_BATCHES -> "FieldBatch";
            case REMOVED_INPUT -> "FieldMissing";
        };
        var owner = NewOwnerWoodTests.player(h, ownerName, new BlockPos(4, 1, 11));
        var actor = owner.getUUID().toString();
        String message = timber ? "Make one iron pickaxe and put it in Tool Order."
            : twoBatches ? "Make three iron pickaxes and put them in shared storage."
            : "Make one iron pickaxe and put it in shared storage.";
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
                on_agent_action(key,'craft_items',{items={{item='iron_pickaxe',count=%d}},name='%s'})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """.formatted(goal,timber ? "Tool Order" : ""));
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var personalTable = new ItemStack(Items.CRAFTING_TABLE);
        personalTable.setHoverName(Component.literal("Keep my named workbench"));
        int raw = twoBatches ? 11 : sharedMetal ? 3 : 5;
        inventory.setItem(0, smelting ? new ItemStack(Items.RAW_IRON, raw) : new ItemStack(Items.IRON_INGOT, 3));
        inventory.setItem(1, new ItemStack(Items.STICK, goal * 2));
        inventory.setItem(2, personalTable.copy());
        inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, timber ? 4 : 8));
        if (timber) {
            inventory.setItem(4, new ItemStack(Items.STONE_AXE));
            inventory.setItem(5, new ItemStack(Items.OAK_SAPLING));
        }
        if (smelting) {
            inventory.setItem(4, new ItemStack(Items.COAL, sharedMetal ? 1 : twoBatches ? 3 : 2));
            inventory.setItem(5, new ItemStack(Items.COBBLESTONE, 8));
            var personalIron = new ItemStack(Items.RAW_IRON, 3);
            personalIron.setHoverName(Component.literal("Keep my named raw iron"));
            inventory.setItem(6, personalIron);
        }
        h.runAfterDelay(3, () -> {
            String setup = WayfolkTests.chestRegistration(h, "tools", delivery);
            if (sharedMetal) setup += WayfolkTests.chestRegistration(h, "metals", metals);
            if (protectedSite) {
                var low = h.absolutePos(new BlockPos(2, 1, 4));
                var high = h.absolutePos(new BlockPos(8, 1, 10));
                setup += """
                    local s=settlement.get()
                    s.buildings.private_site={id='private_site',state='complete',observed=true,
                      footprint={x0=%d,x1=%d,z0=%d,z1=%d}}
                    memory.set('settlement',s)
                    """.formatted(low.getX(), high.getX(), low.getZ(), high.getZ());
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup + """
                local deadline=wallClock()+1800
                memory.set('fixture_other_deadline',deadline)
                memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryClock=deadline,retryAt=tick+36000,retryClockTick=tick+36000,actor='%s',recipient='%s',
                  outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=4%s}}}}})
                return not (settlement.get().buildings or {}).workshop and not memory.get('house') and not memory.get('furnace')
                """.formatted(actor, actor, smelting ? ",raw_iron=2,coal=1" : ""))), "fixture starts with no base or furnace");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });

        int[] generation = {-1};
        BlockPos[] furnace = {null};
        h.onEachTick(() -> {
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, folk, generation[0])) return;
            if (phase.equals("blocked")) {
                var why = WayfolkTests.lua(name, "return memory.get('requests')[2].error");
                if (removedInput) {
                    h.assertTrue(generation[0] >= 0 && why.equals("the field furnace quantity changed; I preserved the pending batch"),
                        "changed input must retain the observed blocker: " + why);
                    h.assertTrue(WayfolkTests.count(name, Items.RAW_IRON) == 5 && WayfolkTests.count(name, Items.IRON_INGOT) == 0
                        && WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == 0
                        && "true".equals(WayfolkTests.lua(name, """
                            local rows=memory.get('requests');local r=rows[2];local o=r.outputs[1]
                            local b=storage.metalBatch('2:iron_pickaxe')
                            return r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                              and o.count==1 and o.delivered==0 and rows[1].retryClock==memory.get('fixture_other_deadline')
                              and b and b.remaining==3 and b.collected==0 and not memory.get('metal_batch') and not memory.get('__transfer')
                            """.formatted(actor, actor, message))), "changed input fabricated the pick, replaced the batch or spent its reserve");
                    server.getPlayerList().remove(owner);
                    WayfolkTests.despawn(h, name);
                    h.succeed();
                    return;
                }
                if (!protectedSite) h.fail("private iron pick blocked: " + why + "; " + WayfolkTests.lua(name,
                    "return memory.get('requests')[2].outputs[1].preparationBlocker"));
                h.assertTrue(why.equals("there is no empty unprotected ground nearby for a field table"),
                    "protected-site case must keep the actual local blocker: " + why);
                for (var p : new BlockPos[]{new BlockPos(7, 1, 7), new BlockPos(3, 1, 7),
                        new BlockPos(5, 1, 9), new BlockPos(5, 1, 5)}) h.assertBlockPresent(Blocks.AIR, p);
                h.assertTrue(ItemStack.matches(inventory.getItem(2), personalTable) &&
                    WayfolkTests.count(name, Items.CRAFTING_TABLE) == 1 &&
                    WayfolkTests.count(name, Items.OAK_PLANKS) == 8 && WayfolkTests.count(name, Items.IRON_INGOT) == 3 &&
                    WayfolkTests.count(name, Items.STICK) == 2 && WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == 0,
                    "protected-site refusal changed held inputs or delivered a pick");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[2]
                    return r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                      and r.outputs[1].count==1 and r.outputs[1].delivered==0 and not r.outputs[1].fieldStation
                    """.formatted(actor, actor, message))), "protected-site refusal lost the original private request");
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
                h.succeed();
                return;
            }
            var placed = new BlockPos(7, 1, 7);
            if (smelting && generation[0] < 0) {
                var coordinates = WayfolkTests.lua(name, """
                    local b=storage.metalBatch('2:iron_pickaxe')
                    local f=b and b.remaining==%d and b.fuelRemaining==0 and b.furnace
                    return f and (f.x..','..f.y..','..f.z)
                    """.formatted(firstBatch)).split(",");
                if (coordinates.length == 3) {
                    var p = new BlockPos(Integer.parseInt(coordinates[0]), Integer.parseInt(coordinates[1]),
                        Integer.parseInt(coordinates[2]));
                    if (h.getLevel().getBlockEntity(p) instanceof FurnaceBlockEntity block
                            && block.getItem(0).is(Items.RAW_IRON) && block.getItem(0).getCount() == firstBatch
                            && block.getItem(2).isEmpty()) {
                        h.assertTrue("true".equals(WayfolkTests.lua(name, """
                            return storage.requestedOutstanding('raw_iron',true)==2 and not memory.get('metal_batch')
                            """)), "field input was recorded as communal or consumed another request's reserve");
                        furnace[0] = p;
                        if (removedInput) {
                            block.getItem(0).shrink(1);
                            block.setChanged();
                        }
                    }
                }
            }
            boolean readyForReload = smelting ? furnace[0] != null : h.getBlockState(placed).is(Blocks.CRAFTING_TABLE);
            if (generation[0] < 0 && readyForReload) {
                h.assertTrue(WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == 0, "pick delivered before the station reload");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "station reload did not start");
                return;
            }
            if (!phase.equals("done")) return;
            h.assertTrue(!protectedSite && !removedInput, "a blocked case unexpectedly completed");
            h.assertTrue(generation[0] >= 0, "field table was not observed before reload");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, placed);
            h.assertTrue(ItemStack.matches(inventory.getItem(2), personalTable) &&
                WayfolkTests.count(name, Items.CRAFTING_TABLE) == 1 &&
                WayfolkTests.count(name, Items.OAK_PLANKS) == 4 && WayfolkTests.count(name, Items.IRON_INGOT) == 0 &&
                WayfolkTests.count(name, Items.STICK) == 0 && WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == goal,
                "table, pick or original materials did not conserve");
            if (timber) {
                h.assertBlockPresent(Blocks.OAK_SAPLING, root);
                h.assertTrue(inventory.getItem(4).getDamageValue() == 4 && WayfolkTests.count(name, Items.OAK_LOG) == 3,
                    "fresh timber and tool wear were not conserved");
                h.assertTrue(WayfolkTests.stored(h, unreachableWood, Items.SPRUCE_LOG) == 16
                    && WayfolkTests.count(name, Items.SPRUCE_LOG) == 0,
                    "the unreachable chest supplied speculative stock");
            }
            if (smelting) {
                h.assertTrue(h.getLevel().getBlockEntity(furnace[0]) instanceof FurnaceBlockEntity block
                    && block.getItem(0).isEmpty() && block.getItem(2).isEmpty(), "field furnace did not finish its real input or collect its output");
                h.assertTrue(WayfolkTests.count(name, Items.RAW_IRON) == 5 &&
                    inventory.getItem(6).hasCustomHoverName() && inventory.getItem(6).getCount() == 3 &&
                    WayfolkTests.count(name, Items.COAL) == 1 && WayfolkTests.count(name, Items.COBBLESTONE) == 0 &&
                    "true".equals(WayfolkTests.lua(name, """
                        local rows=memory.get('requests')
                        local reserve=rows[1].outputs[1].ingredientReserve
                        return reserve.raw_iron==2 and reserve.coal==1 and not memory.get('furnace')
                          and not memory.get('metal_batch') and not storage.metalBatch('2:iron_pickaxe')
                        """)), "field smelting disturbed named or reserved inputs or the communal furnace");
                var p = furnace[0];
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local c=memory.get('requests')[2].outputs[1].fieldFurnace.cell
                    return c.x==%d and c.y==%d and c.z==%d
                    """.formatted(p.getX(), p.getY(), p.getZ()))), "the original field furnace site was not retained");
            }
            if (sharedMetal) {
                h.assertTrue(WayfolkTests.stored(h, metals, Items.RAW_IRON) == 0 &&
                    WayfolkTests.stored(h, metals, Items.COAL) == 0 && WayfolkTests.stored(h, metals, Items.IRON_INGOT) == 0 &&
                    WayfolkTests.stored(h, metals, Items.IRON_PICKAXE) == 0,
                    "shared-input field preparation did not conserve the original output route");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local other,r=rows[1],rows[2];local o=r.outputs[1]
                local w=o.fieldStation
                local t=w and w.position
                return #rows==2 and other.id==1 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_other_deadline')
                  and other.outputs[1].ingredientReserve.oak_planks==4 and other.outputs[1].delivered==0
                  and r.id==2 and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and o.item=='iron_pickaxe' and o.count==%d and o.delivered==%d
                  and t and t.x==%d and t.y==%d and t.z==%d and w.pending==nil
                  and not (settlement.get().buildings or {}).workshop and memory.get('__transfer')==nil
                """.formatted(actor, actor, message, goal, goal, h.absolutePos(placed).getX(), h.absolutePos(placed).getY(),
                    h.absolutePos(placed).getZ()))), "private receipt, field station or other reservation changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkFieldStation").info(
                "PASS private iron pick with one actual field table across reload; timber prerequisite={}; smelting={}", timber, smelting);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
