package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Bounded real sign observations and reload; no model calls or world orders. */
@GameTestHolder("wayfolk_storage_discovery")
@PrefixGameTestTemplate(false)
public class StorageDiscoveryTests {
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
