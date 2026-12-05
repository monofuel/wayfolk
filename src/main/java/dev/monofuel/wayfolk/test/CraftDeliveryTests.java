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
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_craft_delivery")
@PrefixGameTestTemplate(false)
public class CraftDeliveryTests {
    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "craft_lantern_working_torch")
    public static void lanternUsesOneWorkingTorchAndKeepsAnotherRequestsStock(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        WayfolkTests.floor(h);
        var source = new BlockPos(5, 1, 6);
        var destination = new BlockPos(10, 1, 7);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(destination, Blocks.CHEST);
        h.setBlock(new BlockPos(7, 1, 6), Blocks.CRAFTING_TABLE);
        NewOwnerWoodTests.label(h, destination, "Lantern Order");
        var stock = (Container) h.getBlockEntity(source);
        var markedNuggets = new ItemStack(Items.IRON_NUGGET, 3);
        markedNuggets.setHoverName(Component.literal("Keep the marked iron"));
        stock.setItem(0, markedNuggets.copy());
        stock.setItem(1, new ItemStack(Items.IRON_NUGGET, 8));
        var owner = NewOwnerWoodTests.player(h, "LanternCheck", new BlockPos(9, 1, 12));
        var actor = owner.getUUID().toString();
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 7), OrdinaryCraftSupplyTests.requestPolicy(
            "craft_items", "{items={{item='lantern',count=1}},name='Lantern Order'}"));
        var inventory = Folks.get(name).getInventory();
        var markedTorches = new ItemStack(Items.TORCH, 2);
        markedTorches.setHoverName(Component.literal("Keep the marked torches"));
        inventory.setItem(0, markedTorches.copy());
        inventory.setItem(1, new ItemStack(Items.TORCH, 3));
        h.runAfterDelay(3, () -> {
            var setup = """
                local due=tick+24000
                memory.set('request_sequence',920)
                memory.set('requests',{{id=920,kind='craft',status='blocked',blockedAt=tick,
                  retryAt=due,retryClockTick=due,retryClock=wallClock()+1200,
                  actor='previous-owner',recipient='previous-owner',
                  outputs={{item='lantern',count=2,delivered=0,ingredientReserve={torch=2}}}}})
                memory.set('lantern_fixture_clock',memory.get('requests')[1].retryClock)
                return true
                """;
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "the earlier accepted stock was not retained");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Make one lantern and put it into Lantern Order.", actor);
        });
        h.succeedWhen(() -> {
            var status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if (status.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[2].error"));
            h.assertTrue(status.equals("done"), "the lantern request has not finished");
            h.assertTrue(ItemStack.matches(stock.getItem(0), markedNuggets) && stock.getItem(1).isEmpty()
                && inventory.items.stream().anyMatch(stack -> ItemStack.matches(stack, markedTorches))
                && WayfolkTests.count(name, Items.TORCH) == 4
                && WayfolkTests.stored(h, destination, Items.LANTERN) == 1
                && WayfolkTests.count(name, Items.LANTERN) == 0,
                "the original lantern or exact ordinary and named ingredients did not reconcile");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local other,r=table.unpack(memory.get('requests'))
                return other.id==920 and other.status=='blocked' and other.recipient=='previous-owner'
                  and other.retryClock==memory.get('lantern_fixture_clock') and other.outputs[1].ingredientReserve.torch==2
                  and other.outputs[1].delivered==0 and r.id==921 and r.actor=='%s' and r.recipient=='%s'
                  and r.outputs[1].count==1 and r.outputs[1].delivered==1 and memory.get('__transfer')==nil
                """.formatted(actor, actor))), "the private recipe made changes to the other request's stock or deadline");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2600, batch = "craft_sticks_from_logs")
    public static void privateCraftMakesSticksFromUnlabeledLogs(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        WayfolkTests.floor(h);
        var source = new BlockPos(10, 1, 5);
        var destination = new BlockPos(6, 1, 11);
        h.setBlock(source, Blocks.CHEST);
        h.setBlock(destination, Blocks.CHEST);
        NewOwnerWoodTests.label(h, destination, "Stick Order");
        var stock = (Container) h.getBlockEntity(source);
        var marked = new ItemStack(Items.OAK_LOG, 3);
        marked.setHoverName(Component.literal("Keep these logs"));
        stock.setItem(0, marked.copy());
        stock.setItem(1, new ItemStack(Items.OAK_LOG, 2));
        var owner = NewOwnerWoodTests.player(h, "StickChainCheck", new BlockPos(11, 1, 12));
        var actor = owner.getUUID().toString();
        String policy = OrdinaryCraftSupplyTests.requestPolicy("craft_items", "{items={{item='stick',count=8}},name='Stick Order'}") + """
            local interact=interactBlock
            interactBlock=function(action,x,y,z,options)
              local moved,why=interact(action,x,y,z,options)
              if action=='transfer' and options.direction=='withdraw' and options.item=='oak_log'
                  and moved and moved.moved>0 and not memory.get('fixture_log_withdrawn') then
                local receipt=memory.get('__transfer')
                memory.set('fixture_log_withdrawn',{moved=moved.moved,guarded=receipt and
                  receipt.handler=='ordinary_supply' and receipt.requirePlain and receipt.item=='oak_log'
                  and receipt.slot==1 and receipt.count==1 and receipt.beforeHave==0 or false})
                while true do coroutine.yield() end
              end
              return moved,why
            end
            """;
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 5), policy);
        var bot = Folks.get(name);
        h.runAfterDelay(3, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Make eight sticks and put them into Stick Order.", actor);
        });
        int[] generation = {-1};
        h.onEachTick(() -> {
            if (generation[0] >= 0
                || !"true".equals(WayfolkTests.lua(name, "memory.get('fixture_log_withdrawn')~=nil"))) return;
            h.assertTrue(ItemStack.matches(stock.getItem(0), marked) && stock.getItem(1).getCount() == 1
                && WayfolkTests.count(name, Items.OAK_LOG) == 1 && WayfolkTests.stored(h, destination, Items.STICK) == 0,
                "withdrawal did not move exactly one ordinary log before crafting");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('fixture_log_withdrawn').guarded")),
                "the actual recipe withdrawal moved the log without a recoverable ordinary transfer receipt");
            generation[0] = ReloadCoordinator.generation();
            server.saveEverything(true, false, true);
            // An unconfirmed container action cannot use the normal hot-reload checkpoint.
            ReloadCoordinator.stop();
            Folks.attach(server);
            ReloadCoordinator.start();
            var error = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
            h.assertTrue(error.isEmpty(), "restore the isolated request policy: " + error);
        });
        h.succeedWhen(() -> {
            h.assertTrue(generation[0] >= 0 && WayfolkTests.reloaded(h, bot, generation[0]),
                "the real ingredient withdrawal has not resumed after restarting the native runtime");
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status or 'none'");
            if (state.equals("blocked")) h.fail(WayfolkTests.lua(name, "memory.get('requests')[1].error"));
            h.assertTrue(state.equals("done"), "the original request has not finished");
            h.assertTrue(ItemStack.matches(stock.getItem(0), marked)
                && ItemStack.matches(stock.getItem(1), new ItemStack(Items.OAK_LOG))
                && WayfolkTests.stored(h, destination, Items.STICK) == 8
                && WayfolkTests.stored(h, source, Items.STICK) == 0
                && WayfolkTests.count(name, Items.STICK) == 0, "the exact ingredient and output stacks did not reconcile");
            HarvestDepositTests.assertOrdinaryStorage(h, (Container) h.getBlockEntity(destination), "stocked a custom stick");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return r.actor=='%s' and r.recipient=='%s' and r.outputs[1].count==8 and r.outputs[1].delivered==8
                  and memory.get('fixture_log_withdrawn').moved==1 and memory.get('__transfer')==nil
                """.formatted(actor, actor))), "private receipt or custody did not follow the original request");
            System.out.println("PASS ordinary unlabeled log withdrawal recovered after restarting the native runtime; exactly eight new sticks delivered to Stick Order");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2600, batch = "craft_workshop_station")
    public static void privateCraftRestoresTheOrdinaryWorkshopTable(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var wood = new BlockPos(3, 1, 8);
        var stone = new BlockPos(11, 1, 8);
        var station = new BlockPos(7, 1, 6);
        h.setBlock(wood, Blocks.CHEST);
        h.setBlock(stone, Blocks.CHEST);
        NewOwnerWoodTests.label(h, wood, "Wood");
        NewOwnerWoodTests.label(h, stone, "Stone & Building");
        var woodStock = (Container) h.getBlockEntity(wood);
        var namedPlanks = new ItemStack(Items.OAK_PLANKS, 8);
        namedPlanks.setHoverName(Component.literal("Personal workshop planks"));
        woodStock.setItem(0, namedPlanks.copy());
        woodStock.setItem(1, new ItemStack(Items.OAK_PLANKS, 12));
        var owner = NewOwnerWoodTests.player(h, "WorkshopCheck", new BlockPos(11, 1, 11));
        var actor = owner.getUUID().toString();
        String request = "Make one chest and put it in shared storage.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 6),
            OrdinaryCraftSupplyTests.requestPolicy("craft_items", "{items={{item='chest',count=1}}}"));
        var bot = Folks.get(name);
        var inventory = bot.getInventory();
        var namedTable = new ItemStack(Items.CRAFTING_TABLE);
        namedTable.setHoverName(Component.literal("Personal crafting table"));
        inventory.setItem(0, namedTable.copy());
        inventory.setItem(1, new ItemStack(Items.CRAFTING_TABLE));
        inventory.setItem(2, new ItemStack(Items.OAK_PLANKS, 4));
        var cell = h.absolutePos(station);
        h.runAfterDelay(3, () -> {
            String setup = """
                local s=settlement.get()
                s.buildings.workshop={id='workshop',purpose='communal workshop',state='complete',
                  furniture={{item='crafting_table',x=%d,y=%d,z=%d}}}
                memory.set('settlement',s)
                local due=tick+20000
                memory.set('request_sequence',900)
                memory.set('requests',{{id=900,kind='craft',status='blocked',blockedAt=tick,
                  retryAt=due,retryClockTick=due,retryClock=wallClock()+1000,actor='%s',recipient='%s',
                  outputs={{item='crafting_table',count=1,delivered=0,ingredientReserve={oak_planks=4}}}}})
                memory.set('fixture_clock',memory.get('requests')[1].retryClock)
                return true
                """.formatted(cell.getX(), cell.getY(), cell.getZ(), actor, actor);
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "workstation fixture setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), request, actor);
        });

        int[] generation = {-1};
        h.onEachTick(() -> {
            h.assertTrue(inventory.items.stream().anyMatch(stack -> ItemStack.matches(stack, namedTable)),
                "restoring the crafting station consumed the named table");
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, bot, generation[0])) return;
            if (generation[0] < 0 && h.getBlockState(station).is(Blocks.CRAFTING_TABLE)) {
                h.assertTrue(WayfolkTests.stored(h, stone, Items.CHEST) == 0, "request delivered before the workstation reload");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "workstation reload did not start");
                return;
            }
            String status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if (status.equals("blocked")) h.fail("private workstation craft blocked: " + WayfolkTests.lua(name, "memory.get('requests')[2].error"));
            if (!status.equals("done")) return;
            h.assertTrue(generation[0] >= 0, "ordinary table was not observed before reload");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, station);
            h.assertTrue(WayfolkTests.count(name, Items.CRAFTING_TABLE) == 2 && WayfolkTests.count(name, Items.OAK_PLANKS) == 4
                && WayfolkTests.stored(h, stone, Items.CHEST) == 1 && woodStock.getItem(1).isEmpty()
                && ItemStack.matches(woodStock.getItem(0), namedPlanks), "table, planks and chest did not conserve");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local r=rows[2];local o=r.outputs[1];local other=rows[1]
                local t=memory.get('crafting_table')
                return #rows==2 and r.id==901 and r.actor=='%s' and r.recipient=='%s'
                  and r.source.text=='%s' and o.item=='chest' and o.delivered==1 and o.count==1
                  and t.x==%d and t.y==%d and t.z==%d and other.id==900 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_clock') and other.outputs[1].ingredientReserve.oak_planks==4
                  and other.outputs[1].delivered==0 and memory.get('__transfer')==nil
                """.formatted(actor, actor, request, cell.getX(), cell.getY(), cell.getZ()))),
                "private output, workshop or other accepted clock and custody changed");
            System.out.println("PASS ordinary workshop table restored and one private chest delivered across native reload with named and reserved stock intact");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2600, batch = "craft_legacy_torches")
    public static void privateTorchDeliveryRetainsOrdinaryReserveAcrossReload(GameTestHelper h) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var near = new BlockPos(6, 1, 5);
        var partial = new BlockPos(9, 1, 6);
        h.setBlock(near, Blocks.CHEST);
        h.setBlock(partial, Blocks.CHEST);
        NewOwnerWoodTests.label(h, near, "Stone & Building");
        NewOwnerWoodTests.label(h, partial, "Stone & Building");
        var nearStock = (Container) h.getBlockEntity(near);
        var partialStock = (Container) h.getBlockEntity(partial);
        partialStock.setItem(0, new ItemStack(Items.TORCH, 62));
        for (int slot = 1; slot < partialStock.getContainerSize(); slot++) {
            partialStock.setItem(slot, new ItemStack(Items.COBBLESTONE, 64));
        }
        var owner = NewOwnerWoodTests.player(h, "TorchStockCheck", new BlockPos(6, 1, 12));
        var actor = owner.getUUID().toString();
        String request = "Make five torches and put them in shared storage.";
        var name = WayfolkTests.spawn(h, new BlockPos(4, 1, 6),
            OrdinaryCraftSupplyTests.requestPolicy("craft_items", "{items={{item='torch',count=5}}}") + """
            local transfer=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler~='request_delivery' then return transfer(handler,target,item,direction,count,slot,payload,fromSlot,...) end
              if not memory.get('fixture_swap_done') then
                memory.set('fixture_slot',fromSlot or 0)
                while not memory.get('fixture_swap_done') do coroutine.yield() end
              end
              if (payload.delivered or 0)>=2 and not memory.get('fixture_resume') then
                while not memory.get('fixture_resume') do
                  jobs.checkpoint({phase='fixture holding the confirmed partial delivery'})
                  waitTicks(1)
                end
              end
              local moved,why=transfer(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if not memory.get('fixture_first') then memory.set('fixture_first',{moved=moved,why=why or ''}) end
              return moved,why
            end
            """);
        var bot = Folks.get(name);
        var inventory = bot.getInventory();
        var named = new ItemStack(Items.TORCH, 3);
        named.setHoverName(Component.literal("Personal torches"));
        inventory.setItem(0, new ItemStack(Items.TORCH, 6));
        inventory.setItem(1, named.copy());
        inventory.setItem(2, new ItemStack(Items.COAL, 2));
        inventory.setItem(3, new ItemStack(Items.STICK, 2));
        h.runAfterDelay(3, () -> {
            var setup = """
                local due=tick+20000
                memory.set('request_sequence',800)
                memory.set('requests',{{id=800,kind='craft',status='blocked',blockedAt=tick,
                   retryAt=due,retryClockTick=due,retryClock=wallClock()+1000,
                   actor='%s',recipient='%s',
                   outputs={{item='lantern',count=6,delivered=0,ingredientReserve={torch=6}}}}})
                memory.set('fixture_clock',memory.get('requests')[1].retryClock)
                return true
                """.formatted(actor, actor);
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup)), "fixture setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), request, actor);
        });
        int[] generation = {-1};
        boolean[] swapped = {false}, resumed = {false};
        h.onEachTick(() -> {
            if (!swapped[0]) {
                String slotText = WayfolkTests.lua(name, "memory.get('fixture_slot') or -1");
                if (slotText.equals("-1") || slotText.equals("error: no snapshot yet")) return;
                int slot = (int) Double.parseDouble(slotText);
                var selected = inventory.getItem(slot);
                int namedSlot = -1;
                for (int i = 0; i < inventory.items.size(); i++) {
                    if (ItemStack.matches(inventory.getItem(i), named)) namedSlot = i;
                }
                h.assertTrue(namedSlot >= 0 && slot != namedSlot && selected.is(Items.TORCH) && !selected.hasTag(),
                    "fixture expected a selected ordinary torch stack and the original named stack");
                inventory.setItem(slot, inventory.getItem(namedSlot));
                inventory.setItem(namedSlot, selected);
                WayfolkTests.lua(name, "memory.set('fixture_swap_done',true)");
                swapped[0] = true;
                return;
            }
            HarvestDepositTests.assertOrdinaryStorage(h, nearStock, "private torch request stored preexisting named torches");
            HarvestDepositTests.assertOrdinaryStorage(h, partialStock, "private torch request stored preexisting named torches");
            if (generation[0] >= 0 && !resumed[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[2]
                    if r.id~=801 or r.kind~='craft' or r.outputs[1].delivered~=2 or memory.get('__transfer')~=nil then return false end
                    memory.set('fixture_resume',true)
                    return true
                    """)), "reload lost the two confirmed torches or changed the request");
                resumed[0] = true;
                return;
            }
            var state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if (state.equals("blocked")) h.fail("private torch request blocked: " + WayfolkTests.lua(name, "memory.get('requests')[2].error"));
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[2];local first=memory.get('fixture_first')
                return r and r.outputs[1].delivered==2 and first and first.moved==0
                  and first.why:find('the selected ordinary source changed',1,true)~=nil
                  and memory.get('__transfer')==nil
                """))) {
                h.assertTrue(nearStock.isEmpty() && partialStock.getItem(0).getCount() == 64,
                    "the refused source or partial delivery custody disagreed with the world");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),
                    "the isolated native reload did not start");
                return;
            }
            if (!state.equals("done")) return;
            h.assertTrue(resumed[0] && nearStock.getItem(0).is(Items.TORCH) && nearStock.getItem(0).getCount() == 3
                && partialStock.getItem(0).getCount() == 64, "normal delivery did not retain the exact partial and fallback quantities");
            int ordinary = 0, kept = 0;
            for (var stack : inventory.items) {
                if (stack.is(Items.TORCH) && !stack.hasTag()) ordinary += stack.getCount();
                if (ItemStack.matches(stack, named)) kept++;
            }
            h.assertTrue(ordinary == 9 && kept == 1 && WayfolkTests.count(name, Items.COAL) == 0
                && WayfolkTests.count(name, Items.STICK) == 0, "ordinary reserve, named stack or recipe inputs disagreed");
            var destination = h.absolutePos(near);
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local r=rows[2];local o=r.outputs[1];local d=o.destination;local other=rows[1]
                return #rows==2 and r.id==801 and r.kind=='craft' and o.count==5 and o.delivered==5
                  and r.source.text=='%s' and r.actor=='%s' and r.recipient=='%s'
                  and d.x==%d and d.y==%d and d.z==%d and other.id==800 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_clock') and other.outputs[1].ingredientReserve.torch==6
                  and memory.get('__transfer')==nil
                """.formatted(request, actor, actor, destination.getX(), destination.getY(), destination.getZ()))),
                "the accepted torch delivery or other request's identity, deadline or custody changed");
            System.out.println("PASS private five torches delivered as two plus three across native reload with named and reserved stock intact");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    @GameTest(template="empty16",timeoutTicks=2600)
    public static void privateCraftStoresOrdinaryOutputAndKeepsNamedStock(GameTestHelper h) {
        var server=h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer,"requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false,server);
        WayfolkTests.floor(h);
        var wood=new BlockPos(9,1,6);
        var fallback=new BlockPos(2,1,11);
        h.setBlock(wood,Blocks.CHEST);
        h.setBlock(fallback,Blocks.CHEST);
        NewOwnerWoodTests.label(h, wood, "Wood");
        NewOwnerWoodTests.label(h, fallback, "Wood");
        var container=(Container)h.getBlockEntity(wood);
        var fallbackContainer=(Container)h.getBlockEntity(fallback);
        var owner=NewOwnerWoodTests.player(h,"CraftStockCheck",new BlockPos(6,1,12));
        var actor=owner.getUUID().toString();
        var request="Make four sticks and put them in shared storage.";
        var name=WayfolkTests.spawn(h,new BlockPos(4,1,6),
            OrdinaryCraftSupplyTests.requestPolicy("craft_items", "{items={{item='stick',count=4}}}") + """
            local transfer=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='request_delivery' and not memory.get('fixture_swap_done') then
                memory.set('fixture_slot',fromSlot or -2)
                while not memory.get('fixture_swap_done') do coroutine.yield() end
              end
              local moved,why=transfer(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if not memory.get('fixture_first') then memory.set('fixture_first',{moved=moved,why=why or ''}) end
              return moved,why
            end
            """);
        var inventory=Folks.get(name).getInventory();
        var named=new ItemStack(Items.STICK,2);
        named.setHoverName(Component.literal("Personal walking sticks"));
        var hotbarStack = new ItemStack(Items.DIRT, 2);
        hotbarStack.setHoverName(Component.literal("Keep this hotbar stack"));
        var tailStack = new ItemStack(Items.SAND, 3);
        tailStack.setHoverName(Component.literal("Keep this pack stack"));
        inventory.setItem(0,new ItemStack(Items.STICK,2));
        inventory.setItem(10,named.copy());
        inventory.setItem(8, hotbarStack.copy());
        inventory.setItem(34, tailStack.copy());
        inventory.setItem(5,new ItemStack(Items.OAK_PLANKS,2));
        inventory.setItem(6,new ItemStack(Items.RAW_GOLD,4));

        h.runAfterDelay(3,()->{
            var setup="""
                local due=tick+20000
                memory.set('request_sequence',700)
                memory.set('requests',{{id=700,kind='craft',status='blocked',blockedAt=tick,retryAt=due,
                  retryClock=wallClock()+1000,retryClockTick=due,actor='%s',recipient='%s',
                  outputs={{item='raw_gold',count=4,delivered=0}}}})
                memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)
                return true
                """.formatted(actor,actor);
            h.assertTrue("true".equals(WayfolkTests.lua(name,setup)),"fixture storage setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),request,actor);
        });
        int[] generation={-1},changedSlot={-1};
        h.onEachTick(()->{
            if(changedSlot[0]<0){
                var slotText=WayfolkTests.lua(name,"memory.get('fixture_slot') or -1");
                if(slotText.equals("error: no snapshot yet")||slotText.equals("-1")) return;
                int slot=(int) Double.parseDouble(slotText);
                int namedSlot=-1;
                for(int i=0;i<inventory.items.size();i++){
                    if(ItemStack.matches(inventory.getItem(i),named)) namedSlot=i;
                }
                if(slot==-2){
                    for(int i=0;i<inventory.items.size();i++){
                        if(inventory.getItem(i).is(Items.STICK)) {slot=i;break;}
                    }
                }
                h.assertTrue(slot>=0&&namedSlot>=0&&slot!=namedSlot&&WayfolkTests.count(name,Items.OAK_PLANKS)==0,
                    "fixture named or newly crafted sticks were missing before deposit");
                h.assertTrue(namedSlot == 34 && ItemStack.matches(inventory.getItem(35), new ItemStack(Items.STICK, 2))
                    && ItemStack.matches(inventory.getItem(10), hotbarStack) && ItemStack.matches(inventory.getItem(8), tailStack),
                    "parking the two existing sticks lost or changed a displaced stack");
                var selected=inventory.getItem(slot);
                h.assertTrue(selected.is(Items.STICK)&&!selected.hasCustomHoverName(),"the selected stick stack was not ordinary");
                inventory.setItem(slot,inventory.getItem(namedSlot));
                inventory.setItem(namedSlot,selected);
                changedSlot[0]=slot;
                WayfolkTests.lua(name,"memory.set('fixture_swap_done',true)");
                return;
            }
            HarvestDepositTests.assertOrdinaryStorage(h,container,"new craft delivered preexisting named sticks");
            HarvestDepositTests.assertOrdinaryStorage(h,fallbackContainer,"new craft delivered preexisting named sticks");
            var state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked")) h.fail("private craft blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(!state.equals("done")) return;
            if(generation[0]<0){
                server.saveEverything(true,false,true);
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");return;
            }
            if(!WayfolkTests.reloaded(h,Folks.get(name),generation[0])) return;
            int namedCopies=0,ordinary=0;
            for(var stack:inventory.items){
                if(ItemStack.matches(stack,named)) namedCopies++;
                if(stack.is(Items.STICK)&&!stack.hasCustomHoverName()) ordinary+=stack.getCount();
            }
            h.assertTrue(ordinary==2&&namedCopies==1&&WayfolkTests.stored(h,wood,Items.STICK)==0&&
                WayfolkTests.stored(h,fallback,Items.STICK)==4,
                "actual delivery or starting named and ordinary stick totals changed");
            h.assertTrue(WayfolkTests.count(name,Items.OAK_PLANKS)==0&&WayfolkTests.count(name,Items.RAW_GOLD)==4,
                "recipe inputs or the other request's carried stock were not conserved");
            h.assertTrue(ItemStack.matches(inventory.getItem(10), hotbarStack)
                && ItemStack.matches(inventory.getItem(8), tailStack), "reload changed either displaced stack");
            var at=h.absolutePos(fallback);
            h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local rows=memory.get('requests');local r=rows[2];local o=r.outputs[1];local d=o.destination
                local first=memory.get('fixture_first')
                return #rows==2 and r.id==701 and r.status=='done' and r.source.text=='%s'
                  and r.actor=='%s' and r.recipient=='%s' and o.item=='stick' and o.count==4 and o.delivered==4 and o.plainBaseline==2
                  and first.moved==0 and first.why:find('the selected ordinary source changed',1,true)~=nil
                  and d.x==%d and d.y==%d and d.z==%d and rows[1].id==700
                  and rows[1].retryClock==memory.get('fixture_other_clock')
                  and rows[1].outputs[1].delivered==0 and memory.get('__transfer')==nil
                """.formatted(request,actor,actor,at.getX(),at.getY(),at.getZ()))),"private craft, custody or reload receipt changed");
            System.out.println("PASS stored four new ordinary sticks with both starting stacks and other request intact after reload");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
