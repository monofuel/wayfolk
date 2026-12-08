package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.SlabBlock;
import net.minecraft.world.level.block.state.properties.SlabType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_ordinary_road_slabs")
@PrefixGameTestTemplate(false)
public final class OrdinaryRoadSlabsTests {
    private enum InterruptedEdit {
        NONE(""), HALF_STEP("complete road half-step"), HALF_STEP_REPLACED("complete road half-step"), FLOOR_OPENING("replace road ground"),
        FLOOR_REPLACED("replace road ground"), FLOOR_REPLACED_DURING_SURVEY("replace road ground"),
        REFILL("restore excavated surface"),
        PATH_SOIL("flattening road soil"), PATH_REPLACED("flattening road soil"),
        RAISED_REMOVAL("remove raised road"), RAISED_REPLACED("remove raised road");

        final String pendingKind;

        InterruptedEdit(String pendingKind) {
            this.pendingKind = pendingKind;
        }
    }

    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void finishesTheRetainedRoadFromLoadedOrdinarySlabs(GameTestHelper h) {
        verifyRoad(h, "logs".equals(System.getenv("WAYFOLK_TEST_ROAD_STOCK")), false);
    }

    @GameTest(templateNamespace = "wayfolk_road_half_step", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_half_step")
    public static void finishesTheRoadHalfStepWithAnOrdinarySlab(GameTestHelper h) {
        verifyRoad(h, false, false, true);
    }

    @GameTest(templateNamespace = "wayfolk_road_half_step", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_interrupted_half_step")
    public static void resumesAfterTheLastHalfStepAlreadyChangedInTheWorld(GameTestHelper h) {
        verifyRoad(h, false, false, true, InterruptedEdit.HALF_STEP);
    }

    @GameTest(templateNamespace = "wayfolk_road_half_step", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_replaced_half_step")
    public static void retainsTheUncertainHalfStepWhenAnotherBlockTakesItsPlace(GameTestHelper h) {
        verifyRoad(h, false, false, true, InterruptedEdit.HALF_STEP_REPLACED);
    }

    @GameTest(templateNamespace = "wayfolk_road_floor_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_interrupted_floor")
    public static void fillsAnActualRoadOpeningAfterNativeReload(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.FLOOR_OPENING);
    }

    @GameTest(templateNamespace = "wayfolk_road_floor_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_replaced_floor")
    public static void preservesAReplacementInAnInterruptedRoadOpening(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.FLOOR_REPLACED);
    }

    @GameTest(templateNamespace = "wayfolk_road_floor_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_floor_changed_during_support_survey")
    public static void preservesAReplacementBetweenOpeningAndSupportReads(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.FLOOR_REPLACED_DURING_SURVEY);
    }

