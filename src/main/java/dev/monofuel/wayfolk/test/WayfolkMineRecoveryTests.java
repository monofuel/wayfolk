package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FallingBlock;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class WayfolkMineRecoveryTests {
    private WayfolkMineRecoveryTests() {}

    @GameTest(template = "empty16", batch = "mine_recovery_dry", timeoutTicks = 1250)
    public static void mineDisplacementReturnsThroughDrySteps(GameTestHelper helper) {
        replay(helper, "DryReturnFolk", true);
    }

    @GameTest(template = "empty16", batch = "mine_recovery_blocked", timeoutTicks = 1250)
    public static void mineDisplacementWithNoSuppliesAlertsOnce(GameTestHelper helper) {
        replay(helper, "BlockedReturnFolk", false);
    }

    @GameTest(template = "empty16", batch = "branched_gallery_exit", timeoutTicks = 500)
    public static void branchedGalleryEscapesAndStaysOnSurface(GameTestHelper helper) {
        var level = helper.getLevel();
        var localStart = helper.absolutePos(new BlockPos(2, 2, 3));
        var start = new BlockPos(localStart.getX(), 57, localStart.getZ());
        for (int x = -1; x <= 9; x++) {
            for (int z = -2; z <= 3; z++) {
                for (int y = -4; y <= 10; y++) {
                    level.setBlockAndUpdate(start.offset(x, y, z), Blocks.STONE_BRICKS.defaultBlockState());
                }
            }
        }
        // A dead branch drops three blocks. The other corridor climbs seven observed stairs.
        for (int z = 1; z <= 3; z++) {
            for (int y = -3; y <= 2; y++) {
                level.setBlockAndUpdate(start.offset(0, y, z), Blocks.AIR.defaultBlockState());
            }
        }
        for (int x = 0; x <= 8; x++) {
            for (int y = Math.min(x, 7); y <= 10; y++) {
                level.setBlockAndUpdate(start.offset(x, y, 0), Blocks.AIR.defaultBlockState());
            }
        }
        var exit = start.offset(7, 7, 0);
        String name = "GalleryExitFolk";
        var folk = WayfolkMobTacticsTests.spawnAt(helper, name, start);
        if (folk == null) return;
        helper.runAfterDelay(10, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
            pilotGoal = nil
            memory.set('idle', {enabled=false,home={x=%d,y=%d,z=%d}})
            local prev = on_task_done
            on_task_done = function(kind,ok,message)
              if kind=='tkUndergroundEscape' then galleryVerdict = ok and 'escaped' or message end
              prev(kind,ok,message)
            end
            return bot.escape_underground()
            """.formatted(exit.getX(),exit.getY(),exit.getZ())));
        var stable = new int[1];
        helper.onEachTick(() -> {
            helper.assertTrue(folk.isAlive() && folk.getY() >= 56.9, "Fell down the gallery branch");
            if (folk.getY() < 63.95 || !folk.onGround()) {
                stable[0] = 0;
                return;
            }
            if (++stable[0] < 25) return;
            helper.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "return galleryVerdict or 'pending'").equals("escaped"), "Surface landing was not verified");
            Folks.despawn(level.getServer(),name);
            helper.succeed();
        });
    }

    private static void openColumn(ServerLevel level, BlockPos base, int x, int y, int z) {
        for (int dy = y; dy <= 3; dy++) {
            level.setBlock(base.offset(x, dy, z), Blocks.AIR.defaultBlockState(), 3);
        }
    }

    private static void replay(GameTestHelper helper, String name, boolean canEscape) {
        var level = helper.getLevel();
        var server = level.getServer();
        long previousTime = level.getDayTime();
        var base = helper.absolutePos(new BlockPos(1, 14, 1));
        // Seal a 1-block outer containment shell + glass skylight cap so Overworld lava/water aquifers
        // and gravel at deepslate Y=-46 cannot pour into the mine shaft.
        for (int x = -1; x <= 15; x++) {
            for (int z = 0; z <= 14; z++) {
                boolean rim = (x == -1 || x == 15 || z == 0 || z == 14);
                for (int y = -13; y <= 4; y++) {
                    BlockPos p = base.offset(x, y, z);
                    if (y == 4) {
                        level.setBlock(p, Blocks.GLASS.defaultBlockState(), 3);
                    } else if (rim || y == -13) {
                        var st = level.getBlockState(p);
                        if (y <= -1 || !st.getFluidState().isEmpty() || st.getBlock() instanceof FallingBlock) {
                            level.setBlock(p, Blocks.STONE_BRICKS.defaultBlockState(), 3);
                        }
                    } else {
                        level.setBlock(p, (y >= 0 ? Blocks.AIR : Blocks.STONE_BRICKS).defaultBlockState(), 3);
                    }
                }
            }
        }
        for (int x = 4; x <= 11; x++) openColumn(level, base, x, 3 - x, 4);
        var signPos = base.offset(3, 0, 3);
        level.setBlockAndUpdate(signPos, Blocks.OAK_SIGN.defaultBlockState());
        if (!(level.getBlockEntity(signPos) instanceof SignBlockEntity sign)) {
            helper.fail("Missing signed-mine fixture");
            return;
        }
        sign.setText(sign.getFrontText().setMessage(0, Component.literal("Mine Entrance")), true);
        var target = base.offset(12, -8, 4);
        level.setBlockAndUpdate(target, Blocks.STONE.defaultBlockState());

        var start = base.offset(1, 0, 4);
        FolkPlayer folk = WayfolkMobTacticsTests.spawnAt(helper, name, start);
        if (folk == null) return;
        level.setDayTime(1000);
        level.updateSkyBrightness();
        folk.getInventory().add(new ItemStack(Items.IRON_PICKAXE));
        folk.getInventory().add(new ItemStack(Items.TORCH, 16));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 8));
        folk.getInventory().add(new ItemStack(Items.WATER_BUCKET));
        folk.getInventory().add(new ItemStack(Items.BREAD, 8));
        String begin = """
            pilotGoal = nil
            memory.set('idle', {enabled=true, useLlm=false, home={x=%d,y=%d,z=%d}})
            memory.set('basePlan', {mineSign={%d,%d,%d}})
            local realDone = on_task_done
            on_task_done = function(kind, ok, message)
              if kind == 'tkMineResource' and not ok then replayFailed = true end
              if kind == 'tkUndergroundEscape' then replayEscapes = (replayEscapes or 0) + 1 end
              if kind == 'tkGoto' and replayFollowup then replayResumed = ok end
              realDone(kind, ok, message)
            end
            return bot.mine_resource('cobblestone', 8, true)
            """.formatted(start.getX(), start.getY(), start.getZ(), signPos.getX(), signPos.getY(), signPos.getZ());
        helper.runAfterDelay(8, () -> dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, begin));

        final boolean[] displaced = {false};
        final boolean[] resumed = {false};
        final String[] verdict = {""};
        helper.onEachTick(() -> {
            if (!verdict[0].isEmpty()) return;
            int x = folk.blockPosition().getX() - base.getX();
            // Trigger as soon as the bot steps off x=8 (y=-5.0) into x=9 so forward walking momentum
            // cannot carry it into x=10 before landing at y=-6.0.
            if (!displaced[0] && x == 9 && folk.getY() <= base.getY() - 5.05) {
                displaced[0] = true;
                // Break the route after the bot has committed to ordinary signed descent.
                openColumn(level, base, 9, -11, 4);
                for (int y = -11; y <= -5; y++) {
                    level.setBlockAndUpdate(base.offset(8, y, 4), Blocks.BEDROCK.defaultBlockState());
                    level.setBlockAndUpdate(base.offset(10, y, 4), Blocks.BEDROCK.defaultBlockState());
                }
                if (canEscape) {
                    // The fire reflex can leave the actor on any of these three original treads.
                    for (int sx = 9; sx <= 11; sx++) {
                        for (int z = 5; z <= 13; z++) openColumn(level, base, sx, z + sx - 24, z);
                    }
                    // Model the fire interruption without introducing spreading fluid into the test batch.
                    folk.setSecondsOnFire(2);
                } else {
                    folk.getInventory().items.forEach(stack -> {
                        if (stack.is(Items.COBBLESTONE)) stack.setCount(0);
                    });
                }
            }
            if (!displaced[0] || helper.getTick() % 10 != 0) return;
            String state = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, """
                local alert = memory.get('assistance_alert')
                local st = memory.get('stranding')
                if not replayFailed or (replayEscapes or 0) < 1 then return bot.task().status end
                if alert and alert.active and st and st.halted then return 'help:' .. replayEscapes end
                if replayResumed then return 'resumed' end
                if not bot.task().active and not st then return 'safe' end
                return bot.task().status
                """);
            if (canEscape && state.equals("safe") && folk.getY() >= base.getY() - 3 && folk.onGround()
                    && !resumed[0]) {
                resumed[0] = true;
                var destination = base.offset(11, 0, 13);
                dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                    ("replayFollowup = true; return bot.goto_pos(%s, %d, %s, 0.45)")
                        .formatted(destination.getX() + 0.5, destination.getY(), destination.getZ() + 0.5));
            }
            if (canEscape && state.equals("resumed") || !canEscape && state.equals("help:2")) {
                verdict[0] = state;
            }
        });
        helper.runAfterDelay(1150, () -> {
            boolean protectedBlocks = level.getBlockState(signPos).is(Blocks.OAK_SIGN)
                && level.getBlockState(base.offset(8, -6, 4)).is(Blocks.BEDROCK)
                && level.getBlockState(base.offset(10, -7, 4)).is(Blocks.BEDROCK)
                && level.getBlockState(target).is(Blocks.STONE);
            String state = dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,
                "return {task=bot.task(),stranding=memory.get('stranding'),failed=replayFailed,escapes=replayEscapes}");
            boolean alive = folk.isAlive();
            var position = folk.blockPosition();
            Folks.despawn(server, name);
            level.setDayTime(previousTime);
            level.updateSkyBrightness();
            if (displaced[0] && alive && protectedBlocks && !verdict[0].isEmpty()) helper.succeed();
            else helper.fail("Mine replay displaced=" + displaced[0] + " alive=" + alive
                + " protected=" + protectedBlocks + " position=" + position + " state=" + state);
        });
    }
}
