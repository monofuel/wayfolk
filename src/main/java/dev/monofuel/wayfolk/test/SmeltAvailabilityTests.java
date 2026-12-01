package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.*;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled planner choice, actual homestead job/observations/furnace/transfers. */
@GameTestHolder("wayfolk_smelt_available")
@PrefixGameTestTemplate(false)
public class SmeltAvailabilityTests {
    @GameTest(template="empty64x16",timeoutTicks=8000)
    public static void homesteadOffersAndSmeltsObservedSupplyWithUnknownRemote(GameTestHelper h) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world only");
        WayfolkTests.floor(h);
        for(int x=16;x<64;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        for(int x=35;x<=45;x++) for(int z=3;z<=13;z++) for(int y=1;y<=6;y++)
            if(x==35||x==45||z==3||z==13||y==6) h.setBlock(x,y,z,Blocks.BEDROCK);
        BlockPos near=new BlockPos(5,1,3),far=new BlockPos(40,1,8),oven=new BlockPos(6,1,4);
        BlockPos wood=new BlockPos(3,1,3),stone=new BlockPos(3,1,6),food=new BlockPos(6,1,6),tools=new BlockPos(8,1,4);
        for(var p:new BlockPos[]{near,far,wood,stone,food,tools}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(oven,Blocks.FURNACE);
        var source=(ChestBlockEntity)h.getBlockEntity(near);
        source.setItem(0,named(Items.RAW_IRON,3,"Keep shared named ore"));
        source.setItem(1,new ItemStack(Items.RAW_IRON,8));
        source.setItem(2,new ItemStack(Items.COAL,8));
        var w=(ChestBlockEntity)h.getBlockEntity(wood);
        w.setItem(0,new ItemStack(Items.OAK_LOG,64));w.setItem(1,new ItemStack(Items.OAK_PLANKS,32));
        var s=(ChestBlockEntity)h.getBlockEntity(stone);
        s.setItem(0,new ItemStack(Items.COBBLESTONE,8));s.setItem(1,new ItemStack(Items.TORCH,32));
        ((ChestBlockEntity)h.getBlockEntity(food)).setItem(0,new ItemStack(Items.WHEAT_SEEDS,8));
        var furnace=(FurnaceBlockEntity)h.getBlockEntity(oven);
        furnace.setItem(1,new ItemStack(Items.COAL));furnace.setItem(2,new ItemStack(Items.IRON_INGOT));
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        production+="\nlocal ordinaryUpdate=update;function update() if memory.get('fixture_ready') then ordinaryUpdate() end end\n"+
            "decide=function(key,instructions,options,state) if key:match('^homestead_plan:') then "+
            "memory.set('fixture_offered',options.smelt_metals~=nil);memory.set('fixture_plan_state',state);"+
            "if options.smelt_metals then on_decision(key,'smelt_metals') end;return true end;error('unexpected decision route') end\n";
        final String policy=production;
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),policy);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,named(Items.RAW_IRON,2,"Keep personal ore"));
        bot.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,4));
        bot.getInventory().setItem(2,named(Items.IRON_INGOT,3,"Keep personal ingots"));
        bot.getInventory().setItem(3,new ItemStack(Items.IRON_INGOT,3));
        bot.getInventory().setItem(4,named(Items.COAL,1,"Keep personal fuel"));
        bot.getInventory().setItem(5,new ItemStack(Items.STONE_PICKAXE));
        BlockPos o=h.absolutePos(BlockPos.ZERO),f=h.absolutePos(oven);
        String setup=WayfolkTests.chestRegistration(h,"metals",near)+WayfolkTests.chestRegistration(h,"metals",far)+
            WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"stone",stone)+
            WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"tools",tools)+
            "on_decision('intent','stay');memory.set('house',{wood='oak',x0="+o.getX()+",x1="+(o.getX()+10)+",z0="+o.getZ()+",z1="+(o.getZ()+10)+",floorY="+o.getY()+"});"+
            "memory.set('furnace',"+point(f)+");local due=tick+100000;local wall=wallClock()+5000;"+
            "memory.set('requests',{{id=900,kind='mine_ore',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={},original={}},"+
            "{id=901,kind='craft',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='other-owner',outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={iron_ingot=3}}}}});"+
            "memory.set('fixture_ready',true);memory.set('job','homestead');memory.set('mode','idle')";
        boolean[] configured={false},restarted={false},finished={false};
        h.onEachTick(()->{
            if(finished[0]) return;
            if(WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            if(!configured[0]) {
                String result=WayfolkTests.lua(name,setup);
                h.assertTrue(!result.startsWith("error:"),"setup: "+result);
                configured[0]=true;return;
            }
            String offered=WayfolkTests.lua(name,"memory.get('fixture_offered')");
            if(offered.equals("false")) h.fail("real normal homestead menu omitted observed raw8 because remote chest is unknown");
            String operation=WayfolkTests.lua(name,"local t=memory.get('__transfer');return t and t.handler=='metal' and t.payload.operation or ''");
            if(!restarted[0]&&operation.equals("load")&&WayfolkTests.stored(h,oven,Items.RAW_IRON)>0) {
                restarted[0]=true;ReloadCoordinator.stop();Folks.attach(h.getLevel().getServer());ReloadCoordinator.start();
                h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy).isEmpty(),"restore normal planner policy");return;
            }
            if(!"smelt_metals".equals(WayfolkTests.lua(name,"memory.get('last_chore')"))) return;
            // Existing output cleanup is one legitimate chore; await the
            // subsequent new-input batch rather than calling startup the end.
            if(WayfolkTests.stored(h,near,Items.IRON_INGOT)<9) return;
            if(!"true".equals(WayfolkTests.lua(name,"memory.get('metal_batch')==nil and memory.get('__transfer')==nil"))) return;
            h.assertTrue(offered.equals("true"),"actual decision was not offered smelting");
            h.assertTrue(restarted[0],"owned input transfer not restarted");
            h.assertTrue(WayfolkTests.stored(h,near,Items.IRON_INGOT)==9,"existing1+new8 not stored");
            h.assertTrue(WayfolkTests.stored(h,near,Items.RAW_IRON)==3,"shared raw conservation");
            h.assertTrue(source.getItem(0).hasCustomHoverName()&&source.getItem(0).getCount()==3,"shared custom ore changed");
            h.assertTrue(plain(name,Items.RAW_IRON)==4&&custom(name,Items.RAW_IRON)==2,"other mining reserve or custom ore spent");
            h.assertTrue(plain(name,Items.IRON_INGOT)==3&&custom(name,Items.IRON_INGOT)==3,"other crafting reserve or custom ingots moved");
            h.assertTrue(custom(name,Items.COAL)==1&&WayfolkTests.count(name,Items.STONE_PICKAXE)==1,"custom fuel/tool changed");
            h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0&&WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0,"furnace not settled");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local a,b=memory.get('requests')[1],memory.get('requests')[2];return a.id==900 and a.status=='blocked' and a.recipient=='other-owner' and a.yield.raw_iron==4 and (a.stored.raw_iron or 0)==0 and b.id==901 and b.status=='blocked' and b.outputs[1].delivered==0 and b.outputs[1].ingredientReserve.iron_ingot==3 and memory.get('__transfer')==nil and memory.get('metal_batch')==nil")),"other request/custody changed");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_LOG)==64&&WayfolkTests.stored(h,wood,Items.OAK_PLANKS)==32,"unrelated wood spent");
            org.slf4j.LoggerFactory.getLogger("WayfolkSmeltAvailability").info("PASS actual homestead menu->furnace: known plain8 offered despite unobserved remote, existing1+new8 stored9, reserved raw4/ingot3 and named raw2/ingot3/sharedraw3/coal1/tool intact, input-transfer cold resume; no real-model or main mining acceptance");
            finished[0]=true;WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static String point(BlockPos p) {return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";}
    private static ItemStack named(Item i,int n,String text) {var s=new ItemStack(i,n);s.setHoverName(Component.literal(text));return s;}
    private static int plain(String n,Item i) {int c=0;for(var s:Folks.get(n).getInventory().items) if(s.is(i)&&!s.hasTag()) c+=s.getCount();return c;}
    private static int custom(String n,Item i) {int c=0;for(var s:Folks.get(n).getInventory().items) if(s.is(i)&&s.hasCustomHoverName()) c+=s.getCount();return c;}
}
