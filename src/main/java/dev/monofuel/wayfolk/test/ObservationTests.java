package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.nim.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_villager_observation")
@PrefixGameTestTemplate(false)
public final class ObservationTests {
    @GameTest(template = "empty16", batch = "loaded_count_aliases", timeoutTicks = 160)
    public static void allStockToolsReadTheLoadedInventories(GameTestHelper h) {
        String name = WayfolkTests.spawn(h, new BlockPos(3, 1, 3), "function update() end");
        BlockPos left = new BlockPos(6, 1, 7);
        BlockPos right = left.east();
        var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        var first = (ChestBlockEntity) h.getBlockEntity(left);
        var second = (ChestBlockEntity) h.getBlockEntity(right);
        first.setItem(0, new ItemStack(Items.DIAMOND, 11));
        second.setItem(0, new ItemStack(Items.DIAMOND, 19));
        var firstBefore = first.saveWithFullMetadata();
        var secondBefore = second.saveWithFullMetadata();
        String[] names = {"inspect_chests", "inspect_storage", "inspect_shared_storage"};
        long[] tokens = new long[names.length];
        String[] receipts = {"", "", ""};
        h.runAfterDelay(10, () -> {
            for (int i = 0; i < names.length; i++) {
                String args = i == 0 ? "{\"item\":\"diamond\"}" : "{\"item\":\"diamond\",\"category\":\"food\"}";
                tokens[i] = Wayfolk.devInspect(name, names[i], args);
            }
        });
        h.succeedWhen(() -> {
            for (int i = 0; i < tokens.length; i++) {
                h.assertTrue(tokens[i] != 0, "stock probe has not started");
                if (receipts[i].isEmpty()) receipts[i] = Wayfolk.devInspectResult(tokens[i]);
                h.assertTrue(!receipts[i].isEmpty(), "waiting for stock probe " + names[i]);
                var view = JsonParser.parseString(receipts[i]).getAsJsonObject();
                h.assertTrue(view.get("ok").getAsBoolean() && view.get("complete").getAsBoolean()
                    && view.getAsJsonObject("counts").get("diamond").getAsInt() == 30,
                    names[i] + " did not count each physical inventory once: " + view);
            }
            h.assertTrue(firstBefore.equals(first.saveWithFullMetadata()) && secondBefore.equals(second.saveWithFullMetadata()),
                "stock reads changed an ordinary chest");
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }

    @GameTest(template = "empty16", batch = "observation_reads", timeoutTicks = 240)
    public static void readsActualRecipeAndVisibleVillager(GameTestHelper h) {
        String name = "ObservationProbe";
        var level = h.getLevel();
        var server = level.getServer();
        WayfolkTests.floor(h);
        var start = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3, 1, 3)));
        h.assertTrue(Folks.spawn(server, name), "could not spawn observation companion");
        var companion = Folks.get(name);
        companion.teleportTo(level, start.x, start.y, start.z, 0, 0);
        companion.getInventory().setItem(5, new ItemStack(Items.TORCH, 11));
        Wayfolk.setPolicy(name, "function update() end");
        var villager = h.spawn(EntityType.VILLAGER, new BlockPos(6, 1, 3));
        villager.setNoAi(true);
        long[] tokens = new long[3];
        String[] receipts = {"", "", ""};
        h.runAfterDelay(10, () -> {
            var target = h.absolutePos(new BlockPos(4, 1, 3));
            WayfolkTests.lua(name, """
                memory.set('pending_chats',{})
                memory.set('craft_skills',{})
                memory.set('requests',{
                  {id=1,kind='torches',count=5,delivered=2,status='blocked',destination={x=%d,y=%d,z=%d}},
                  {id=2,kind='sugar_cane',count=2,recipient='another-player',status='working',
                    canePlan={water={x=%d,y=%d,z=%d},cells={{x=%d,y=%d,z=%d}},state='planned'}}
                })
                """.formatted(target.getX(), target.getY(), target.getZ(),
                    target.getX(), target.getY() - 1, target.getZ(),
                    target.getX() + 1, target.getY(), target.getZ()));
            tokens[0] = Wayfolk.devInspect(name, "lookup_recipe", "{\"item\":\"clock\"}");
            tokens[1] = Wayfolk.devInspect(name, "inspect_villagers", "{}");
            tokens[2] = Wayfolk.devInspect(name, "inspect_self", "{}");
        });
        h.succeedWhen(() -> {
            for (int i = 0; i < tokens.length; i++) {
                h.assertTrue(tokens[i] != 0, "observations have not been sent");
                if (receipts[i].isEmpty()) receipts[i] = Wayfolk.devInspectResult(tokens[i]);
                h.assertTrue(!receipts[i].isEmpty(), "observation still pending: " + i);
            }
            var result = JsonParser.parseString(receipts[0]).getAsJsonObject();
            h.assertTrue(result.get("ok").getAsBoolean(), "Minecraft's recipe manager read failed");
            var clock = result.getAsJsonArray("recipes").get(0).getAsJsonObject();
            h.assertTrue(clock.get("id").getAsString().equals("minecraft:clock"), "wrong recipe");
            h.assertTrue(clock.getAsJsonArray("layout_rows").equals(JsonParser.parseString("""
                [[null,{"tag":"forge:ingots/gold"},null],
                 [{"tag":"forge:ingots/gold"},{"item":"minecraft:redstone"},{"tag":"forge:ingots/gold"}],
                 [null,{"tag":"forge:ingots/gold"},null]]
                """)), "clock layout lost or changed a cell: " + clock);
            var seen = JsonParser.parseString(receipts[1]).getAsJsonObject();
            h.assertTrue(seen.get("ok").getAsBoolean() && !seen.get("offers_known").getAsBoolean()
                && seen.get("offers").isJsonNull(), "inspection implied a shop was opened");
            boolean found = false;
            for (var row : seen.getAsJsonArray("villagers")) {
                if (row.getAsJsonObject().get("uuid").getAsString().equals(villager.getStringUUID())) found = true;
            }
            h.assertTrue(found, "actual visible villager missing from observation");
            var self = JsonParser.parseString(receipts[2]).getAsJsonObject();
            var position = self.getAsJsonObject("position");
            var inventory = self.getAsJsonArray("inventory");
            h.assertTrue(self.get("ok").getAsBoolean() && position.get("x").getAsDouble() == start.x
                && position.get("y").getAsDouble() == start.y && position.get("z").getAsDouble() == start.z,
                "self observation changed the actor's actual position");
            boolean carried = false;
            for (var entry : inventory) {
                if (entry.getAsJsonObject().equals(JsonParser.parseString("{\"slot\":5,\"item\":\"torch\",\"count\":11}"))) carried = true;
            }
            h.assertTrue(carried, "self observation did not report the actual carried slot");
            var target = h.absolutePos(new BlockPos(4, 1, 3));
            h.assertTrue(self.getAsJsonArray("requests").equals(JsonParser.parseString("""
                [{"id":1,"kind":"torches","count":5,"delivered":2,"status":"blocked",
                  "destination":{"x":%d,"y":%d,"z":%d}}]
                """.formatted(target.getX(), target.getY(), target.getZ()))),
                "the public observation did not preserve the partial delivery or exposed the private plan");
            var developer = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var savedRequests = developer.getAsJsonArray("requests");
            h.assertTrue(savedRequests.size() == 2 && savedRequests.get(0).equals(self.getAsJsonArray("requests").get(0))
                && savedRequests.get(1).getAsJsonObject().getAsJsonObject("canePlan").getAsJsonArray("cells").size() == 1,
                "the local developer signal lost a saved request or its actual recorded planting plan");
            h.assertTrue(self.getAsJsonArray("pending_interpretations").isEmpty()
                && self.getAsJsonArray("crafting_routines").isEmpty(), "empty Lua lists changed the observation");
            Folks.despawn(server, name);
        });
    }
}
