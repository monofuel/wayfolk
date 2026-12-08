package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.DoorBlock;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_road_lighting")
@PrefixGameTestTemplate(false)
public final class RoadLightingQueueTests {
    private enum Supplies { ORDINARY, TORCH, FENCE }

    @GameTest(template = "empty16", timeoutTicks = 6000)
    public static void completedRoadGetsLightsWhileAnotherRoadIsUnfinished(GameTestHelper h) {
        lightCompletedRoad(h, Supplies.ORDINARY);
    }

    @GameTest(templateNamespace = "wayfolk_scheduled_torch_custody", template = "empty16",
        timeoutTicks = 6000, batch = "road_light_custody")
    public static void completedRoadUsesOrdinaryUnreservedTorches(GameTestHelper h) {
        lightCompletedRoad(h, Supplies.TORCH);
    }

    @GameTest(templateNamespace = "wayfolk_scheduled_fence_custody", template = "empty16",
        timeoutTicks = 6000, batch = "road_fence_custody")
    public static void completedRoadUsesOrdinaryUnreservedFences(GameTestHelper h) {
        lightCompletedRoad(h, Supplies.FENCE);
    }

    @GameTest(templateNamespace = "wayfolk_road_post_action", template = "empty16", timeoutTicks = 6000,
        batch = "road_torch_action_slot")
    public static void postDoesNotUseANamedTorchSwappedAfterTheFinalObservation(GameTestHelper h) {
        lightCompletedRoad(h, Supplies.TORCH, false, true);
    }

    @GameTest(templateNamespace = "wayfolk_road_post_action", template = "empty16", timeoutTicks = 6000,
        batch = "road_fence_action_slot")
    public static void postDoesNotUseANamedFenceSwappedAfterTheFinalObservation(GameTestHelper h) {
        lightCompletedRoad(h, Supplies.FENCE, false, true);
    }

    private static void lightCompletedRoad(GameTestHelper h, Supplies supplies) {
        lightCompletedRoad(h, supplies, false);
    }

    static void lightRoadBesideHigherPost(GameTestHelper h) {
        lightCompletedRoad(h, Supplies.ORDINARY, true);
    }

    private static void lightCompletedRoad(GameTestHelper h, Supplies supplies, boolean higherLevel) {
        lightCompletedRoad(h, supplies, higherLevel, false);
    }

    static String swapAtClick(String item) {
        return """
            local placedItem='%s'
            local active
            local function swap(slot)
              if memory.get('fixture_slot') then return false end
              memory.set('fixture_slot',slot)
              while not memory.get('fixture_swapped') do coroutine.yield() end
              return true
            end
            local function finish(ok)
              memory.set('fixture_result',ok and 'placed' or 'refused')
              while not memory.get('fixture_restored') do coroutine.yield() end
            end
            local actualPlace=placeAt
            placeAt=function(site,x,y,z,pattern,options)
              active=pattern=='^'..placedItem..'$' and options and {x=x,y=y,z=z,slot=options.slot} or nil
              local ok,why=actualPlace(site,x,y,z,pattern,options)
              active=nil
              return ok,why
            end
            local actualUse=use
            use=function()
              local current=active
              if not current or not swap(current.slot) then return actualUse() end
              actualUse()
              coroutine.yield()
              local seen=inspectBlock(current.x,current.y,current.z)
              finish(seen and seen.block==placedItem)
            end
            local actualInteract=interactBlock
            interactBlock=function(action,x,y,z,args)
              local late=active and action=='placeOrdinaryBlock' and args.placement.item==placedItem and swap(args.placement.slot)
              local result,why=actualInteract(action,x,y,z,args)
              if late then finish(result~=nil) end
              return result,why
            end
            """.formatted(item);
    }

