package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.WallSignBlock;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Bounded real sign observations and reload; no model calls or world orders. */
@GameTestHolder("wayfolk_storage_discovery")
@PrefixGameTestTemplate(false)
public class StorageDiscoveryTests {
    @GameTest(template="empty16", batch="storage_count_observation", timeoutTicks=160)
    public static void twoLabeledLidsCountOneLoadedDoubleChest(GameTestHelper h) {
        WayfolkTests.floor(h);
        BlockPos left = new BlockPos(4, 1, 5);
        BlockPos right = left.east();
        BlockPos single = new BlockPos(8, 1, 5);
        BlockPos privateChest = new BlockPos(11, 1, 5);
        var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
        h.setBlock(left, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
        h.setBlock(right, chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
        h.setBlock(single, chest);
        h.setBlock(privateChest, chest);
        var leftItems = (Container) h.getBlockEntity(left);
        var rightItems = (Container) h.getBlockEntity(right);
        var singleItems = (Container) h.getBlockEntity(single);
        var privateItems = (Container) h.getBlockEntity(privateChest);
        leftItems.setItem(0, new ItemStack(Items.WHEAT, 7));
        rightItems.setItem(0, new ItemStack(Items.WHEAT, 9));
        singleItems.setItem(0, new ItemStack(Items.WHEAT, 16));
        privateItems.setItem(0, new ItemStack(Items.WHEAT, 64));
        NewOwnerWoodTests.label(h, left, "Food East");
        NewOwnerWoodTests.label(h, right, "Food West");
        String policy = """
            jobs.register('check_stock',function()
              local stock=assert(storage.loadedIngredients())
              local total=stock.wheat.count
              local reserveMet=storage.foodReserveMet('wheat',stock)
              memory.set('fixture_stock',tostring(total)..','..tostring(reserveMet))
              return true
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """;
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 8), policy);
        long[] token = {0};
        boolean[] checkedRead = {false};
        h.runAfterDelay(3, () -> {
            BlockPos a = h.absolutePos(left);
            BlockPos b = h.absolutePos(right);
            String registration = WayfolkTests.chestRegistration(h, "food", left)
                + WayfolkTests.chestRegistration(h, "food", right)
                + WayfolkTests.chestRegistration(h, "food", single) + """
                memory.set('storage_signs',{['%d,%d,%d']={x=%d,y=%d,z=%d},['%d,%d,%d']={x=%d,y=%d,z=%d}})
                memory.set('stock_targets',{wheat=100})
                jobs.start('check_stock')
                """.formatted(a.getX(), a.getY(), a.getZ(), a.getX(), a.getY(), a.getZ()-1,
                    b.getX(), b.getY(), b.getZ(), b.getX(), b.getY(), b.getZ()-1);
            h.assertTrue("true".equals(WayfolkTests.lua(name, registration + "\nreturn true")),
                "the fixture could not register the three shared anchors");
            token[0] = Wayfolk.devInspect(name, "inspect_storage", "{\"category\":\"food\",\"item\":\"wheat\"}");
        });
        h.onEachTick(() -> {
            if (checkedRead[0]) {
                String stock = WayfolkTests.lua(name, "memory.get('fixture_stock')");
                if (stock.equals("nil")) return;
                h.assertTrue(stock.equals("96,false"), "ordinary planner wheat total,reserveMet was " + stock);
                for (var slots : new Container[]{leftItems, rightItems, singleItems, privateItems}) slots.clearContent();
                System.out.println("PASS ordinary stock reports 96 wheat with a 100-wheat reserve still unmet");
                Folks.despawn(h.getLevel().getServer(), name);
                h.succeed();
                return;
            }
            if (token[0] == 0) return;
            String raw = Wayfolk.devInspectResult(token[0]);
            if (raw.isEmpty()) return;
            var result = JsonParser.parseString(raw).getAsJsonObject();
            h.assertTrue(result.get("ok").getAsBoolean() && result.get("complete").getAsBoolean(),
                "storage inspection did not complete");
            int total = result.getAsJsonObject("counts").get("wheat").getAsInt();
            h.assertTrue(total == 96, "the loaded read did not count four ordinary inventories exactly: " + total);
            h.assertTrue(leftItems.getItem(0).getCount() == 7 && rightItems.getItem(0).getCount() == 9
                && singleItems.getItem(0).getCount() == 16 && privateItems.getItem(0).getCount() == 64,
                "the read changed contents or private stock");
            System.out.println("PASS 96 wheat from both halves and both singles, all slots unchanged");
            token[0] = 0;
            checkedRead[0] = true;
        });
    }

