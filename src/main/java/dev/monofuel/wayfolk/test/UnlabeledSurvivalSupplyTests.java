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
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_loaded_survival_supply")
@PrefixGameTestTemplate(false)
public final class UnlabeledSurvivalSupplyTests {
    @GameTest(template = "empty64x16", timeoutTicks = 6000)
    public static void equipsAndKeepsEightMealsFromUnlabeledStock(GameTestHelper h) {
        WayfolkTests.floor(h);
        for (int x = 16; x <= 34; x++) for (int z = 3; z <= 9; z++) {
            h.setBlock(x, 0, z, Blocks.STONE);
            h.setBlock(x, 9, z, Blocks.BEDROCK);
            for (int y = 1; y <= 8; y++) h.setBlock(x, y, z, Blocks.AIR);
        }
        var gear = new BlockPos(32, 1, 6);
        h.setBlock(gear, Blocks.CHEST);
        var supply = (Container) h.getBlockEntity(gear);
        var armor = new net.minecraft.world.item.Item[]{
            Items.IRON_BOOTS, Items.IRON_LEGGINGS, Items.IRON_CHESTPLATE, Items.IRON_HELMET
        };
        var slots = new EquipmentSlot[]{EquipmentSlot.FEET, EquipmentSlot.LEGS, EquipmentSlot.CHEST, EquipmentSlot.HEAD};
        var namedBoots = new ItemStack(Items.IRON_BOOTS);
        namedBoots.setHoverName(Component.literal("Keep these ordinary-looking boots"));
        supply.setItem(0, namedBoots.copy());
        for (int i = 0; i < armor.length; i++) supply.setItem(i + 1, new ItemStack(armor[i]));
        supply.setItem(5, new ItemStack(Items.IRON_SWORD));
        var namedBread = new ItemStack(Items.BREAD, 4);
        namedBread.setHoverName(Component.literal("Keep this lunch"));
        supply.setItem(6, namedBread.copy());
        supply.setItem(7, new ItemStack(Items.BREAD, 10));
        String policy = WayfolkTests.normalPolicy("wait") + """
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.prepare_survival)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'prepare_survival',{})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(3, 1, 6), policy);
        var folk = Folks.get(name);
        var server = h.getLevel().getServer();
        var player = new ServerPlayer(server, h.getLevel(), new GameProfile(UUID.randomUUID(), "SurvivalSupply"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(), player);
        var position = h.absoluteVec(new Vec3(4.5, 1, 3.5));
        player.teleportTo(h.getLevel(), position.x, position.y, position.z, 0, 0);
        int initialGeneration = ReloadCoordinator.generation();
        boolean[] reloaded = {false};
        h.runAfterDelay(3, () -> server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),
            "tell " + name + " Please put on iron armor and get a sword and food for survival using our existing supplies."));
        h.onEachTick(() -> {
            if (!reloaded[0] && !folk.getItemBySlot(EquipmentSlot.FEET).isEmpty()) {
                server.saveEverything(true, false, true);
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
                reloaded[0] = true;
            }
        });
        h.succeedWhen(() -> {
            String state = WayfolkTests.lua(name, "local r=(memory.get('requests') or {})[1];return r and r.status");
            if (state.equals("blocked")) {
                String error = WayfolkTests.lua(name, "return memory.get('requests')[1].error");
                throw new IllegalStateException("accepted survival request blocked: " + error);
            }
            h.assertTrue(state.equals("done"), "accepted survival request is still working");
            h.assertTrue(reloaded[0] && WayfolkTests.reloaded(h, folk, initialGeneration), "armoring reload did not finish");
            for (int i = 0; i < armor.length; i++) {
                h.assertTrue(folk.getItemBySlot(slots[i]).is(armor[i]) && !folk.getItemBySlot(slots[i]).hasCustomHoverName(),
                    "physical ordinary armor missing at " + slots[i]);
                h.assertTrue(supply.getItem(i + 1).isEmpty(), "ordinary armor was not withdrawn");
            }
            h.assertTrue(supply.getItem(5).isEmpty() && WayfolkTests.count(name, Items.IRON_SWORD) == 1,
                "expected exactly one real carried sword");
            h.assertTrue(WayfolkTests.count(name, Items.BREAD) == 8 && supply.getItem(7).getCount() == 2,
                "expected exactly eight plain meals to leave the chest");
            h.assertTrue(ItemStack.matches(supply.getItem(0), namedBoots)
                && ItemStack.matches(supply.getItem(6), namedBread), "named gear or food changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name, "local r=memory.get('requests'); return #r==1 and r[1].actor=='"
                + player.getUUID() + "' and r[1].recipient=='" + player.getUUID()
                + "' and memory.get('survival_food').bread==8 and memory.get('__transfer')==nil")),
                "original recipient, meal reserve, or exact transfer receipt changed");
            server.getPlayerList().remove(player);
            WayfolkTests.despawn(h, name);
        });
    }
}
