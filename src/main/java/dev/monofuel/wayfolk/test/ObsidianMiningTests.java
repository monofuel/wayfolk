package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled private interpretation, real vanilla facts/tool/break/drop/storage.
 * All blocks/items are explicit isolated fixture setup, not main acquisition. */
@GameTestHolder("wayfolk_obsidian_mining")
@PrefixGameTestTemplate(false)
public class ObsidianMiningTests {
    @GameTest(template="empty16",timeoutTicks=7000)
    public static void ordinaryObsidianRequestFetchesCorrectToolAndStoresOnlyFreshYield(GameTestHelper h) { run(h,true); }
    @GameTest(template="empty16",timeoutTicks=2400)
    public static void missingCorrectToolBlocksWithoutDestroyingOrSpendingStock(GameTestHelper h) { run(h,false); }

    private static void run(GameTestHelper h,boolean supplied) {
        run(h,supplied,false);
    }

    static void run(GameTestHelper h,boolean supplied,boolean implicit) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("owned isolated world required");
        WayfolkTests.floor(h);
        for(int x=0;x<16;x++) for(int y=1;y<=8;y++) for(int z=0;z<16;z++) h.setBlock(x,y,z,Blocks.STONE);
        for(int x=1;x<=13;x++) for(int y=1;y<=3;y++) for(int z=1;z<=6;z++) h.setBlock(x,y,z,Blocks.AIR);
        for(int x=6;x<=9;x++) h.setBlock(x,2,7,Blocks.OBSIDIAN);
        h.setBlock(11,2,7,Blocks.OBSIDIAN);h.setBlock(11,3,7,Blocks.SAND);
        h.setBlock(12,2,7,Blocks.OBSIDIAN);h.setBlock(12,2,8,Blocks.WATER);
        h.setBlock(3,2,7,Blocks.OBSIDIAN);h.setBlock(4,2,10,Blocks.OBSIDIAN);
        BlockPos output=new BlockPos(1,1,4),tools=new BlockPos(1,1,1),target=new BlockPos(4,1,4);
        h.setBlock(output,Blocks.CHEST);h.setBlock(tools,Blocks.CHEST);
        var stock=(Container)h.getBlockEntity(tools);
        var namedPick=new ItemStack(Items.DIAMOND_PICKAXE);namedPick.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal diamond pick"));
        var wornPick=new ItemStack(Items.DIAMOND_PICKAXE);wornPick.setDamageValue(wornPick.getMaxDamage()-1);
        stock.setItem(0,namedPick.copy());stock.setItem(1,wornPick.copy());
        if(supplied) stock.setItem(3,new ItemStack(Items.DIAMOND_PICKAXE));
        String policy=WayfolkTests.normalPolicy("wait")+
            "\nsurvival.poll=function() end;decide=function(key,instructions,options) "+
            "if key:match('^chat_route:') then assert(options.task);on_decision(key,'task') "+
            "elseif key:match('^intent:') then assert(options.mine_ore);on_decision(key,'mine_ore',{name='',items={{item='obsidian',count=4}}}) "+
            "elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end;return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.IRON_PICKAXE));
        var named=new ItemStack(Items.OBSIDIAN,2);named.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal obsidian"));
        folk.getInventory().setItem(1,named.copy());folk.getInventory().setItem(2,new ItemStack(Items.OBSIDIAN,2));
        if(supplied&&!implicit) {
            var old=h.absoluteVec(new net.minecraft.world.phys.Vec3(6.5,1,6.5));
            var drop=new ItemEntity(h.getLevel(),old.x,old.y,old.z,new ItemStack(Items.OBSIDIAN,3));
            drop.setUnlimitedLifetime();h.getLevel().addFreshEntity(drop);
        }
        String owner="11111111-1111-1111-1111-111111111111";
        boolean[] started={false},sent={false},mid={false},terminal={false};int[] generation={0},finalGeneration={0};
        Runnable dispatch=()->{
            BlockPos t=h.absolutePos(target),protectedBlock=h.absolutePos(new BlockPos(3,2,7));
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"stone",output)+WayfolkTests.chestRegistration(h,"tools",tools));
            WayfolkTests.lua(name,"memory.set('settlement',{schema=1,buildings={human={state='existing',footprint={x0="+protectedBlock.getX()+",x1="+protectedBlock.getX()+",z0="+protectedBlock.getZ()+",z1="+protectedBlock.getZ()+"}}},roads={}});memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',source={key='intent:other'},outputs={{item='obsidian',count=2,delivered=0}}}});memory.set('r102_other_clock',memory.get('requests')[1].retryClock)");
            String text=implicit ? "Please mine four obsidian and store the new material." : "Please mine four obsidian at "+t.getX()+", "+t.getY()+", "+t.getZ()+" and store the new material.";
            ReloadCoordinator.privateChat(name,42,"Alice",text,owner);
            sent[0]=true;
        };
        h.runAfterDelay(3,()->{
            BlockPos block=h.absolutePos(new BlockPos(6,2,7));
            var actual=h.getLevel().getBlockState(block);
            h.assertTrue(new ItemStack(Items.DIAMOND_PICKAXE).isCorrectToolForDrops(actual)&&!new ItemStack(Items.IRON_PICKAXE).isCorrectToolForDrops(actual),"independent vanilla tool precondition changed");
            String factsCode="local v=inspectBlock("+block.getX()+","+block.getY()+","+block.getZ()+");local d,i,drop=false,false,false;for _,x in ipairs(v.harvestTools or {}) do d=d or x=='diamond_pickaxe';i=i or x=='iron_pickaxe' end;for _,x in ipairs(v.oreDrops or {}) do drop=drop or x=='obsidian' end;return v.block=='obsidian' and v.ore==false and v.requiresTool==true and d and not i and drop and v.fluidAdjacent==false and v.fallingAbove==false and v.neighborsStable==true";
            String bad=WayfolkTests.lua(name,factsCode);
            org.slf4j.LoggerFactory.getLogger("WayfolkObsidianFixture").info("original synchronous read control: {}",bad);
            h.assertTrue(bad.startsWith("error:")&&bad.contains("yield"),"original fixture failure was not the expected unsupported synchronous read: "+bad);
            WayfolkTests.lua(name,"jobs.register('r102_observe',function() local valid=(function() "+factsCode+" end)();memory.set('r102_fact_ok',valid);return true end);jobs.start('r102_observe',{})");
            started[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0]) {
                if(!started[0]) return;
                String facts=WayfolkTests.lua(name,"local v=memory.get('r102_fact_ok');return v==nil and 'pending' or tostring(v)");
                if(facts.equals("pending")) return;
                h.assertTrue(facts.equals("true"),"registered observed vanilla facts check failed: "+facts);
                if("true".equals(WayfolkTests.lua(name,"return (memory.get('__job') or {}).kind=='r102_observe'"))) return;
                dispatch.run();return;
            }
            h.assertTrue(folk.isAlive()&&folk.getHealth()==20&&!folk.isInWater(),"mining entered unsafe fluid or lost health");
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'pending'");
            h.assertTrue(ItemStack.matches(stock.getItem(0),namedPick)&&ItemStack.matches(stock.getItem(1),wornPick),"named/worn stored tool changed");
            if(!supplied) {
                if(!state.equals("blocked")) return;
                for(int x=6;x<=9;x++) h.assertBlockPresent(Blocks.OBSIDIAN,new BlockPos(x,2,7));
                String noYield=implicit ? "(r.yield.obsidian or 0)==0" : "next(r.yield)==nil";
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r.kind=='mine_ore' and r.item=='obsidian' and r.count==4 and r.minedBlocks==0 and "+noYield+" and next(r.stored)==nil and r.active==nil and r.retryClock>wallClock() and r.error:find('diamond pickaxe',1,true)~=nil and memory.get('__transfer')==nil")),"wrong-tool request did not remain truthfully blocked with zero yield/custody");
                h.assertTrue(WayfolkTests.stored(h,output,Items.OBSIDIAN)==0&&WayfolkTests.count(name,Items.OBSIDIAN)==4&&folk.getInventory().getItem(0).getDamageValue()==0,"wrong tool destroyed or spent material");
                org.slf4j.LoggerFactory.getLogger("WayfolkObsidianMining").info("missing correct tool: actual0break/0store, plain2+named2/iron-tool/custom+worn shared tools intact; ordinary private blocked receipt/cooldown retained");
                WayfolkTests.despawn(h,name);h.succeed();return;
            }
            if(state.equals("blocked")) h.fail("normal obsidian mining blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(!mid[0]&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return ((r.yield or {}).obsidian or 0)>=1 and r.active==nil"))) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");mid[0]=true;
            }
            if(!state.equals("done")) return;
            if(!terminal[0]) {h.getLevel().getServer().saveEverything(true,false,true);finalGeneration[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");terminal[0]=true;return;}
            if(!WayfolkTests.reloaded(h,folk,finalGeneration[0])) return;
            for(int x=6;x<=9;x++) {h.assertBlockPresent(Blocks.AIR,new BlockPos(x,2,7));h.assertBlockPresent(Blocks.STONE,new BlockPos(x,3,7));}
            h.assertBlockPresent(Blocks.OBSIDIAN,new BlockPos(11,2,7));h.assertBlockPresent(Blocks.SAND,new BlockPos(11,3,7));
            h.assertBlockPresent(Blocks.OBSIDIAN,new BlockPos(12,2,7));h.assertBlockPresent(Blocks.WATER,new BlockPos(12,2,8));
            h.assertBlockPresent(Blocks.OBSIDIAN,new BlockPos(3,2,7));h.assertBlockPresent(Blocks.OBSIDIAN,new BlockPos(4,2,10));
            h.assertTrue(mid[0]&&ReloadCoordinator.generation()>generation[0],"actual mid-mining reload missing");
            h.assertTrue(WayfolkTests.stored(h,output,Items.OBSIDIAN)==4&&stock.getItem(3).isEmpty(),"four newly mined blocks not stored in Stone & Building or exact tool source not withdrawn");
            int plain=0,custom=0;
            for(var s:folk.getInventory().items) if(s.is(Items.OBSIDIAN)) {if(s.hasTag()) custom+=s.getCount();else plain+=s.getCount();}
            h.assertTrue(plain==(implicit?2:5)&&custom==2,"starting/old ground/custom stock not retained apart from fresh four");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.DIAMOND_PICKAXE)&&!s.hasCustomHoverName()&&!s.isEnchanted()&&s.getDamageValue()>=4),"observed shared diamond pick was not fetched/used");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&s.getDamageValue()==0),"wrong-tier carried iron pick used");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rows=memory.get('requests');local r=rows[2];local o=rows[1];return #rows==2 and r.id==35 and r.actor=='"+owner+"' and r.recipient==r.actor and r.item=='obsidian' and r.count==4 and r.minedBlocks==4 and r.yield.obsidian==4 and r.stored.obsidian==4 and ((r.original or {}).obsidian or 0)+((r.preexisting or {}).obsidian or 0)=="+(implicit?2:5)+" and r.active==nil and memory.get('__transfer')==nil and o.id==34 and o.outputs[1].delivered==0 and o.retryClock==memory.get('r102_other_clock')")),"exact private/new-yield/old-stock/other receipt/custody changed");
            if(implicit)h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r.discovery;return r.autoDiscover and a.returned and a.step.item=='obsidian' and a.step.patterns[1]=='obsidian' and a.origin.x==r.target.x and a.origin.y==r.target.y and a.origin.z==r.target.z and (a.search.workHops or 0)<=6 and #a.search.visited<=24")),"implicit resource goal/domain/return changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkObsidianMining").info("actual4obsidianBreak/4freshStoneStored; implicit={}, originalPlain2+oldGround{}+named2 retained; actualVanillaFacts ore=false/correctSharedDiamondPickFetchedAndWorn/ironUntouched; protected/fluid/sand/hidden/upperWall intact; midLua+saveNative/privateOtherReceipt preserved; STAGED isolated resources/no main acquisition claim",implicit,implicit?0:3);
            WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