    @GameTest(template="empty16",batch="storage_label_observation",timeoutTicks=160)
    public static void readsCurrentAttachedLabelWithoutRegistration(GameTestHelper h) {
        BlockPos chest = new BlockPos(3, 1, 3);
        BlockPos other = new BlockPos(7, 1, 3);
        h.setBlock(chest, Blocks.CHEST);
        h.setBlock(other, Blocks.CHEST);
        ((Container) h.getBlockEntity(chest)).setItem(0, new ItemStack(Items.WHEAT, 11));
        NewOwnerWoodTests.label(h, chest, "Food &");
        SignBlockEntity label = (SignBlockEntity) h.getBlockEntity(chest.north());
        label.setText(label.getFrontText().setMessage(1, Component.literal("Seeds")), true);
        label.setText(label.getBackText().setMessage(0, Component.literal("Back note")), false);
        h.setBlock(other.east().south(), Blocks.STONE);
        h.setBlock(other.east(), Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(WallSignBlock.FACING, Direction.NORTH));
        SignBlockEntity unrelated = (SignBlockEntity) h.getBlockEntity(other.east());
        unrelated.setText(unrelated.getFrontText().setMessage(0, Component.literal("Notice board")), true);
        BlockPos a = h.absolutePos(chest), b = h.absolutePos(other);
        String name = WayfolkTests.spawn(h, new BlockPos(2, 1, 2), "function update() end");
        String request = """
            memory.set('fixture_labels',nil)
            local pending = query.chestDestinations()
            function on_query(id,reply)
              if id == pending then memory.set('fixture_labels', reply) end
            end
            """;
        String labels = """
            local food, neighbor
            local reply = memory.get('fixture_labels')
            if not reply or not reply.ok then return 'pending' end
            for _,chest in ipairs(reply.chests) do
              if chest.x == %d and chest.y == %d and chest.z == %d then
                food = chest.labels[1] or ''
              elseif chest.x == %d and chest.y == %d and chest.z == %d then
                neighbor = chest.labels[1] or ''
              end
            end
            return tostring(food)..'|'..tostring(neighbor)
            """.formatted(a.getX(), a.getY(), a.getZ(), b.getX(), b.getY(), b.getZ());
        int[] phase = {0};
        boolean[] sent = {false};
        h.runAfterDelay(3, () -> {
            WayfolkTests.lua(name, request);
            sent[0] = true;
        });
        h.onEachTick(() -> {
            if (!sent[0] || phase[0] == 3) return;
            String observed = WayfolkTests.lua(name, labels);
            if (observed.equals("pending")) return;
            String expected = switch (phase[0]) {
                case 0 -> "Food & Seeds";
                case 1 -> "Dry grain";
                default -> "";
            };
            h.assertTrue(observed.equals(expected + "|"),
                "attached front or unrelated sign was observed incorrectly: " + observed);
            h.assertTrue(((Container) h.getBlockEntity(chest)).getItem(0).getCount() == 11,
                "observing the label changed the actual chest inventory");
            if (phase[0] == 2) {
                h.assertTrue(label.getBackText().getMessage(0, false).getString().equals("Back note")
                    && unrelated.getFrontText().getMessage(0, false).getString().equals("Notice board"),
                    "reading storage labels changed a player sign");
                System.out.println("PASS complete multiline chest front labels, cross-chest attachment, back isolation and whole-label limit");
                ((Container) h.getBlockEntity(chest)).clearContent();
                phase[0] = 3;
                Folks.despawn(h.getLevel().getServer(),name);
                h.succeed();
            } else {
                var text = label.getFrontText();
                if (phase[0] == 0) {
                    text = text.setMessage(0, Component.literal(" Dry "))
                        .setMessage(1, Component.empty()).setMessage(2, Component.literal("grain"));
                } else {
                    for (int i = 0; i < 4; i++) text = text.setMessage(i, Component.literal("x".repeat(40)));
                }
                label.setText(text, true);
                label.setChanged();
                phase[0]++;
                WayfolkTests.lua(name, request);
            }
        });
    }

