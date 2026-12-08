package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.BlockStateProperties;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_storage_label_queue")
@PrefixGameTestTemplate(false)
public class StorageLabelQueueTests {
    @GameTest(template = "empty16", timeoutTicks = 3600, batch = "blocked_label_recovery")
    public static void freesAnotherFaceAfterReload(GameTestHelper h) {
        checkRetry(h, false);
    }

    @GameTest(template = "empty16", timeoutTicks = 3600, batch = "replaced_label_target")
    public static void refusesAReplacementChestAfterReload(GameTestHelper h) {
        checkRetry(h, true);
    }

    private static void checkRetry(GameTestHelper h, boolean replace) {
        WayfolkTests.floor(h);
        var target = new BlockPos(8, 1, 8);
        var alternate = target.east();
        h.setBlock(target, Blocks.CHEST);
        h.setBlock(target.north(), Blocks.OAK_WALL_SIGN.defaultBlockState()
            .setValue(BlockStateProperties.HORIZONTAL_FACING, Direction.NORTH));
        var playerNote = (SignBlockEntity) h.getBlockEntity(target.north());
        playerNote.setText(playerNote.getFrontText().setMessage(0, Component.literal("Family papers")), true);
        h.setBlock(alternate, Blocks.COBBLESTONE);
        h.setBlock(target.south(), Blocks.BOOKSHELF);
        h.setBlock(target.west(), Blocks.BOOKSHELF);
        var absolute = h.absolutePos(target);
        var name = WayfolkTests.spawn(h, new BlockPos(11, 1, 8), WayfolkTests.normalPolicy("wait") + """
            local target={x=%d,y=%d,z=%d,category='food'}
            local house={wood='oak'}
            jobs.register('label_retry_fixture',function()
              local key=nativeChestLabelKey(target)
              if not memory.get('label_waiting') then
                local ok,why=labelStorage(house,target)
                assert(not ok and why=='no accessible chest side for a label',why)
                local held=assert(storage.labelQueue()[key])
                assert(held.storageId and held.category=='food' and not memory.get('storage_labeled'))
                memory.set('label_original_id',held.storageId)
                memory.set('label_waiting',true)
                return true
              end
              local held=assert(storage.labelQueue()[key])
              assert(held.storageId==memory.get('label_original_id'),'the queued identity changed on reload')
              local ok,why=labelStorage(house)
              if %s then
                assert(not ok and why=='the chest awaiting its label was replaced',why)
                assert(storage.labelQueue()[key].storageId==held.storageId)
              else
                assert(ok,why)
                assert(next(storage.labelQueue())==nil and memory.get('storage_labeled'))
              end
              memory.set('label_completed',true)
              return true
            end)
            function update()
              if not memory.get('label_completed') and not memory.get('label_failure') and not tasks.current()
                  and (not memory.get('label_waiting') or memory.get('label_resume')) then
                jobs.start('label_retry_fixture')
              end
              tasks.step()
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('label_failure',tostring(result)) end
            end
            """.formatted(absolute.getX(), absolute.getY(), absolute.getZ(), replace));
        var bot = Folks.get(name);
        var namedSign = new ItemStack(Items.OAK_SIGN);
        namedSign.setHoverName(Component.literal("Personal sign"));
        bot.getInventory().setItem(0, namedSign.copy());
        bot.getInventory().setItem(1, new ItemStack(Items.OAK_SIGN));
        var replacementStock = new ItemStack(Items.PAPER, 7);
        replacementStock.setHoverName(Component.literal("Keep this in the new chest"));
        int[] generation = {-1};
        boolean[] resumed = {false};
        h.onEachTick(() -> {
            String fail = WayfolkTests.lua(name, "memory.get('label_failure')");
            if (!fail.equals("nil") && !fail.startsWith("error:")) h.fail(fail);
            if (generation[0] < 0 && WayfolkTests.lua(name, "memory.get('label_waiting')").equals("true")) {
                h.assertTrue(playerNote.getFrontText().getMessage(0, false).getString().equals("Family papers")
                    && WayfolkTests.count(name, Items.OAK_SIGN) == 2, "blocked label spent or edited a sign");
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "reload did not start");
            } else if (generation[0] >= 0 && !resumed[0] && WayfolkTests.reloaded(h, bot, generation[0])) {
                h.setBlock(alternate, Blocks.AIR);
                if (replace) {
                    h.setBlock(target, Blocks.AIR);
                    h.setBlock(target, Blocks.CHEST);
                    ((Container) h.getBlockEntity(target)).setItem(0, replacementStock.copy());
                }
                resumed[0] = true;
                WayfolkTests.lua(name, "memory.set('label_resume',true)");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(resumed[0] && WayfolkTests.lua(name,
                "memory.get('label_completed') and not tasks.current()").equals("true"), "label retry unfinished");
            h.assertTrue(ItemStack.matches(bot.getInventory().getItem(0), namedSign),
                "the named carried sign changed");
            if (replace) {
                h.assertBlockPresent(Blocks.AIR, alternate);
                h.assertTrue(ItemStack.matches(((Container) h.getBlockEntity(target)).getItem(0), replacementStock)
                    && WayfolkTests.count(name, Items.OAK_SIGN) == 2, "the replacement chest or carried sign changed");
            } else {
                h.assertTrue(h.getBlockEntity(alternate) instanceof SignBlockEntity sign
                    && sign.getFrontText().getMessage(0, false).getString().equals("Food &")
                    && sign.getFrontText().getMessage(1, false).getString().equals("Seeds"),
                    "the alternate face did not receive the Food & Seeds label");
                h.assertTrue(playerNote.getFrontText().getMessage(0, false).getString().equals("Family papers")
                    && WayfolkTests.count(name, Items.OAK_SIGN) == 1, "the player sign or sign debit changed");
            }
            System.out.println(replace ? "PASS queued label rejected replacement at the same cell across reload"
                : "PASS blocked label used the freed alternate face across reload and preserved the player sign");
            WayfolkTests.despawn(h, name);
        });
    }
}
