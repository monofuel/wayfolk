package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import java.util.List;
import java.util.Locale;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_stock_model")
@PrefixGameTestTemplate(false)
public final class CompanionStockModelTests {
    private static final String BOT = "StockProbe";
    private static final List<String> QUESTIONS = List.of(
        "how much wheat do we have",
        "how many pickaxes do we have"
    );

    @GameTest(template = "empty16", timeoutTicks = 4400)
    public static void countsLoadedWheatAndPickaxeTypes(GameTestHelper h) {
        String route = System.getenv("WAYFOLK_LLM_MODEL");
        h.assertTrue("local".equals(route) || "local-max".equals(route), "select a real Switchyard route");
        System.out.println("Model fixture: companion/stock");
        var level = h.getLevel();
        var server = level.getServer();
        WayfolkTests.floor(h);
        var near = h.absolutePos(new BlockPos(5, 1, 5));
        var far = near.offset((server.getPlayerList().getViewDistance() + 12) * 16, 0, 0);
        var chunk = new net.minecraft.world.level.ChunkPos(far);
        level.setChunkForced(chunk.x, chunk.z, true);
        level.getChunk(chunk.x, chunk.z);
        level.setBlockAndUpdate(near, Blocks.CHEST.defaultBlockState());
        var left = far.east();
        var right = far;
        var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        level.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT), 2);
        level.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT), 2);
        // A lid obstruction does not change the real inventory.
        level.setBlockAndUpdate(far.above(), Blocks.STONE.defaultBlockState());
        var nearInventory = (ChestBlockEntity) level.getBlockEntity(near);
        var leftInventory = (ChestBlockEntity) level.getBlockEntity(left);
        var rightInventory = (ChestBlockEntity) level.getBlockEntity(right);
        var inventories = List.of(nearInventory, leftInventory, rightInventory);
        for (int i = 0; i < 3; i++) {
            nearInventory.setItem(i, new ItemStack(Items.WHEAT, 64));
            leftInventory.setItem(i, new ItemStack(Items.WHEAT, 64));
            nearInventory.setItem(i + 4, new ItemStack(Items.STONE_PICKAXE));
        }
        nearInventory.setItem(3, new ItemStack(Items.WHEAT, 11));
        for (int i = 0; i < 2; i++) rightInventory.setItem(i, new ItemStack(Items.WHEAT, 64));
        for (int i = 0; i < 4; i++) rightInventory.setItem(i + 4, new ItemStack(Items.IRON_PICKAXE));
        var before = inventories.stream().map(ChestBlockEntity::saveWithFullMetadata).toList();
        h.assertTrue(Folks.spawn(server, BOT), "could not spawn the stock-query companion");
        var spot = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(7, 1, 7)));
        Folks.get(BOT).teleportTo(level, spot.x, spot.y, spot.z, 0, 0);
        var inbox = new RemoteInboxTests.Witness();
        var player = RemoteInboxTests.human(server, "StockPlayer", inbox);
        int[] stage = {0};
        long[] sentAt = {-1};
        h.onEachTick(() -> {
            try {
                Thread.sleep(25);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new IllegalStateException("stock test interrupted", e);
            }
            if (sentAt[0] < 0) {
                if (h.getTick() < 10) return;
                h.assertTrue(level.getChunkSource().getChunkNow(chunk.x, chunk.z) != null, "far chest is not loaded");
                inbox.lines.clear();
                h.assertTrue(server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),
                    "tell " + BOT + " " + QUESTIONS.get(stage[0])) == 1, "ordinary chat did not accept the stock question");
                sentAt[0] = h.getTick();
                return;
            }
            h.assertTrue(h.getTick() - sentAt[0] < 2100, "stock reply timed out at stage " + stage[0]);
            var reply = inbox.lines.stream().filter(line -> line.startsWith(BOT + " whispers to you:"))
                .findFirst().map(line -> line.toLowerCase(Locale.ROOT));
            if (reply.isEmpty()) return;
            String answer = reply.get();
            h.assertTrue(!answer.matches(".*(permission|shared (chest|storage)|register|track|unseen|can't see|couldn't see|unobserved).*"),
                "stock reply invented an access or observation restriction");
            if (stage[0] == 0) {
                h.assertTrue(answer.matches(".*\\b523\\s+wheat\\b.*"), "stock reply did not say 523 wheat");
            } else {
                h.assertTrue(answer.matches(".*\\b(7|seven)\\s+pickaxes\\b.*")
                    && answer.matches(".*\\b(3|three)\\s+stone\\b.*") && answer.matches(".*\\b(4|four)\\s+iron\\b.*"),
                    "stock reply did not give seven pickaxes with three stone and four iron");
            }
            h.assertTrue(before.equals(inventories.stream().map(ChestBlockEntity::saveWithFullMetadata).toList()),
                "the stock answer changed chest data or inventory slots");
            if (++stage[0] == QUESTIONS.size()) {
                System.out.println("Loaded chest model replies verified: 523 wheat, 7 pickaxes (3 stone, 4 iron)");
                level.setChunkForced(chunk.x, chunk.z, false);
                h.succeed();
            } else {
                sentAt[0] = -1;
            }
        });
    }
}
