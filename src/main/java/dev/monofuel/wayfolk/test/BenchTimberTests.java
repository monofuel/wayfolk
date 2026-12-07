package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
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
import net.minecraft.world.level.ClipContext;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_bench_timber")
@PrefixGameTestTemplate(false)
public class BenchTimberTests {
    private enum Scenario { AXE, ELEVATED, AZALEA, HAND, NAMED_AXE, HIGH_TRUNK, PILLAR, STAY, LOOSE_DIRT,
        ALTERNATE_STAND, DISTANT }

    @GameTest(template = "empty64x16", timeoutTicks = 4200, batch = "bench_timber_axe")
    public static void privateBenchUsesNaturalTimberAndReplantsAfterReload(GameTestHelper h) {
        request(h, Scenario.AXE);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4200, batch = "bench_timber_elevated")
    public static void privateBenchReachesAnElevatedTreeBehindLeaves(GameTestHelper h) {
        request(h, Scenario.ELEVATED);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4200, batch = "bench_timber_azalea")
    public static void privateBenchUsesAnAzaleaTreeAcrossReload(GameTestHelper h) {
        request(h, Scenario.AZALEA);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4200, batch = "bench_timber_hand")
    public static void privateBenchUsesBareHandAndReplantsAfterReload(GameTestHelper h) {
        request(h, Scenario.HAND);
    }

    @GameTest(templateNamespace = "wayfolk_alternate_tree_stand", template = "empty64x16", timeoutTicks = 4200)
    public static void privateBenchTriesAnAccessibleStandAfterTheNearestOneFails(GameTestHelper h) {
        request(h, Scenario.ALTERNATE_STAND);
    }

    @GameTest(templateNamespace = "wayfolk_distant_bench_timber", template = "empty64x16", timeoutTicks = 4200)
    public static void privateBenchFindsTheLoadedTreeBeyondTheLocalView(GameTestHelper h) {
        request(h, Scenario.DISTANT);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4200, batch = "bench_timber_named_axe")
    public static void privateBenchKeepsNamedAxeUntouched(GameTestHelper h) {
        request(h, Scenario.NAMED_AXE);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2500, batch = "bench_timber_high_trunk")
    public static void privateBenchLeavesUnsupportedHighTrunkStanding(GameTestHelper h) {
        request(h, Scenario.HIGH_TRUNK);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5200, batch = "bench_timber_pillar")
    public static void privateBenchFinishesTallOakWithRecoveredDirtPillar(GameTestHelper h) {
        request(h, Scenario.PILLAR);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "bench_timber_stay")
    public static void ownerStayRecoversThePillarWithoutFinishingTheBench(GameTestHelper h) {
        request(h, Scenario.STAY);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2500, batch = "bench_timber_loose_dirt")
    public static void privateBenchLeavesUnrelatedLooseDirtUntouched(GameTestHelper h) {
        request(h, Scenario.LOOSE_DIRT);
    }

