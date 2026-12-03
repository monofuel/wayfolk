package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_companion_model")
@PrefixGameTestTemplate(false)
public final class CompanionModelTests {
    @GameTest(template="empty16", timeoutTicks=10000)
    public static void ownerWhisperCraftsABenchFromNaturalTimber(GameTestHelper helper) {
        var server = helper.getLevel().getServer();
        System.out.println("Model fixture: companion/bench");
        helper.assertTrue("local".equals(System.getenv("WAYFOLK_LLM_MODEL"))
            && "local".equals(System.getenv("WAYFOLK_DECIDE_MODEL")), "this test requires the real local route");
        helper.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false, server);
        helper.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0, server);
        WayfolkTests.floor(helper);
        var inbox = new BlockPos(3, 1, 8);
        helper.setBlock(inbox, Blocks.CHEST);
        NewOwnerWoodTests.label(helper, inbox, "Drop Off");
        var trunk = new BlockPos(11, 1, 7);
        helper.setBlock(trunk.below(), Blocks.GRASS_BLOCK);
        for (int y=0; y<4; y++) helper.setBlock(trunk.above(y), Blocks.OAK_LOG);
        helper.setBlock(trunk.above(4), Blocks.OAK_LEAVES);
        helper.setBlock(trunk.above(3).east(), Blocks.OAK_LEAVES);
        helper.setBlock(trunk.above(3).west(), Blocks.OAK_LEAVES);
        helper.setBlock(trunk.above(3).north(), Blocks.OAK_LEAVES);
        helper.setBlock(trunk.above(3).south(), Blocks.OAK_LEAVES);
        String name = "LocalCompanion";
        helper.assertTrue(Folks.spawn(server, name), "could not spawn the ordinary companion");
        var folk = Folks.get(name);
        var start = Vec3.atBottomCenterOf(helper.absolutePos(new BlockPos(5, 1, 7)));
        folk.teleportTo(helper.getLevel(), start.x, start.y, start.z, 90, 0);
        var inventory = folk.getInventory();
        inventory.setItem(2, new ItemStack(Items.OAK_SAPLING));
        var personal = new ItemStack(Items.OAK_LOG, 2);
        personal.setHoverName(Component.literal("Owner keeps these logs"));
        inventory.setItem(4, personal.copy());
        var ownerPackets = new RemoteInboxTests.Witness();
        var bystanderPackets = new RemoteInboxTests.Witness();
        var owner = RemoteInboxTests.human(server, "LocalBenchOwner", ownerPackets);
        var bystander = RemoteInboxTests.human(server, "BenchBystander", bystanderPackets);
        String goal = "Could you make me one crafting bench and put it in shared storage?";
        int[] stage = {0};
        helper.onEachTick(() -> {
            boolean finish = false;
            try {
                helper.assertTrue(helper.getTick() < 9500, "the original private bench request exceeded its tick deadline");
                Thread.sleep(20);
                if (stage[0] == 0 && helper.getTick() >= 4) {
                    WayfolkTests.lua(name, WayfolkTests.chestRegistration(helper, "inbox", inbox));
                    helper.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                        "wayfolk owner " + name + " " + owner.getGameProfile().getName()) == 1, "owner setup failed");
                    stage[0]++;
                } else if (stage[0] == 1 && "owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(name, owner.getUUID().toString()))) {
                    ownerPackets.lines.clear();
                    bystanderPackets.lines.clear();
                    helper.assertTrue(server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),
                        "tell " + name + " " + goal) == 1, "owner whisper did not reach the normal Minecraft route");
                    stage[0]++;
                } else if (stage[0] == 2) {
                    String state = WayfolkTests.lua(name, """
                        local rows=memory.get('requests') or {}
                        local r=rows[1]
                        if r and r.kind=='craft' and r.recipient=='%s' and r.source and r.source.text=="%s" then
                          return r.status=='blocked' and ('blocked: '..tostring(r.error)) or r.status
                        end
                        """.formatted(owner.getUUID(), goal));
                    helper.assertTrue(!state.startsWith("blocked:"), state);
                    if (state.equals("done")) {
                        helper.assertTrue(WayfolkTests.stored(helper, inbox, Items.CRAFTING_TABLE) == 1, "the original bench is absent");
                        helper.assertTrue(ItemStack.matches(inventory.getItem(4), personal)
                            && WayfolkTests.count(name, Items.OAK_LOG) == 5, "logs and named custody did not conserve");
                        helper.assertBlockPresent(Blocks.OAK_SAPLING, trunk);
                        for (int y=1; y<4; y++) helper.assertBlockPresent(Blocks.AIR, trunk.above(y));
                        helper.assertTrue(ownerPackets.contains(name) && !bystanderPackets.contains(name + " whispers"),
                            "the normal private reply did not stay with its owner");
                        finish = true;
                    }
                }
            } catch (Exception e) {
                finish = true;
                throw new IllegalStateException(e);
            } finally {
                if (finish) {
                    Folks.despawn(server, name);
                    server.getPlayerList().remove(owner);
                    server.getPlayerList().remove(bystander);
                }
            }
            if (finish) helper.succeed();
        });
    }
}