    private static void lightCompletedRoad(GameTestHelper h, Supplies supplies, boolean higherLevel, boolean atClick) {
        boolean protectedTorches = supplies == Supplies.TORCH;
        boolean protectedFences = supplies == Supplies.FENCE;
        boolean protectedStock = supplies != Supplies.ORDINARY;
        boolean scheduled = !higherLevel && !atClick;
        var guardedItem = protectedFences ? Items.OAK_FENCE : Items.TORCH;
        String guardedName = protectedFences ? "oak_fence" : "torch";
        int namedSlot = protectedFences ? 4 : 5;
        var server = h.getLevel().getServer();
        server.setDifficulty(Difficulty.PEACEFUL, true);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            if (atClick || scheduled) for (int y = 1; y <= 3; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        for (int x = 4; x <= 11; x++) for (int z = 5; z <= 6; z++) h.setBlock(x, 0, z, Blocks.OAK_SLAB);
        h.setBlock(8, 0, 4, Blocks.OAK_SLAB);
        var wood = new BlockPos(1, 1, 2);
        var stone = new BlockPos(3, 1, 2);
        var metals = new BlockPos(5, 1, 2);
        var food = new BlockPos(7, 1, 2);
        var human = new BlockPos(9, 1, 7);
        var furnace = new BlockPos(2, 1, 9);
        for (var chest : new BlockPos[]{wood, stone, metals, food, human}) h.setBlock(chest, Blocks.CHEST);
        h.setBlock(furnace, Blocks.FURNACE);
        var woodStock = (Container) h.getBlockEntity(wood);
        woodStock.setItem(0, new ItemStack(Items.OAK_LOG, 64));
        woodStock.setItem(1, new ItemStack(Items.OAK_PLANKS, protectedFences ? 4 : 32));
        var stoneStock = (Container) h.getBlockEntity(stone);
        var namedStored = new ItemStack(guardedItem, 8);
        namedStored.setHoverName(Component.literal("Named shared lighting material"));
        stoneStock.setItem(0, protectedTorches ? namedStored.copy() : new ItemStack(Items.TORCH, 32));
        if (protectedTorches) stoneStock.setItem(1, new ItemStack(Items.TORCH, 5));
        var keptPlanks = new ItemStack(Items.OAK_PLANKS, 4);
        keptPlanks.setHoverName(Component.literal("Named oak planks"));
        var keptSticks = new ItemStack(Items.STICK, 2);
        keptSticks.setHoverName(Component.literal("Named sticks"));
        if (protectedFences) {
            h.setBlock(5, 1, 9, Blocks.CRAFTING_TABLE);
            woodStock.setItem(2, namedStored.copy());
            woodStock.setItem(3, new ItemStack(Items.OAK_FENCE));
            woodStock.setItem(4, new ItemStack(Items.STICK, 2));
            woodStock.setItem(5, keptPlanks.copy());
        }
        ((Container) h.getBlockEntity(metals)).setItem(0, new ItemStack(Items.COAL, 8));
        var foodStock = (Container) h.getBlockEntity(food);
        foodStock.setItem(0, new ItemStack(Items.WHEAT_SEEDS, 16));
        if (scheduled && !protectedStock) stockWheat(foodStock);
        var owned = new ItemStack(Items.DIAMOND, 3);
        owned.setHoverName(Component.literal("Owner's chest beside the boardwalk"));
        ((Container) h.getBlockEntity(human)).setItem(0, owned.copy());

        var farm = new BlockPos(13, 1, 6);
        h.setBlock(farm.below(), Blocks.FARMLAND);
        h.setBlock(farm, Blocks.WHEAT);
        var higherPost = new BlockPos(4, 15, 5);
        if (higherLevel) {
            h.setBlock(higherPost.below(), Blocks.STONE);
            h.setBlock(higherPost, Blocks.OAK_FENCE);
            h.setBlock(higherPost.above(), Blocks.TORCH);
        }
        String changedSlot = atClick ? swapAtClick(guardedName) : protectedStock ? """
            local place=placeAt
            placeAt=function(site,x,y,z,pattern,options)
              if pattern=='^%s$' and options and options.slot and not memory.get('fixture_slot') then
                memory.set('fixture_slot',options.slot)
                while not memory.get('fixture_swapped') do coroutine.yield() end
                local placed=place(site,x,y,z,pattern,options)
                memory.set('fixture_result',placed and 'placed' or 'refused')
                while not memory.get('fixture_restored') do coroutine.yield() end
                return placed
              end
              return place(site,x,y,z,pattern,options)
            end
            """.formatted(guardedName) : "";
        String choose = !scheduled ? "assert(settlement.pendingLighting()=='boardwalk'); local logs,choice=64,'road_lights'" : """
            if not memory.get('road_lighting_first_choice') then
              assert(settlement.pendingLighting()=='boardwalk','the completed boardwalk is not eligible for lighting')
              local _,first=observeBaseWork()
              assert(first=='%s','expected the unmet higher-priority chore, got '..tostring(first))
              memory.set('road_lighting_first_choice',first)
            end
            while not memory.get('road_lighting_supplied') do coroutine.yield() end
            local logs,choice=observeBaseWork()
            assert(choice=='road_lights','completed boardwalk lighting omitted while another road is unfinished: '..tostring(choice))
            """.formatted(protectedStock ? "expand_farm" : "workshop");
        var name = WayfolkTests.spawn(h, new BlockPos(3, 1, 7), WayfolkTests.normalPolicy("road_lights") + """
            jobs.register('road_light_fixture',function()
              local pending=memory.get('road_light_fixture_choice')
              if not pending then
                %s
                memory.set('road_light_fixture_choice',choice)
                memory.set('road_light_fixture_logs',logs)
              end
              local ok,reason=runChore(memory.get('road_light_fixture_choice'),memory.get('road_light_fixture_logs'))
              assert(ok,reason)
              memory.set('road_light_fixture_done',true)
              return true
            end)
            function update()
              if memory.get('road_lighting_armed') and not memory.get('road_light_fixture_done') and
                not memory.get('road_light_fixture_failure') and not tasks.current() then jobs.start('road_light_fixture') end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('road_light_fixture_failure',tostring(result)) end
            end
            """.formatted(choose) + changedSlot);
        var bot = Folks.get(name);
        bot.getInventory().add(new ItemStack(Items.IRON_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        if (!protectedFences) bot.getInventory().add(new ItemStack(Items.OAK_FENCE, 6));
        if (!protectedTorches) bot.getInventory().setItem(5, new ItemStack(Items.TORCH, 8));
        var namedCarried = new ItemStack(guardedItem, 2);
        namedCarried.setHoverName(Component.literal("Personal lighting material"));
        if (protectedStock) {
            bot.getInventory().setItem(namedSlot, namedCarried.copy());
            bot.getInventory().setItem(10, new ItemStack(guardedItem, protectedFences ? (atClick ? 4 : 2) : 6));
        }
        if (protectedFences) {
            bot.getInventory().setItem(6, keptSticks.copy());
            bot.getInventory().setItem(11, new ItemStack(Items.STICK, 2));
        }
        var home = h.absolutePos(new BlockPos(0, 0, 4));
        var crop = h.absolutePos(farm);
        var complete = road(h, 4, 11, 5);
        var shoulder = road(h, 4, 11, 6);
        var unfinished = road(h, 8, 11, 4);
        String reservation = protectedStock ? """
            local due=tick+20000
            local clock=wallClock()+1000
            memory.set('fixture_clock',clock)
            memory.set('requests',{{id=82,kind='craft',status='blocked',blockedAt=tick,
              retryAt=due,retryClockTick=due,retryClock=clock,actor='prior-owner',recipient='prior-owner',
              outputs={{item='%s',count=%d,delivered=0,ingredientReserve={%s}}}}})
            """.formatted(protectedFences ? "oak_fence" : "lantern", protectedFences ? 2 : 6,
                protectedFences ? "stick=2" : "torch=6") : "";
        String savedHigherPost = higherLevel
            ? "local upper=" + point(h.absolutePos(higherPost))
                + "; upper.state='complete'; upper.fence='oak_fence'; s.streetlights={upper}"
            : "";
        String stockTargets = scheduled ? """
            memory.set('stock_targets',{logs=64,planks=%d,torches=%d,seeds=4,fuel=8,wheat=128})
            """.formatted(protectedFences ? 4 : 32, protectedTorches ? 5 : 32) : "";
        String setup = WayfolkTests.legacyChestHint(h, "wood", wood)
            + WayfolkTests.legacyChestHint(h, "stone", stone)
            + WayfolkTests.legacyChestHint(h, "metals", metals)
            + WayfolkTests.legacyChestHint(h, "food", food)
            + stockTargets
            + """
            memory.set('house',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,wood='oak',door='east'})
            memory.set('farm',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d})
            memory.set('furnace',%s)
            memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
            local s=settlement.get()
            s.roads.boardwalk={id='boardwalk',destination='farm',state='complete',width=2,widthPlan=2,progress=16,
              source=s.buildings.home.entrance,target=%s,route='%s',shoulder='%s',block='oak_slab',recessed=true}
            s.roads.unfinished={id='unfinished',destination='new_building',state='building',progress=1,
              route='%s',block='oak_slab',recessed=true}
            %s
            memory.set('settlement',s)
            %s
            memory.set('road_lighting_armed',true)
            return true
            """.formatted(home.getX(), home.getX() + 2, home.getZ(), home.getZ() + 2, home.getY(),
                crop.getX(), crop.getX(), crop.getZ(), crop.getZ(), crop.getY() - 1,
                point(h.absolutePos(furnace)), point(h.absolutePos(new BlockPos(12, 1, 5))),
                complete, shoulder, unfinished, savedHigherPost, reservation);
        boolean[] armed = {false}, restored = {false}, slotRestored = {false}, upkeepSatisfied = {false};
        int[] selected = {-1};
        int[] generation = {-1};
        h.runAfterDelay(5, () -> {
            var result = WayfolkTests.lua(name, setup);
            h.assertTrue("true".equals(result), "road lighting fixture setup failed: " + result);
            armed[0] = true;
        });
        h.onEachTick(() -> {
            if (!armed[0]) return;
            if (scheduled && !upkeepSatisfied[0] && ("workshop".equals(WayfolkTests.lua(name, "memory.get('road_lighting_first_choice')"))
                    || "expand_farm".equals(WayfolkTests.lua(name, "memory.get('road_lighting_first_choice')")))) {
                stockWheat(foodStock);
                if (!protectedFences) putAway(bot.getInventory(), woodStock, Items.OAK_FENCE, 8, 0);
                if (!protectedTorches) putAway(bot.getInventory(), stoneStock, Items.TORCH, 0, 4);
                String supplied = WayfolkTests.lua(name, completedUpkeep(h, furnace));
                h.assertTrue("true".equals(supplied), "stocked-road fixture setup failed: " + supplied);
                upkeepSatisfied[0] = true;
            }
            if (generation[0] >= 0 && !restored[0]) {
                if (!WayfolkTests.reloaded(h, bot, generation[0])) return;
                restored[0] = true;
            }
            if (protectedStock) {
                var items = bot.getInventory();
                if (items.items.stream().noneMatch(stack -> ItemStack.matches(stack, namedCarried))) {
                    WayfolkTests.despawn(h, name);
                    h.fail("road lighting physically spent a carried named " + guardedName);
                }
                var stocked = protectedFences ? woodStock.getItem(2) : stoneStock.getItem(0);
                h.assertTrue(ItemStack.matches(stocked, namedStored), "road lighting withdrew named shared stock");
                if (selected[0] < 0) {
                    String choice = WayfolkTests.lua(name, "memory.get('fixture_slot') or -1");
                    if (!choice.equals("-1") && !choice.equals("error: no snapshot yet")) {
                        selected[0] = (int) Double.parseDouble(choice);
                        var stack = items.getItem(selected[0]);
                        h.assertTrue(selected[0] != namedSlot && stack.is(guardedItem) && !stack.hasTag(),
                            "fixture expected a selected ordinary item");
                        items.setItem(selected[0], items.getItem(namedSlot));
                        items.setItem(namedSlot, stack);
                        WayfolkTests.lua(name, "memory.set('fixture_swapped',true)");
                    }
                } else if (!slotRestored[0]) {
                    String result = WayfolkTests.lua(name, "memory.get('fixture_result')");
                    if (!result.equals("nil")) {
                        h.assertTrue(result.equals("refused"), "road placement accepted the changed slot");
                        var stack = items.getItem(selected[0]);
                        items.setItem(selected[0], items.getItem(namedSlot));
                        items.setItem(namedSlot, stack);
                        slotRestored[0] = true;
                        WayfolkTests.lua(name, "memory.set('fixture_restored',true)");
                    }
                }
            }
            var fail = WayfolkTests.lua(name, "memory.get('road_light_fixture_failure')");
            h.assertTrue("nil".equals(fail), "road lighting failed: " + fail);
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, """
                local s=settlement.get()
                if #(s.streetlights or {})<2 then return false end
                for i,post in ipairs(s.streetlights or {}) do
                  if i>=%d and post.state=='complete' and not s.roads.boardwalk.lit then return true end
                end
                return false
                """.formatted(higherLevel ? 2 : 1)))) {
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(restored[0] && "true".equals(WayfolkTests.lua(name, """
                local s=settlement.get(); local r=s.roads.unfinished
                return memory.get('road_light_fixture_done') and not tasks.current() and s.roads.boardwalk.lit
                  and r.state=='building' and r.progress==1 and r.lights==nil
                  and not memory.get('__transfer')
                """)), "completed route lighting did not finish through reload");
            int posts = 0;
            for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) {
                if (!h.getBlockState(new BlockPos(x, 1, z)).is(Blocks.OAK_FENCE)) continue;
                h.assertBlockPresent(Blocks.TORCH, new BlockPos(x, 2, z));
                h.assertTrue(!(x >= 4 && x <= 11 && (z == 5 || z == 6))
                    && !(x >= 8 && x <= 11 && z == 4), "a post obstructed a current or planned lane");
                posts++;
            }
            int storedFences = scheduled && !protectedFences ? woodStock.getItem(8).getCount() : 0;
            int carriedFences = WayfolkTests.count(name, Items.OAK_FENCE);
            int carriedTorches = WayfolkTests.count(name, Items.TORCH);
            int storedTorches = WayfolkTests.stored(h, stone, Items.TORCH);
            h.assertTrue(posts >= 2 && carriedFences + storedFences + posts == (protectedFences && !atClick ? 8 : 6)
                && carriedTorches + storedTorches + posts == (protectedTorches ? 21 : 40),
                "post and torch materials did not reconcile: posts=" + posts + ", carried fences=" + carriedFences
                    + ", stored fences=" + storedFences + ", carried torches=" + carriedTorches + ", stored torches=" + storedTorches);
            if (higherLevel) {
                h.assertTrue(posts == 2, "expected exactly two physical posts on the lower road");
                h.assertBlockPresent(Blocks.OAK_FENCE, higherPost);
                h.assertBlockPresent(Blocks.TORCH, higherPost.above());
                h.assertTrue(h.getLevel().getBrightness(net.minecraft.world.level.LightLayer.BLOCK,
                    h.absolutePos(new BlockPos(4, 1, 5))) > 0, "the lower road entrance is still dark");
            }
            if (scheduled) {
                h.assertTrue(upkeepSatisfied[0] && "road_lights".equals(WayfolkTests.lua(name, "memory.get('road_light_fixture_choice')")),
                    "the normal scheduler did not select the completed road after the other work was satisfied");
                h.assertTrue(foodStock.getItem(1).getCount()==64 && foodStock.getItem(2).getCount()==64,
                    "ordinary wheat stock changed while lighting the road");
            }
            if (protectedStock) {
                h.assertTrue(slotRestored[0] && posts == 2, "the changed slot refusal and two posts were not observed");
                if (protectedFences && atClick) {
                    h.assertTrue(woodStock.getItem(1).getCount() == 4 && woodStock.getItem(3).getCount() == 1
                        && woodStock.getItem(4).getCount() == 2 && ItemStack.matches(woodStock.getItem(2), namedStored)
                        && ItemStack.matches(woodStock.getItem(5), keptPlanks), "the action-time test spent unrelated storage stock");
                } else if (protectedFences) {
                    h.assertTrue(woodStock.getItem(1).isEmpty() && woodStock.getItem(3).isEmpty() && woodStock.getItem(4).isEmpty()
                        && ItemStack.matches(woodStock.getItem(2), namedStored) && ItemStack.matches(woodStock.getItem(5), keptPlanks)
                        && woodStock.getItem(0).getCount() == 64 && WayfolkTests.count(name, Items.STICK) == 4
                        && bot.getInventory().items.stream().anyMatch(stack -> ItemStack.matches(stack, keptSticks)),
                        "one ordinary fence withdrawal, recipe ingredients or retained sticks changed");
                } else {
                    h.assertTrue(stoneStock.getItem(1).getCount() == 3 && WayfolkTests.count(name, Items.TORCH) == 8
                        && ItemStack.matches(stoneStock.getItem(0), namedStored),
                        "exact ordinary withdrawals, two posts and carried torch custody did not reconcile");
                }
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[1]
                    return r.id==82 and r.status=='blocked' and r.retryClock==memory.get('fixture_clock')
                      and r.recipient=='prior-owner' and r.outputs[1].item=='%s'
                      and r.outputs[1].count==%d and r.outputs[1].ingredientReserve.%s==%d
                    """.formatted(protectedFences ? "oak_fence" : "lantern", protectedFences ? 2 : 6,
                        protectedFences ? "stick" : "torch", protectedFences ? 2 : 6))),
                    "the accepted reserve or its clock changed");
                System.out.println("PASS two road posts across reload with a late named "
                    + guardedName + " slot refusal and exact ordinary stock and reserve");
            }
            for (int x = 4; x <= 11; x++) for (int z = 5; z <= 6; z++) {
                h.assertBlockPresent(Blocks.OAK_SLAB, new BlockPos(x, 0, z));
                h.assertBlockPresent(Blocks.AIR, new BlockPos(x, 1, z));
            }
            for (int x = 8; x <= 11; x++) {
                h.assertBlockPresent(x == 8 ? Blocks.OAK_SLAB : Blocks.STONE, new BlockPos(x, 0, 4));
                h.assertBlockPresent(Blocks.AIR, new BlockPos(x, 1, 4));
            }
            h.assertBlockPresent(Blocks.WHEAT, farm);
            var retained = ((Container) h.getBlockEntity(human)).getItem(0);
            h.assertTrue(ItemStack.isSameItemSameTags(retained, owned) && retained.getCount() == 3, "unregistered chest changed");
            System.out.println("PASS ordinary road lighting resumed across reload with " + posts
                + " posts; both lanes, unfinished road, crop and private stock preserved.");
            WayfolkTests.despawn(h, name);
        });
    }

    private static void stockWheat(Container food) {
        food.setItem(1, new ItemStack(Items.WHEAT, 64));
        food.setItem(2, new ItemStack(Items.WHEAT, 64));
    }

    private static void putAway(Container carried, Container storage, net.minecraft.world.item.Item item, int target, int keep) {
        for (int slot = 0; slot < carried.getContainerSize(); slot++) {
            var stack = carried.getItem(slot);
            if (!stack.is(item) || stack.hasTag()) continue;
            int retained = Math.min(stack.getCount(), keep);
            int moved = stack.getCount() - retained;
            keep -= retained;
            if (moved == 0) continue;
            var previous = storage.getItem(target);
            storage.setItem(target, new ItemStack(item, previous.getCount() + moved));
            carried.setItem(slot, retained == 0 ? ItemStack.EMPTY : new ItemStack(item, retained));
        }
    }

    private static String completedUpkeep(GameTestHelper h, BlockPos oldFurnace) {
        var workshop = completedRoom(h, "workshop", 1, 4);
        var shed = completedRoom(h, "storage_shed", 9, 12);
        var furnace = new BlockPos(2, 1, 12);
        h.setBlock(oldFurnace, Blocks.AIR);
        h.setBlock(furnace, Blocks.FURNACE);
        h.setBlock(3, 1, 12, Blocks.CRAFTING_TABLE);
        var tools = new BlockPos(10, 1, 12);
        var dropOff = new BlockPos(11, 1, 12);
        h.setBlock(tools, Blocks.CHEST);
        h.setBlock(dropOff, Blocks.CHEST);
        var spares = (Container) h.getBlockEntity(tools);
        spares.setItem(0, new ItemStack(Items.STONE_AXE));
        spares.setItem(1, new ItemStack(Items.STONE_PICKAXE));
        spares.setItem(2, new ItemStack(Items.STONE_SHOVEL));
        spares.setItem(3, new ItemStack(Items.STONE_HOE));
        h.setBlock(2, 1, 9, Blocks.TORCH);
        h.setBlock(12, 1, 9, Blocks.TORCH);
        return """
            local s=settlement.get()
            s.buildings.workshop=%s
            s.buildings.storage_shed=%s
            s.roads.workshop=%s
            s.roads.storage_shed=%s
            memory.set('settlement',s)
            memory.set('furnace',%s)
            local drop=%s
            drop.state='complete'
            memory.set('drop_off',drop)
            memory.set('road_lighting_supplied',true)
            return true
            """.formatted(workshop, shed, completedPath(h, "workshop", 2),
                completedPath(h, "storage_shed", 10), point(h.absolutePos(furnace)), point(h.absolutePos(dropOff)));
    }

    private static String completedRoom(GameTestHelper h, String id, int left, int right) {
        int door = left + 1;
        var oak = Blocks.OAK_DOOR.defaultBlockState().setValue(DoorBlock.FACING, Direction.NORTH);
        for (int x = left; x <= right; x++) for (int z = 11; z <= 14; z++) {
            h.setBlock(x, 3, z, Blocks.OAK_PLANKS);
            if (x == left || x == right || z == 11 || z == 14) {
                h.setBlock(x, 1, z, Blocks.OAK_PLANKS);
                h.setBlock(x, 2, z, Blocks.OAK_PLANKS);
            }
        }
        h.setBlock(door, 1, 11, oak);
        h.setBlock(door, 2, 11, oak.setValue(DoorBlock.HALF, DoubleBlockHalf.UPPER));
        var low = h.absolutePos(new BlockPos(left, 0, 11));
        var high = h.absolutePos(new BlockPos(right, 0, 14));
        var entry = h.absolutePos(new BlockPos(door, 1, 10));
        var doorPos = h.absolutePos(new BlockPos(door, 1, 11));
        return """
            {id='%s',state='complete',entrance=%s,footprint={x0=%d,x1=%d,z0=%d,z1=%d,y0=%d,y1=%d},
              plan={x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,height=2,wood='oak',door='north',doorX=%d,doorZ=%d}}
            """.formatted(id, point(entry), low.getX(), high.getX(), low.getZ(), high.getZ(), low.getY(),
                high.getY() + 3, low.getX(), high.getX(), low.getZ(), high.getZ(), low.getY(), doorPos.getX(), doorPos.getZ());
    }

    private static String completedPath(GameTestHelper h, String id, int door) {
        var route = new java.util.ArrayList<String>();
        var shoulder = new java.util.ArrayList<String>();
        for (int z = 5; z <= 10; z++) {
            route.add(roadCell(h, 3, z, "stone"));
            shoulder.add(roadCell(h, 2, z, "stone"));
        }
        int direction = Integer.compare(door, 3);
        for (int x = 3 + direction; x != door + direction; x += direction) {
            route.add(roadCell(h, x, 10, "stone"));
            shoulder.add(roadCell(h, x, 9, "stone"));
        }
        return """
            {id='%s',destination='%s',state='complete',width=2,widthPlan=2,lit=true,recessed=true,block='stone',
              source=s.buildings.home.entrance,target=s.buildings.%s.entrance,route='%s',shoulder='%s'}
            """.formatted(id, id, id, String.join(";", route), String.join(";", shoulder));
    }

    private static String road(GameTestHelper h, int start, int end, int z) {
        var cells = new java.util.ArrayList<String>();
        for (int x = start; x <= end; x++) {
            cells.add(roadCell(h, x, z, "oak_slab"));
        }
        return String.join(";", cells);
    }

    private static String roadCell(GameTestHelper h, int x, int z, String block) {
        var p = h.absolutePos(new BlockPos(x, 0, z));
        return p.getX() + "," + p.getY() + "," + p.getZ() + "," + block;
    }

    private static String point(BlockPos p) {
        return "{x=" + p.getX() + ",y=" + p.getY() + ",z=" + p.getZ() + "}";
    }
}
