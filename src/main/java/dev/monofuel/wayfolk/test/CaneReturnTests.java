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

@GameTestHolder("wayfolk_cane_return")
@PrefixGameTestTemplate(false)
public class CaneReturnTests {
    private static String lua(String name,String code) { return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,code); }
    private static String pos(BlockPos p) { return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}"; }
    private static int cane(Container c) {
        int n=0;for(int i=0;i<c.getContainerSize();i++) if(c.getItem(i).is(Items.SUGAR_CANE)) n+=c.getItem(i).getCount();return n;
    }
    @GameTest(template="empty32x16",timeoutTicks=7000,batch="cane_remote_return")
    public static void remoteDeliveryReturnsForRootsAcrossReloadWithoutRepeatedTransfer(GameTestHelper h) {
        runCase(h,false,false);
    }

    @GameTest(template="empty32x16",timeoutTicks=7000,batch="cane_changed_root_return")
    public static void deliveredHarvestClosesWhenAnObservedRootWasRemoved(GameTestHelper h) {
        runCase(h,true,false);
    }

    @GameTest(template="empty32x16",timeoutTicks=7000,batch="cane_large_return")
    public static void harvestsARealSeventeenRootPatchWithoutTouchingYoungCane(GameTestHelper h) {
        runCase(h,false,true);
    }

    private static void runCase(GameTestHelper h, boolean replaceRoot, boolean largePatch) {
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
        var roots = new java.util.ArrayList<String>();
        for (int z = 4; z <= 8; z += 2) roots.add(pos(h.absolutePos(new BlockPos(3,1,z))));
        if (largePatch) for (int x = 9; x <= 22; x++) {
            h.setBlock(x,0,4,Blocks.SAND);
            h.setBlock(x,0,5,Blocks.WATER);
            h.setBlock(x,1,4,Blocks.SUGAR_CANE);
            roots.add(pos(h.absolutePos(new BlockPos(x,1,4))));
        }
        h.setBlock(6,0,4,Blocks.DIRT_PATH);
        BlockPos foodPos=new BlockPos(29,1,6);h.setBlock(foodPos,Blocks.CHEST);
        Container food=(Container)h.getBlockEntity(foodPos);food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        String name="C81"+Long.toString(System.nanoTime(),36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(),name),"cannot spawn cane return fixture");
        var folk=Folks.get(name);folk.getInventory().clearContent();
        folk.getInventory().setItem(0,new ItemStack(Items.SUGAR_CANE,2));
        ItemStack named=new ItemStack(Items.SUGAR_CANE,2);named.setHoverName(Component.literal("kept cane"));folk.getInventory().setItem(1,named);
        folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,4));
        Vec3 at=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(1,1,4)));folk.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String setup="memory.set('sugar_cane_patch',{state='planted',cells={"+String.join(",", roots)+"}});"
            +StorageMemoryFixture.hint("food", pos(h.absolutePos(foodPos))) + "memory.set('requests',{{id=77,kind='mine_ore',status='parked',item='raw_iron',count=4,yield={raw_iron=4},stored={},actor='other-owner',recipient='other-owner'}});"
            +"memory.set('sugar_cane_last_loss',{expected=5,stored=0,unrecovered=5});memory.set('sugar_cane_unrecovered_total',5);memory.set('r81_init',true);";
        String code="""
            jobs.register('r81_cane',function()
              if not memory.get('r81_init') then %s end
              local ok,why=upkeep.run('harvest_cane')
              if not ok then memory.set('r81_failure',tostring(why));return false end
              memory.set('r81_done',true);return true
            end)
            local checkpoint=jobs.checkpoint
            jobs.checkpoint=function(p)
              local b=memory.get('sugar_cane_harvest')
              if b and b.stored==b.expected and b.expected>0 and not memory.get('r81_gate') then
                memory.set('r81_gate',true)
                while not reloadRequested do coroutine.yield() end
              end
              checkpoint(p)
            end
            update=function()
              if not memory.get('r81_done') and not memory.get('r81_failure') and not tasks.current() then jobs.start('r81_cane') end
              tasks.step()
            end
            """.formatted(setup);
        try {
            String normal=java.nio.file.Files.readString(java.nio.file.Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir()).resolve("policy.lua"));
            h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,normal+"\n"+code).isEmpty(),"fixture policy failed");
        } catch(java.io.IOException e) { throw new IllegalStateException(e); }
        int before=ReloadCoordinator.generation();boolean[] reloaded={false};
        h.onEachTick(()->{
            if(reloaded[0]&&!WayfolkTests.reloaded(h,folk,before)) return;
            String fail=lua(name,"memory.get('r81_failure')");if(fail.equals("error: no snapshot yet")) return;
            if(!replaceRoot) h.assertTrue(fail.equals("nil"),"cane chore failed after remote delivery: "+fail+" stored="+cane(food));
            if(!reloaded[0]&&lua(name,"memory.get('r81_gate')==true").equals("true")) {
                if(replaceRoot) {
                    h.assertTrue(cane(food)==17,"root edit must follow the full confirmed deposit");
                    h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(3,1,8));
                    h.setBlock(3,1,8,Blocks.OAK_PLANKS);
                }
                reloaded[0]=true;ReloadCoordinator.request("native");
            }
            boolean terminal=replaceRoot?!fail.equals("nil"):lua(name,"memory.get('r81_done')==true and not tasks.current()").equals("true");
            if(terminal) {
                h.assertTrue(reloaded[0]&&ReloadCoordinator.generation()>before,"root-return reload did not commit");
                h.assertTrue(cane(food)==17,"three actual upper blocks were lost or deposited twice");
                for(int i=0;i<3;i++) {
                    int z=4+2*i;
                    h.assertBlockPresent(replaceRoot&&i==2?Blocks.OAK_PLANKS:Blocks.SUGAR_CANE,new BlockPos(3,1,z));
                    h.assertBlockPresent(Blocks.AIR,new BlockPos(3,2,z));h.assertBlockPresent(Blocks.AIR,new BlockPos(3,3,z));
                    h.assertBlockPresent(Blocks.SAND,new BlockPos(3,0,z));h.assertBlockPresent(Blocks.WATER,new BlockPos(4,0,z));
                }
                h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(6,0,4));
                if (largePatch) for (int x = 9; x <= 22; x++) {
                    h.assertBlockPresent(Blocks.SUGAR_CANE, new BlockPos(x,1,4));
                    h.assertBlockPresent(Blocks.AIR, new BlockPos(x,2,4));
                    h.assertBlockPresent(Blocks.SAND, new BlockPos(x,0,4));
                    h.assertBlockPresent(Blocks.WATER, new BlockPos(x,0,5));
                }
                h.assertTrue(folk.onGround()&&folk.position().distanceTo(Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(3,1,4))))<5,"did not actually return to the planted roots");
                h.assertTrue(folk.getInventory().getItem(0).is(Items.SUGAR_CANE)&&folk.getInventory().getItem(0).getCount()==2,"plain starting cane changed");
                h.assertTrue(folk.getInventory().getItem(1).getCount()==2&&folk.getInventory().getItem(1).getHoverName().getString().equals("kept cane"),"named cane changed");
                h.assertTrue(folk.getInventory().getItem(2).is(Items.RAW_IRON)&&folk.getInventory().getItem(2).getCount()==4,"other request stock changed");
                h.assertTrue(lua(name,"memory.get('sugar_cane_harvest')==nil").equals("true"),
                    "verified delivered cane remained pending after confirmed root loss");
                h.assertTrue(lua(name,"local b=memory.get('sugar_cane_last_harvest');local r=memory.get('requests')[1];return b and b.expected==3 and b.stored==3 and (b.missingRootsAfter or 0)=="+(replaceRoot?1:0)
                    +" and memory.get('__transfer')==nil and r.status=='parked' and r.yield.raw_iron==4 and memory.get('sugar_cane_unrecovered_total')==5").equals("true"),
                    "receipt/private/loss-history conservation failed");
                h.assertTrue(lua(name,"#memory.get('sugar_cane_last_harvest').cells").equals(Integer.toString(roots.size())),
                    "the completed harvest did not retain every original root");
                if(replaceRoot) {
                    h.assertTrue(fail.contains("1 recorded cane root missing"),"changed root was not reported: "+fail);
                    System.out.println("PASS changed-root cane return stored three once, preserved two roots and the owner edit, and closed the actual receipt");
                } else System.out.println("PASS cane return with " + roots.size()
                    + " intact roots, three upper blocks harvested and stored, and original carried stock after reload");
                Folks.despawn(h.getLevel().getServer(),name);h.succeed();
            }
        });
    }
}
