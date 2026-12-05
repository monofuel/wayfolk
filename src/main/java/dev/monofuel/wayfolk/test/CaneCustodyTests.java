package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_cane_custody")
@PrefixGameTestTemplate(false)
public class CaneCustodyTests {
    private static String lua(String name,String code) { return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,code); }
    private static String pos(BlockPos p) { return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}"; }
    private static int cane(Container c) {
        int n=0;for(int i=0;i<c.getContainerSize();i++) if(c.getItem(i).is(Items.SUGAR_CANE)) n+=c.getItem(i).getCount();return n;
    }
    @GameTest(template="empty32x16",timeoutTicks=7000,batch="cane_custom_custody")
    public static void namedCaneBeforeHarvestKeepsExactItemCustodyAcrossReload(GameTestHelper h) {
        run(h, false);
    }

    @GameTest(template="empty32x16",timeoutTicks=7000,batch="cane_changed_slot")
    public static void changedSlotBeforeUnlabeledDeliveryReconcilesTheSameHarvest(GameTestHelper h) {
        run(h, true);
    }
    static void run(GameTestHelper h, boolean changeSlot) {
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL,true);
        for(int x=0;x<32;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<7;y++) h.setBlock(x,y,z,Blocks.AIR);
            h.setBlock(x,7,z,Blocks.BEDROCK);
        }
        for(int x=-1;x<=32;x++) for(int z=-1;z<=16;z++) if(x==-1||x==32||z==-1||z==16)
            for(int y=0;y<=7;y++) h.setBlock(x,y,z,Blocks.BEDROCK);
        for(int i=0;i<3;i++) {
            int z=4+i*2;h.setBlock(3,0,z,Blocks.SAND);h.setBlock(4,0,z,Blocks.WATER);
            for(int y=1;y<=i+1;y++) h.setBlock(3,y,z,Blocks.SUGAR_CANE);
        }
        h.setBlock(6,0,4,Blocks.DIRT_PATH);
        BlockPos foodPos=new BlockPos(29,1,6);h.setBlock(foodPos,Blocks.CHEST);
        Container food=(Container)h.getBlockEntity(foodPos);food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        String name="C82"+Long.toString(System.nanoTime(),36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(),name),"cannot spawn cane return fixture");
        var folk=Folks.get(name);folk.getInventory().clearContent();
        folk.getInventory().setItem(1,new ItemStack(Items.SUGAR_CANE,2));
        ItemStack named=new ItemStack(Items.SUGAR_CANE,2);named.setHoverName(Component.literal("kept cane"));folk.getInventory().setItem(0,named.copy());
        folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,4));
        Vec3 at=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(1,1,4)));folk.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String setup="memory.set('sugar_cane_patch',{state='planted',cells={"+pos(h.absolutePos(new BlockPos(3,1,4)))+","+pos(h.absolutePos(new BlockPos(3,1,6)))+","+pos(h.absolutePos(new BlockPos(3,1,8)))+"}});"
            +"memory.set('requests',{{id=77,kind='mine_ore',status='parked',item='raw_iron',count=4,yield={raw_iron=4},stored={},actor='other-owner',recipient='other-owner'}});"
            +"memory.set('sugar_cane_last_loss',{expected=5,stored=0,unrecovered=5});memory.set('sugar_cane_unrecovered_total',5);memory.set('r82_init',true);";
        String code="""
            jobs.register('r82_cane',function()
              local ok,why=upkeep.run('harvest_cane')
              if not ok then memory.set('r82_failure',tostring(why));return false end
              memory.set('r82_done',true);return true
            end)
            update=function()
              local b=memory.get('sugar_cane_harvest')
              if b and b.retryAt and b.retryAt>tick then return end
              if memory.get('r82_init') and not memory.get('r82_done') and not memory.get('r82_failure') and not tasks.current() then jobs.start('r82_cane') end
              tasks.step()
            end
            """;
        if(changeSlot) code+=HarvestDepositTests.pauseSelectedSlot("cane_yield");
        else code+="""
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(p)
              local b=memory.get('sugar_cane_harvest')
              if b and b.stored==b.expected and b.expected>0 and not memory.get('r82_gate') then
                memory.set('r82_gate',true)
                while not reloadRequested do coroutine.yield() end
              end
              checkpoint(p)
            end
            """;
        try {
            String normal=java.nio.file.Files.readString(java.nio.file.Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir()).resolve("policy.lua"));
            String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,normal+"\n"+code);
            h.assertTrue(error.isEmpty(),"fixture policy failed: "+error);
        } catch(java.io.IOException e) { throw new IllegalStateException(e); }
        int before=ReloadCoordinator.generation();boolean[] reloaded={false},started={false},resumed={false};int[] changedSlot={-1};
        h.onEachTick(()->{
            if(reloaded[0]&&!WayfolkTests.reloaded(h,folk,before)) {
                // GameTest advances ticks faster than the native reload watcher runs.
                try { Thread.sleep(5); }
                catch (InterruptedException error) { Thread.currentThread().interrupt(); throw new IllegalStateException(error); }
                return;
            }
            String fail=lua(name,"memory.get('r82_failure')");if(fail.equals("error: no snapshot yet")) return;
            if(!started[0]) {
                h.assertTrue("true".equals(lua(name,setup+"return true")),"fixture setup failed");
                started[0]=true;return;
            }
            if(changeSlot) {
                if(changedSlot[0]<0) {
                    changedSlot[0]=HarvestDepositTests.swapSelectedSlot(h,name,Items.SUGAR_CANE,0,named);
                    return;
                }
                HarvestDepositTests.assertOrdinaryStorage(h,food,"stale cane slot deposited named cane");
                if(!reloaded[0]&&!fail.equals("nil")) {
                    h.assertTrue(fail.contains("the selected ordinary source changed")&&cane(food)==14,
                        "cane was not rejected before deposit: "+fail);
                    h.assertTrue("true".equals(lua(name,"local b=memory.get('sugar_cane_harvest');return b.expected==3 and b.stored==0 and memory.get('__transfer')==nil")),
                        "refused cane transfer falsely credited its harvest");
                    h.getLevel().getServer().saveEverything(true,false,true);
                    reloaded[0]=true;ReloadCoordinator.request("native");return;
                }
                if(reloaded[0]&&!resumed[0]&&!fail.equals("nil")) {
                    h.assertTrue("true".equals(lua(name,"local b=memory.get('sugar_cane_harvest');return b.expected==3 and b.stored==0 and memory.get('__transfer')==nil")),
                        "unsettled cane batch changed across reload");
                    lua(name,"memory.set('r82_failure',nil)");resumed[0]=true;return;
                }
            }
            h.assertTrue(fail.equals("nil"),"cane chore failed after remote delivery: "+fail+" stored="+cane(food));
            if(!reloaded[0]&&lua(name,"memory.get('r82_gate')==true").equals("true")) {reloaded[0]=true;ReloadCoordinator.request("native");}
            if(lua(name,"memory.get('r82_done')==true and not tasks.current()").equals("true")) {
                h.assertTrue(reloaded[0]&&ReloadCoordinator.generation()>before,"root-return reload did not commit");
                h.assertTrue(cane(food)==17,"three actual upper blocks were lost or deposited twice");
                for(int i=0;i<3;i++) {
                    int z=4+2*i;h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(3,1,z));
                    h.assertBlockPresent(Blocks.AIR,new BlockPos(3,2,z));h.assertBlockPresent(Blocks.AIR,new BlockPos(3,3,z));
                    h.assertBlockPresent(Blocks.SAND,new BlockPos(3,0,z));h.assertBlockPresent(Blocks.WATER,new BlockPos(4,0,z));
                }
                h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(6,0,4));
                h.assertTrue(folk.onGround()&&folk.position().distanceTo(Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3,1,4))))<5,"did not actually return to the planted roots");
                h.assertTrue(ItemStack.matches(folk.getInventory().getItem(changeSlot ? changedSlot[0] : 0),named),"named cane was consumed by a harvest deposit");
                var plain=folk.getInventory().getItem(changeSlot ? 0 : 1);
                h.assertTrue(plain.is(Items.SUGAR_CANE)&&!plain.hasCustomHoverName()&&plain.getCount()==2,"plain starting cane changed");
                h.assertTrue(folk.getInventory().getItem(2).is(Items.RAW_IRON)&&folk.getInventory().getItem(2).getCount()==4,"other request stock changed");
                h.assertTrue(lua(name,"local b=memory.get('sugar_cane_last_harvest');local r=memory.get('requests')[1];return b and b.expected==3 and b.stored==3 and memory.get('sugar_cane_harvest')==nil and memory.get('__transfer')==nil and r.status=='parked' and r.yield.raw_iron==4 and memory.get('sugar_cane_unrecovered_total')==5 and next(memory.get('storage') or {})==nil").equals("true"),"receipt/private/loss-history conservation or unregistered storage failed");
                System.out.println("PASS cane actual3harvest/3store in distant unlabeled chest/3roots/nativeReload/groundedReturn/plain2+named2+raw4");
                if(changeSlot) {
                    h.assertTrue(resumed[0],"cane never resumed the refused batch");
                    System.out.println("PASS cane rejected the changed slot and stored the same three upper drops after reload");
                }
                Folks.despawn(h.getLevel().getServer(),name);h.succeed();
            }
        });
    }
}
