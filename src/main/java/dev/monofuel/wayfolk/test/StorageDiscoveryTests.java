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
    public static void twoRegisteredLidsCountOneDoubleChest(GameTestHelper h) {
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
              storage.beginStockSurvey()
              local total=storage.stock('food','^wheat$',nil,true)
              local reserveMet=storage.foodReserveMet('wheat',true)
              storage.endStockSurvey()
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
                memory.set('stock_targets',{wheat=40})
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
                h.assertTrue(stock.equals("32,false"), "ordinary planner wheat total,reserveMet was " + stock);
                System.out.println("PASS ordinary stock reports 32 wheat with a 40-wheat reserve still unmet");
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
            var containers = result.getAsJsonArray("containers");
            h.assertTrue(containers.size() == 3
                && containers.get(0).getAsJsonObject().get("total_slots").getAsInt() == 54
                && containers.get(1).getAsJsonObject().get("total_slots").getAsInt() == 54
                && containers.get(2).getAsJsonObject().get("total_slots").getAsInt() == 27,
                "fixture must observe both physical lids plus a distinct single chest");
            int total = result.getAsJsonObject("counts").get("wheat").getAsInt();
            h.assertTrue(total == 32, "double-chest lids inflated shared wheat to " + total);
            h.assertTrue(result.get("observed_containers").getAsInt() == 2,
                "the two lids did not resolve to one observed container");
            h.assertTrue(containers.get(0).getAsJsonObject().get("label").getAsString().equals("Food East")
                && containers.get(1).getAsJsonObject().get("label").getAsString().equals("Food West"),
                "both registered front labels must remain visible");
            h.assertTrue(leftItems.getItem(0).getCount() == 7 && rightItems.getItem(0).getCount() == 9
                && singleItems.getItem(0).getCount() == 16 && privateItems.getItem(0).getCount() == 64,
                "the read changed contents or private stock");
            System.out.println("PASS one double chest plus one distinct single counted once, 32 wheat, private64 unchanged");
            token[0] = 0;
            checkedRead[0] = true;
        });
    }

    @GameTest(template="empty16",batch="storage_label_observation",timeoutTicks=160)
    public static void sharedStorageReadsCurrentAttachedLabel(GameTestHelper h) {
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
        String memory = """
            memory.set('storage',{food={{x=%d,y=%d,z=%d},{x=%d,y=%d,z=%d}}})
            memory.set('storage_signs',{['%d,%d,%d']={x=%d,y=%d,z=%d},['%d,%d,%d']={x=%d,y=%d,z=%d}})
            """.formatted(a.getX(),a.getY(),a.getZ(),b.getX(),b.getY(),b.getZ(),
                a.getX(),a.getY(),a.getZ(),a.getX(),a.getY(),a.getZ()-1,
                b.getX(),b.getY(),b.getZ(),b.getX()+1,b.getY(),b.getZ());
        long[] token = {0};
        int[] phase = {0};
        String args = "{\"category\":\"food\",\"item\":\"\"}";
        h.runAfterDelay(3, () -> {
            h.assertTrue("true".equals(WayfolkTests.lua(name,memory + "\nreturn true")),
                "the fixture could not register both shared chests");
            token[0] = Wayfolk.devInspect(name, "inspect_storage", args);
        });
        h.onEachTick(() -> {
            if (token[0] == 0) return;
            String observed = Wayfolk.devInspectResult(token[0]);
            if (observed.isEmpty()) return;
            var read = JsonParser.parseString(observed).getAsJsonObject();
            h.assertTrue(read.get("ok").getAsBoolean() && read.has("containers"), "storage read did not complete: " + observed);
            var containers = read.getAsJsonArray("containers");
            var food = containers.get(0).getAsJsonObject();
            var neighbor = containers.get(1).getAsJsonObject();
            if (phase[0] < 2) {
                String expected = phase[0] == 0 ? "Food & Seeds" : "Dry grain";
                h.assertTrue(food.has("label_observed") && food.get("label_observed").getAsBoolean()
                        && !food.get("label").isJsonNull() && food.get("label").getAsString().equals(expected),
                    "storage observation did not return the complete attached front label: " + food.get("label"));
            } else {
                h.assertTrue(!food.get("label_observed").getAsBoolean() && food.get("label").isJsonNull(),
                    "an oversized front label was returned as an observed title");
            }
            h.assertTrue(neighbor.get("label_observed").getAsBoolean() && neighbor.get("label").isJsonNull(),
                "a wall sign mounted elsewhere was treated as a chest label");
            h.assertTrue(food.getAsJsonObject("items").get("wheat").getAsInt() == 11,
                "observing the label changed ordinary storage evidence");
            if (phase[0] == 2) {
                h.assertTrue(label.getBackText().getMessage(0, false).getString().equals("Back note")
                    && unrelated.getFrontText().getMessage(0, false).getString().equals("Notice board"),
                    "reading storage labels changed a player sign");
                System.out.println("PASS complete multiline chest front labels, cross-chest attachment, back isolation and whole-label limit");
                token[0] = 0;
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
                token[0] = Wayfolk.devInspect(name, "inspect_storage", args);
            }
        });
    }

    @GameTest(template="empty16",timeoutTicks=1600)
    public static void laterSharedLabelsRemainDiscoverableAcrossReload(GameTestHelper h) {
        for(int x=-10;x<=23;x++) for(int z=-4;z<=14;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        for(int i=0;i<34;i++) {
            BlockPos chest=i<32?new BlockPos(i%8*2-8,1,i/8*2+3):new BlockPos(i==32?18:20,1,1);
            h.setBlock(chest,Blocks.CHEST);
            NewOwnerWoodTests.label(h,chest,i==33?"Tools":"Wood");
            if(i<32) {
                var sign=(SignBlockEntity)h.getBlockEntity(chest.north());
                sign.setText(sign.getBackText().setMessage(0,Component.literal("Private")),false);
                sign.setChanged();
            }
        }
        String policy="""
            jobs.register('label_fixture',function()
              storage.discoverLabels()
              memory.set('label_runs',(memory.get('label_runs') or 0)+1)
              return true
            end)
            update=function()
              local phase=memory.get('label_phase') or 1
              if not tasks.current() and memory.get('label_started')~=phase then
                memory.set('label_started',phase);jobs.start('label_fixture',{phase=phase})
              end
              tasks.step()
            end
            """;
        String name=WayfolkTests.spawn(h,new BlockPos(0,1,0),policy);
        var folk=Folks.get(name);
        var named=new ItemStack(Items.RAW_IRON,2);named.setHoverName(Component.literal("Retain personal stock"));
        folk.getInventory().setItem(0,named);
        BlockPos wood=h.absolutePos(new BlockPos(18,1,1)),tools=h.absolutePos(new BlockPos(20,1,1));
        boolean[] requested={false},resumed={false},third={false};int[] generation={0};
        h.onEachTick(()->{
            if(!requested[0] && "true".equals(WayfolkTests.lua(name,"memory.get('label_runs')==1 and not tasks.current()"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"#storage.chests('wood')==0 and #storage.chests('tools')==0")),"first slice broadened private storage");
                requested[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(requested[0]&&!resumed[0]&&WayfolkTests.reloaded(h,folk,generation[0])) {
                resumed[0]=true;WayfolkTests.lua(name,"memory.set('label_phase',2)");
            }
            if(resumed[0] && "true".equals(WayfolkTests.lua(name,"memory.get('label_runs')==2 and not tasks.current()"))) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"#storage.chests('wood')==0 and #storage.chests('tools')==0")),"second slice broadened private storage");
                third[0]=true;WayfolkTests.lua(name,"memory.set('label_phase',3)");
            }
            if(third[0] && "true".equals(WayfolkTests.lua(name,"memory.get('label_runs')==3 and not tasks.current()"))) {
                String exact="local w,t=storage.chests('wood'),storage.chests('tools');return #w==1 and #t==1 and w[1].x=="+wood.getX()+" and w[1].y=="+wood.getY()+" and w[1].z=="+wood.getZ()+" and t[1].x=="+tools.getX()+" and t[1].y=="+tools.getY()+" and t[1].z=="+tools.getZ();
                h.assertTrue("true".equals(WayfolkTests.lua(name,exact)),"bounded repeated discovery missed the later shared chest faces");
                h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==2 && folk.getInventory().items.stream().anyMatch(s->ItemStack.isSameItemSameTags(s,named)&&s.getCount()==2),"discovery changed named carried stock");
                System.out.println("PASS actual34 attached labels: private32 untouched/sharedWood+Tools2 discovered after Lua reload/named2 retained");
                Folks.despawn(h.getLevel().getServer(),name);h.succeed();
            }
        });
    }
}
