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
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_field_station")
@PrefixGameTestTemplate(false)
public class FieldStationTests {
    private enum Scenario { STOCK, TIMBER, PROTECTED, SMELT, QUARRY, SHARED_METAL, WOOD_FUEL, TWO_BATCHES, REMOVED_INPUT }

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

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "field_station_quarry")
    public static void privateIronPickQuarriesOnlyTheMissingFurnaceStone(GameTestHelper h) {
        request(h, Scenario.QUARRY);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "field_station_loaded_metal")
    public static void privateIronPickFetchesUnlabeledOreAndFuel(GameTestHelper h) {
        request(h, Scenario.SHARED_METAL);
    }

    @GameTest(templateNamespace = "wayfolk_field_wood_fuel", template = "empty64x16", timeoutTicks = 5000,
        batch = "field_station_wood_fuel")
    public static void privateIronPickBurnsLoadedOrdinaryPlanks(GameTestHelper h) {
        request(h, Scenario.WOOD_FUEL);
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
        boolean woodFuel = scenario == Scenario.WOOD_FUEL;
        boolean twoBatches = scenario == Scenario.TWO_BATCHES;
        boolean quarry = scenario == Scenario.QUARRY;
        boolean smelting = scenario == Scenario.SMELT || quarry || removedInput || sharedMetal || woodFuel || twoBatches;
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
        var metals = new BlockPos(36, 1, 7);
        var wood = new BlockPos(4, 1, 3);
        var firstStone = new BlockPos(8, 1, 8);
        var secondStone = firstStone.east();
        h.setBlock(delivery, Blocks.CHEST);
        var namedOre = new ItemStack(Items.RAW_IRON, 4);
        namedOre.setHoverName(Component.literal("Keep the named ore"));
        var namedFuel = new ItemStack(Items.COAL, 2);
        namedFuel.setHoverName(Component.literal("Keep the named coal"));
        var namedPlanks = new ItemStack(Items.ACACIA_PLANKS, 3);
        namedPlanks.setHoverName(Component.literal("Keep the named acacia planks"));
        if (woodFuel) {
            NewOwnerWoodTests.label(h, delivery, "Tool Order");
            h.setBlock(wood, Blocks.CHEST);
            var stock = (Container) h.getBlockEntity(wood);
            stock.setItem(0, namedPlanks.copy());
            stock.setItem(1, new ItemStack(Items.ACACIA_PLANKS, 2));
        }
        if (quarry) {
            NewOwnerWoodTests.label(h, delivery, "Tool Order");
            for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++)
                h.setBlock(new BlockPos(x, 0, z), Blocks.DIRT);
            h.setBlock(firstStone, Blocks.STONE);
            h.setBlock(secondStone, Blocks.STONE);
        }
        if (sharedMetal) {
            NewOwnerWoodTests.label(h, delivery, "Tool Order");
            // Open the eastern wall left by floor() and continue the supported corridor.
            for (int x = 16; x <= 39; x++) for (int z = 4; z <= 10; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                for (int y = 1; y <= 4; y++) {
                    boolean edge = x == 39 || z == 4 || z == 10 || y == 4;
                    h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
                }
            }
            h.setBlock(metals, Blocks.CHEST);
            var stock = (Container) h.getBlockEntity(metals);
            stock.setItem(0, namedOre.copy());
            stock.setItem(1, new ItemStack(Items.RAW_IRON, 6));
            stock.setItem(2, namedFuel.copy());
            stock.setItem(3, new ItemStack(Items.COAL, 4));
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
            case QUARRY -> "FieldQuarry";
            case SHARED_METAL -> "FieldShared";
            case WOOD_FUEL -> "FieldFuel";
            case TWO_BATCHES -> "FieldBatch";
            case REMOVED_INPUT -> "FieldMissing";
        };
        var owner = NewOwnerWoodTests.player(h, ownerName, new BlockPos(4, 1, 11));
        var actor = owner.getUUID().toString();
        boolean namedDestination = timber || sharedMetal || quarry || woodFuel;
        String message = namedDestination ? "Make one iron pickaxe and put it in Tool Order."
            : twoBatches ? "Make three iron pickaxes and put them in shared storage."
            : "Make one iron pickaxe and put it in shared storage.";
        var policy = WayfolkTests.normalPolicy("wait") + """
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
            """.formatted(goal, namedDestination ? "Tool Order" : "");
        boolean swapTable = scenario == Scenario.STOCK;
        if (swapTable) policy += """
            local useBlock=use
            use=function()
              local r=(memory.get('requests') or {})[2]
              local station=r and r.outputs[1].fieldStation
              if station and station.pending and not memory.get('fixture_station_window') then
                memory.set('fixture_station_window',true)
                waitTicks(2)
              end
              return useBlock()
            end
            local interact=interactBlock
            interactBlock=function(action,x,y,z,details)
              if action=='placeOrdinaryBlock' and details.placement.item=='crafting_table'
                  and not memory.get('fixture_station_window') then
                memory.set('fixture_station_window',true)
                waitTicks(2)
              end
              return interact(action,x,y,z,details)
            end
            """;
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), policy);
        var folk = Folks.get(name);
        if (sharedMetal)
            h.assertTrue(folk.blockPosition().distSqr(h.absolutePos(metals)) > 24 * 24,
                "the loaded source must be outside the initial local block inspection radius");
        var inventory = folk.getInventory();
        var personalTable = new ItemStack(Items.CRAFTING_TABLE);
        personalTable.setHoverName(Component.literal("Keep my named workbench"));
        int raw = twoBatches ? 11 : sharedMetal ? 3 : 5;
        inventory.setItem(0, smelting ? new ItemStack(Items.RAW_IRON, raw) : new ItemStack(Items.IRON_INGOT, 3));
        inventory.setItem(1, new ItemStack(Items.STICK, goal * 2));
        inventory.setItem(2, personalTable.copy());
        int[] swappedSlot = {-1};
        if (swapTable) h.onEachTick(() -> {
            if (swappedSlot[0] < 0 && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_station_window')==true"))) {
                int slot = inventory.selected;
                var table = inventory.getItem(slot);
                h.assertTrue(slot != 2 && table.is(Items.CRAFTING_TABLE) && table.getCount() == 1
                    && !table.hasTag() && ItemStack.matches(inventory.getItem(2), personalTable),
                    "fixture did not reach the verified ordinary field table");
                inventory.setItem(slot, personalTable.copy());
                inventory.setItem(2, table);
                swappedSlot[0] = slot;
            }
            if (swappedSlot[0] >= 0) h.assertTrue(ItemStack.matches(inventory.getItem(swappedSlot[0]), personalTable),
                "field placement consumed the named table from the selected slot");
        });
        inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, timber ? 4 : 8));
        if (timber) {
            inventory.setItem(4, new ItemStack(Items.STONE_AXE));
            inventory.setItem(5, new ItemStack(Items.OAK_SAPLING));
        }
        if (smelting) {
            inventory.setItem(4, new ItemStack(Items.COAL, sharedMetal || woodFuel ? 1 : twoBatches ? 3 : 2));
            inventory.setItem(5, new ItemStack(Items.COBBLESTONE, 8));
            var personalIron = new ItemStack(Items.RAW_IRON, 3);
            personalIron.setHoverName(Component.literal("Keep my named raw iron"));
            inventory.setItem(6, personalIron);
        }
        if (quarry) inventory.setItem(7, new ItemStack(Items.STONE_PICKAXE));
        h.runAfterDelay(3, () -> {
            String setup = sharedMetal || quarry || woodFuel ? "" : WayfolkTests.legacyChestHint(h, "tools", delivery);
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
                """.formatted(actor, actor, quarry ? ",raw_iron=2,coal=1,cobblestone=2"
                    : smelting ? ",raw_iron=2,coal=1" : ""))), "fixture starts with no base or furnace");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });

        int[] generation = {-1};
        BlockPos[] furnace = {null};
        h.onEachTick(() -> {
            if (sharedMetal) {
                var stock = (Container) h.getBlockEntity(metals);
                h.assertTrue(ItemStack.matches(stock.getItem(0), namedOre)
                    && ItemStack.matches(stock.getItem(2), namedFuel), "named ore or fuel moved from the source");
            }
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
                    "return memory.get('requests')[2].outputs[1].preparationBlocker")
                    + (sharedMetal ? "; source ore=" + ((Container) h.getBlockEntity(metals)).getItem(1).getCount()
                        + " fuel=" + ((Container) h.getBlockEntity(metals)).getItem(3).getCount()
                        + " delivered=" + WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) : ""));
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
            var tableCoordinates = WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[2]
                local w=r and r.outputs[1].fieldStation
                local c=w and w.cell
                return c and (c.x..','..c.y..','..c.z)
                """).split(",");
            BlockPos placed = tableCoordinates.length == 3 ? new BlockPos(Integer.parseInt(tableCoordinates[0]),
                Integer.parseInt(tableCoordinates[1]), Integer.parseInt(tableCoordinates[2])) : null;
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
                        if (woodFuel) {
                            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                                local b=storage.metalBatch('2:iron_pickaxe')
                                return b.fuel=='acacia_planks' and b.fuelCount==2
                                """)), "field furnace did not use exactly two observed ordinary acacia planks");
                        }
                        if (quarry) {
                            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                                local w=memory.get('requests')[2].outputs[1].metalPreparation.stationStone
                                return w and w.returned and w.step.harvested==2
                                """)), "the two mined blocks were not returned to the owned furnace job");
                        }
                        furnace[0] = p;
                        if (removedInput) {
                            block.getItem(0).shrink(1);
                            block.setChanged();
                        }
                    }
                }
            }
            boolean readyForReload = smelting ? furnace[0] != null
                : placed != null && h.getLevel().getBlockState(placed).is(Blocks.CRAFTING_TABLE);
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
            h.assertTrue(placed != null && !placed.equals(furnace[0])
                && h.getLevel().getBlockState(placed).is(Blocks.CRAFTING_TABLE),
                "the request did not place its table at the retained local cell, separate from the furnace");
            h.assertTrue((!swapTable || swappedSlot[0] >= 0) &&
                ItemStack.matches(inventory.getItem(swapTable ? swappedSlot[0] : 2), personalTable) &&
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
                    WayfolkTests.count(name, Items.COAL) == 1
                    && WayfolkTests.count(name, Items.COBBLESTONE) == (quarry ? 2 : 0) &&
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
            if (quarry) {
                h.assertBlockPresent(Blocks.AIR, firstStone);
                h.assertBlockPresent(Blocks.AIR, secondStone);
                h.assertBlockPresent(Blocks.DIRT, firstStone.below());
                h.assertBlockPresent(Blocks.DIRT, secondStone.below());
                h.assertTrue(inventory.items.stream().anyMatch(s -> s.is(Items.STONE_PICKAXE) && s.getDamageValue() == 2),
                    "the field furnace used anything other than the two actual stone cuts");
                var target = h.absolutePos(delivery);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local rows=memory.get('requests')
                    local d=rows[2].outputs[1].destination
                    return rows[1].outputs[1].ingredientReserve.cobblestone==2
                      and d and d.x==%d and d.y==%d and d.z==%d
                    """.formatted(target.getX(), target.getY(), target.getZ()))),
                    "the other request's reserve or the original named destination changed");
            }
            if (woodFuel) {
                var stock = (Container) h.getBlockEntity(wood);
                h.assertTrue(ItemStack.matches(stock.getItem(0), namedPlanks) && stock.getItem(1).isEmpty()
                    && WayfolkTests.count(name, Items.ACACIA_PLANKS) == 0
                    && WayfolkTests.count(name, Items.OAK_PLANKS) == 4,
                    "field fuel must consume exactly the loaded ordinary planks and keep named and reserved wood");
            }
            if (sharedMetal) {
                var stock = (Container) h.getBlockEntity(metals);
                h.assertTrue(stock.getItem(1).getCount() == 4 && stock.getItem(3).getCount() == 3
                    && WayfolkTests.stored(h, metals, Items.IRON_INGOT) == 0
                    && WayfolkTests.stored(h, metals, Items.IRON_PICKAXE) == 0,
                    "field preparation did not move exactly two ordinary ore and one coal to the original task");
                var target = h.absolutePos(delivery);
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local d=memory.get('requests')[2].outputs[1].destination
                    return d.x==%d and d.y==%d and d.z==%d
                      and #((memory.get('storage') or {}).tools or {})==0 and #((memory.get('storage') or {}).metals or {})==0
                      and #(memory.get('shared_storage') or {})==0
                    """.formatted(target.getX(), target.getY(), target.getZ()))),
                    "the exact destination or absence of storage registration changed");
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
                """.formatted(actor, actor, message, goal, goal, placed.getX(), placed.getY(), placed.getZ()))), "private receipt, field station or other reservation changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkFieldStation").info(
                "PASS private iron pick with one actual field table across reload; timber prerequisite={}; smelting={}", timber, smelting);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