    @GameTest(templateNamespace = "wayfolk_road_refill_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_interrupted_refill")
    public static void resumesAfterAnOwnedRefillAlreadyUsedTheOrdinarySlab(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.REFILL);
    }

    @GameTest(templateNamespace = "wayfolk_road_soil_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_interrupted_shovel")
    public static void resumesTheOriginalDirtPathAfterTheShovelActed(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.PATH_SOIL);
    }

    @GameTest(templateNamespace = "wayfolk_road_soil_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "road_replaced_path_soil")
    public static void preservesDifferentSoilAtTheInterruptedPath(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.PATH_REPLACED);
    }

    @GameTest(templateNamespace = "wayfolk_raised_road_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "raised_road_interrupted_removal")
    public static void completesTheSameRoadAfterRemovingTheRaisedPlank(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.RAISED_REMOVAL);
    }

    @GameTest(templateNamespace = "wayfolk_raised_road_recovery", template = "empty64x16", timeoutTicks = 6000,
        batch = "raised_road_replaced_plank")
    public static void preservesADifferentBlockAboveTheInterruptedRoad(GameTestHelper h) {
        verifyRoad(h, false, false, false, InterruptedEdit.RAISED_REPLACED);
    }

    static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh) {
        verifyRoad(h, craft, fresh, false);
    }

    private static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh, boolean halfStep) {
        verifyRoad(h, craft, fresh, halfStep, InterruptedEdit.NONE);
    }

    private static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh, boolean halfStep,
                                   InterruptedEdit interruptedEdit) {
        verifyRoad(h, craft, fresh, halfStep, interruptedEdit, false);
    }

    static void verifyChangedSurveyRoad(GameTestHelper h) {
        verifyRoad(h, false, true, false, InterruptedEdit.NONE, true);
    }

    private static void verifyRoad(GameTestHelper h, boolean craft, boolean fresh, boolean halfStep,
                                   InterruptedEdit interruptedEdit, boolean changedSurvey) {
        boolean interruptedHalfStep = interruptedEdit == InterruptedEdit.HALF_STEP || interruptedEdit == InterruptedEdit.HALF_STEP_REPLACED;
        boolean changesDuringSupport = interruptedEdit == InterruptedEdit.FLOOR_REPLACED_DURING_SURVEY;
        boolean dirtPath = interruptedEdit == InterruptedEdit.PATH_SOIL || interruptedEdit == InterruptedEdit.PATH_REPLACED;
        boolean raised = interruptedEdit == InterruptedEdit.RAISED_REMOVAL || interruptedEdit == InterruptedEdit.RAISED_REPLACED;
        String material = dirtPath ? "dirt_path" : "oak_slab";
        WayfolkTests.floor(h);
        for (int x = 2; x <= 12; x++) for (int z = 4; z <= 9; z++) {
            h.setBlock(x, -1, z, Blocks.STONE);
            h.setBlock(x, 0, z, Blocks.DIRT);
        }
        for (int x = 16; x <= 35; x++) for (int z = 3; z <= 9; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        if (!fresh && !dirtPath) h.setBlock(7, 0, 6, Blocks.OAK_SLAB.defaultBlockState()
            .setValue(SlabBlock.TYPE, halfStep ? SlabType.BOTTOM : SlabType.DOUBLE));
        if (raised) h.setBlock(3, 1, 6, Blocks.OAK_PLANKS);
        var loose = new BlockPos(3, 0, 9);
        if (changedSurvey) h.setBlock(loose, Blocks.OAK_SLAB);
        var source = new BlockPos(32, 1, 6);
        h.setBlock(source, Blocks.CHEST);
        var supplied = (Container) h.getBlockEntity(source);
        var namedSource = new ItemStack(Items.OAK_SLAB, 4);
        namedSource.setHoverName(Component.literal("Keep the named finish samples"));
        supplied.setItem(0, namedSource.copy());
        supplied.setItem(1, new ItemStack(craft ? Items.OAK_LOG : Items.OAK_SLAB, craft ? 3 : 18));
        var namedLogs = new ItemStack(Items.OAK_LOG, 2);
        namedLogs.setHoverName(Component.literal("Keep these stored named logs"));
        if (craft) {
            supplied.setItem(2, namedLogs.copy());
            h.setBlock(4, 1, 3, Blocks.CRAFTING_TABLE);
        }
        var road = new java.util.StringJoiner(";");
        var shoulder = new java.util.StringJoiner(";");
        for (int x = 3; x <= 6; x++) road.add(cell(h, x, 0, 6, material));
        for (int x = 3; x <= 7; x++) shoulder.add(cell(h, x, 0, 7, material));
        shoulder.add(cell(h, 7, 0, 6, material));
        var endpoint = h.absolutePos(new BlockPos(7, 0, 6));
        var policy = WayfolkTests.normalPolicy("wait") + """
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.build_road)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'build_road',{name='workshop'})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """;
        if (changedSurvey) {
            var cell = h.absolutePos(loose);
            policy += """
                local inspect=inspectBlock
                inspectBlock=function(x,y,z,...)
                  if x==%d and y==%d and z==%d and not memory.get('fixture_survey_changed') then
                    memory.set('fixture_survey_read',true)
                    while not memory.get('fixture_survey_changed') do coroutine.yield() end
                  end
                  return inspect(x,y,z,...)
                end
                local savePlan=nativeSavedRoadPlan
                nativeSavedRoadPlan=function(route,source,target,request,existing,observed,...)
                  local key='%d,%d,%d'
                  memory.set('fixture_survey_result',tostring(existing[key])..'|'..tostring(observed[key]))
                  return savePlan(route,source,target,request,existing,observed,...)
                end
                """.formatted(cell.getX(), cell.getY(), cell.getZ(), cell.getX(), cell.getY(), cell.getZ());
        }
        boolean losesWithdrawalReply = !craft && !fresh && !halfStep
            && "1".equals(System.getenv("WAYFOLK_TEST_ROAD_LOST_WITHDRAWAL"));
        if (losesWithdrawalReply) policy += """
            local transfer=interactBlock
            interactBlock=function(action,x,y,z,details)
              local result,why=transfer(action,x,y,z,details)
              if action=='transfer' and details.direction=='withdraw' and details.item=='oak_slab'
                  and result and result.moved>0 and not memory.get('fixture_lost_road_withdrawal') then
                memory.set('fixture_lost_road_withdrawal',result.moved)
                return nil,'world request timed out after the actual ordinary slab withdrawal'
              end
              return result,why
            end
            """;
        boolean swapSlabs = !fresh && !dirtPath;
        if (swapSlabs) policy += """
            local window='%s'
            local function atWindow()
              local job=memory.get('__job')
              return job and job.pending and job.pending.kind==window and not memory.get('fixture_slab_window')
            end
            local function swapWindow()
              memory.set('fixture_slab_window',true)
              waitTicks(2)
            end
            local useBlock=use
            use=function()
              if atWindow() then swapWindow() end
              return useBlock()
            end
            local interact=interactBlock
            interactBlock=function(action,x,y,z,details)
              if action=='placeOrdinaryBlock' and details.placement.item=='oak_slab'
                  and atWindow() then swapWindow() end
              return interact(action,x,y,z,details)
            end
            """.formatted(halfStep ? "complete road half-step" : "restore excavated surface");
        if (interruptedEdit != InterruptedEdit.NONE) policy += """
            local function pauseAfterEdit(job)
              memory.set('fixture_lost_road_edit',job.id)
              coroutine.yield()
            end
            local actualUpdate=update
            function update()
              if memory.get('fixture_lost_road_edit') and not memory.get('fixture_resume_road_edit') then return end
              return actualUpdate()
            end
            """;
        if (interruptedHalfStep || interruptedEdit == InterruptedEdit.REFILL) policy += """
            local actual=interactBlock
            interactBlock=function(action,x,y,z,details)
              local result,why=actual(action,x,y,z,details)
              local job=memory.get('__job')
              if action=='placeOrdinaryBlock' and result and job and job.pending
                  and job.pending.kind=='%s' and not memory.get('fixture_lost_road_edit') then
                pauseAfterEdit(job)
              end
              return result,why
            end
            """.formatted(interruptedEdit.pendingKind);
        if (interruptedEdit == InterruptedEdit.HALF_STEP_REPLACED) policy += """
            local done=on_task_done
            on_task_done=function(name,ok,result,payload)
              if name=='request' and not ok and payload and payload.id==2 then
                memory.set('fixture_road_failures',(memory.get('fixture_road_failures') or 0)+1)
              end
              return done(name,ok,result,payload)
            end
            """;
        if (interruptedEdit == InterruptedEdit.FLOOR_OPENING || interruptedEdit == InterruptedEdit.FLOOR_REPLACED
            || changesDuringSupport) policy += """
            local actual=inspectBlock
            inspectBlock=function(x,y,z,...)
              local result,why=actual(x,y,z,...)
              local job=memory.get('__job')
              local pending=job and job.pending
              if result and result.block=='air' and pending and pending.kind=='replace road ground'
                  and pending.x==x and pending.y==y and pending.z==z and not memory.get('fixture_lost_road_edit') then
                pauseAfterEdit(job)
              end
              return result,why
            end
            """;
        if (changesDuringSupport) policy += """
            local read=regionBlocks
            regionBlocks=function(x0,y0,z0,x1,y1,z1)
              local job=memory.get('__job')
              local p=job and job.pending
              if memory.get('fixture_resume_road_edit') and p and p.kind=='replace road ground'
                  and x0==p.x-1 and y0==p.y-3 and z0==p.z-1 and x1==p.x+1 and y1==p.y+1 and z1==p.z+1
                  and not memory.get('fixture_opening_changed') then
                memory.set('fixture_support_read',true)
                while not memory.get('fixture_opening_changed') do coroutine.yield() end
              end
              return read(x0,y0,z0,x1,y1,z1)
            end
            """;
        if (dirtPath) policy += """
            local actual=use
            use=function()
              actual()
              local job=memory.get('__job')
              local pending=job and job.pending
              if pending and pending.kind=='flattening road soil' and not memory.get('fixture_lost_road_edit') then
                coroutine.yield()
                local seen=inspectBlock(pending.x,pending.y,pending.z)
                if seen and seen.block=='dirt_path' then pauseAfterEdit(job) end
              end
            end
            """;
        if (raised) policy += """
            local actual=mineAt
            mineAt=function(x,y,z,...)
              local removed,why=actual(x,y,z,...)
              local job=memory.get('__job')
              local pending=job and job.pending
              if removed and pending and pending.kind=='remove raised road' and not memory.get('fixture_lost_road_edit') then
                pauseAfterEdit(job)
              end
              return removed,why
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 6), policy);
        var folk = Folks.get(name);
        var namedCarried = new ItemStack(Items.OAK_SLAB, 2);
        namedCarried.setHoverName(Component.literal("Keep these carried samples"));
        folk.getInventory().setItem(0, namedCarried.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.OAK_SLAB, 2));
        folk.getInventory().setItem(2, new ItemStack(Items.STONE_SHOVEL));
        if (raised) folk.getInventory().setItem(3, new ItemStack(Items.STONE_AXE));
        int[] swappedSlot = {-1};
        if (swapSlabs) h.onEachTick(() -> {
            var inventory = folk.getInventory();
            if (swappedSlot[0] < 0 && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_slab_window')==true"))) {
                int slot = inventory.selected;
                var slabs = inventory.getItem(slot);
                h.assertTrue(slot != 0 && slabs.is(Items.OAK_SLAB) && !slabs.hasTag()
                    && ItemStack.matches(inventory.getItem(0), namedCarried),
                    "fixture did not reach the selected ordinary road slabs");
                inventory.setItem(slot, namedCarried.copy());
                inventory.setItem(0, slabs);
                swappedSlot[0] = slot;
            }
            if (swappedSlot[0] >= 0) h.assertTrue(ItemStack.matches(inventory.getItem(swappedSlot[0]), namedCarried),
                "road placement consumed a named slab in the selected slot");
        });
        var server = h.getLevel().getServer();
        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "RoadSupply"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var position = h.absoluteVec(new Vec3(4.5, 1, 4.5));
        owner.teleportTo(h.getLevel(), position.x, position.y, position.z, 0, 0);
        h.runAfterDelay(3, () -> {
            WayfolkTests.lua(name, """
                local v=settlement.get()
                v.buildings.home={id='home',purpose='home',state='existing',entrance=%s,footprint=%s}
                v.buildings.workshop={id='workshop',purpose='Workshop',state='existing',entrance=%s,footprint=%s}
                if not %s then v.roads.fixture={id='fixture',destination='workshop',source=%s,target=%s,block='%s',
                  surface='%s',route='%s',shoulder='%s',retained='',offset={x=1,z=1},recessed=true,raised=%s,
                  widthPlan=2,stepsPlanned=true,steps=%s,endpointPaved=true,levelled=true,networkRouting=2} end
                memory.set('settlement',v)
                memory.set('requests',{{id=1,kind='craft',actor='other',recipient='other',status='blocked',
                  retryAt=tick+90000,outputs={{item='oak_slab',count=6,delivered=0}}}})
                memory.set('request_sequence',1)
                """.formatted(point(h, 2, 1, 6), fixtureFootprint(h, 0, 1), point(h, 7, 1, 6), fixtureFootprint(h, 8, 12),
                    fresh, point(h, 2, 1, 6), point(h, 7, 1, 6), material, dirtPath ? "dirt_path" : "boardwalk", road, shoulder, raised,
                    dirtPath ? "{}" : "{['%d,%d,%d']=true}".formatted(endpoint.getX(), endpoint.getY(), endpoint.getZ())));
            server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " Please finish the road to the Workshop.");
        });
        int previous = ReloadCoordinator.generation();
        boolean[] reloaded = {false};
        boolean[] released = {false};
        boolean[] supportChanged = {false};
        long[] roadRetryObserved = {-1};
        h.onEachTick(() -> {
            if (changedSurvey && !released[0]) {
                if (!"true".equals(WayfolkTests.lua(name, "memory.get('fixture_survey_read')==true"))) return;
                h.assertBlockPresent(Blocks.OAK_SLAB, loose);
                h.setBlock(loose, Blocks.BIRCH_SLAB);
                WayfolkTests.lua(name, "memory.set('fixture_survey_changed',true)");
                released[0] = true;
                return;
            }
            if (interruptedEdit != InterruptedEdit.NONE) {
                if (changesDuringSupport && released[0] && !supportChanged[0]
                    && "true".equals(WayfolkTests.lua(name, "memory.get('fixture_support_read')==true"))) {
                    h.assertBlockPresent(Blocks.AIR, new BlockPos(3, 0, 6));
                    h.assertBlockPresent(Blocks.STONE, new BlockPos(3, -1, 6));
                    h.setBlock(3, 0, 6, Blocks.POLISHED_ANDESITE);
                    WayfolkTests.lua(name, "memory.set('fixture_opening_changed',true)");
                    supportChanged[0] = true;
                }
                if (reloaded[0] && !released[0]) {
                    if (!WayfolkTests.reloaded(h, folk, previous)) return;
                    h.assertTrue("true".equals(WayfolkTests.lua(name, """
                        local j=memory.get('__job')
                        return j and j.id==memory.get('fixture_lost_road_edit') and j.pending.kind=='%s'
                        """.formatted(interruptedEdit.pendingKind))), "the actual pending road edit did not survive native reload");
                    if (interruptedEdit == InterruptedEdit.HALF_STEP_REPLACED) {
                        h.setBlock(7, 0, 6, Blocks.POLISHED_ANDESITE);
                    }
                    if (interruptedEdit == InterruptedEdit.FLOOR_REPLACED) {
                        h.setBlock(3, 0, 6, Blocks.POLISHED_ANDESITE);
                    }
                    if (interruptedEdit == InterruptedEdit.PATH_REPLACED) {
                        h.setBlock(3, 0, 6, Blocks.PODZOL);
                    }
                    if (interruptedEdit == InterruptedEdit.RAISED_REPLACED) {
                        h.setBlock(3, 1, 6, Blocks.SPRUCE_PLANKS);
                    }
                    WayfolkTests.lua(name, "memory.set('fixture_resume_road_edit',true)");
                    released[0]=true;
                } else if (!reloaded[0] && "true".equals(WayfolkTests.lua(name,"memory.get('fixture_lost_road_edit')~=nil"))) {
                    if (interruptedHalfStep) {
                        var actual = h.getBlockState(new BlockPos(7, 0, 6));
                        h.assertTrue(actual.is(Blocks.OAK_SLAB) && actual.getValue(SlabBlock.TYPE) == SlabType.DOUBLE,
                            "the original half-step was not applied before the interrupted reply");
                        h.assertTrue(supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 12,
                            "the original half-step did not consume exactly one slab");
                    } else if (interruptedEdit == InterruptedEdit.REFILL) {
                        var actual = h.getBlockState(new BlockPos(3, 0, 6));
                        h.assertTrue(actual.is(Blocks.OAK_SLAB) && actual.getValue(SlabBlock.TYPE) == SlabType.BOTTOM,
                            "the original refill did not place the actual slab before interruption");
                        h.assertTrue(supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 21,
                            "the original refill did not consume one slab");
                        h.assertTrue("true".equals(WayfolkTests.lua(name, """
                            local job=memory.get('__job')
                            local x,y,z=job.pending.x,job.pending.y,job.pending.z
                            return job.excavations[x..','..y..','..z].replacement=='oak_slab'
                            """)), "the original open-and-refill plan lost its owned excavation before reload");
                    } else if (raised) {
                        h.assertBlockPresent(Blocks.AIR, new BlockPos(3, 1, 6));
                        h.assertBlockPresent(Blocks.DIRT, new BlockPos(3, 0, 6));
                        h.assertTrue(folk.getInventory().getItem(3).getDamageValue() == 1,
                            "the old plank was not removed by exactly one axe use");
                    } else if (dirtPath) {
                        h.assertBlockPresent(Blocks.DIRT_PATH, new BlockPos(3, 0, 6));
                        h.assertTrue(folk.getInventory().getItem(2).getDamageValue() == 1,
                            "the real shovel did not flatten exactly one tile before interruption");
                    } else {
                        h.assertBlockPresent(Blocks.AIR, new BlockPos(3, 0, 6));
                        h.assertBlockPresent(Blocks.STONE, new BlockPos(3, -1, 6));
                        h.assertTrue(supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 22,
                            "opening the road floor consumed an ordinary slab before the refill");
                    }
                    WayfolkTests.lua(name,"tasks.cancel()");
                    server.saveEverything(true,false,true);
                    h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"road recovery reload not admitted");
                    reloaded[0]=true;
                }
                return;
            }
            if (reloaded[0] || (!fresh && !h.getBlockState(new BlockPos(3, 0, 6)).is(Blocks.OAK_SLAB))) return;
            if (fresh && freshSlabs(h) == 0) return;
            server.saveEverything(true, false, true);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            reloaded[0] = true;
        });
        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (interruptedEdit == InterruptedEdit.HALF_STEP_REPLACED) {
                h.assertTrue(released[0] && state.equals("blocked"), "the original road did not report the changed step");
                h.assertBlockPresent(Blocks.POLISHED_ANDESITE, new BlockPos(7, 0, 6));
                h.assertTrue(supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 12
                    && ItemStack.matches(supplied.getItem(0), namedSource)
                    && swappedSlot[0] >= 0
                    && ItemStack.matches(folk.getInventory().getItem(swappedSlot[0]), namedCarried),
                    "the changed half-step used another slab or changed the named stock");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')
                    local job=memory.get('__job')
                    local pending=job and job.pending
                    return #r==2 and r[1].outputs[1].count==6 and r[1].outputs[1].delivered==0
                      and r[2].actor=='%s' and r[2].recipient=='%s' and r[2].destination=='workshop'
                      and r[2].error=='the work stopped unexpectedly'
                      and pending and pending.kind=='complete road half-step' and pending.material=='oak_slab'
                      and job.id==memory.get('fixture_lost_road_edit')
                    """.formatted(owner.getUUID(), owner.getUUID()))), "the original request, reserve or uncertain pending edit changed");
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local r=memory.get('requests')[2]
                    return r.failures==2 and r.retryAt-r.blockedAt==2400
                      and memory.get('fixture_road_failures')==2
                    """)), "the due recovery must retry once and record the next existing cooldown");
                if (roadRetryObserved[0] < 0) roadRetryObserved[0] = h.getTick();
                h.assertTrue(h.getTick() - roadRetryObserved[0] >= 30,
                    "checking that recovery remains idle in the new cooldown");
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
                return;
            }
            if (interruptedEdit == InterruptedEdit.FLOOR_REPLACED || changesDuringSupport || interruptedEdit == InterruptedEdit.PATH_REPLACED
                || interruptedEdit == InterruptedEdit.RAISED_REPLACED) {
                if (changesDuringSupport) h.assertTrue(supportChanged[0], "the intervening block must arrive during the support read");
                h.assertTrue(released[0] && state.equals("blocked"), "the original road did not report the changed floor");
                h.assertTrue(WayfolkTests.lua(name, "return memory.get('requests')[2].error")
                    .contains("the road floor changed; preserving the new block"), "the original road reported the wrong blocker");
                BlockPos replaced = new BlockPos(3, raised ? 1 : 0, 6);
                h.assertBlockPresent(raised ? Blocks.SPRUCE_PLANKS : dirtPath ? Blocks.PODZOL : Blocks.POLISHED_ANDESITE, replaced);
                if (dirtPath) h.assertTrue(folk.getInventory().getItem(2).getDamageValue() == 1,
                    "another shovel use changed the replacement soil");
                if (raised) {
                    h.assertTrue(folk.getInventory().getItem(3).getDamageValue() == 1,
                        "another axe use changed the replacement plank");
                    h.assertBlockPresent(Blocks.DIRT, new BlockPos(3, 0, 6));
                }
                h.assertTrue(supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 22
                    && ItemStack.matches(supplied.getItem(0), namedSource)
                    && ItemStack.matches(folk.getInventory().getItem(0), namedCarried),
                    "the blocked road spent ordinary or named materials");
                h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests');"
                    + "local _,road=next(settlement.get().roads);local job=memory.get('__job');"
                    + "return #r==2 and r[1].outputs[1].count==6 and r[1].outputs[1].delivered==0"
                    + " and r[2].actor=='" + owner.getUUID() + "' and r[2].recipient=='" + owner.getUUID()
                    + "' and r[2].destination=='workshop' and (not job or not job.pending)"
                    + " and road.floorConflict.original=='" + (raised ? "oak_planks" : "dirt")
                    + "' and road.floorConflict.material=='" + material + "'")),
                    "the blocked work lost its original owner, destination, reserve or floor conflict");
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
                return;
            }
            if (state.equals("blocked")) throw new IllegalStateException("accepted road blocked: "
                + WayfolkTests.lua(name, "return memory.get('requests')[2].error")
                + "; actual lost-reply slab count="
                + WayfolkTests.lua(name, "memory.get('fixture_lost_road_withdrawal')"));
            if (fresh) {
                String surface = WayfolkTests.lua(name, "for _,r in pairs(settlement.get().roads) do return r.surface end");
                if (surface.equals("dirt_path")) h.fail("new road ignored ordinary loaded oak slabs and planned a dirt path");
            }
            h.assertTrue(state.equals("done"), "the road is still working");
            if (losesWithdrawalReply) h.assertTrue("9".equals(WayfolkTests.lua(name,
                "memory.get('fixture_lost_road_withdrawal')"))
                && "true".equals(WayfolkTests.lua(name, "memory.get('__transfer')==nil")),
                "the nine-slab lost-response case did not settle its original transfer");
            h.assertTrue(reloaded[0] && WayfolkTests.reloaded(h, folk, previous), "road reload did not commit");
            if (interruptedEdit != InterruptedEdit.NONE) h.assertTrue(released[0], "the actual interrupted edit was never resumed");
            if (dirtPath) {
                for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
                    h.assertBlockPresent(Blocks.DIRT_PATH, new BlockPos(x, 0, z));
                }
                h.assertTrue(folk.getInventory().getItem(2).getDamageValue() == 10,
                    "the dirt path spent an extra use or missed an original cell");
                h.assertBlockPresent(Blocks.DIRT, new BlockPos(6, 0, 8));
                h.assertTrue(supplied.getItem(1).getCount() == 18 && ItemStack.matches(supplied.getItem(0), namedSource)
                    && ItemStack.matches(folk.getInventory().getItem(0), namedCarried),
                    "the dirt path used unrelated ordinary or named slabs");
            } else if (fresh) {
                if (changedSurvey) {
                    h.assertBlockPresent(Blocks.BIRCH_SLAB, loose);
                    String seen = WayfolkTests.lua(name, "return memory.get('fixture_survey_result')");
                    h.assertTrue(seen.equals("birch_slab|birch_slab"), "road used a stale surveyed material: " + seen);
                }
                h.assertBlockPresent(Blocks.OAK_SLAB, new BlockPos(7, 0, 6));
                int blocks = freshSlabs(h);
                int remaining = supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB);
                h.assertTrue(blocks >= 8 && remaining >= 10 && blocks + remaining == 22,
                    "fresh road slab placement did not conserve stock or protect the six ordinary reserved slabs");
                h.assertTrue(ItemStack.matches(supplied.getItem(0), namedSource)
                    && ItemStack.matches(folk.getInventory().getItem(0), namedCarried), "fresh road spent named slabs");
                h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('house')==nil")),
                    "fresh boardwalk required making a house record");
            } else for (int x = 3; x <= 7; x++) for (int z = 6; z <= 7; z++) {
                var tile = h.getBlockState(new BlockPos(x, 0, z));
                h.assertTrue(tile.is(Blocks.OAK_SLAB) && tile.getValue(SlabBlock.TYPE) ==
                    (x == 7 && z == 6 ? SlabType.DOUBLE : SlabType.BOTTOM), "wrong physical road at " + x + ", " + z);
            }
            if (!fresh && !dirtPath) h.assertTrue(ItemStack.matches(supplied.getItem(0), namedSource)
                && swappedSlot[0] >= 0
                && ItemStack.matches(folk.getInventory().getItem(swappedSlot[0]), namedCarried)
                && (halfStep
                    ? supplied.getItem(1).getCount() + WayfolkTests.count(name, Items.OAK_SLAB) == 12
                    : supplied.getItem(1).getCount() == (craft ? 1 : 9) && WayfolkTests.count(name, Items.OAK_SLAB) == (craft ? 7 : 4)),
                "road used named or reserved stock or had the wrong debit: source count="
                    + supplied.getItem(1).getCount() + ", carried slabs=" + WayfolkTests.count(name, Items.OAK_SLAB)
                    + ", swapped slot=" + swappedSlot[0]
                    + ", named source retained=" + ItemStack.matches(supplied.getItem(0), namedSource));
            if (raised) {
                h.assertBlockPresent(Blocks.AIR, new BlockPos(3, 1, 6));
                h.assertTrue(folk.getInventory().getItem(3).getDamageValue() == 1,
                    "the recovered road cut the raised material twice");
                h.assertTrue(WayfolkTests.count(name, Items.OAK_PLANKS) == 1,
                    "the cut's one ordinary plank did not reach the bot's inventory");
            }
            if (craft) h.assertTrue(ItemStack.matches(supplied.getItem(2), namedLogs)
                && WayfolkTests.count(name, Items.OAK_PLANKS) == 2,
                "the physical log-to-plank-and-slab conversion lost its material remainder");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests');local _,p=next(settlement.get().roads);"
                + "return #r==2 and r[1].outputs[1].count==6 and r[1].outputs[1].delivered==0 and r[2].actor=='"
                + owner.getUUID() + "' and r[2].recipient=='" + owner.getUUID()
                + "' and r[2].destination=='workshop' and p.state=='complete' and p.width==2 and #((memory.get('storage') or {}).wood or {})==0")),
                "road or separate reservation lost its original identity");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
        });
    }

    private static int freshSlabs(GameTestHelper h) {
        int total = 0;
        for (int x = 0; x <= 14; x++) for (int z = 1; z <= 12; z++) {
            var state = h.getBlockState(new BlockPos(x, 0, z));
            if (state.is(Blocks.OAK_SLAB)) total += state.getValue(SlabBlock.TYPE) == SlabType.DOUBLE ? 2 : 1;
        }
        return total;
    }

    private static String cell(GameTestHelper h, int x, int y, int z, String material) {
        var p = h.absolutePos(new BlockPos(x, y, z));
        return p.getX() + "," + p.getY() + "," + p.getZ() + "," + material;
    }

    private static String point(GameTestHelper h, int x, int y, int z) {
        var p = h.absolutePos(new BlockPos(x, y, z));
        return "{x=" + p.getX() + ", y=" + p.getY() + ", z=" + p.getZ() + "}";
    }

    private static String fixtureFootprint(GameTestHelper h, int first, int last) {
        var p = h.absolutePos(new BlockPos(first, 0, 5));
        var q = h.absolutePos(new BlockPos(last, 4, 8));
        return "{x0=" + p.getX() + ",x1=" + q.getX() + ",z0=" + p.getZ() + ",z1=" + q.getZ() + "}";
    }
}
