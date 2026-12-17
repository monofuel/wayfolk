package dev.monofuel.wayfolk;

import com.google.gson.JsonParser;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.LightLayer;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Test the same survival interaction and mine scheduler used on the server. */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class TorchPlacementTests {
    private TorchPlacementTests() {}

    private static boolean place(FolkPlayer folk, BlockPos p) {
        String body = "{\"action\":\"placeBlock\",\"item\":\"torch\",\"x\":" + p.getX()
            + ",\"y\":" + p.getY() + ",\"z\":" + p.getZ() + "}";
        return JsonParser.parseString(folk.worldRequest("interact", body)).getAsJsonObject().get("ok").getAsBoolean();
    }

    @GameTest(template = "empty16", batch = "mine_torch_faces", timeoutTicks = 320)
    public static void lightStairAndProceed(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var p = helper.absolutePos(new BlockPos(7, 3, 7));
        var stair = Blocks.COBBLESTONE_STAIRS.defaultBlockState();
        var ore = p.east(2);
        for (int dx = -4; dx <= 4; dx++) {
            for (int dz = -4; dz <= 4; dz++) {
                level.setBlock(p.offset(dx,-1,dz), Blocks.STONE.defaultBlockState(), 3);
                for (int dy = 0; dy <= 3; dy++) level.setBlock(p.offset(dx,dy,dz), Blocks.AIR.defaultBlockState(), 3);
            }
        }
        level.setBlock(p.below(), stair, 3);
        level.setBlock(p.west(), Blocks.STONE.defaultBlockState(), 3);
        level.setBlock(ore, Blocks.COAL_ORE.defaultBlockState(), 3);
        String name = "StairLightFolk";
        Folks.despawn(server, name);
        if (!Folks.spawn(server,name)) { helper.fail("could not spawn the miner"); return; }
        var folk = Folks.get(name);
        folk.getInventory().clearContent();
        folk.getInventory().add(new ItemStack(Items.TORCH,3));
        folk.getInventory().add(new ItemStack(Items.IRON_PICKAXE));
        folk.teleportTo(level,p.getX()+0.5,p.getY(),p.getZ()+0.5,0f,0f);
        helper.runAfterDelay(6, () -> {
            if (folk.isCreative() || level.getBrightness(LightLayer.BLOCK,p)>2
                    || Blocks.TORCH.defaultBlockState().canSurvive(level,p)) {
                Folks.despawn(server,name);
                helper.fail("expected a dark survival miner with side support only");
                return;
            }
            dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,"return bot.mine_resource('coal',1)");
        });
        helper.runAfterDelay(230, () -> {
            try {
                int torches = 0;
                for (var q : BlockPos.betweenClosed(p.offset(-4,-1,-4),p.offset(4,3,4))) {
                    var b = level.getBlockState(q);
                    if (b.is(Blocks.WALL_TORCH) || b.is(Blocks.TORCH)) torches++;
                }
                int left = folk.getInventory().countItem(Items.TORCH);
                int light = level.getBrightness(LightLayer.BLOCK,p);
                if (torches != 1 || left != 2 || !level.getBlockState(p).is(Blocks.WALL_TORCH)
                        || !level.getBlockState(ore).isAir() || light != 14 || level.getBlockState(p.below()) != stair) {
                    helper.fail("side placement count=" + torches + " left=" + left + " block=" + level.getBlockState(p)
                        + " light=" + light + " ore=" + level.getBlockState(ore) + " stair=" + level.getBlockState(p.below()));
                    return;
                }
                folk.teleportTo(level,p.getX()+0.5,p.getY(),p.getZ()+0.5,0f,0f);
                if (!place(folk,p) || folk.getInventory().countItem(Items.TORCH)!=2
                        || place(folk,p.west()) || !level.getBlockState(p.west()).is(Blocks.STONE)
                        || !place(folk,p.south(2)) || !level.getBlockState(p.south(2)).is(Blocks.TORCH)
                        || folk.getInventory().countItem(Items.TORCH)!=1) {
                    helper.fail("idempotent wall, rejected stone or standing placement postcondition failed");
                    return;
                }
                helper.succeed();
            } finally {
                Folks.despawn(server,name);
            }
        });
    }
}
