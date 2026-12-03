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
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_craft_reachable_table")
@PrefixGameTestTemplate(false)
public class CraftReachableTableTests {
    private enum Scenario { FIELD, ALTERNATE, PROTECTED, RAW_IRON }

    @GameTest(template = "empty64x16", timeoutTicks = 3400, batch = "craft_unreachable_field")
    public static void privatePickBuildsAFieldTableWhenObservedTableHasNoRoute(GameTestHelper h) {
        request(h, Scenario.FIELD);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 3400, batch = "craft_unreachable_alternate")
    public static void privatePickPrefersTheReachableExistingTable(GameTestHelper h) {
        request(h, Scenario.ALTERNATE);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2500, batch = "craft_unreachable_protected")
    public static void privatePickLeavesProtectedGroundAndHeldMaterialsUntouched(GameTestHelper h) {
        request(h, Scenario.PROTECTED);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 4900, batch = "craft_unreachable_raw_iron")
    public static void privatePickKeepsItsFieldTableAndFurnaceOnSeparateCells(GameTestHelper h) {
        request(h, Scenario.RAW_IRON);
    }

    private static void request(GameTestHelper h, Scenario scenario) {
        var server = h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer, "requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        var delivery = new BlockPos(5, 1, 10);
        var high = new BlockPos(10, 8, 7);
        var beam = high.east();
        var alternate = new BlockPos(13, 1, 12);
        h.setBlock(delivery, Blocks.CHEST);
        h.setBlock(high, Blocks.CRAFTING_TABLE);
        h.setBlock(beam, Blocks.OAK_PLANKS);
        if (scenario == Scenario.ALTERNATE) h.setBlock(alternate, Blocks.CRAFTING_TABLE);
        var observed = h.absolutePos(high);
        var owner = NewOwnerWoodTests.player(h, switch (scenario) {
            case FIELD -> "FieldNoRoute";
            case ALTERNATE -> "TableHasRoute";
            case PROTECTED -> "TableKeepGround";
            case RAW_IRON -> "RawNoRoute";
        }, new BlockPos(4, 1, 11));
        var actor = owner.getUUID().toString();
        String text = "Make one iron pickaxe and put it in shared storage.";
        var name = WayfolkTests.spawn(h, new BlockPos(5, 1, 7), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalDecide=decide
            decide=function(key,instructions,options)
              if key:match('^chat_route:') then assert(options.task);on_decision(key,'task')
              elseif key:match('^intent:') then
                assert(options.craft_items)
                on_decision(key,'craft_items',{items={{item='iron_pickaxe',count=1}}})
              else return normalDecide(key,instructions,options) end
              return true
            end
            local act=craftRecipe
            craftRecipe=function(recipe,item,use)
              if item=='iron_pickaxe' then
                memory.set('fixture_reached',memory.get('crafting_table'))
                while not memory.get('fixture_resume') do
                  jobs.checkpoint({phase='fixture holding before the retained recipe'})
                  waitTicks(1)
                end
              end
              return act(recipe,item,use)
            end
            local observe=inspectBlock
            inspectBlock=function(x,y,z)
              local seen,why=observe(x,y,z)
              if x==%d and y==%d and z==%d and seen and seen.block=='crafting_table' and seen.visible then
                memory.set('fixture_seen_table',true)
              end
              return seen,why
            end
            """.formatted(observed.getX(), observed.getY(), observed.getZ()));
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var named = new ItemStack(Items.CRAFTING_TABLE);
        named.setHoverName(Component.literal("Private named table"));
        boolean smelt = scenario == Scenario.RAW_IRON;
        inventory.setItem(0, smelt ? new ItemStack(Items.RAW_IRON, 5) : new ItemStack(Items.IRON_INGOT, 3));
        inventory.setItem(1, new ItemStack(Items.STICK, 2));
        inventory.setItem(2, named.copy());
        inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, 8));
        if (smelt) {
            inventory.setItem(4, new ItemStack(Items.COAL, 2));
            inventory.setItem(5, new ItemStack(Items.COBBLESTONE, 8));
        }
        h.runAfterDelay(3, () -> {
            var edge = h.absolutePos(new BlockPos(12, 8, 8));
            String setup = WayfolkTests.chestRegistration(h, "tools", delivery) + """
                local t={x=%d,y=%d,z=%d,item='crafting_table'}
                local s=settlement.get()
                s.buildings.workshop={id='workshop',state='complete',observed=true,furniture={t},
                  footprint={x0=t.x,x1=%d,z0=t.z,z1=%d}}
                memory.set('settlement',s)
                memory.set('crafting_table',t)
                local deadline=wallClock()+1800
                memory.set('fixture_deadline',deadline)
                memory.set('request_sequence',1)
                memory.set('requests',{{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryClock=deadline,retryAt=tick+36000,retryClockTick=tick+36000,actor='%s',recipient='%s',
                  outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=4%s}}}}})
                """.formatted(observed.getX(), observed.getY(), observed.getZ(), edge.getX(), edge.getZ(), actor, actor,
                    smelt ? ",raw_iron=2,coal=1" : "");
            if (scenario == Scenario.PROTECTED) {
                var low = h.absolutePos(new BlockPos(1, 1, 2));
                var highCorner = h.absolutePos(new BlockPos(13, 1, 12));
                setup += """
                    s.buildings.private_ground={id='private_ground',observed=true,state='complete',
                      footprint={x0=%d,x1=%d,z0=%d,z1=%d}}
                    memory.set('settlement',s)
                    """.formatted(low.getX(), highCorner.getX(), low.getZ(), highCorner.getZ());
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, setup + "return true")), "fixture setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), text, actor);
        });

        int[] generation = {-1};
        boolean[] resumed = {false};
        h.onEachTick(() -> {
            if (generation[0] >= 0 && !resumed[0]) {
                if (!WayfolkTests.reloaded(h, folk, generation[0])) return;
                WayfolkTests.lua(name, "memory.set('fixture_resume',true)");
                resumed[0] = true;
                return;
            }
            var status = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (status.equals("blocked")) {
                var why = WayfolkTests.lua(name, "return memory.get('requests')[2].error");
                h.assertTrue(scenario == Scenario.PROTECTED
                    && why.equals("there is no empty unprotected ground nearby for a field table"),
                    "the request stopped: " + why);
                assertDelivery(h, name, scenario, actor, text, delivery, high, beam, alternate, named, 0);
            } else if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name, "return memory.get('fixture_reached')~=nil"))) {
                h.assertTrue(WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == 0,
                    "pickaxe was delivered before the station checkpoint");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
                return;
            } else if (status.equals("done")) {
                h.assertTrue(scenario != Scenario.PROTECTED && resumed[0], "craft finished before its station reload");
                assertDelivery(h, name, scenario, actor, text, delivery, high, beam, alternate, named, 1);
            } else {
                return;
            }
            org.slf4j.LoggerFactory.getLogger("WayfolkCraftTable").info("PASS observed unreachable workstation; scenario={}", scenario);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }

    private static void assertDelivery(GameTestHelper h, String name, Scenario scenario, String actor, String text,
                                       BlockPos delivery, BlockPos high, BlockPos beam, BlockPos alternate, ItemStack named, int count) {
        h.assertBlockPresent(Blocks.CRAFTING_TABLE, high);
        h.assertBlockPresent(Blocks.OAK_PLANKS, beam);
        boolean field = scenario == Scenario.FIELD || scenario == Scenario.RAW_IRON;
        h.assertTrue(ItemStack.matches(Folks.get(name).getInventory().getItem(2), named)
            && WayfolkTests.count(name, Items.OAK_PLANKS) == (field ? 4 : 8)
            && WayfolkTests.count(name, Items.IRON_INGOT) == (1 - count) * 3
            && WayfolkTests.count(name, Items.STICK) == (1 - count) * 2
            && WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == count,
            "private tool, held ingredients or named stock changed");
        var existing = h.absolutePos(alternate);
        String stationCheck = switch (scenario) {
            case FIELD, RAW_IRON -> "return w and p and not w.pending and t and t.x==p.x and t.y==p.y and t.z==p.z";
            case ALTERNATE -> "return not w and t and t.x==%d and t.y==%d and t.z==%d"
                .formatted(existing.getX(), existing.getY(), existing.getZ());
            case PROTECTED -> "return not w and not t";
        };
        h.assertTrue("true".equals(WayfolkTests.lua(name, """
            local rows=memory.get('requests')
            local other,r=rows[1],rows[2];local o=r.outputs[1]
            local w=o.fieldStation;local p=w and w.position
            local t=memory.get('fixture_reached')
            if #rows~=2 or other.retryClock~=memory.get('fixture_deadline') or other.outputs[1].ingredientReserve.oak_planks~=4
              or r.actor~='%s' or r.recipient~='%s' or r.source.text~='%s' or o.item~='iron_pickaxe'
              or o.count~=1 or o.delivered~=%d or memory.get('__transfer') or not memory.get('fixture_seen_table') then return false end
            %s
            """.formatted(actor, actor, text, count, stationCheck))), "private request, actual station or other reserve changed");
        if (field) {
            var cell = WayfolkTests.lua(name, """
                local p=memory.get('requests')[2].outputs[1].fieldStation.position
                return p.x..','..p.y..','..p.z
                """).split(",");
            var at = new BlockPos(Integer.parseInt(cell[0]), Integer.parseInt(cell[1]), Integer.parseInt(cell[2]));
            h.assertTrue(h.getLevel().getBlockState(at).is(Blocks.CRAFTING_TABLE) && at.getX() < h.absolutePos(high).getX() - 2,
                "the field table is missing or occupied the protected tower footprint");
            if (scenario == Scenario.RAW_IRON) {
                var saved = WayfolkTests.lua(name, """
                    local p=memory.get('requests')[2].outputs[1].fieldFurnace.cell
                    return p.x..','..p.y..','..p.z
                    """).split(",");
                var furnace = new BlockPos(Integer.parseInt(saved[0]), Integer.parseInt(saved[1]), Integer.parseInt(saved[2]));
                h.assertTrue(!at.equals(furnace) && h.getLevel().getBlockState(furnace).is(Blocks.FURNACE)
                    && WayfolkTests.count(name, Items.RAW_IRON) == 2 && WayfolkTests.count(name, Items.COAL) == 1
                    && WayfolkTests.count(name, Items.COBBLESTONE) == 0
                    && "true".equals(WayfolkTests.lua(name, """
                        local reserve=memory.get('requests')[1].outputs[1].ingredientReserve
                        return reserve.raw_iron==2 and reserve.coal==1 and not memory.get('metal_batch')
                          and not storage.metalBatch('2:iron_pickaxe')
                        """)), "nested field furnace, raw input or held coal did not conserve");
            }
        } else if (scenario == Scenario.ALTERNATE) h.assertBlockPresent(Blocks.CRAFTING_TABLE, alternate);
        else {
            for (var cell : new BlockPos[]{new BlockPos(7, 1, 7), new BlockPos(3, 1, 7),
                    new BlockPos(5, 1, 9), new BlockPos(5, 1, 5)}) h.assertBlockPresent(Blocks.AIR, cell);
        }
    }
}