    private static void request(GameTestHelper h, Scenario scenario) {
        boolean azalea = scenario == Scenario.AZALEA;
        boolean elevated = scenario == Scenario.ELEVATED || azalea;
        var canopy = azalea ? Blocks.AZALEA_LEAVES : Blocks.OAK_LEAVES;
        var screenLeaf = azalea ? Blocks.FLOWERING_AZALEA_LEAVES : canopy;
        boolean withAxe = scenario == Scenario.AXE || elevated;
        boolean namedAxe = scenario == Scenario.NAMED_AXE;
        boolean alternateStand = scenario == Scenario.ALTERNATE_STAND;
        boolean distant = scenario == Scenario.DISTANT;
        boolean highTrunk = scenario == Scenario.HIGH_TRUNK;
        boolean stay = scenario == Scenario.STAY;
        boolean looseDirt = scenario == Scenario.LOOSE_DIRT;
        boolean pillar = scenario == Scenario.PILLAR || stay || looseDirt;
        int height = highTrunk || pillar ? 8 : 4;
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(h);
        if (distant) {
            for (int x = 16; x <= 42; x++) for (int z = 3; z <= 11; z++) {
                h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
                for (int y = 1; y <= 3; y++) h.setBlock(x, y, z, Blocks.AIR);
            }
        }
        var root = new BlockPos(distant ? 38 : 11, elevated ? 2 : 1, 7);
        var enclosed = root.west(2);
        if (alternateStand) {
            for (var direction : net.minecraft.core.Direction.Plane.HORIZONTAL) {
                h.setBlock(enclosed.relative(direction), Blocks.STONE);
                h.setBlock(enclosed.relative(direction).above(2), Blocks.STONE);
            }
        }
        var screen = new BlockPos(9, 3, 7);
        if (elevated) {
            for (int x=9; x<=13; x++) for (int z=5; z<=9; z++) {
                h.setBlock(new BlockPos(x, 1, z), Blocks.GRASS_BLOCK);
            }
            h.setBlock(screen, screenLeaf);
        }
        var soil = azalea ? Blocks.ROOTED_DIRT : Blocks.GRASS_BLOCK;
        h.setBlock(root.below(), soil);
        var dirtNorth = new BlockPos(8, 1, 6);
        var dirtSouth = new BlockPos(8, 1, 8);
        if (pillar) {
            for (int x = 9; x <= 12; x++) for (int z = 5; z <= 9; z++) {
                h.setBlock(new BlockPos(x, 0, z), Blocks.GRASS_BLOCK);
            }
            h.setBlock(dirtNorth, Blocks.DIRT);
            h.setBlock(dirtSouth, Blocks.DIRT);
        }
        var looseAt = h.absolutePos(dirtNorth.above());
        var loose = new ItemEntity(h.getLevel(), looseAt.getX() + .5, looseAt.getY(), looseAt.getZ() + .5, new ItemStack(Items.DIRT));
        if (looseDirt) {
            // Keep the unrelated item beside both possible soil cuts as it falls.
            loose.setDeltaMovement(Vec3.ZERO);
            loose.setPickUpDelay(3000);
            h.getLevel().addFreshEntity(loose);
        }
        for (int y = 0; y < height; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
        h.setBlock(root.above(height), canopy);
        h.setBlock(root.above(height - 1).north(), canopy);
        h.setBlock(root.above(height - 1).south(), canopy);
        h.setBlock(root.above(height - 1).east(), canopy);
        h.setBlock(root.above(height - 1).west(), canopy);
        var delivery = new BlockPos(3, 1, 9);
        h.setBlock(delivery, Blocks.CHEST);
        NewOwnerWoodTests.label(h, delivery, "Drop Off");
        var sealed = new BlockPos(13, 1, 12);
        Container unreachable = null;
        String watchSource = "";
        if (scenario == Scenario.AXE) {
            h.setBlock(sealed, Blocks.CHEST);
            for (var face : net.minecraft.core.Direction.values()) h.setBlock(sealed.relative(face), Blocks.BEDROCK);
            unreachable = (Container) h.getBlockEntity(sealed);
            unreachable.setItem(0, new ItemStack(Items.OAK_LOG, 7));
            var actual = h.absolutePos(sealed);
            watchSource = """
                local observedApproach=approachContainer
                approachContainer=function(x,y,z,...)
                  local ok=observedApproach(x,y,z,...)
                  if x==%d and y==%d and z==%d then memory.set('fixture_unreachable_oak',ok==false) end
                  return ok
                end
                """.formatted(actual.getX(), actual.getY(), actual.getZ());
        } else if (alternateStand) {
            var actual = h.absolutePos(enclosed);
            watchSource = """
                local observedWalk=goTo
                goTo=function(x,z,distance,timeout,ground,y,...)
                  local ok,why=observedWalk(x,z,distance,timeout,ground,y,...)
                  if x==%d+.5 and y==%d and z==%d+.5 then
                    memory.set('fixture_unreachable_stand',not ok)
                  end
                  if distance==.2 and y and not ok and not memory.get('fixture_first_failed_stand') then
                    memory.set('fixture_first_failed_stand',{x=x,y=y,z=z})
                  end
                  return ok,why
                end
                """.formatted(actual.getX(), actual.getY(), actual.getZ());
        }
        final Container sealedStock = unreachable;
        var named = new ItemStack(Items.OAK_LOG, 2);
        named.setHoverName(Component.literal("Keep these logs"));
        var owner = NewOwnerWoodTests.player(h, switch (scenario) {
            case AXE -> "BenchTimberCheck";
            case ELEVATED -> "BenchElevation";
            case AZALEA -> "AzaleaBench";
            case HAND -> "BareHandBench";
            case NAMED_AXE -> "NamedAxeBench";
            case HIGH_TRUNK -> "HighTrunkBench";
            case PILLAR -> "PillarBench";
            case STAY -> "PillarStay";
            case LOOSE_DIRT -> "PillarLoose";
            case ALTERNATE_STAND -> "AlternateStance";
            case DISTANT -> "DistantBench";
        }, new BlockPos(6, 1, 11));
        var actor = owner.getUUID().toString();
        String message = alternateStand || distant ? "Make one crafting bench and put it in Drop Off."
            : "Make one crafting bench and put it in shared storage.";
        // Hold the last crown cuts until the real reload commits. A faster
        // tick rate otherwise lets the bot finish cutting while IO prepares
        // the replacement library, before the test has inspected its snapshot.
        String reloadBarrier = scenario == Scenario.PILLAR ? """
            local actualMineAt=mineAt
            mineAt=function(x,y,z,timeout,block,...)
              local work=((memory.get('__job') or {}).plan or {}).treeScaffold
              if block=='oak_log' and y>=%d and work and next(work.owned or {}) then
                memory.set('fixture_waiting_at_crown',true)
                while not memory.get('fixture_reload_released') do
                  jobs.checkpoint({phase='waiting before the crown swing'})
                  coroutine.yield()
                end
              end
              return actualMineAt(x,y,z,timeout,block,...)
            end
            """.formatted(h.absolutePos(root).getY()+6) : "";
        String destination = alternateStand || distant ? "\nfixture_destination='Drop Off'\n" : "";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("wait") + destination + """
            survival.poll=function() end
            local normalUpdate=update
            local nextAction
            agentTurn=function(key,_,_,actions)
              local action=memory.get('fixture_stop') and 'stay' or 'craft_items'
              assert(actions[action])
              nextAction={key=key,action=action}
              return true
            end
            function update()
              if nextAction then
                local turn=nextAction
                nextAction=nil
                local args=turn.action=='stay' and {} or {items={{item='crafting_table',count=1}}}
                if turn.action=='craft_items' and fixture_destination then args.name=fixture_destination end
                on_agent_action(turn.key,turn.action,args)
                on_agent_reply(turn.key,{text=''})
              end
              return normalUpdate()
            end
            """ + reloadBarrier + watchSource);
        var folk = Folks.get(name);
        if (distant) {
            var actual = h.absolutePos(root);
            h.assertTrue(folk.blockPosition().distSqr(actual) > 24 * 24
                && h.getLevel().getChunkSource().getChunkNow(actual.getX() >> 4, actual.getZ() >> 4) != null,
                "the fixture tree must be loaded beyond the old local scan");
            var visible = h.getLevel().clip(new ClipContext(folk.getEyePosition(), Vec3.atCenterOf(actual.above()),
                ClipContext.Block.COLLIDER, ClipContext.Fluid.NONE, folk));
            h.assertTrue(visible.getBlockPos().equals(actual.above()), "the distant trunk must be visible from the starting eyes");
        }
        if (alternateStand) {
            BlockPos low = h.absolutePos(root);
            BlockPos raised = h.absolutePos(root.above());
            var lowRay = h.getLevel().clip(new ClipContext(folk.getEyePosition(), Vec3.atCenterOf(low),
                ClipContext.Block.COLLIDER, ClipContext.Fluid.NONE, folk));
            var raisedRay = h.getLevel().clip(new ClipContext(folk.getEyePosition(), Vec3.atCenterOf(raised),
                ClipContext.Block.COLLIDER, ClipContext.Fluid.NONE, folk));
            h.assertTrue(!lowRay.getBlockPos().equals(low) && raisedRay.getBlockPos().equals(raised),
                "the starting view should obscure the lowest oak block while showing the one above it");
        }
        if (elevated) {
            Vec3 top = Vec3.atCenterOf(h.absolutePos(root.above(2)));
            var firstHit = h.getLevel().clip(new ClipContext(folk.getEyePosition(), top,
                ClipContext.Block.OUTLINE, ClipContext.Fluid.NONE, folk));
            h.assertTrue(firstHit.getBlockPos().equals(h.absolutePos(screen)),
                "the initial ray must encounter leaves before the upper trunk");
        }
        var inventory = folk.getInventory();
        if (withAxe) {
            inventory.setItem(0, new ItemStack(Items.STONE_AXE));
            inventory.setItem(1, named.copy());
            inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, 4));
        }
        if (!withAxe) inventory.setItem(3, new ItemStack(Items.IRON_INGOT));
        var privateAxe = new ItemStack(Items.IRON_AXE);
        privateAxe.setHoverName(Component.literal("Keep my named axe untouched"));
        if (namedAxe) {
            inventory.setItem(0, privateAxe.copy());
            inventory.selected = 0;
        }
        inventory.setItem(2, new ItemStack(Items.OAK_SAPLING));
        var namedDirt = new ItemStack(Items.DIRT, 3);
        namedDirt.setHoverName(Component.literal("Keep my named soil"));
        if (pillar) {
            inventory.setItem(4, namedDirt.copy());
            inventory.setItem(5, new ItemStack(Items.DIRT));
        }
        h.runAfterDelay(3, () -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local deadline=wallClock()+1800
                memory.set('fixture_other_deadline',deadline)
                memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryClock=deadline,retryAt=tick+36000,retryClockTick=tick+36000,actor='%s',recipient='%s',
                  outputs={{item='%s',count=1,delivered=0,ingredientReserve={%s}}}}})
                return true
                """.formatted(actor, actor, withAxe ? "chest" : "shield",
                    withAxe ? "oak_planks=4" : pillar ? "iron_ingot=1,dirt=1" : "iron_ingot=1"))),
                "private craft fixture setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });

        int[] generation = {-1};
        BlockPos[] actualPillar = {null};
        boolean[] witnessedReload = {false};
        boolean[] reachedHigherGround = {false};
        ServerPlayer[] reloadVisitor = {null};
        h.onEachTick(() -> {
            if (scenario == Scenario.AXE && reloadVisitor[0] == null && generation[0] >= 0 && ReloadCoordinator.detached()) {
                reloadVisitor[0] = NewOwnerWoodTests.player(h, "ReloadVisitor", new BlockPos(2, 1, 13));
            }
            if (elevated && folk.onGround() && folk.getY() >= h.absolutePos(root).getY() - 0.1) {
                reachedHigherGround[0] = true;
            }
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (phase.equals("blocked")) {
                var reason=WayfolkTests.lua(name,
                    "local r=memory.get('requests')[2]; return r.outputs[1].preparationBlocker or r.notice or r.error");
                if (!highTrunk && !looseDirt) {
                    int actualDrops = h.getLevel().getEntitiesOfClass(ItemEntity.class,
                        folk.getBoundingBox().inflate(16), ItemEntity::isAlive).size();
                    h.fail("private bench blocked: " + reason + "; trunk intact=" + h.getBlockState(root).is(Blocks.OAK_LOG)
                        + "; actual nearby loose items=" + actualDrops
                        + (alternateStand ? "; enclosed stand unreachable=" + WayfolkTests.lua(name,
                            "return memory.get('fixture_unreachable_stand')") : ""));
                }
                String expected = looseDirt ? "loose dirt near the proposed cut cannot be distinguished from borrowed soil"
                    : "no reachable dry natural soil column has room for a bounded dirt pillar beside this tree";
                h.assertTrue(reason.equals(expected), "the blocked case must preserve the concrete safety blocker: " + reason);
                for (int y = 0; y < height; y++) h.assertBlockPresent(Blocks.OAK_LOG, root.above(y));
                h.assertTrue(WayfolkTests.count(name, Items.OAK_SAPLING) == 1 &&
                    WayfolkTests.count(name, Items.OAK_LOG) == 0 && WayfolkTests.count(name, Items.IRON_INGOT) == 1 &&
                    WayfolkTests.stored(h, delivery, Items.CRAFTING_TABLE) == 0 &&
                    "true".equals(WayfolkTests.lua(name, """
                        local r=memory.get('requests')[2]
                        return r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                          and r.outputs[1].count==1 and r.outputs[1].delivered==0 and not memory.get('forestry_cut')
                        """.formatted(actor, actor, message))), "high-trunk safety refusal changed the tree, supplies or private goal");
                if (looseDirt) {
                    h.assertTrue(loose.isAlive() && loose.getItem().is(Items.DIRT) && loose.getItem().getCount() == 1 &&
                        Math.abs(loose.getZ() - (looseAt.getZ() + .5)) < .01 &&
                        ItemStack.matches(inventory.getItem(4), namedDirt) && WayfolkTests.count(name, Items.DIRT) == 4,
                        "the refused dirt was taken or another stock was spent");
                    h.assertBlockPresent(Blocks.DIRT, dirtNorth);
                    h.assertBlockPresent(Blocks.DIRT, dirtSouth);
                }
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
                h.succeed();
                return;
            }
            if (generation[0] >= 0) {
                if (!WayfolkTests.reloaded(h, folk, generation[0])) return;
                if (pillar && !witnessedReload[0]) {
                    h.assertTrue(h.getBlockState(root.above(height - 1)).is(Blocks.OAK_LOG) &&
                        h.getLevel().getBlockState(actualPillar[0]).is(Blocks.DIRT),
                        "reload did not commit while the unfinished crown and owned pillar still stood");
                    witnessedReload[0] = true;
                    WayfolkTests.lua(name, "memory.set('fixture_reload_released',true)");
                }
            }
            boolean partial = false;
            for (int y = 0; y < 4; y++) partial |= !h.getBlockState(root.above(y)).is(Blocks.OAK_LOG);
            if (pillar && actualPillar[0] == null) {
                var owned = WayfolkTests.lua(name, """
                    local s=((memory.get('__job') or {}).plan or {}).treeScaffold
                    local _,p=next(s and s.owned or {})
                    return p and (p.x..','..p.y..','..p.z)
                    """).split(",");
                if (owned.length == 3) {
                    var p = new BlockPos(Integer.parseInt(owned[0]), Integer.parseInt(owned[1]), Integer.parseInt(owned[2]));
                    if (h.getLevel().getBlockState(p).is(Blocks.DIRT) && folk.getY() > p.getY() + 0.9) {
                        h.assertTrue(h.getBlockState(dirtNorth).isAir() || h.getBlockState(dirtSouth).isAir(),
                            "pillar never borrowed physical soil");
                        actualPillar[0] = p;
                        if (stay) {
                            WayfolkTests.lua(name, "memory.set('fixture_stop',true)");
                            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), "Stay here.", actor);
                        }
                    }
                }
            }
            if (stay && actualPillar[0] != null && "true".equals(WayfolkTests.lua(name, """
                    return memory.get('mode')=='stay' and memory.get('__job')==nil
                    """))) {
                h.assertTrue(h.getLevel().getBlockState(actualPillar[0]).isAir() && folk.onGround()
                    && Math.abs(folk.getY() - h.absolutePos(delivery).getY()) < 0.25
                    && h.getBlockState(root.above(height - 1)).is(Blocks.OAK_LOG)
                    && ItemStack.matches(inventory.getItem(4), namedDirt) && WayfolkTests.count(name, Items.DIRT) == 4
                    && WayfolkTests.stored(h, delivery, Items.CRAFTING_TABLE) == 0
                    && "true".equals(WayfolkTests.lua(name, """
                        local rows=memory.get('requests')
                        local r=rows[2];local cut=memory.get('forestry_cut')
                        return #rows==2 and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                          and r.outputs[1].count==1 and r.outputs[1].delivered==0 and r.status~='done'
                          and rows[1].retryClock==memory.get('fixture_other_deadline')
                          and cut and cut.hand and cut.pass==r.outputs[1].timber.pass
                        """.formatted(actor, actor, message))), "owner Stay lost the original job, dirt or exact tree receipt");
                h.assertBlockPresent(Blocks.DIRT, dirtNorth);
                h.assertBlockPresent(Blocks.DIRT, dirtSouth);
                assertPillarRemoved(h, actualPillar[0], h.absolutePos(root).getY());
                org.slf4j.LoggerFactory.getLogger("WayfolkBenchTimber").info(
                    "PASS owner Stay restored borrowed soil, removed the owned pillar and retained the unfinished private bench");
                server.getPlayerList().remove(owner);
                WayfolkTests.despawn(h, name);
                h.succeed();
                return;
            }
            boolean readyToReload = pillar ? actualPillar[0] != null &&
                "true".equals(WayfolkTests.lua(name, "return memory.get('fixture_waiting_at_crown')==true")) : partial;
            if (!stay && generation[0] < 0 && readyToReload &&
                    "true".equals(WayfolkTests.lua(name, "return memory.get('forestry_cut')~=nil"))) {
                h.assertTrue(WayfolkTests.stored(h, delivery, Items.CRAFTING_TABLE) == 0, "bench delivered before reload");
                h.assertTrue((withAxe ? "false" : "true").equals(WayfolkTests.lua(name,
                    "return memory.get('forestry_cut').hand==true")), "cut did not persist its selected hand mode");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "timber reload did not start");
                return;
            }
            if (!phase.equals("done")) return;
            h.assertTrue(!highTrunk && !stay && !looseDirt, "blocked or paused tree work completed");
            h.assertTrue(generation[0] >= 0 && (!withAxe || inventory.getItem(0).getDamageValue() == 4),
                "one four-log cut was required across reload");
            if (scenario == Scenario.AXE) {
                h.assertTrue(sealedStock.getItem(0).is(Items.OAK_LOG) && sealedStock.getItem(0).getCount() == 7 &&
                    "true".equals(WayfolkTests.lua(name, "return memory.get('fixture_unreachable_oak')")),
                    "the observed unreachable source was not actually tried or its stock changed");
                h.assertTrue(reloadVisitor[0] != null && "true".equals(WayfolkTests.lua(name, """
                    for _, p in ipairs(players) do
                      if p.id == %d and p.name == 'ReloadVisitor' then return true end
                    end
                    return false
                    """.formatted(reloadVisitor[0].getId()))), "the player who joined during reload was not observed afterwards");
                server.getPlayerList().remove(reloadVisitor[0]);
            }
            h.assertBlockPresent(Blocks.OAK_SAPLING, root);
            if (alternateStand) {
                h.assertTrue("true".equals(WayfolkTests.lua(name, "return memory.get('fixture_unreachable_stand')")),
                    "the physically enclosed closer stand was never attempted and refused; first failed: "
                        + WayfolkTests.lua(name, """
                            local s=memory.get('fixture_first_failed_stand')
                            return s and (s.x..','..s.y..','..s.z)
                            """));
                for (var direction : net.minecraft.core.Direction.Plane.HORIZONTAL) {
                    h.assertBlockPresent(Blocks.STONE, enclosed.relative(direction));
                    h.assertBlockPresent(Blocks.STONE, enclosed.relative(direction).above(2));
                }
                h.assertBlockPresent(Blocks.AIR, enclosed);
            }
            if (elevated) {
                h.assertTrue(reachedHigherGround[0], "the bot never reached the raised approach");
                h.assertTrue(h.getBlockState(screen).is(screenLeaf) || h.getBlockState(screen).isAir(),
                    "the approach changed the foliage to an unexpected block");
                h.assertBlockPresent(soil, root.below());
            }
            for (int y = 1; y < height; y++) h.assertBlockPresent(Blocks.AIR, root.above(y));
            h.assertTrue((!withAxe || ItemStack.matches(inventory.getItem(1), named)) &&
                (!namedAxe || ItemStack.matches(inventory.getItem(0), privateAxe)) &&
                (withAxe || WayfolkTests.count(name, Items.IRON_INGOT) == 1) &&
                WayfolkTests.count(name, Items.OAK_LOG) == (withAxe ? 5 : height - 1) &&
                WayfolkTests.count(name, Items.OAK_PLANKS) == (withAxe ? 4 : 0) &&
                WayfolkTests.stored(h, delivery, Items.CRAFTING_TABLE) == 1,
                "actual logs, named stock, reserved planks and delivered bench did not conserve");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests')
                local other,r=rows[1],rows[2]
                local o=r.outputs[1]
                local f=memory.get('forestry_ledger').total
                return #rows==2 and other.id==1 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_other_deadline')
                  and other.outputs[1].ingredientReserve.%s==%d and other.outputs[1].delivered==0
                  and r.id==2 and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and o.item=='crafting_table' and o.count==1 and o.delivered==1 and f.felled==1 and f.planted==1
                  and memory.get('forestry_cut')==nil and memory.get('__transfer')==nil
                """.formatted(withAxe ? "oak_planks" : "iron_ingot", withAxe ? 4 : 1, actor, actor, message))),
                "private receipt, replanting or other reservation changed");
            if (pillar) {
                h.assertTrue(actualPillar[0] != null && h.getLevel().getBlockState(actualPillar[0]).isAir() &&
                    folk.onGround() && Math.abs(folk.getY() - h.absolutePos(delivery).getY()) < 0.25 &&
                    ItemStack.matches(inventory.getItem(4), namedDirt) && WayfolkTests.count(name, Items.DIRT) == 4,
                    "pillar, grounded return or dirt custody did not reconcile");
                h.assertBlockPresent(Blocks.DIRT, dirtNorth);
                h.assertBlockPresent(Blocks.DIRT, dirtSouth);
                assertPillarRemoved(h, actualPillar[0], h.absolutePos(root).getY());
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local j=memory.get('__job') or {}
                    return not (j.plan or {}).treeScaffold and not j.pending
                      and memory.get('requests')[1].outputs[1].ingredientReserve.dirt==1
                    """)), "owned soil or placement work was left pending");
            }
            org.slf4j.LoggerFactory.getLogger("WayfolkBenchTimber").info(
                "PASS private bench delivered from fresh oak after a cut reload and replant; scenario={}", scenario);
            if (sealedStock != null) sealedStock.clearContent();
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    private static void assertPillarRemoved(GameTestHelper h, BlockPos pillar, int groundY) {
        var ground = new BlockPos(pillar.getX(), groundY - 1, pillar.getZ());
        h.assertTrue(h.getLevel().getBlockState(ground).is(Blocks.GRASS_BLOCK), "the pillar's original ground changed");
        for (int y = 1; y <= 4; y++) {
            h.assertTrue(h.getLevel().getBlockState(ground.above(y)).isAir(), "owned dirt remained in the pillar shaft");
        }
    }
}
