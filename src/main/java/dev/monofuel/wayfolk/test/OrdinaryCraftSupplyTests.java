package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
import com.google.gson.JsonParser;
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
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Exercises real gameplay using ordinary loaded stock. */
@GameTestHolder("wayfolk_ordinary_craft_supply")
@PrefixGameTestTemplate(false)
public class OrdinaryCraftSupplyTests {
    static String requestPolicy(String action, String arguments) {
        return WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions['%s'])
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'%s',%s)
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """.formatted(action, action, arguments);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2800, batch = "ordinary_craft_supply")
    public static void craftFromDistantUnlabeledStockAndDeliverToNamedChest(GameTestHelper h) {
        craftShears(h, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2800, batch = "ordinary_craft_named_output")
    public static void namedCopiesAddedAfterCheckpointDoNotFulfillTheCraft(GameTestHelper h) {
        craftShears(h, true);
    }

    @GameTest(templateNamespace = "wayfolk_craft_stock_changed", template = "empty16",
        timeoutTicks = 2800, batch = "craft_stock_changed")
    public static void changedOrdinaryStockReplansTheSameRequestedBench(GameTestHelper h) {
        craftBenchAfterSourceEdit(h, false);
    }

    @GameTest(templateNamespace = "wayfolk_craft_stock_changed", template = "empty16",
        timeoutTicks = 2800, batch = "craft_stock_blocked")
    public static void blockedLoadedStockReplansTheSameRequestedBench(GameTestHelper h) {
        craftBenchAfterSourceEdit(h, true);
    }

    private static void craftBenchAfterSourceEdit(GameTestHelper h, boolean blockLid) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var sourceA = new BlockPos(5, 1, 5);
        var sourceB = new BlockPos(12, 1, 5);
        var destination = new BlockPos(8, 1, 10);
        for (var at : new BlockPos[]{sourceA, sourceB, destination}) h.setBlock(at, Blocks.CHEST);
        var a = (Container) h.getBlockEntity(sourceA);
        var b = (Container) h.getBlockEntity(sourceB);
        a.setItem(0, new ItemStack(Items.OAK_PLANKS, 4));
        b.setItem(0, new ItemStack(Items.SPRUCE_PLANKS, 4));
        NewOwnerWoodTests.label(h, destination, "Bench Order");
        var owner = RemoteInboxTests.human(server, "CraftStockEdit", new RemoteInboxTests.Witness());
        var standing = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3, 1, 9)));
        owner.teleportTo(h.getLevel(), standing.x, standing.y, standing.z, 0, 0);
        var pointA = h.absolutePos(sourceA);
        var pointB = h.absolutePos(sourceB);
        String policy = requestPolicy("craft_items", "{items={{item='crafting_table',count=1}},name='Bench Order'}")
            + """
                local approach=approachContainer
                function approachContainer(x,y,z)
                  if not memory.get('fixture_stock_changed') then
                    local selected=x==%d and y==%d and z==%d and 'a'
                      or x==%d and y==%d and z==%d and 'b'
                    if selected then
                      memory.set('fixture_selected_supply',selected)
                      while not memory.get('fixture_stock_changed') do coroutine.yield() end
                    end
                  end
                  return approach(x,y,z)
                end
                """.formatted(pointA.getX(), pointA.getY(), pointA.getZ(), pointB.getX(), pointB.getY(), pointB.getZ());
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 5), policy);
        String message = "Make one crafting table and put it in Bench Order.";
        String actor = owner.getUUID().toString();
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });
        ItemStack[] displaced = {ItemStack.EMPTY};
        ItemStack[] named = {ItemStack.EMPTY};
        Container[] changed = {null};
        BlockPos[] obstructed = {null};
        h.onEachTick(() -> {
            if (changed[0] == null) {
                var selected = WayfolkTests.lua(name, "return memory.get('fixture_selected_supply')");
                if (!selected.equals("a") && !selected.equals("b")) return;
                changed[0] = selected.equals("a") ? a : b;
                displaced[0] = changed[0].getItem(0).copy();
                h.assertTrue(displaced[0].getCount() == 4, "selected ordinary stock was touched before the edit");
                if (blockLid) {
                    obstructed[0] = selected.equals("a") ? sourceA : sourceB;
                    h.setBlock(obstructed[0].above(), Blocks.STONE);
                    var pos = h.absolutePos(obstructed[0]);
                    h.assertTrue(ChestBlock.getContainer((ChestBlock) Blocks.CHEST, h.getBlockState(obstructed[0]),
                        h.getLevel(), pos, false) == null, "the lid obstruction did not close the actual container");
                } else {
                    owner.getInventory().setItem(0, displaced[0].copy());
                    named[0] = displaced[0].copy();
                    named[0].setHoverName(Component.literal("Player's named planks"));
                    changed[0].setItem(0, named[0].copy());
                }
                WayfolkTests.lua(name, "memory.set('fixture_stock_changed',true)");
                return;
            }
            var other = changed[0] == a ? b : a;
            if (blockLid) {
                h.assertTrue(ItemStack.matches(changed[0].getItem(0), displaced[0])
                    && h.getBlockState(obstructed[0].above()).is(Blocks.STONE),
                    "blocked stock or its obstruction changed");
            } else {
                h.assertTrue(ItemStack.matches(changed[0].getItem(0), named[0])
                    && ItemStack.matches(owner.getInventory().getItem(0), displaced[0]), "changed stock left its actual owner or slot");
            }
            var status = WayfolkTests.lua(name, "local r=memory.get('requests')[1];return r.status");
            if (status.equals("blocked")) h.fail("same bench request stopped after the observed stock edit; "
                + WayfolkTests.lua(name, "return memory.get('requests')[1].error")
                + "; other planks=" + other.getItem(0).getCount()
                + "; benches delivered=" + WayfolkTests.stored(h, destination, Items.CRAFTING_TABLE));
            if (!status.equals("done")) return;
            var point = h.absolutePos(destination);
            h.assertTrue(other.getItem(0).isEmpty() && WayfolkTests.stored(h, destination, Items.CRAFTING_TABLE) == 1
                && WayfolkTests.count(name, Items.CRAFTING_TABLE) == 0, "the actual bench and its four ingredients did not conserve");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local r=rows[1];local o=r.outputs[1];local d=o.destination
                return #rows==1 and r.id==1 and r.actor=='%s' and r.recipient==r.actor and r.source.text=='%s'
                  and o.item=='crafting_table' and o.count==1 and o.delivered==1 and d.x==%d and d.y==%d and d.z==%d
                  and memory.get('__transfer')==nil
                """.formatted(actor, message, point.getX(), point.getY(), point.getZ()))),
                "the exact private bench request or destination changed");
            WayfolkTests.despawn(h, name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }

    private static void craftShears(GameTestHelper h, boolean addNamedCopies) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        for (int x = 1; x < 39; x++) for (int z = 2; z < 12; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            // Keep the long ordinary approach clear of ambient falling gravel and fluids.
            for (int y = 1; y <= 4; y++) {
                boolean edge = x == 1 || x == 38 || z == 2 || z == 11 || y == 4;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        var source = new BlockPos(34, 1, 7);
        var result = new BlockPos(9, 1, 8);
        var neighbor = new BlockPos(6, 1, 6);
        for (var pos : new BlockPos[]{source, result, neighbor}) h.setBlock(pos, Blocks.CHEST);
        String destinationName = addNamedCopies ? "Fresh Tool Order" : "Tool Order";
        NewOwnerWoodTests.label(h, result, destinationName);
        var supplies = (Container) h.getBlockEntity(source);
        var unrelated = (Container) h.getBlockEntity(neighbor);
        var protectedStock = new ItemStack(Items.IRON_INGOT, 5);
        protectedStock.setHoverName(Component.literal("Keep this iron"));
        var protectedTool = new ItemStack(Items.SHEARS);
        protectedTool.setHoverName(Component.literal("Keep these shears"));
        supplies.setItem(0, protectedStock.copy());
        supplies.setItem(1, new ItemStack(Items.IRON_INGOT, 7));
        unrelated.setItem(0, protectedTool.copy());
        var inbox = new RemoteInboxTests.Witness();
        var owner = RemoteInboxTests.human(server, addNamedCopies ? "NamedCraftCopies" : "OrdinaryCraft", inbox);
        var standing = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3, 1, 10)));
        owner.teleportTo(h.getLevel(), standing.x, standing.y, standing.z, 0, 0);
        var recipient = owner.getUUID().toString();
        String message = "Make two shears and put them in " + destinationName + ".";
        var start = new BlockPos(3, 1, 7);
        String policy = requestPolicy("craft_items", "{items={{item='shears',count=2}},name='" + destinationName + "'}");
        if (addNamedCopies) {
            policy += """
                local lookup=lookupRecipe
                lookupRecipe=function(item,candidates)
                  if item=='shears' and not memory.get('fixture_craft_output_checkpoint') then
                    memory.set('fixture_craft_output_checkpoint',true)
                    waitTicks(4)
                    jobs.checkpoint({phase='before the first requested shears recipe'})
                  end
                  return lookup(item,candidates)
                end
                """;
        }
        var name = WayfolkTests.spawn(h, start, policy);
        var bot = Folks.get(name);
        var namedCopy1 = protectedTool.copy();
        namedCopy1.setDamageValue(2);
        var namedCopy2 = protectedTool.copy();
        namedCopy2.setDamageValue(7);
        int[] generation = {-1};
        h.assertTrue(bot.blockPosition().distSqr(h.absolutePos(source)) > 24 * 24,
            "the loaded supply must start outside the general block inspection radius");
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(supplies.getItem(0), protectedStock)
                && ItemStack.matches(unrelated.getItem(0), protectedTool), "unrelated or named stock changed");
            if (addNamedCopies && generation[0]<0 && "true".equals(WayfolkTests.lua(name,
                "memory.get('fixture_craft_output_checkpoint')==true"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local o=memory.get('requests')[1].outputs[1];"
                    +"return o.plainBaseline==0 and o.craftTarget==2 and o.delivered==0")),
                    "ordinary output was not checkpointed before the player added named copies");
                bot.getInventory().setItem(20,namedCopy1.copy());
                bot.getInventory().setItem(21,namedCopy2.copy());
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "craft reload did not start");
            }
            if (generation[0]>=0) {
                h.assertTrue(bot.getInventory().items.stream().anyMatch(s->ItemStack.matches(s,namedCopy1))
                    && bot.getInventory().items.stream().anyMatch(s->ItemStack.matches(s,namedCopy2)),
                    "the request consumed or delivered one of the new named copies");
                if (!WayfolkTests.reloaded(h,bot,generation[0])) return;
            }
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (state.equals("blocked")) h.fail("ordinary craft blocked: " + WayfolkTests.lua(name,
                "return memory.get('requests')[1].error") + "; ordinary iron left=" + supplies.getItem(1).getCount()
                + "; delivered=" + WayfolkTests.stored(h, result, Items.SHEARS));
            if (!state.equals("done")) return;
            h.assertTrue(supplies.getItem(1).is(Items.IRON_INGOT) && supplies.getItem(1).getCount() == 3
                && WayfolkTests.stored(h, result, Items.SHEARS) == 2
                && WayfolkTests.stored(h, source, Items.SHEARS) == 0
                && WayfolkTests.stored(h, neighbor, Items.SHEARS) == 1
                && WayfolkTests.count(name, Items.IRON_INGOT) == 0
                && WayfolkTests.count(name, Items.SHEARS) == (addNamedCopies ? 2 : 0)
                && (!addNamedCopies || generation[0]>=0),
                "withdrawal, ingredients or finished items did not conserve at the selected chests");
            var target = h.absolutePos(result);
            String notice = "your 2 pairs of shears are in the chest labeled " + destinationName + " at "
                + target.getX() + ", " + target.getY() + ", " + target.getZ() + ".";
            var outcome = inbox.lines.stream().filter(line -> line.contains("your ") && line.contains("shears")).findFirst();
            if (outcome.isEmpty()) return;
            h.assertTrue(outcome.get().contains(notice), "craft reply did not describe the actual quantity and named chest");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1];local o=r.outputs[1];local d=o.destination
                return r.recipient=='%s' and r.source.text=='%s' and o.item=='shears'
                  and o.count==2 and o.delivered==2 and d.x==%d and d.y==%d and d.z==%d
                  and #(memory.get('shared_storage') or {})==0 and #((memory.get('storage') or {}).metals or {})==0
                  and memory.get('__transfer')==nil and storage.register==nil and storage.chests==nil
                """.formatted(recipient, message, target.getX(), target.getY(), target.getZ()))),
                "exact private delivery receipt, conversation or storage setup changed");
            var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var saved = signals.getAsJsonArray("requests").get(0).getAsJsonObject();
            var output = saved.getAsJsonArray("outputs").get(0).getAsJsonObject();
            var destination = output.getAsJsonObject("destination");
            h.assertTrue(saved.get("recipient").getAsString().equals(recipient)
                && saved.getAsJsonObject("source").get("text").getAsString().equals(message)
                && saved.get("destination").getAsString().equals(destinationName)
                && output.get("item").getAsString().equals("shears") && output.get("delivered").getAsInt() == 2
                && destination.get("x").getAsInt() == target.getX() && destination.get("y").getAsInt() == target.getY()
                && destination.get("z").getAsInt() == target.getZ(),
                "typed developer read lost the actual private crafting receipt");
            WayfolkTests.despawn(h, name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4000, batch = "ordinary_chest_placement")
    public static void placeExistingDoubleChestFromUnlabeledStockAcrossReload(GameTestHelper h) {
        placeDoubleChest(h, false, new ItemStack(Items.STICK, 4));
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4000, batch = "ordinary_chest_changed_slot")
    public static void placeExistingDoubleChestWithoutSpendingANamedSwap(GameTestHelper h) {
        placeDoubleChest(h, true, ItemStack.EMPTY);
    }

    @GameTest(templateNamespace = "wayfolk_craft_stock_changed", template = "empty16",
        timeoutTicks = 4000, batch = "ordinary_chest_tool_hotbar")
    public static void placeExistingDoubleChestWithAFullToolHotbar(GameTestHelper h) {
        var axe = new ItemStack(Items.STONE_AXE);
        axe.setDamageValue(2);
        placeDoubleChest(h, false, axe);
    }

    @GameTest(template="empty64x16",timeoutTicks=4000,batch="ordinary_chest_pair_and_single")
    public static void placesThreeChestsInTheOnlyReachablePairAndSingleSites(GameTestHelper h) {
        var server=h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer,"requires an isolated test world");
        var anchor=new BlockPos(8,1,8);
        var a=new BlockPos(7,1,6);
        var b=a.east();
        var single=new BlockPos(10,1,8);
        var source=new BlockPos(5,1,5);
        var walkableSlab=Blocks.SMOOTH_STONE_SLAB.defaultBlockState().setValue(
            net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.TOP);
        for (int x=1;x<=15;x++) for (int z=1;z<=14;z++) {
            h.setBlock(x,0,z,walkableSlab);
            for (int y=1;y<=4;y++) h.setBlock(x,y,z,Blocks.AIR);
            h.setBlock(x,5,z,Blocks.GLASS);
        }
        for (var cell : new BlockPos[]{anchor,a,b,single}) h.setBlock(cell.below(),Blocks.STONE);
        h.setBlock(source,Blocks.CHEST);
        var supplies=(Container)h.getBlockEntity(source);
        supplies.setItem(0,new ItemStack(Items.CHEST,6));
        var named=new ItemStack(Items.CHEST);
        named.setHoverName(Component.literal("Keep the named spare"));
        supplies.setItem(1,named.copy());
        var owner=NewOwnerWoodTests.player(h,"PairAndSingle",anchor);
        var at=owner.position();
        var actor=owner.getStringUUID();
        String name=WayfolkTests.spawn(h,new BlockPos(6,1,9),
            requestPolicy("place_chests","{items={{item='chest',count=3}}}"));
        var bot=Folks.get(name);
        int[] generation={-1};
        h.runAfterDelay(3,()->{
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),"PairAndSingle","Place three chests here.",actor);
        });
        h.onEachTick(()->{
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status");
            if (state.equals("blocked")) h.fail("three-chest request blocked: "+WayfolkTests.lua(name,
                "return memory.get('requests')[1].error")+"; source remaining="+supplies.getItem(0).getCount());
            if (generation[0]<0 && WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.chestConsumed").equals("2")) {
                generation[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"three-chest reload did not start");
            }
            if (!state.equals("done") || generation[0]<0 || !WayfolkTests.reloaded(h,bot,generation[0])) return;
            for (var cell : new BlockPos[]{a,b,single}) {
                h.assertBlockPresent(Blocks.CHEST,cell);
                var position=h.absolutePos(cell);
                var chest=net.minecraft.world.level.block.ChestBlock.getContainer(
                    (net.minecraft.world.level.block.ChestBlock)Blocks.CHEST,h.getBlockState(cell),h.getLevel(),position,false);
                h.assertTrue(chest!=null && chest.getContainerSize()==(cell.equals(single)?27:54),
                    "the three requested chests did not form the reachable pair and single");
            }
            h.assertTrue(supplies.getItem(0).getCount()==3 && ItemStack.matches(supplies.getItem(1),named)
                && WayfolkTests.count(name,Items.CHEST)==0,"physical chest acquisition and placement did not conserve stock");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.count==3 "
                +"and r.chestFetched==3 and r.chestConsumed==3 and r.recipient=='"+actor+"' and r.target.x=="+at.x
                +" and r.target.y=="+at.y+" and r.target.z=="+at.z+" and #r.chestPlan.cells==3 and not memory.get('__transfer')")),
                "the original request lost an exact site, quantity or custody receipt");
            System.out.println("PASS ordinary requested chest count3: actual joined54 plus single27, exact stock and native reload.");
            WayfolkTests.despawn(h,name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }

    private static void placeDoubleChest(GameTestHelper h, boolean swapMaterial, ItemStack ordinaryHotbarStack) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var source = new BlockPos(4, 1, 4);
        var table = new BlockPos(11, 1, 10);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(table, Blocks.CRAFTING_TABLE);
        var supplies = (Container) h.getBlockEntity(source);
        var named = new ItemStack(Items.CHEST);
        named.setHoverName(Component.literal("Keep this chest"));
        supplies.setItem(0, named.copy());
        supplies.setItem(1, new ItemStack(Items.CHEST, 6));
        supplies.setItem(2, new ItemStack(Items.OAK_PLANKS, 16));
        var owner = NewOwnerWoodTests.player(h, swapMaterial ? "NamedChestSwap" : "OrdinaryChest", new BlockPos(9, 1, 10));
        var recipient = owner.getUUID().toString();
        var at = owner.position();
        String message = "Place a double chest here by the crafting table using our existing chests.";
        String policy = requestPolicy("place_chests", "{items={{item='chest',count=2}}}");
        if (swapMaterial) {
            policy += """
                local previousPlacement=placeAt
                placeAt=function(site,x,y,z,pattern,options)
                  if pattern=='^chest$' and options and options.slot and not options.perform
                      and not memory.get('fixture_chest_slot') then
                    memory.set('fixture_chest_slot',options.slot)
                    waitTicks(2)
                  end
                  return previousPlacement(site,x,y,z,pattern,options)
                end
                local interact=interactBlock
                interactBlock=function(action,x,y,z,details)
                  if action=='placeOrdinaryBlock' and details.placement.item=='chest'
                      and not memory.get('fixture_chest_slot') then
                    memory.set('fixture_chest_slot',details.placement.slot)
                    waitTicks(2)
                  end
                  return interact(action,x,y,z,details)
                end
                """;
        }
        var name = WayfolkTests.spawn(h, new BlockPos(5,1,6),policy);
        var bot = Folks.get(name);
        bot.getInventory().setItem(0, named.copy());
        var namedStick = new ItemStack(Items.STICK);
        namedStick.setHoverName(Component.literal("Keep the hotbar contents"));
        for (int slot=1;slot<=(swapMaterial?6:7);slot++) bot.getInventory().setItem(slot,namedStick.copy());
        var swappedChest = new ItemStack(Items.CHEST);
        swappedChest.setHoverName(Component.literal("Keep the chest from the swapped slot"));
        if (swapMaterial) bot.getInventory().setItem(20,swappedChest.copy());
        else bot.getInventory().setItem(8, ordinaryHotbarStack.copy());
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, recipient);
        });
        int[] generation = {-1};
        int[] changedSlot = {-1};
        h.onEachTick(() -> {
            h.assertTrue(ItemStack.matches(supplies.getItem(0), named) && ItemStack.matches(bot.getInventory().getItem(0), named),
                "named chest moved or was consumed");
            for (int slot=1;slot<=(swapMaterial?6:7);slot++)
                h.assertTrue(ItemStack.matches(bot.getInventory().getItem(slot), namedStick), "a named hotbar stack moved");
            if (swapMaterial && changedSlot[0]<0) {
                String selected = WayfolkTests.lua(name,"return memory.get('fixture_chest_slot') or 'pending'");
                if (!selected.equals("pending") && !selected.startsWith("error:")) {
                    int slot = Integer.parseInt(selected);
                    var inventory = bot.getInventory();
                    var ordinary = inventory.getItem(slot);
                    h.assertTrue(ordinary.is(Items.CHEST) && !ordinary.hasTag() &&
                        ItemStack.matches(inventory.getItem(20),swappedChest),"fixture could not change the selected ordinary chest");
                    inventory.setItem(slot,swappedChest.copy());
                    inventory.setItem(20,ordinary);
                    changedSlot[0]=slot;
                }
            }
            if (changedSlot[0]>=0) h.assertTrue(ItemStack.matches(bot.getInventory().getItem(changedSlot[0]),swappedChest),
                "the placement used the named chest swapped into the selected slot");
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, bot, generation[0])) return;
            String status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (status.equals("blocked")) h.fail("ordinary placement blocked: " + WayfolkTests.lua(name,
                "return memory.get('requests')[1].error") + "; ordinary chests left=" + supplies.getItem(1).getCount());
            if (generation[0] < 0 && WayfolkTests.lua(name,
                "local r=(memory.get('requests') or {})[1];return r and r.chestConsumed").equals("1")) {
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "placement reload did not start");
                return;
            }
            if (!status.equals("done")) return;
            h.assertTrue(generation[0] >= 0 && supplies.getItem(1).getCount() == 4 && supplies.getItem(2).getCount() == 16
                && WayfolkTests.count(name,Items.CHEST)==(swapMaterial?2:1), "two ordinary chests were not acquired and spent exactly once");
            if (swapMaterial) h.assertTrue(changedSlot[0]>=0,"the selected ordinary slot was not challenged");
            else h.assertTrue(bot.getInventory().items.subList(9, 36).stream().anyMatch(stack ->
                ItemStack.matches(stack, ordinaryHotbarStack)),
                "the ordinary hotbar swap did not preserve the exact displaced stack");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1];local c=r.chestPlan.cells
                return r.recipient=='%s' and r.count==2 and r.target.x==%s and r.target.z==%s
                  and r.chestConsumed==2 and r.chestFetched==2 and #c==2 and c[1].placed and c[2].placed
                  and #((memory.get('storage') or {}).stone or {})==0 and memory.get('__transfer')==nil
                """.formatted(recipient, at.x, at.z))), "placement quantity, original position or recipient changed");
            var a = chestPosition(name, 1);
            var b = chestPosition(name, 2);
            h.assertTrue(a.distManhattan(b) == 1 && h.getLevel().isEmptyBlock(a.above()) && h.getLevel().isEmptyBlock(b.above()),
                "chest halves were not adjacent with clear lids");
            var state = h.getLevel().getBlockState(a);
            var chest = net.minecraft.world.level.block.ChestBlock.getContainer(
                (net.minecraft.world.level.block.ChestBlock) Blocks.CHEST, state, h.getLevel(), a, false);
            h.assertTrue(chest != null && chest.getContainerSize() == 54, "the joined double chest did not physically exist");
            long observation = Wayfolk.devInspect(name, "inspect_self", "{}");
            var publicStatus = JsonParser.parseString(Wayfolk.devInspectResult(observation)).getAsJsonObject();
            h.assertTrue(publicStatus.get("ok").getAsBoolean() && publicStatus.getAsJsonArray("requests").isEmpty(),
                "public observation exposed the private placement receipt");
            WayfolkTests.despawn(h, name);
            server.getPlayerList().remove(owner);
            h.succeed();
        });
    }

    private static BlockPos chestPosition(String name, int i) {
        String cell = WayfolkTests.lua(name, "local c=memory.get('requests')[1].chestPlan.cells[" + i
            + "];return c.x..','..c.y..','..c.z");
        String[] axis = cell.split(",");
        return new BlockPos(Integer.parseInt(axis[0]), Integer.parseInt(axis[1]), Integer.parseInt(axis[2]));
    }
}
