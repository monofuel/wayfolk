package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Observes actual crops through capped queries, preserving old plots and world state. */
@GameTestHolder("wayfolk_farm_discovery")
@PrefixGameTestTemplate(false)
public class FarmDiscoveryTests {
    @GameTest(template="empty16",timeoutTicks=2000)
    public static void discoversWholeBoundedPlotsAndCaneWithoutChangingCrops(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("farm discovery requires an isolated server");
        h.getLevel().getGameRules().getRule(GameRules.RULE_RANDOMTICKING).set(0,h.getLevel().getServer());
        for(int x=-4;x<=23;x++) for(int z=-4;z<=12;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=4;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        for(int x=1;x<=9;x+=4) for(int z=3;z<=9;z+=2) h.setBlock(x,3,z,Blocks.SEA_LANTERN);
        h.setBlock(-3,3,-3,Blocks.SEA_LANTERN);
        // Let lighting settle before crop neighbour updates evaluate survival.
        Runnable[] check = {null};
        h.runAtTickTime(5, () -> check[0] = observe(h));
        h.onEachTick(() -> {
            if (check[0] != null) check[0].run();
        });
    }
    private static Runnable observe(GameTestHelper h) {
        for(int z=3;z<=9;z+=2) for(int x=1;x<=9;x++) wheat(h,x,z);
        wheat(h,-3,-3);
        for(int x=11;x<=21;x+=2) for(int z=3;z<=9;z+=3) {
            h.setBlock(x,0,z,Blocks.DIRT);h.setBlock(x+1,0,z,Blocks.WATER);
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.SUGAR_CANE);
        }
        BlockPos old=h.absolutePos(new BlockPos(-3,1,-3));
        for(int z=3;z<=9;z+=2) for(int x=1;x<=9;x++) h.assertBlockPresent(Blocks.WHEAT,new BlockPos(x,1,z));
        String policy="""
            local find=findBlocks
            findBlocks=function(block,radius,after)
              local cells=find(block,radius,after)
              if block=='sugar_cane' then
                local pages=memory.get('farm_scan_pages') or {}
                pages[#pages+1]=tostring(cells and #cells or 'unavailable')..':'..tostring(after)
                memory.set('farm_scan_pages',pages)
              end
              return cells
            end
            jobs.register('farm_scan',function()
              if not memory.get('farm_scan_initialized') then
                memory.set('observed_farms',{{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d,original=true,observed=true}})
                memory.set('other_receipt',{id=77,recipient='private-owner',count=4,stored=2})
                memory.set('farm_scan_initialized',true)
              end
              local ok,why=storage.discoverFarms()
              assert(ok,why);memory.set('farm_scan_done',true);return true
            end)
            update=function()
              if not memory.get('farm_scan_done') and not tasks.current() then jobs.start('farm_scan') end
              tasks.step()
            end
            """.formatted(old.getX(),old.getX(),old.getZ(),old.getZ(),old.getY()-1);
        String name=WayfolkTests.spawn(h,new BlockPos(0,1,0),policy);
        var folk=Folks.get(name);
        var named=new ItemStack(Items.RAW_IRON,2);named.setHoverName(Component.literal("Retain personal stock"));
        folk.getInventory().setItem(0,named);
        boolean[] requested={false};int[] generation={0};
        String coverage="local n=0;local old=false;for _,p in ipairs(memory.get('observed_farms') or {}) do n=n+(p.x1-p.x0+1)*(p.z1-p.z0+1);old=old or p.original==true end;return n==37 and old and #(memory.get('sugar_cane_patch') or {}).cells==18";
        return () -> {
            if(!requested[0] && "true".equals(WayfolkTests.lua(name,"memory.get('farm_scan_done')==true and not tasks.current()"))) {
                for (int x = 11; x <= 21; x += 2) for (int z = 3; z <= 9; z += 3) for (int y = 1; y <= 3; y++) {
                    h.assertBlockPresent(Blocks.SUGAR_CANE, new BlockPos(x, y, z));
                }
                h.assertTrue("true".equals(WayfolkTests.lua(name,coverage)), "crop survey did not retain 37 wheat cells and 18 cane roots; pages "
                    + WayfolkTests.lua(name, "return table.concat(memory.get('farm_scan_pages') or {}, ', ')")
                    + "; roots " + WayfolkTests.lua(name, "local patch=memory.get('sugar_cane_patch');return patch and #patch.cells or 0"));
                requested[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(requested[0] && WayfolkTests.reloaded(h,folk,generation[0])) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,coverage)),"reload lost bounded crop observations");
                for(int z=3;z<=9;z+=2) for(int x=1;x<=9;x++)
                    h.assertTrue(h.getBlockState(new BlockPos(x,1,z)).getValue(CropBlock.AGE)==7,"read-only survey changed wheat");
                for(int x=11;x<=21;x+=2) for(int z=3;z<=9;z+=3) for(int y=1;y<=3;y++) h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(x,y,z));
                h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==2 && folk.getInventory().items.stream().anyMatch(s->ItemStack.isSameItemSameTags(s,named)&&s.getCount()==2),"survey changed named carried stock");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('other_receipt');return r.id==77 and r.recipient=='private-owner' and r.count==4 and r.stored==2 and memory.get('__transfer')==nil")),"survey changed unrelated custody");
                System.out.println("PASS actual crop discovery:37 wheat cells incl retained plot/18 cane roots/54 cane blocks unchanged/reload/named2+private receipt retained");
                Folks.despawn(h.getLevel().getServer(),name);h.succeed();
            }
        };
    }
    private static void wheat(GameTestHelper h,int x,int z) {
        h.setBlock(x,0,z,Blocks.FARMLAND);
        h.setBlock(x,1,z,Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE,7));
    }
}
