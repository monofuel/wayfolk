package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Actual stock-helper walking/read/reload proof; normal dispatch is tested natively. */
@GameTestHolder("wayfolk_stock_survey")
@PrefixGameTestTemplate(false)
public class StockSurveyTests {
    @GameTest(template="empty64x16",timeoutTicks=6000,batch="stock_survey_ordinary")
    public static void planningVisitsDoNotRepeatObservedChests(GameTestHelper h) throws Exception { run(h,false); }
    @GameTest(template="empty64x16",timeoutTicks=6000,batch="stock_survey_reload")
    public static void resumedPlanningReadsChangedStockAgain(GameTestHelper h) throws Exception { run(h,true); }

    @GameTest(template="empty64x16",timeoutTicks=3000,batch="stock_survey_sufficient")
    public static void earlierStockSatisfiesTargetWithoutAnotherWalk(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) {
            throw new IllegalStateException("isolated world only");
        }
        for (int x=0; x<64; x++) {
            for (int z=0; z<16; z++) {
                h.setBlock(x,0,z,Blocks.STONE);
                for (int y=1; y<=8; y++) h.setBlock(x,y,z,Blocks.AIR);
            }
        }
        var near = new BlockPos(2,1,8);
        var supply = new BlockPos(31,1,8);
        var spare = new BlockPos(54,1,8);
        for (var pos : new BlockPos[]{near,supply,spare}) h.setBlock(pos,Blocks.CHEST);
        chest(h,near).setItem(0,new ItemStack(Items.OAK_LOG,32));
        chest(h,near).setItem(1,new ItemStack(Items.OAK_PLANKS,32));
        chest(h,supply).setItem(0,new ItemStack(Items.OAK_LOG,32));
        chest(h,spare).setItem(0,new ItemStack(Items.OAK_PLANKS,16));
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,8),"""
            local approach=approachContainer
            local moves=0
            approachContainer=function(...)
              moves=moves+1
              return approach(...)
            end
            jobs.register('stock_bound',function()
              storage.beginStockSurvey()
              local logs=assert(storage.stock('wood','_log$',64))
              local planks=assert(storage.stock('wood','_planks$',32))
              local firstMoves=moves
              local allPlanks=assert(storage.stock('wood','_planks$',48))
              storage.endStockSurvey()
              memory.set('stock_bound_proof',{logs=logs,planks=planks,firstMoves=firstMoves,allPlanks=allPlanks,moves=moves})
              return true
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            function on_task_done(_,ok,result)
              if not ok then memory.set('stock_bound_failure',tostring(result)) end
            end
            """);
        boolean[] started={false};
        h.onEachTick(()->{
            if (started[0] || WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            String setup=WayfolkTests.chestRegistration(h,"wood",near)+WayfolkTests.chestRegistration(h,"wood",supply)
                +WayfolkTests.chestRegistration(h,"wood",spare)+"jobs.start('stock_bound')";
            h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"stock bound fixture setup failed");
            started[0]=true;
        });
        h.succeedWhen(()->{
            var result=WayfolkTests.lua(name,"local p=memory.get('stock_bound_proof');return p and table.concat({p.logs,p.planks,p.firstMoves,p.allPlanks,p.moves},',') or memory.get('stock_bound_failure')");
            h.assertTrue(result.equals("64,32,1,48,2"),"stock survey: "+result);
            h.assertTrue(WayfolkTests.stored(h,near,Items.OAK_PLANKS)==32 && WayfolkTests.stored(h,spare,Items.OAK_PLANKS)==16,
                "stock moved during planning");
            System.out.println("PASS threshold survey: enough cached planks needed no second walk; higher target made the real follow-up walk.");
            WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template="empty64x16",timeoutTicks=1000,batch="stock_survey_removed_chest")
    public static void aRemovedChestDoesNotHideEnoughLocalStock(GameTestHelper h) {
        WayfolkTests.floor(h);
        var lost=new BlockPos(2,1,8);
        var local=new BlockPos(5,1,8);
        h.setBlock(lost,Blocks.CHEST);
        h.setBlock(local,Blocks.CHEST);
        chest(h,local).setItem(0,new ItemStack(Items.OAK_LOG,64));
        String name=WayfolkTests.spawn(h,new BlockPos(1,1,8),"""
            local approach=approachContainer
            local moves=0
            approachContainer=function(...)
              moves=moves+1
              return approach(...)
            end
            jobs.register('stock_fallback',function()
              storage.beginStockSurvey()
              local total,why=storage.stock('wood','_log$',64,true)
              storage.endStockSurvey()
              memory.set('stock_fallback_result',tostring(total)..','..moves..','..tostring(why))
              return true
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """);
        Vec3 start=Folks.get(name).position();
        boolean[] started={false};
        h.onEachTick(()->{
            if (started[0] || WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            String setup=WayfolkTests.chestRegistration(h,"wood",lost)+WayfolkTests.chestRegistration(h,"wood",local)
                +WayfolkTests.chestRegistration(h,"wood",new BlockPos(43,1,8))+"jobs.start('stock_fallback')";
            h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"stock fallback setup failed");
            h.setBlock(lost,Blocks.AIR);
            started[0]=true;
        });
        h.succeedWhen(()->{
            String result=WayfolkTests.lua(name,"memory.get('stock_fallback_result')");
            h.assertTrue(result.equals("64,0,nil"),"missing chest prevented a local supply observation: "+result);
            h.assertTrue(Folks.get(name).position().distanceTo(start)<0.3 && WayfolkTests.stored(h,local,Items.OAK_LOG)==64,
                "read-only fallback moved the bot or stock");
            System.out.println("PASS stock fallback: removed chest did not hide 64 available logs; no approach or transfer.");
            WayfolkTests.despawn(h,name);
        });
    }

    private static void run(GameTestHelper h,boolean reload) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("stock planning proof requires its isolated world");
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        for(int x=0;x<64;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=6;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        BlockPos wood=new BlockPos(4,1,8),stone=new BlockPos(52,1,8),food=new BlockPos(40,1,8),
            metals=new BlockPos(16,1,8),shared=new BlockPos(28,1,8),reserve=new BlockPos(8,1,12);
        for(BlockPos p:new BlockPos[]{wood,stone,food,metals,shared,reserve}) h.setBlock(p,Blocks.CHEST);
        chest(h,wood).setItem(0,new ItemStack(Items.OAK_LOG,32));
        chest(h,wood).setItem(1,new ItemStack(Items.OAK_PLANKS,16));
        chest(h,stone).setItem(0,new ItemStack(Items.TORCH,16));
        chest(h,stone).setItem(1,new ItemStack(Items.COBBLESTONE,4));
        chest(h,food).setItem(0,new ItemStack(Items.WHEAT_SEEDS,4));
        chest(h,metals).setItem(0,new ItemStack(Items.COAL,4));
        var mixed=chest(h,shared);
        mixed.setItem(0,new ItemStack(Items.OAK_LOG,32));mixed.setItem(1,new ItemStack(Items.OAK_PLANKS,16));
        mixed.setItem(2,new ItemStack(Items.TORCH,16));mixed.setItem(3,new ItemStack(Items.COBBLESTONE,4));
        mixed.setItem(4,new ItemStack(Items.COAL,4));mixed.setItem(5,new ItemStack(Items.WHEAT_SEEDS,4));
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+"\n"+
            "local realApproach=approachContainer;function approachContainer(x,y,z,...) "+
            "local rows=memory.get('r84_visits') or {};rows[#rows+1]=x..','..y..','..z;memory.set('r84_visits',rows);return realApproach(x,y,z,...) end\n"+
            "jobs.register('stock_survey_physical',function() "+
            "memory.set('r84_passes',(memory.get('r84_passes') or 0)+1);memory.set('r84_visits',{});storage.beginStockSurvey();"+
            "local logs=assert(storage.stock('wood','_log$',64));"+
            (reload?"memory.set('r84_gate',true);while not memory.get('r84_resume') do jobs.checkpoint({phase='paused observed stock survey'});coroutine.yield() end;":"")+
            "local planks=assert(storage.stock('wood','_planks$',32));local torches=assert(storage.stock('stone','^torch$',32));"+
            "local cobble=assert(storage.stock('stone','^cobblestone$',8));local fuel=assert(storage.stock('metals','coal$',8));"+
            "local seeds=assert(storage.stock('food','^wheat_seeds$',8));storage.endStockSurvey();"+
            "assert(logs=="+(reload?56:64)+" and planks==32 and torches==32 and cobble==8 and fuel==8 and seeds==8,'stock totals changed or old view survived reload');"+
            "memory.set('r84_done',true);return true end)\n"+
            "update=function() if memory.get('r84_ready') and not memory.get('r84_done') and not memory.get('r84_failure') then "+
            "if not tasks.current() then jobs.start('stock_survey_physical') end;tasks.step() end end\n"+
            "function on_task_done(name,ok,result) if not ok then memory.set('r84_failure',tostring(result)) end end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(28,1,12),policy);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,new ItemStack(Items.OAK_LOG,2));
        var named=new ItemStack(Items.OAK_LOG,3);named.setHoverName(Component.literal("kept logs"));bot.getInventory().setItem(1,named);
        bot.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,4));
        boolean[] configured={false},requested={false},resumed={false},finished={false};
        int before=ReloadCoordinator.generation();
        double[] walked={0};Vec3[] last={bot.position()};
        h.onEachTick(()->{
            if(finished[0]) return;
            walked[0]+=bot.position().distanceTo(last[0]);last[0]=bot.position();
            if(requested[0]&&!WayfolkTests.reloaded(h,bot,before)) return;
            String tick=WayfolkTests.lua(name,"tick");if(tick.startsWith("error:")) return;
            if(!configured[0]) {
                BlockPos a=h.absolutePos(shared);
                String setup=WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"stone",stone)+
                    WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"metals",metals)+
                    "storage.registerShared({x="+a.getX()+",y="+a.getY()+",z="+a.getZ()+"},'authorized fixture supplies');"+
                    "memory.set('requests',{{id=77,kind='mine_ore',status='parked',recipient='other-owner',actor='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={}}});memory.set('r84_ready',true)";
                h.assertTrue(!WayfolkTests.lua(name,setup).startsWith("error:"),"stock fixture setup failed");configured[0]=true;return;
            }
            String failure=WayfolkTests.lua(name,"memory.get('r84_failure')");h.assertTrue(failure.equals("nil"),"planning failed: "+failure);
            if(reload&&!requested[0]&&WayfolkTests.lua(name,"memory.get('r84_gate')").equals("true")) {
                // External test actor relocates eight logs to unregistered storage;
                // total stock is conserved and the bot must observe the new56.
                mixed.setItem(0,new ItemStack(Items.OAK_LOG,24));chest(h,reserve).setItem(0,new ItemStack(Items.OAK_LOG,8));
                requested[0]=true;ReloadCoordinator.request("native");return;
            }
            if(requested[0]&&!resumed[0]) {WayfolkTests.lua(name,"memory.set('r84_resume',true)");resumed[0]=true;}
            if(!WayfolkTests.lua(name,"memory.get('r84_done')==true and not tasks.current()").equals("true")) return;
            h.assertTrue(bot.onGround()&&walked[0]>20,"no actual grounded stock walk");
            h.assertTrue(!reload||requested[0]&&resumed[0]&&ReloadCoordinator.generation()>before,"reload did not commit");
            h.assertTrue(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.id==77 and r.status=='parked' and r.count==4 and r.yield.raw_iron==4 and (r.stored.raw_iron or 0)==0 and r.recipient=='other-owner' and memory.get('__transfer')==nil").equals("true"),"private request/transfer custody changed");
            h.assertTrue(bot.getInventory().getItem(0).is(Items.OAK_LOG)&&bot.getInventory().getItem(0).getCount()==2,"plain starting stock changed");
            h.assertTrue(bot.getInventory().getItem(1).getCount()==3&&bot.getInventory().getItem(1).getHoverName().getString().equals("kept logs"),"named starting stock changed");
            h.assertTrue(bot.getInventory().getItem(2).is(Items.RAW_IRON)&&bot.getInventory().getItem(2).getCount()==4,"other request raw stock changed");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_LOG)+WayfolkTests.stored(h,shared,Items.OAK_LOG)+WayfolkTests.stored(h,reserve,Items.OAK_LOG)==64,"external/observed wood conservation failed");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.stored(h,shared,Items.OAK_PLANKS)==32&&WayfolkTests.stored(h,stone,Items.TORCH)+WayfolkTests.stored(h,shared,Items.TORCH)==32,"supplies moved during planning");
            if(!reload) h.assertTrue(WayfolkTests.lua(name,"local seen={};for _,k in ipairs(memory.get('r84_visits')) do if seen[k] then return false end;seen[k]=true end;return true").equals("true"),"actual planning approached an observed chest twice");
            System.out.println("PASS stock-survey actual grounded read-only walk="+walked[0]+" reload="+reload+" passes="+WayfolkTests.lua(name,"memory.get('r84_passes')")+" approaches="+WayfolkTests.lua(name,"#memory.get('r84_visits')")+"; stock/plain2/named3/raw4/private custody preserved");
            finished[0]=true;WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static ChestBlockEntity chest(GameTestHelper h,BlockPos p) {return (ChestBlockEntity)h.getBlockEntity(p);}
}
