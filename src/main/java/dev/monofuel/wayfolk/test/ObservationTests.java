package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.nim.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_villager_observation")
@PrefixGameTestTemplate(false)
public final class ObservationTests {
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
            WayfolkTests.lua(name, "memory.set('pending_chats',{}); memory.set('craft_skills',{})");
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
            h.assertTrue(self.getAsJsonArray("pending_interpretations").isEmpty()
                && self.getAsJsonArray("crafting_routines").isEmpty(), "empty Lua lists changed the observation");
            Folks.despawn(server, name);
        });
    }
}
