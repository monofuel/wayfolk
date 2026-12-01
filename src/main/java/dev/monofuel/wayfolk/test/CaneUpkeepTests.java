package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class CaneUpkeepTests {
    private static int sequence;
    private static final String PREFIX="Cn"+Long.toString(System.currentTimeMillis()%1000000,36);

    private static String lua(String name,String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name,code);
    }

    private static String policy() {
        try {
            return java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"))
                +"\njobs.register('cane_test',function() local ok,why=upkeep.run('harvest_cane'); "
                +"if not ok then memory.set('failure',why); return false end; return true end)\n"
                +"function update() if memory.get('go') and not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('cane_test') end; tasks.step() end\n"
                +"function on_task_done(name,ok,result) if name=='cane_test' then memory.set('done',ok); if not ok and not memory.get('failure') then memory.set('failure',tostring(result)) end end end\n";
        } catch(java.io.IOException e) { throw new IllegalStateException(e); }
    }

    private static Container chest(GameTestHelper h,int x,int z) {
        h.setBlock(x,1,z,Blocks.CHEST);
        return (Container)h.getBlockEntity(new BlockPos(x,1,z));
    }

    private static int stored(Container chest) {
        int count=0;
        for(int i=0;i<chest.getContainerSize();i++) if(chest.getItem(i).is(Items.SUGAR_CANE)) count+=chest.getItem(i).getCount();
        return count;
    }

    private static int carried(String name) {
        int count=0;
        for(var stack:Folks.get(name).getInventory().items) if(stack.is(Items.SUGAR_CANE)) count+=stack.getCount();
        return count;
    }

    private static String anchor(GameTestHelper h,int x,int y,int z) {
        BlockPos at=h.absolutePos(new BlockPos(x,y,z));
        return "{x="+at.getX()+",y="+at.getY()+",z="+at.getZ()+"}";
    }

    private static String fixture(GameTestHelper h) {
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<8;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        for(int x=-1;x<=16;x++) for(int z=-1;z<=16;z++) {
            h.setBlock(x,8,z,Blocks.BEDROCK);
            if(x==-1 || x==16 || z==-1 || z==16) for(int y=0;y<8;y++) h.setBlock(x,y,z,Blocks.BEDROCK);
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL,true);
        for(int i=0;i<3;i++) {
            int z=6+2*i;
            h.setBlock(8,0,z,Blocks.SAND);
            h.setBlock(9,0,z,Blocks.WATER);
            for(int y=1;y<=i+1;y++) h.setBlock(8,y,z,Blocks.SUGAR_CANE);
        }
        // Establish light before planting: a neighbour update in the dark can
        // remove wheat before torch lighting has propagated. The bedrock roof
        // stays sealed so surrounding terrain fluids cannot reach the plot.
        h.setBlock(5,1,8,Blocks.TORCH);
        h.setBlock(6,0,8,Blocks.FARMLAND);
        h.setBlock(7,0,5,Blocks.DIRT_PATH);
        String name=PREFIX+(++sequence);
        if(!Folks.spawn(h.getLevel().getServer(),name)) h.fail("cannot spawn cane test player");
        var folk=Folks.get(name);
        Vec3 at=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(6,1,6)));
        folk.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        folk.getInventory().clearContent();
        folk.getInventory().setItem(0,new ItemStack(Items.SUGAR_CANE,2));
        var hoe=new ItemStack(Items.WOODEN_HOE); hoe.setDamageValue(7);
        folk.getInventory().setItem(1,hoe);
        String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy());
        h.assertTrue(error.isEmpty(),error);
        return name;
    }

    private static void begin(GameTestHelper h,String name) {
        h.setBlock(6,1,8,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,4));
        lua(name,"memory.set('storage',{food={"+anchor(h,3,1,3)+"},wood={"+anchor(h,3,1,3)+"}}); "
            +"memory.set('sugar_cane_patch',{state='planted',cells={"+anchor(h,8,1,6)+","+anchor(h,8,1,8)+","+anchor(h,8,1,10)+"}}); memory.set('go',true)");
    }

    private static net.minecraft.gametest.framework.GameTestSequence ready(GameTestHelper h) {
        return h.startSequence().thenWaitUntil(()->h.assertTrue(h.getLevel().getMaxLocalRawBrightness(h.absolutePos(new BlockPos(6,1,8)))>=8,"cane fixture lighting is not ready"));
    }

    private static void checkRoots(GameTestHelper h) {
        for(int i=0;i<3;i++) {
            int z=6+2*i;
            h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(8,1,z));
            h.assertBlockPresent(Blocks.AIR,new BlockPos(8,2,z));
            h.assertBlockPresent(Blocks.AIR,new BlockPos(8,3,z));
            h.assertBlockPresent(Blocks.SAND,new BlockPos(8,0,z));
            h.assertBlockPresent(Blocks.WATER,new BlockPos(9,0,z));
        }
        h.assertTrue(h.getBlockState(new BlockPos(6,1,8)).is(Blocks.WHEAT),"adjacent wheat changed: floor="+h.getBlockState(new BlockPos(6,0,8))+", light="+h.getLevel().getMaxLocalRawBrightness(h.absolutePos(new BlockPos(6,1,8))));
        h.assertTrue(h.getBlockState(new BlockPos(6,1,8)).getValue(net.minecraft.world.level.block.CropBlock.AGE)>=4,"harvest touched adjacent wheat");
        h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(7,0,5));
    }

    private static void failOn(GameTestHelper h,String name) {
        String failure=lua(name,"memory.get('failure')");
        if(!failure.equals("nil")) h.fail(failure);
    }

    @GameTest(template="empty16",timeoutTicks=7000,batch="cane_upkeep")
    public static void mixedStalksHarvestUpperBlocksCollectAndStoreAcrossReload(GameTestHelper h) {
        String name=fixture(h);
        Container food=chest(h,3,3); food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        int before=ReloadCoordinator.generation(); boolean[] reloaded={false};
        ready(h).thenExecuteAfter(2,()->{
            String gated=policy()+"\nlocal checkpoint=jobs.checkpoint; jobs.checkpoint=function(progress) "
                +"if progress and progress.phase=='collecting harvested sugar cane' and not memory.get('cut_gate_passed') then "
                +"memory.set('cut_gate_passed',true); memory.set('cut_gate_ready',true); while not reloadRequested do coroutine.yield() end end; checkpoint(progress) end\n";
            String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,gated); h.assertTrue(error.isEmpty(),error);
            begin(h,name);
        }).thenWaitUntil(()->{
            failOn(h,name);
            if(!reloaded[0] && "true".equals(lua(name,"memory.get('cut_gate_ready')"))) {
                reloaded[0]=true; ReloadCoordinator.request("native");
            }
            h.assertTrue(reloaded[0] && ReloadCoordinator.generation()>before,"cut reload not committed");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"cane work incomplete");
        }).thenExecute(()->{
            checkRoots(h);
            h.assertTrue(stored(food)==17 && carried(name)==2,"lost or duplicated harvested cane or the original14");
            h.assertTrue("3:3".equals(lua(name,"local b=memory.get('sugar_cane_last_harvest'); return b.expected..':'..b.stored")),"yield not confirmed");
            h.assertTrue(Folks.get(name).getInventory().getItem(1).getDamageValue()==7,"cane damaged the working hoe");
            lua(name,"memory.set('done',nil)");
        }).thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"memory.get('done')")),"single-block repeat incomplete"))
          .thenExecute(()->{
            checkRoots(h); h.assertTrue(stored(food)==17 && carried(name)==2,"repeat harvested roots or duplicated output");
            Folks.despawn(h.getLevel().getServer(),name);
        }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=7000,batch="cane_cold_delivery")
    public static void coldDeliveryRecoveryDoesNotReharvestOrDuplicateCane(GameTestHelper h) {
        String name=fixture(h);
        Container food=chest(h,3,3); food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        boolean[] restarted={false};
        ready(h).thenExecuteAfter(2,()->begin(h,name)).thenWaitUntil(()->{
            failOn(h,name);
            if(!restarted[0] && stored(food)>14 && "true".equals(lua(name,"local r=memory.get('__transfer'); return r~=nil and r.handler=='cane_yield'"))) {
                restarted[0]=true;
                ReloadCoordinator.stop(); Folks.attach(h.getLevel().getServer()); ReloadCoordinator.start();
                String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy()); h.assertTrue(error.isEmpty(),error);
            }
            h.assertTrue(restarted[0],"cold transfer window not reached");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"cold cane recovery unfinished");
        }).thenExecute(()->{
            checkRoots(h); h.assertTrue(stored(food)==17 && carried(name)==2,"cold delivery lost or duplicated cane");
            h.assertTrue("true".equals(lua(name,"memory.get('sugar_cane_harvest')==nil and memory.get('__transfer')==nil")),"harvest receipts remain");
            Folks.despawn(h.getLevel().getServer(),name);
        }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=7000,batch="normal_cane_upkeep")
    public static void normalAutonomousDispatcherSelectsHarvestAndDeliversYield(GameTestHelper h) {
        String name=fixture(h);
        Container food=chest(h,3,3); food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        ready(h).thenExecuteAfter(2,()->{
            begin(h,name);
            BlockPos o=h.absolutePos(BlockPos.ZERO);
            lua(name,"memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+12)+",z0="+o.getZ()+",z1="+(o.getZ()+12)+",floorY="+o.getY()+",wood='oak'}); "
                +"local s={}; for _,c in ipairs(storage.categories) do s[c]={"+anchor(h,3,1,3)+"} end; memory.set('storage',s); "
                +"memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); memory.set('job','homestead')");
            try {
                String normal=java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
                normal+="\ndecide=function(key,instructions,options) if key:match('^homestead_plan:') then "
                    +"local choice=options.harvest_cane and 'harvest_cane' or next(options); "
                    +"if choice=='harvest_cane' then memory.set('normal_cane_selected',true) end; on_decision(key,choice); return true end return false end\n";
                String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,normal); h.assertTrue(error.isEmpty(),error);
            } catch(java.io.IOException e) { throw new IllegalStateException(e); }
        }).thenWaitUntil(()->{
            h.assertTrue(stored(food)>=17 && stored(food)+carried(name)==19,"normal dispatcher did not pick up and store the actual yield");
            h.assertTrue("true".equals(lua(name,"local b=memory.get('sugar_cane_last_harvest'); return b and b.stored==3 and b.expected==3")),"normal chore did not confirm its yield");
            h.assertTrue("true".equals(lua(name,"memory.get('sugar_cane_harvest')==nil")),"normal harvest still pending");
        }).thenExecute(()->{
            checkRoots(h);
            h.assertTrue("true".equals(lua(name,"(memory.get('upkeep_metrics') or {}).completed>=1")),"normal chore did not finish");
            Folks.despawn(h.getLevel().getServer(),name);
        }).thenSucceed();
    }
    @GameTest(template="empty16",timeoutTicks=7000,batch="cane_crop_edge_pickup")
    public static void normalCaneUpkeepCollectsBesideProtectedCrops(GameTestHelper h) {
        String name=fixture(h);
        Container food=chest(h,3,3); food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        for(int x=6;x<=7;x++) for(int z=7;z<=9;z++) {
            h.setBlock(x,0,z,Blocks.FARMLAND);
        }
        // A controlled pending-cut drop reproduces the live crop-edge landing.
        Vec3 drop=h.absoluteVec(new Vec3(6.35,1.05,8.5));
        var item=new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),drop.x,drop.y,drop.z,new ItemStack(Items.SUGAR_CANE));
        item.setDeltaMovement(Vec3.ZERO); h.getLevel().addFreshEntity(item);
        for(int x=11;x<=13;x++) for(int z=7;z<=9;z++) if(x==11 || x==13 || z==7 || z==9)
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.STONE);
        Vec3 sealed=h.absoluteVec(new Vec3(12.5,1.05,8.5));
        var unrelated=new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),sealed.x,sealed.y,sealed.z,new ItemStack(Items.SUGAR_CANE));
        unrelated.setDeltaMovement(Vec3.ZERO); h.getLevel().addFreshEntity(unrelated);
        ready(h).thenExecuteAfter(2,()->{
            for(int x=6;x<=7;x++) for(int z=7;z<=9;z++) h.setBlock(x,1,z,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,4));
            begin(h,name);
            lua(name,"local p=memory.get('sugar_cane_patch'); memory.set('sugar_cane_harvest',{schema=1,cells=p.cells,cursor=1,expected=1,stored=0,beforeHave=2,phase='harvesting',cut={upper=1,phase='collecting'}})");
            BlockPos o=h.absolutePos(BlockPos.ZERO);
            lua(name,"memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+12)+",z0="+o.getZ()+",z1="+(o.getZ()+12)+",floorY="+o.getY()+",wood='oak'}); "
                +"memory.set('farm',{x0="+(o.getX()+6)+",x1="+(o.getX()+7)+",z0="+(o.getZ()+7)+",z1="+(o.getZ()+9)+",floorY="+o.getY()+"}); "
                +"local s={}; for _,c in ipairs(storage.categories) do s[c]={"+anchor(h,3,1,3)+"} end; memory.set('storage',s); "
                +"memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); memory.set('job','homestead')");
            try {
                String normal=java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
                normal+="\ndecide=function(key,instructions,options) if key:match('^homestead_plan:') then on_decision(key,options.harvest_cane and 'harvest_cane' or next(options)); return true end return false end\n";
                String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,normal); h.assertTrue(error.isEmpty(),error);
            } catch(java.io.IOException e) { throw new IllegalStateException(e); }
        }).thenWaitUntil(()->{
            h.assertTrue(!item.isAlive(),"protected-crop drop was not physically collected");
            h.assertTrue(stored(food)==18 && stored(food)+carried(name)==20,"normal harvest lost the pending drop or actual yield");
            h.assertTrue("true".equals(lua(name,"memory.get('sugar_cane_harvest')==nil")),"crop-edge harvest remains pending");
        }).thenExecute(()->{
            checkRoots(h);
            h.assertTrue(unrelated.isAlive() && unrelated.getItem().getCount()==1,"an unrelated unreachable drop was credited as harvested yield");
            for(int x=6;x<=7;x++) for(int z=7;z<=9;z++) {
                h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(x,0,z));
                h.assertTrue(h.getBlockState(new BlockPos(x,1,z)).is(Blocks.WHEAT) && h.getBlockState(new BlockPos(x,1,z)).getValue(net.minecraft.world.level.block.CropBlock.AGE)>=4,"pickup damaged protected crops");
            }
            Folks.despawn(h.getLevel().getServer(),name);
        }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=7000,batch="cane_missing_drop_recovery")
    public static void missingCaneReceiptRetainsLossAndDeliversOnlyRealYield(GameTestHelper h) {
        String name=fixture(h);
        Container food=chest(h,3,3); food.setItem(0,new ItemStack(Items.SUGAR_CANE,14));
        h.setBlock(8,2,8,Blocks.AIR);
        ready(h).thenExecuteAfter(2,()->{
            begin(h,name);
            // Simulate an aged missing-item receipt; no item is credited or granted.
            lua(name,"local p=memory.get('sugar_cane_patch'); memory.set('sugar_cane_harvest',{schema=1,cells=p.cells,cursor=2,expected=1,stored=0,beforeHave=2,phase='harvesting',cut={upper=1,phase='collecting'},pickupFailedAt=tick-6001})");
        }).thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"local b=memory.get('sugar_cane_last_harvest'); return b and b.expected==3 and b.stored==2 and b.unrecovered==1 and memory.get('sugar_cane_harvest')==nil")),"missing receipt neither recovered honestly nor finished actual delivery"))
          .thenExecute(()->{
            checkRoots(h);
            h.assertTrue(stored(food)==16 && carried(name)==2,"recovery manufactured missing cane or consumed the original stock");
            h.assertTrue(lua(name,"memory.get('failure')").contains("unaccounted"),"partial harvest was falsely reported as fully successful");
            h.setBlock(8,2,6,Blocks.SUGAR_CANE);
            lua(name,"memory.set('failure',nil); memory.set('done',nil)");
          }).thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"local b=memory.get('sugar_cane_last_harvest'); return b and b.expected==1 and b.stored==1 and not b.unrecovered")),"a fresh harvest did not resume after the missing receipt"))
          .thenExecute(()->{
            checkRoots(h);
            h.assertTrue(stored(food)==17 && carried(name)==2,"fresh harvest lost or duplicated cane");
            h.assertTrue("true".equals(lua(name,"memory.get('sugar_cane_last_loss').unrecovered==1 and memory.get('sugar_cane_unrecovered_total')==1")),"a later success erased or duplicated the missing-item record");
            Folks.despawn(h.getLevel().getServer(),name);
          }).thenSucceed();
    }
}
