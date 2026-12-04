package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.util.ArrayList;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_structure_supply")
@PrefixGameTestTemplate(false)
public class StructureSupplyTests {
    @GameTest(template = "empty16", timeoutTicks = 4200, batch = "quarry_only")
    public static void privatePyramidObtainsItsOwnStone(GameTestHelper h) {
        privatePyramid(h, false, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 4200, batch = "quarry_and_shared_stock")
    public static void privatePyramidProtectsJoinedChestReserve(GameTestHelper h) {
        privatePyramid(h, true, true);
    }

    static void privatePyramid(GameTestHelper h, boolean stocked, boolean register) {
        var server = h.getLevel().getServer();
        if (!(server instanceof GameTestServer)) throw new IllegalStateException("requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        WayfolkTests.floor(h);
        for (int x = 0; x < 16; x++) for (int z = 0; z < 16; z++) h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
        var quarry = new ArrayList<BlockPos>();
        for (int x = 1; x <= 3; x++) for (int z = 2; z <= 6; z++) for (int y = 1; y <= 2; y++) {
            var cell = new BlockPos(x, y, z);
            quarry.add(cell);
            h.setBlock(cell, Blocks.STONE);
        }
        var chest = new BlockPos(5, 1, 11);
        var available = new BlockPos(10, 1, 13);
        h.setBlock(chest, Blocks.CHEST);
        if (stocked) {
            var state = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
            h.setBlock(chest, state.setValue(ChestBlock.TYPE, ChestType.LEFT));
            h.setBlock(chest.east(), state.setValue(ChestBlock.TYPE, ChestType.RIGHT));
            h.setBlock(available, state);
            ((Container) h.getBlockEntity(chest.east())).setItem(0, new ItemStack(Items.COBBLESTONE, 2));
            ((Container) h.getBlockEntity(available)).setItem(0, new ItemStack(Items.COBBLESTONE, 3));
        }
        int reserve = stocked ? 6 : 4;
        int fetched = stocked ? 3 : 0;
        int mined = 10 - fetched;
        var named = new ItemStack(Items.COBBLESTONE, 2);
        named.setHoverName(Component.literal("Keep this cobble"));
        ((Container) h.getBlockEntity(chest)).setItem(0, named.copy());
        var name = WayfolkTests.spawn(h, new BlockPos(6, 1, 7), WayfolkTests.normalPolicy("wait") + """
            survival.poll=function() end
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.build_structure)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending
                pending=nil
                on_agent_action(key,'build_structure',{items={{item='cobblestone',count=1}},
                  structure={shape='pyramid',width=3,height=2,depth=3}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var folk = Folks.get(name);
        var inventory = folk.getInventory();
        inventory.setItem(0, new ItemStack(Items.STONE_PICKAXE));
        inventory.setItem(1, named.copy());
        inventory.setItem(2, new ItemStack(Items.COBBLESTONE, 4));
        var owner = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "PyramidCheck"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), owner);
        var site = h.absoluteVec(new Vec3(5.5, 1, 7.5));
        owner.teleportTo(h.getLevel(), site.x, site.y, site.z, 0, 0);
        String message = "Build a three by three, two-high cobblestone pyramid here.";
        boolean[] sent = {false};
        h.runAfterDelay(3, () -> {
            var chests = register ? WayfolkTests.chestRegistration(h, "stone", chest) : "";
            if (stocked && register) chests += WayfolkTests.chestRegistration(h, "stone", chest.east()) +
                WayfolkTests.chestRegistration(h, "stone", available);
            WayfolkTests.lua(name, chests + """
                local deadline=wallClock()+2400
                memory.set('fixture_other_deadline',deadline)
                memory.set('requests', {{id=1,kind='craft',status='blocked',blockedAt=tick,
                  retryClock=deadline,retryAt=tick+48000,retryClockTick=tick+48000,
                  outputs={{item='furnace',count=1,ingredientReserve={cobblestone=%d}}}}})
                memory.set('request_sequence',1)
                """.formatted(reserve));
            var source = h.absolutePos(new BlockPos(3, 1, 6));
            WayfolkTests.lua(name, """
                jobs.register('fixture_quarry_observation',function()
                  local home={x=me.x,y=me.y,z=me.z}
                  local reached=goTo(%s,%s,.2,200,nil,%s)
                  local v=reached and inspectBlock(%d,%d,%d)
                  local observed=v and v.visible and goalSkills.resourceMatches('cobblestone',v,true)
                  local returned=goTo(home.x,home.z,.2,200,nil,home.y)
                  memory.set('fixture_quarry_observed',observed and returned and true or false)
                  return true
                end)
                jobs.start('fixture_quarry_observation',{})
                """.formatted(source.getX()+1.5, source.getZ()+.5, source.getY(),
                    source.getX(), source.getY(), source.getZ()));
        });
        int[] generation = {-1};
        int[] quarryGeneration = {-1};
        h.onEachTick(() -> {
            if (!sent[0]) {
                var proof = WayfolkTests.lua(name, "local v=memory.get('fixture_quarry_observed');return v==nil and 'pending' or tostring(v)");
                if (proof.equals("pending") || proof.equals("error: no snapshot yet")) return;
                h.assertTrue(proof.equals("true"), "the stone face must be observed and reachable: " + proof);
                server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(), "tell " + name + " " + message);
                sent[0] = true;
                return;
            }
            var phase = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[2];return r and r.status");
            if (phase.equals("blocked")) h.fail("private pyramid blocked: " +
                WayfolkTests.lua(name, "return memory.get('requests')[2].error") + "; fresh cuts=" +
                quarry.stream().filter(p -> h.getBlockState(p).isAir()).count());
            if (stocked && quarryGeneration[0] < 0 && "true".equals(WayfolkTests.lua(name, """
                local r=(memory.get('requests') or {})[2]
                local m=r and r.materials and r.materials.cobblestone
                local a=m and m.structureAcquisition
                return a and (m.mined or 0)>0 and not a.returned and not a.step.cut
                """))) {
                quarryGeneration[0] = ReloadCoordinator.generation();
                server.saveEverything(true, false, true);
                ReloadCoordinator.request("native");
                return;
            }
            if (quarryGeneration[0] >= 0 && !WayfolkTests.reloaded(h, folk, quarryGeneration[0])) return;
            if (!phase.equals("done")) return;
            if (generation[0] < 0) {
                server.saveEverything(true, false, true);
                generation[0] = ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
                return;
            }
            if (!WayfolkTests.reloaded(h, folk, generation[0])) return;
            for (int x = 8; x <= 10; x++) for (int z = 6; z <= 8; z++) {
                h.assertBlockPresent(Blocks.COBBLESTONE, new BlockPos(x, 1, z));
            }
            h.assertBlockPresent(Blocks.COBBLESTONE, new BlockPos(9, 2, 7));
            h.assertTrue(quarry.stream().filter(p -> h.getBlockState(p).isAir()).count() == mined &&
                inventory.getItem(0).getDamageValue() == mined, "exact fresh stone breaks and matching tool wear required");
            if (stocked) {
                h.assertTrue(quarryGeneration[0] >= 0 && WayfolkTests.stored(h, chest.east(), Items.COBBLESTONE) == 2 &&
                    WayfolkTests.stored(h, available, Items.COBBLESTONE) == 0,
                    "only the three unreserved blocks may leave the observed chests");
            }
            h.assertTrue(ItemStack.matches(inventory.getItem(1), named) &&
                ItemStack.matches(((Container) h.getBlockEntity(chest)).getItem(0), named) &&
                WayfolkTests.count(name, Items.COBBLESTONE) == 6, "held ordinary reserve or named stock changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                local rows=memory.get('requests')
                local o,r=rows[1],rows[2]
                local m=r.materials.cobblestone
                return #rows==2 and o.id==1 and o.status=='blocked' and o.outputs[1].ingredientReserve.cobblestone==%d
                  and o.retryClock==memory.get('fixture_other_deadline')
                  and r.id==2 and r.material=='cobblestone' and r.structure.shape=='pyramid'
                  and r.structure.width==3 and r.structure.height==2 and r.structure.depth==3
                  and r.structurePlan.placed==10 and m.needed==10 and m.used==10 and m.fetched==%d and m.mined==%d
                  and r.actor=='%s' and r.recipient=='%s' and r.source.text=='%s' and memory.get('__transfer')==nil
                """.formatted(reserve, fetched, mined, owner.getUUID(), owner.getUUID(), message))), "original private request or custody receipt changed");
            var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var saved = signals.getAsJsonArray("requests").get(1).getAsJsonObject();
            var observed = saved.getAsJsonObject("materials").getAsJsonObject("cobblestone");
            h.assertTrue(saved.get("recipient").getAsString().equals(owner.getStringUUID())
                && saved.getAsJsonObject("structurePlan").get("placed").getAsInt() == 10
                && observed.get("fetched").getAsInt() == fetched && observed.get("mined").getAsInt() == mined
                && observed.getAsJsonObject("structureAcquisition").get("returned").getAsBoolean(),
                "typed observation lost the actual structure receipt");
            org.slf4j.LoggerFactory.getLogger("WayfolkStructureSupply").info(
                "PASS private pyramid mined {}, fetched {}, placed ten; prior and named stock preserved after reload", mined, fetched);
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h, name);
            h.succeed();
        });
    }
}