    @GameTest(template="empty16",timeoutTicks=1600)
    public static void readsAllLoadedChestsAndTheirCurrentFrontLabelsAcrossReload(GameTestHelper h) {
        for(int x=-10;x<=23;x++) for(int z=-4;z<=14;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        var physical = new java.util.ArrayList<Container>();
        for(int i=0;i<34;i++) {
            BlockPos chest=i<32?new BlockPos(i%8*2-8,1,i/8*2+3):new BlockPos(i==32?18:20,1,1);
            h.setBlock(chest,Blocks.CHEST);
            NewOwnerWoodTests.label(h,chest,i==33?"Tools":i==32?"Reserve Wood":"Wood");
            var inventory = (Container) h.getBlockEntity(chest);
            inventory.setItem(0, new ItemStack(Items.COBBLESTONE));
            physical.add(inventory);
            if(i<32) {
                var sign=(SignBlockEntity)h.getBlockEntity(chest.north());
                sign.setText(sign.getBackText().setMessage(0,Component.literal("Private")),false);
                sign.setChanged();
            }
        }
        var first = h.absolutePos(new BlockPos(-8, 1, 1));
        var last = h.absolutePos(new BlockPos(20, 1, 9));
        var wood = h.absolutePos(new BlockPos(18, 1, 1));
        var tools = h.absolutePos(new BlockPos(20, 1, 1));
        String policy = """
            jobs.register('observe_labels_fixture',function(work)
              local view,why=storage.loadedDestinations()
              if not view then memory.set('label_error',why or 'loaded chest observation failed');return false end
              local count=0
              for _,chest in ipairs(view) do
                if chest.y==%d and chest.x>=%d and chest.x<=%d and chest.z>=%d and chest.z<=%d then
                  count=count+1
                end
              end
              local wood=storage.destinations('wood','Reserve Wood',view)
              local oldTools=storage.destinations('tools','Tools',view)
              local newTools=storage.destinations('tools','Workshop Tools',view)
              local tools=work.phase==1 and oldTools or newTools
              local matched=#wood==1 and wood[1].x==%d and wood[1].z==%d
                and #tools==1 and tools[1].x==%d and tools[1].z==%d
                and (work.phase==1 or #oldTools==0)
              memory.set('label_read',{phase=work.phase,count=count,matched=matched})
              return true
            end)
            update=function()
              local phase=memory.get('label_phase') or 1
              if not tasks.current() and memory.get('label_started')~=phase then
                memory.set('label_started',phase);jobs.start('observe_labels_fixture',{phase=phase})
              end
              tasks.step()
            end
            """.formatted(first.getY(), first.getX(), last.getX(), first.getZ(), last.getZ(),
                wood.getX(), wood.getZ(), tools.getX(), tools.getZ());
        String name=WayfolkTests.spawn(h,new BlockPos(0,1,0),policy);
        var folk=Folks.get(name);
        var named=new ItemStack(Items.RAW_IRON,2);named.setHoverName(Component.literal("Retain personal stock"));
        folk.getInventory().setItem(0,named);
        int[] generation={-1};
        boolean[] resumed={false};
        h.onEachTick(()->{
            if (generation[0] < 0 && "true".equals(WayfolkTests.lua(name,
                    "local read=memory.get('label_read');return read and read.phase==1 and not tasks.current()"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name, """
                    local read=memory.get('label_read')
                    return read.count==34 and read.matched and not next(memory.get('storage') or {})
                    """)), "the first observation did not see the 34 loaded chests and both exact titles");
                generation[0] = ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("lua").startsWith("reload requested"),
                    "could not reload after the first loaded observation");
            }
            if (generation[0] >= 0 && !resumed[0] && WayfolkTests.reloaded(h, folk, generation[0])) {
                var sign = (SignBlockEntity) h.getLevel().getBlockEntity(tools.north());
                sign.setText(sign.getFrontText().setMessage(0, Component.literal("Workshop Tools")), true);
                sign.setChanged();
                resumed[0] = true;
                WayfolkTests.lua(name, "memory.set('label_phase',2)");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(resumed[0] && "true".equals(WayfolkTests.lua(name, """
                local read=memory.get('label_read')
                return read and read.phase==2 and read.count==34 and read.matched
                  and not next(memory.get('storage') or {})
                """)), "the updated actual label or the full loaded observation did not survive reload");
            h.assertTrue(physical.stream().allMatch(chest -> chest.countItem(Items.COBBLESTONE) == 1)
                && ItemStack.matches(folk.getInventory().getItem(0), named),
                "the observation touched existing stored goods or named carried stock");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
