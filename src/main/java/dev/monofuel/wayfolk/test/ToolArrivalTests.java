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
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_tool_arrival")
@PrefixGameTestTemplate(false)
public final class ToolArrivalTests {
    @GameTest(template = "empty64x16", timeoutTicks = 3000, batch = "saved_iron_pick_request")
    public static void savedIronPickRequestCraftsIntoAnUnlabeledChest(GameTestHelper h) {
        savedIronPick(h, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 3000, batch = "retained_iron_pick_delivery")
    public static void savedPickAlreadyCraftedKeepsItsDestination(GameTestHelper h) {
        savedIronPick(h, true);
    }

    private static void savedIronPick(GameTestHelper h, boolean retainedOutput) {
        WayfolkTests.floor(h);
        var near=new BlockPos(4,1,6);
        var destination=new BlockPos(10,1,6);
        h.setBlock(destination,Blocks.CHEST);
        if (retainedOutput) h.setBlock(near,Blocks.CHEST);
        else h.setBlock(6,1,5,Blocks.CRAFTING_TABLE);
        var name=WayfolkTests.spawn(h,new BlockPos(5,1,6),"");
        var items=Folks.get(name).getInventory();
        var named=new ItemStack(Items.IRON_PICKAXE);
        named.setHoverName(Component.literal("Keep this pick"));
        named.setDamageValue(2);
        var point=h.absolutePos(destination);
        String saved;
        if (retainedOutput) {
            items.add(new ItemStack(Items.IRON_PICKAXE));
            saved=",craftTarget=1,destination={x="+point.getX()+",y="+point.getY()+",z="+point.getZ()+"}";
        } else {
            items.setItem(0,named.copy());
            items.add(new ItemStack(Items.IRON_INGOT,3));
            items.add(new ItemStack(Items.STICK,2));
            saved="";
        }
        var recipient="00000000-0000-4000-8000-000000000084";
        h.runAfterDelay(3,()->WayfolkTests.lua(name,"memory.set('requests',{{id=84,kind='iron_pickaxe',status='queued',count=1,"
            +"delivered=0,sender='FixtureOwner',actor='"+recipient+"',recipient='"+recipient+"'"+saved+"}})"));
        h.succeedWhen(()->{
            var status=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and (r.error or r.status)");
            h.assertTrue(status.equals("done"),"saved iron-pick request unfinished: "+status);
            h.assertTrue(WayfolkTests.stored(h,destination,Items.IRON_PICKAXE)==1 &&
                !((Container)h.getBlockEntity(destination)).getItem(0).hasCustomHoverName(),"the exact ordinary pick did not reach its destination");
            if (retainedOutput) {
                h.assertTrue(WayfolkTests.stored(h,near,Items.IRON_PICKAXE)==0 && WayfolkTests.count(name,Items.IRON_PICKAXE)==0,
                    "recovery moved the pick to another chest or produced an extra copy");
            } else {
                h.assertTrue(items.items.stream().anyMatch(stack->ItemStack.matches(stack,named)) && WayfolkTests.count(name,Items.IRON_PICKAXE)==1
                    && WayfolkTests.count(name,Items.IRON_INGOT)==0 && WayfolkTests.count(name,Items.STICK)==0,
                    "crafting spent the named tool, duplicated it or used the wrong ingredients");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local o=r.outputs and r.outputs[1] or r;"
                +"return r.id==84 and r.actor=='"+recipient+"' and r.recipient=='"+recipient+"' and o.delivered==1 "
                +"and memory.get('__transfer')==nil and (o.destination or {}).x=="+point.getX()+" and next(memory.get('storage') or {})==nil")),
                "saved owner, delivery receipt or unregistered storage changed");
            System.out.println("PASS original iron pick "+(retainedOutput?"retained ready delivery":"crafted from three ingots and two sticks")+" in the exact unlabeled chest");
            WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4500, batch = "ordinary_tool_spare")
    public static void stocksOnlyOneFreshAxeInOrdinaryLoadedStorage(GameTestHelper h) {
        WayfolkTests.floor(h);
        for (int x = 16; x <= 42; x++) for (int z = 4; z <= 10; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            for (int y = 1; y <= 9; y++) {
                boolean edge = x == 42 || z == 4 || z == 10 || y == 9;
                h.setBlock(x, y, z, edge ? Blocks.GLASS : Blocks.AIR);
            }
        }
        // Keep the end of the fixture's original wall open to the distant chest.
        for (int y = 1; y <= 3; y++) h.setBlock(16, y, 7, Blocks.AIR);
        h.setBlock(6, 1, 6, Blocks.CRAFTING_TABLE);
        var destination = new BlockPos(35, 1, 7);
        h.setBlock(destination, Blocks.CHEST);
        var storage = (Container) h.getBlockEntity(destination);
        var named = new ItemStack(Items.STONE_AXE);
        named.setHoverName(Component.literal("Keep this sample"));
        storage.setItem(0, named.copy());
        storage.setItem(1, new ItemStack(Items.COBBLESTONE, 3));
        storage.setItem(2, new ItemStack(Items.STICK, 2));
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), """
            tools.kinds={'axe'}
            jobs.register('ordinary_tool_spare_fixture',function()
              local ok,why=tools.upkeep()
              if ok then ok,why=tools.upkeep() end
              memory.set('spare_result',ok and 'done' or tostring(why))
              return ok
            end)
            function update()
              if not tasks.current() and not memory.get('spare_result') then jobs.start('ordinary_tool_spare_fixture') end
              tasks.step()
            end
            """);
        var bot = Folks.get(name);
        var working = new ItemStack(Items.WOODEN_AXE);
        working.setDamageValue(5);
        bot.getInventory().setItem(0, working.copy());
        var keptNamed = new ItemStack(Items.GOLDEN_AXE);
        keptNamed.setHoverName(Component.literal("Keep the old gold axe"));
        bot.getInventory().setItem(3, keptNamed.copy());
        var retired = new ItemStack(Items.WOODEN_AXE);
        retired.setDamageValue(55);
        bot.getInventory().setItem(4, retired.copy());
        double start = bot.getX();
        double[] farthest = {0};
        int[] generation = {-1};
        h.onEachTick(() -> {
            farthest[0] = Math.max(farthest[0], bot.getX() - start);
            if (generation[0] < 0 && WayfolkTests.count(name, Items.STONE_AXE) == 1) {
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),
                    "could not reload after the fresh axe was crafted");
                return;
            }
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, bot, generation[0])) return;
            var result = WayfolkTests.lua(name, "return memory.get('spare_result')");
            if (result.equals("nil") || result.equals("error: no snapshot yet")) return;
            h.assertTrue(result.equals("done"), "ordinary spare job stopped: " + result);
        });
        h.succeedWhen(() -> {
            h.assertTrue("done".equals(WayfolkTests.lua(name, "return memory.get('spare_result')")),
                "the tool upkeep pass is still working");
            h.assertTrue(generation[0] >= 0 && WayfolkTests.reloaded(h, bot, generation[0])
                && farthest[0] > 25, "missing the physical supply trip or craft reload");
            h.assertTrue(storage.getItem(0).is(Items.STONE_AXE) && ItemStack.matches(storage.getItem(0), named)
                && storage.countItem(Items.STONE_AXE) == 2 && storage.countItem(Items.COBBLESTONE) == 0
                && storage.countItem(Items.STICK) == 0 && WayfolkTests.count(name, Items.STONE_AXE) == 0,
                "the single new spare, exact ingredients or named stock changed");
            h.assertTrue(ItemStack.matches(bot.getInventory().getItem(0), working)
                && "true".equals(WayfolkTests.lua(name, "return not next(memory.get('storage') or {})")),
                "the working axe changed or storage required registration");
            h.assertTrue(java.util.stream.IntStream.range(0, storage.getContainerSize())
                .anyMatch(slot -> ItemStack.matches(storage.getItem(slot), keptNamed))
                && java.util.stream.IntStream.range(0, storage.getContainerSize())
                .anyMatch(slot -> ItemStack.matches(storage.getItem(slot), retired))
                && WayfolkTests.count(name, Items.GOLDEN_AXE) == 0
                && WayfolkTests.count(name, Items.WOODEN_AXE) == 1,
                "upkeep did not preserve both retired tools while retaining the working axe");
            WayfolkTests.despawn(h, name);
        });
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void toolChangedDuringApproachKeepsOwnerAxeAndCompletesHarvest(GameTestHelper h) {
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 55; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);

        var tools = new BlockPos(35, 1, 7);
        var wood = new BlockPos(22, 1, 9);
        var defaultWood = new BlockPos(20, 1, 12);
        var tree = new BlockPos(39, 1, 7);
        var otherTree = new BlockPos(46, 1, 7);
        var saplings = new ItemStack(Items.OAK_SAPLING, 8);
        var retained = new ItemStack(Items.IRON_AXE);
        retained.setHoverName(Component.literal("Owner's axe"));
        var spare = new ItemStack(Items.IRON_AXE);
        spare.setDamageValue(5);
        h.setBlock(tools, Blocks.CHEST);
        h.setBlock(wood, Blocks.CHEST);
        h.setBlock(defaultWood, Blocks.CHEST);
        var labeledEmpty = new BlockPos(11, 1, 9);
        h.setBlock(labeledEmpty, Blocks.CHEST);
        NewOwnerWoodTests.label(h, labeledEmpty, "Tools");
        NewOwnerWoodTests.label(h, wood, "Log Order");
        NewOwnerWoodTests.label(h, defaultWood, "Wood");
        var toolBox = (Container) h.getBlockEntity(tools);
        var woodBox = (Container) h.getBlockEntity(wood);
        toolBox.setItem(0, new ItemStack(Items.IRON_AXE));
        toolBox.setItem(1, spare);
        woodBox.setItem(0, saplings);
        for (var stem : new BlockPos[]{tree, otherTree}) {
            for (int y = 0; y < 4; y++) h.setBlock(stem.above(y), Blocks.OAK_LOG);
            for (int dx = -1; dx <= 1; dx++) for (int dz = -1; dz <= 1; dz++) {
                h.setBlock(stem.offset(dx, 4, dz),
                    Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT, true));
            }
        }

        var owner = NewOwnerWoodTests.player(h, "AxeChangeOwner", new BlockPos(3, 1, 12));
        String actor = owner.getUUID().toString();
        String name = WayfolkTests.spawn(h, new BlockPos(4, 1, 7), WayfolkTests.normalPolicy("wait") + """
            local normalUpdate=update
            local pending
            survival.poll=function() end
            function agentTurn(key,_,_,actions)
              assert(actions.gather_wood)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'gather_wood',{items={{item='oak_log',count=4}},name='Log Order'})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.DIRT, 8));
        bot.getInventory().add(new ItemStack(Items.OAK_SAPLING, 2));
        var start = bot.getX();
        var target = h.absolutePos(tools);
        boolean[] begun = {false}, swapped = {false}, restored = {false};
        int[] generation = {-1};
        h.runAfterDelay(4, () -> {
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            h.assertTrue(bot.blockPosition().distSqr(target) > 24 * 24, "the unlabeled tool chest starts beyond inspection range");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(),
                "Please gather four oak logs and put them in Log Order.", actor);
            begun[0] = true;
        });
        h.onEachTick(() -> {
            if (!begun[0]) return;
            if (generation[0] >= 0 && !restored[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                restored[0] = true;
            }
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1]; return r and r.status");
            if (!swapped[0] && "working".equals(state) && bot.getX() - start > 4
                && target.getX() + 0.5 - bot.getX() > 6 && WayfolkTests.count(name, Items.IRON_AXE) == 0) {
                owner.getInventory().add(toolBox.removeItemNoUpdate(0));
                toolBox.setItem(0, retained.copy());
                swapped[0] = true;
            }
            if ("blocked".equals(state)) {
                boolean tookNamed = bot.getInventory().items.stream().anyMatch(ItemStack::hasCustomHoverName);
                h.fail("wood request blocked after the tool swap: named axe carried=" + tookNamed + ", "
                    + WayfolkTests.lua(name, "memory.get('requests')[1].error") + ", original tools still stored="
                    + WayfolkTests.stored(h, tools, Items.IRON_AXE));
            }
            if ("done".equals(state)) {
                h.assertTrue(WayfolkTests.stored(h, wood, Items.OAK_LOG) == 4
                    && WayfolkTests.stored(h, defaultWood, Items.OAK_LOG) == 0,
                    "wrong wood result: Log Order=" + WayfolkTests.stored(h, wood, Items.OAK_LOG)
                    + ", Wood=" + WayfolkTests.stored(h, defaultWood, Items.OAK_LOG));
            }
            if (swapped[0] && generation[0] < 0 && toolBox.getItem(1).isEmpty()
                && WayfolkTests.count(name, Items.IRON_AXE) == 1) {
                h.assertBlockPresent(Blocks.OAK_LOG, tree);
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(swapped[0] && restored[0] && "true".equals(WayfolkTests.lua(name, """
                local r=memory.get('requests')[1]
                return #memory.get('requests')==1 and r.id==1 and r.kind=='wood' and r.status=='done'
                  and r.recipient=='%s' and r.actor=='%s' and r.delivered==4
                  and r.exactWood.item=='oak_log' and r.exactWood.count==4 and r.exactWood.destination=='Log Order'
                  and r.wood.stored.oak_log==4 and not memory.get('__transfer')
                  and not next(memory.get('storage') or {})
                """.formatted(actor, actor))), "same private harvest did not finish after the tool exchange and reload");
            h.assertTrue(ItemStack.isSameItemSameTags(toolBox.getItem(0), retained) && toolBox.getItem(0).getCount() == 1
                && toolBox.getItem(1).isEmpty(), "the owner's named axe was moved");
            h.assertTrue(owner.getInventory().items.stream().anyMatch(s -> s.is(Items.IRON_AXE) && s.getDamageValue() == 0),
                "the owner did not retain the original spare they took");
            h.assertTrue(bot.getInventory().items.stream().anyMatch(s -> s.is(Items.IRON_AXE)
                && !s.hasCustomHoverName() && s.getDamageValue() == 9), "the selected ordinary spare did not do four breaks");
            h.assertTrue(WayfolkTests.stored(h, wood, Items.OAK_LOG) == 4
                && WayfolkTests.count(name, Items.OAK_LOG) == 0, "fresh harvested logs were not stored exactly");
            h.assertBlockPresent(Blocks.OAK_SAPLING, tree);
            for (int y = 1; y < 4; y++) h.assertBlockPresent(Blocks.AIR, tree.above(y));
            for (int y = 0; y < 4; y++) h.assertBlockPresent(Blocks.OAK_LOG, otherTree.above(y));
            System.out.println("PASS exchanged axe stayed with its owner; ordinary spare broke four logs, replanted and stored across reload.");
            WayfolkTests.despawn(h, name);
            owner.connection.disconnect(Component.literal("isolated test complete"));
        });
    }
}
