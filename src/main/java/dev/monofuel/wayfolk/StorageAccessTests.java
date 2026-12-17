package dev.monofuel.wayfolk;

import com.google.gson.JsonParser;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class StorageAccessTests {
    @GameTest(template = "empty16", batch = "storage_pair")
    public static void protectBothHalves(GameTestHelper helper) {
        var level = helper.getLevel();
        var server = level.getServer();
        var p = helper.absolutePos(new BlockPos(6, 3, 6));
        var state = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        String name = "PairFolk";
        if (!Folks.spawn(server, name)) { helper.fail("spawn failed"); return; }
        try {
            var folk = Folks.get(name);
            folk.getInventory().add(new ItemStack(Items.COBBLESTONE, 1));
            folk.teleportTo(level,p.getX()+0.5,p.getY(),p.getZ()+2.5,0,0);
            for (var cell : new BlockPos[]{p,p.east()}) {
                level.setBlock(cell.above(), Blocks.AIR.defaultBlockState(), 2);
                level.setBlock(cell, state.setValue(ChestBlock.TYPE, cell.equals(p) ? ChestType.LEFT : ChestType.RIGHT), 2);
                ((ChestBlockEntity)level.getBlockEntity(cell)).setItem(0,new ItemStack(Items.COBBLESTONE, 8));
                level.setBlock(cell.north(), Blocks.OAK_WALL_SIGN.defaultBlockState()
                    .setValue(WallSignBlock.FACING,Direction.NORTH),2);
                var sign = (SignBlockEntity)level.getBlockEntity(cell.north());
                sign.setText(sign.getFrontText().setMessage(0,Component.literal("Ore & Stone")), true);
            }
            var shared = FolkPlayer.containerAt(level,p);
            if (shared == null || shared.getContainerSize()!=54) { helper.fail("shared pair inaccessible"); return; }
            var sign = (SignBlockEntity)level.getBlockEntity(p.east().north());
            for (String text : new String[]{"Private supplies", "Drop Off", "Wood"}) {
                sign.setText(sign.getFrontText().setMessage(0,Component.literal(text)),true);
                for (var cell : new BlockPos[]{p,p.east()}) {
                    if (FolkPlayer.containerAt(level,cell)!=null) { helper.fail("peer exposed"); return; }
                    for (String direction : new String[]{"withdraw","deposit"}) {
                        var request = String.format("{\"action\":\"transfer\",\"direction\":\"%s\",\"count\":1,\"item\":\"cobblestone\",\"x\":%d,\"y\":%d,\"z\":%d}",direction,cell.getX(),cell.getY(),cell.getZ());
                        var result = JsonParser.parseString(folk.worldRequest("interact",request)).getAsJsonObject();
                        if (result.get("ok").getAsBoolean()) { helper.fail("transfer accepted"); return; }
                    }
                }
                for (var view : new com.google.gson.JsonObject[]{LoadedChests.ingredients(folk),LoadedChests.destinations(folk)}) {
                    for (var row : view.getAsJsonArray("chests")) {
                        var c = row.getAsJsonObject();
                        var pos = new BlockPos(c.get("x").getAsInt(),c.get("y").getAsInt(),c.get("z").getAsInt());
                        if (pos.equals(p) || pos.equals(p.east())) { helper.fail("pair visible to planner"); return; }
                    }
                }
            }
            if (shared.countItem(Items.COBBLESTONE)!=16) { helper.fail("inventory changed"); return; }
            helper.succeed();
        } finally {
            Folks.despawn(server,name);
        }
    }
}
