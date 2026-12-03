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

@GameTestHolder("wayfolk_field_station")
@PrefixGameTestTemplate(false)
public class FieldStationTests {
    @GameTest(template = "empty64x16", timeoutTicks = 4000, batch = "field_station_supplied")
    public static void privateIronPickMakesItsOwnTable(GameTestHelper h) {
        request(h, false, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 5000, batch = "field_station_timber")
    public static void privateIronPickObtainsTableWood(GameTestHelper h) {
        request(h, true, false);
    }

    @GameTest(template = "empty64x16", timeoutTicks = 2000, batch = "field_station_protected")
    public static void privateIronPickKeepsProtectedGroundUntouched(GameTestHelper h) {
        request(h, false, true);
    }

    private static void request(GameTestHelper h, boolean timber, boolean protectedSite) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(h);
        var delivery = new BlockPos(5, 1, 10);
        var root = new BlockPos(11, 1, 7);
        h.setBlock(delivery, Blocks.CHEST);
        if (timber) {
            h.setBlock(root.below(), Blocks.GRASS_BLOCK);
            for (int y = 0; y < 4; y++) h.setBlock(root.above(y), Blocks.OAK_LOG);
            h.setBlock(root.above(4), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).north(), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).south(), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).east(), Blocks.OAK_LEAVES);
            h.setBlock(root.above(3).west(), Blocks.OAK_LEAVES);
        }
        var owner = NewOwnerWoodTests.player(h, timber ? "FieldTimber" : protectedSite ? "FieldGround" : "FieldStock",
            new BlockPos(4, 1, 11));
        var actor = owner.getUUID().toString();
        String message = "Make one iron pickaxe and put it in shared storage.";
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
            """);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        var personalTable = new ItemStack(Items.CRAFTING_TABLE);
        personalTable.setHoverName(Component.literal("Keep my named workbench"));
        inventory.setItem(0, new ItemStack(Items.IRON_INGOT, 3));
        inventory.setItem(1, new ItemStack(Items.STICK, 2));
        inventory.setItem(2, personalTable.copy());
        inventory.setItem(3, new ItemStack(Items.OAK_PLANKS, timber ? 4 : 8));
        if (timber) {
            inventory.setItem(4, new ItemStack(Items.STONE_AXE));
            inventory.setItem(5, new ItemStack(Items.OAK_SAPLING));
        }
        h.runAfterDelay(3, () -> {
            String setup = WayfolkTests.chestRegistration(h, "tools", delivery);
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
                  outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=4}}}}})
                return not (settlement.get().buildings or {}).workshop
                """.formatted(actor, actor))), "fixture starts with no registered communal workshop");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "fixture owner setup failed");
            ReloadCoordinator.privateChat(name, owner.getId(), owner.getGameProfile().getName(), message, actor);
        });

        int[] generation = {-1};
        h.onEachTick(() -> {
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (phase.equals("blocked")) {
                var why = WayfolkTests.lua(name, "return memory.get('requests')[2].error");
                if (!protectedSite) h.fail("private iron pick blocked: " + why);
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
            if (generation[0] >= 0 && !WayfolkTests.reloaded(h, folk, generation[0])) return;
            var placed = new BlockPos(7, 1, 7);
            if (generation[0] < 0 && h.getBlockState(placed).is(Blocks.CRAFTING_TABLE)) {
                h.assertTrue(WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == 0, "pick delivered before the station reload");
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "station reload did not start");
                return;
            }
            if (!phase.equals("done")) return;
            h.assertTrue(!protectedSite, "the protected case unexpectedly completed");
            h.assertTrue(generation[0] >= 0, "field table was not observed before reload");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, placed);
            h.assertTrue(ItemStack.matches(inventory.getItem(2), personalTable) &&
                WayfolkTests.count(name, Items.CRAFTING_TABLE) == 1 &&
                WayfolkTests.count(name, Items.OAK_PLANKS) == 4 && WayfolkTests.count(name, Items.IRON_INGOT) == 0 &&
                WayfolkTests.count(name, Items.STICK) == 0 && WayfolkTests.stored(h, delivery, Items.IRON_PICKAXE) == 1,
                "table, pick or original materials did not conserve");
            if (timber) {
                h.assertBlockPresent(Blocks.OAK_SAPLING, root);
                h.assertTrue(inventory.getItem(4).getDamageValue() == 4 && WayfolkTests.count(name, Items.OAK_LOG) == 3,
                    "fresh timber and tool wear were not conserved");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests');local other,r=rows[1],rows[2];local o=r.outputs[1]
                local w=o.fieldStation
                local t=w and w.position
                return #rows==2 and other.id==1 and other.status=='blocked'
                  and other.retryClock==memory.get('fixture_other_deadline')
                  and other.outputs[1].ingredientReserve.oak_planks==4 and other.outputs[1].delivered==0
                  and r.id==2 and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s'
                  and o.item=='iron_pickaxe' and o.count==1 and o.delivered==1
                  and t and t.x==%d and t.y==%d and t.z==%d and w.pending==nil
                  and not (settlement.get().buildings or {}).workshop and memory.get('__transfer')==nil
                """.formatted(actor, actor, message, h.absolutePos(placed).getX(), h.absolutePos(placed).getY(),
                    h.absolutePos(placed).getZ()))), "private receipt, field station or other reservation changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkFieldStation").info(
                "PASS private iron pick with one actual field table across reload; timber prerequisite={}", timber);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
