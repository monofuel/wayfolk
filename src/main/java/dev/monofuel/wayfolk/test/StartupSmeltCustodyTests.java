package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.Set;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.entity.FurnaceBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled interpretation; ordinary private command/executor and real furnace. */
@GameTestHolder("wayfolk_smelt_startup_custody")
@PrefixGameTestTemplate(false)
public class StartupSmeltCustodyTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void initialOutputWithdrawalRetainsItsStorageObligationAcrossColdStart(GameTestHelper h) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("smelting proof requires its isolated world");
        WayfolkTests.floor(h);
        for(int x=16;x<64;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        // A real remembered source, outside observation and sealed beyond reach.
        for(int x=35;x<=45;x++) for(int z=3;z<=13;z++) for(int y=1;y<=6;y++)
            if(x==35||x==45||z==3||z==13||y==6) h.setBlock(x,y,z,Blocks.BEDROCK);
        BlockPos near=new BlockPos(5,1,3),far=new BlockPos(40,1,8),oven=new BlockPos(6,1,4);
        h.setBlock(near,Blocks.CHEST);h.setBlock(far,Blocks.CHEST);h.setBlock(oven,Blocks.FURNACE);
        var source=(ChestBlockEntity)h.getBlockEntity(near);
        source.setItem(0,named(Items.RAW_IRON,3,"Preserve shared named ore"));
        source.setItem(1,new ItemStack(Items.RAW_IRON,8));
        ((FurnaceBlockEntity)h.getBlockEntity(oven)).setItem(2,new ItemStack(Items.IRON_INGOT));
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        production+="\nlocal normalUpdate=update;function update() if memory.get('fixture_ready') then normalUpdate() end end\n"+
            "decide=function(key) fixtureDecision=key;return true end\n"+
            "function fixtureSmelt() for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='smelt_iron' then return r end end end\n";
        final String policy=production;
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),policy);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,named(Items.RAW_IRON,2,"Preserve personal ore"));
        bot.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,4));
        bot.getInventory().setItem(2,named(Items.IRON_INGOT,3,"Preserve personal ingots"));
        bot.getInventory().setItem(3,new ItemStack(Items.IRON_INGOT,3));
        bot.getInventory().setItem(4,named(Items.COAL,1,"Preserve personal fuel"));
        bot.getInventory().setItem(5,new ItemStack(Items.COAL));
        bot.getInventory().setItem(6,new ItemStack(Items.STONE_PICKAXE));
        var owner=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"SmeltCheck"));
        owner.server.getPlayerList().placeNewPlayer(new FolkConnection(),owner);
        Vec3 at=h.absoluteVec(new Vec3(3.5,1,5.5));owner.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String recipient=owner.getUUID().toString();
        BlockPos origin=h.absolutePos(BlockPos.ZERO),f=h.absolutePos(oven);
        String setup=WayfolkTests.chestRegistration(h,"metals",near)+WayfolkTests.chestRegistration(h,"metals",far)+
            "on_decision('intent','stay');memory.set('house',{wood='oak'});memory.set('furnace',"+point(f)+");"+
            "local due=tick+100000;local wall=wallClock()+5000;memory.set('request_sequence',0);memory.set('requests',{{id=900,kind='mine_ore',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='00000000-0000-0000-0000-000000000043',sender='Bob',item='raw_iron',family='iron',unit='items',count=4,minedBlocks=4,yield={raw_iron=4},stored={},original={},target={x="+(origin.getX()+5.5)+",y="+(origin.getY()+1)+",z="+(origin.getZ()+5.5)+"}},"+
            "{id=901,kind='craft',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='00000000-0000-0000-0000-000000000043',sender='Bob',outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={iron_ingot=3}}}}});memory.set('fixture_ready',true)";
        boolean[] configured={false},routed={false},interpreted={false},finished={false};
        Set<String> restarted=new HashSet<>();
        h.onEachTick(()->{
            if(finished[0]) return;
            String snapshot=WayfolkTests.lua(name,"tick");
            if(snapshot.startsWith("error:")) return; // normal first snapshot after native restart
            if(!configured[0]) {
                String result=WayfolkTests.lua(name,setup);
                h.assertTrue(!result.startsWith("error:"),"initial setup: "+result);
                configured[0]=true;
                owner.server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),"tell "+name+" please smelt the iron");
                return;
            }
            if(!routed[0]) {
                String key=WayfolkTests.lua(name,"local p=memory.get('pending_chats') or {};return p[1] and p[1].key or ''");
                if(!key.startsWith("intent:")) return;
                WayfolkTests.lua(name,"on_decision('"+key.replace("intent:","chat_route:")+"','task')");
                routed[0]=true;return;
            }
            if(!interpreted[0]) {
                String key=WayfolkTests.lua(name,"local p=memory.get('pending_chats') or {};return p[1] and p[1].key or ''");
                if(!key.startsWith("intent:")) return;
                WayfolkTests.lua(name,"on_decision('"+key+"','smelt_iron')");
                interpreted[0]=true;return;
            }
            boolean initialOutputApplied=!restarted.contains("startup") && WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0 &&
                WayfolkTests.stored(h,oven,Items.RAW_IRON)==0 && plain(name,Items.IRON_INGOT)==4;
            String operation=initialOutputApplied?"startup":WayfolkTests.lua(name,"local r=memory.get('__transfer');return r and r.handler=='metal' and r.payload.operation or ''");
            boolean applied=switch(operation) {
                case "startup" -> true;
                case "load" -> WayfolkTests.stored(h,oven,Items.RAW_IRON)>0;
                case "fuel" -> plain(name,Items.COAL)==0;
                case "collect" -> WayfolkTests.count(name,Items.IRON_INGOT)>6;
                case "store" -> WayfolkTests.stored(h,near,Items.IRON_INGOT)>1;
                default -> false;
            };
            if(applied && restarted.add(operation)) {
                ReloadCoordinator.stop();Folks.attach(h.getLevel().getServer());ReloadCoordinator.start();
                String result=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy);
                h.assertTrue(result.isEmpty(),"restore policy: "+result);
                return; // no pre-snapshot marker write
            }
            String state=WayfolkTests.lua(name,"local r=fixtureSmelt();return r and r.status or 'pending'");
            String delivered=WayfolkTests.lua(name,"local r=fixtureSmelt();return r and r.delivered or 0");
            if(state.equals("blocked") && !delivered.equals("8")) h.fail("smelt blocked before useful batch: "+WayfolkTests.lua(name,"fixtureSmelt().error"));
            if(!state.equals("blocked") || !delivered.equals("8")) return;
            org.slf4j.LoggerFactory.getLogger("WayfolkStartupSmeltCustody").info("startup contrast: restarts={}, stored={}, newlyDelivered={}, carriedPlainIngot={}, furnaceOutput={}",restarted,WayfolkTests.stored(h,near,Items.IRON_INGOT),delivered,plain(name,Items.IRON_INGOT),WayfolkTests.stored(h,oven,Items.IRON_INGOT));
            h.assertTrue(restarted.containsAll(Set.of("startup","load","fuel","collect","store")),"startup plus owned transfer boundaries not actually restarted");
            h.assertTrue(WayfolkTests.stored(h,near,Items.IRON_INGOT)==9,"expected1existing+8new stored, separate from delivered8");
            h.assertTrue(plain(name,Items.RAW_IRON)==4 && custom(name,Items.RAW_IRON)==2,"mining reserve or named ore consumed");
            var protectedOre=((ChestBlockEntity)h.getBlockEntity(near)).getItem(0);
            h.assertTrue(protectedOre.is(Items.RAW_IRON) && protectedOre.getCount()==3 && protectedOre.hasCustomHoverName() && protectedOre.getHoverName().getString().equals("Preserve shared named ore"),"named shared ore moved or changed");
            h.assertTrue(WayfolkTests.stored(h,near,Items.RAW_IRON)==3,"ordinary shared input not actually consumed or extra ore created");
            h.assertTrue(plain(name,Items.IRON_INGOT)==3 && custom(name,Items.IRON_INGOT)==3,"other ingredient reserve or named ingots moved");
            h.assertTrue(custom(name,Items.COAL)==1 && plain(name,Items.COAL)==0 && WayfolkTests.count(name,Items.STONE_PICKAXE)==1,"custom fuel/tool or actual plain fuel consumption changed");
            h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0 && WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0,"furnace input/output not settled");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=fixtureSmelt();local a,b;for _,q in ipairs(memory.get('requests')) do if q.id==900 then a=q elseif q.id==901 then b=q end end;return r.recipient=='"+recipient+"' and r.id==1 and a.status=='blocked' and a.count==4 and a.yield.raw_iron==4 and (a.stored.raw_iron or 0)==0 and a.recipient=='00000000-0000-0000-0000-000000000043' and a.retryClockTick==a.retryAt and a.retryClock>wallClock() and b.status=='blocked' and b.retryClockTick==b.retryAt and b.retryClock>wallClock() and b.outputs[1].delivered==0 and b.outputs[1].ingredientReserve.iron_ingot==3 and memory.get('metal_batch')==nil and memory.get('__transfer')==nil")),"private/other-receipt custody or final transfer changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkStartupSmeltCustody").info("PASS real startup custody: existing1+new8stored9/delivered8, startup-withdraw plus four owned transfer restarts; named/shared/reserved supplies and private receipts preserved; no main mining claim");
            finished[0]=true;owner.server.getPlayerList().remove(owner);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static ItemStack named(Item item,int count,String text) {var s=new ItemStack(item,count);s.setHoverName(Component.literal(text));return s;}
    private static String point(BlockPos p) {return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";}
    private static int plain(String name,Item item) {int n=0;for(var s:Folks.get(name).getInventory().items) if(s.is(item)&&!s.hasTag()) n+=s.getCount();return n;}
    private static int custom(String name,Item item) {int n=0;for(var s:Folks.get(name).getInventory().items) if(s.is(item)&&s.hasCustomHoverName()) n+=s.getCount();return n;}
}
