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
@GameTestHolder("wayfolk_smelt_wood_fuel")
@PrefixGameTestTemplate(false)
public class SmeltWoodFuelTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void knownSharedIronBypassesUnknownSourceWithProtectedStock(GameTestHelper h) throws Exception {
        runFuelCase(h,false);
    }
    static void runFuelCase(GameTestHelper h,boolean logs) throws Exception {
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
        BlockPos wood=new BlockPos(3,1,3);
        h.setBlock(wood,Blocks.CHEST);
        var woodSource=(ChestBlockEntity)h.getBlockEntity(wood);
        Item woodItem=logs?Items.OAK_LOG:Items.OAK_PLANKS;
        woodSource.setItem(0,named(woodItem,1,"Preserve shared named wood"));
        woodSource.setItem(1,new ItemStack(woodItem,logs?2:6));
        ((FurnaceBlockEntity)h.getBlockEntity(oven)).setItem(2,new ItemStack(Items.IRON_INGOT));
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        production += """
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.smelt_iron)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'smelt_iron',{})
                on_agent_reply(key,{text=''})
              end
              if memory.get('fixture_ready') then normalUpdate() end
            end
            function fixtureSmelt()
              for _,r in ipairs(memory.get('requests') or {}) do
                if r.kind=='smelt_iron' then return r end
              end
            end
            """;
        final String policy=production;
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),policy);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,named(Items.RAW_IRON,2,"Preserve personal ore"));
        bot.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,4));
        bot.getInventory().setItem(2,named(Items.IRON_INGOT,3,"Preserve personal ingots"));
        bot.getInventory().setItem(3,new ItemStack(Items.IRON_INGOT,3));
        bot.getInventory().setItem(4,named(Items.COAL,1,"Preserve personal fuel"));
        if(logs) {
            bot.getInventory().setItem(5,named(Items.OAK_LOG,1,"Preserve personal named log"));
            bot.getInventory().setItem(7,named(Items.OAK_PLANKS,2,"Preserve personal named planks"));
        }
        bot.getInventory().setItem(6,new ItemStack(Items.STONE_PICKAXE));
        var owner=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"SmeltCheck"));
        owner.server.getPlayerList().placeNewPlayer(new FolkConnection(),owner);
        Vec3 at=h.absoluteVec(new Vec3(3.5,1,5.5));owner.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String recipient=owner.getUUID().toString();
        BlockPos origin=h.absolutePos(BlockPos.ZERO),f=h.absolutePos(oven);
        String setup=WayfolkTests.legacyChestHint(h,"metals",near)+WayfolkTests.legacyChestHint(h,"metals",far)+WayfolkTests.legacyChestHint(h,"wood",wood)+
            "memory.set('house',{wood='oak'});memory.set('furnace',"+point(f)+");"+
            "local due=tick+100000;local wall=wallClock()+5000;memory.set('request_sequence',0);memory.set('requests',{{id=900,kind='mine_ore',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='00000000-0000-0000-0000-000000000043',sender='Bob',item='raw_iron',family='iron',unit='items',count=4,minedBlocks=4,yield={raw_iron=4},stored={},original={},target={x="+(origin.getX()+5.5)+",y="+(origin.getY()+1)+",z="+(origin.getZ()+5.5)+"}},"+
            "{id=901,kind='craft',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wall,recipient='00000000-0000-0000-0000-000000000043',sender='Bob',outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={iron_ingot=3}}}}});memory.set('fixture_ready',true)";
        boolean[] configured={false},finished={false};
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
            String operation=WayfolkTests.lua(name,"local r=memory.get('__transfer');return r and r.handler=='metal' and r.payload.operation or ''");
            if(logs&&!restarted.contains("conversion")&&plain(name,Items.OAK_PLANKS)>=8&&
                    WayfolkTests.stored(h,oven,Items.RAW_IRON)==0&&
                    "true".equals(WayfolkTests.lua(name,"memory.get('metal_batch')==nil"))) {
                restarted.add("conversion");
                ReloadCoordinator.stop();Folks.attach(h.getLevel().getServer());ReloadCoordinator.start();
                h.assertTrue(dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy).isEmpty(),"restore after actual wood conversion");return;
            }
            boolean applied=switch(operation) {
                case "load" -> WayfolkTests.stored(h,oven,Items.RAW_IRON)>0;
                case "fuel" -> plain(name,Items.OAK_PLANKS)<6;
                case "collect" -> WayfolkTests.count(name,Items.IRON_INGOT)>6;
                case "store" -> WayfolkTests.stored(h,near,Items.IRON_INGOT)
                    + WayfolkTests.stored(h,wood,Items.IRON_INGOT)>1;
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
            if(state.equals("blocked") && !delivered.equals("8")) {
                org.slf4j.LoggerFactory.getLogger("WayfolkSmeltWoodFuel").info("blocked wood custody: conversion={}, sharedNamed={}, sharedPlain={}, carriedNamedLogs={}, carriedNamedPlanks={}, delivered={}",logs,woodSource.getItem(0).getCount(),woodSource.getItem(1).getCount(),custom(name,Items.OAK_LOG),custom(name,Items.OAK_PLANKS),delivered);
                h.fail("smelt blocked before useful batch: "+WayfolkTests.lua(name,"fixtureSmelt().error"));
            }
            if(!state.equals("done")) return;
            h.assertTrue(delivered.equals("8"), "accepted request finished without delivering eight new ingots");
            h.assertTrue(restarted.containsAll(Set.of("load","fuel","collect","store")),"not all four owned transfer boundaries restarted");
            int nearIngots = WayfolkTests.stored(h, near, Items.IRON_INGOT);
            int woodIngots = WayfolkTests.stored(h, wood, Items.IRON_INGOT);
            h.assertTrue(nearIngots + woodIngots == 9, "expected one existing and eight newly smelted ingots in loaded storage");
            String destination = WayfolkTests.lua(name, "local d=fixtureSmelt().destination;return d.x..','..d.y..','..d.z");
            BlockPos stocked = h.absolutePos(nearIngots >= 8 ? near : wood);
            h.assertTrue(destination.equals(stocked.getX() + "," + stocked.getY() + "," + stocked.getZ())
                && Math.max(nearIngots, woodIngots) >= 8, "receipt does not name the physical destination of the eight ingots");
            h.assertTrue(plain(name,Items.RAW_IRON)==4 && custom(name,Items.RAW_IRON)==2,"mining reserve or named ore consumed");
            var protectedOre=((ChestBlockEntity)h.getBlockEntity(near)).getItem(0);
            h.assertTrue(protectedOre.is(Items.RAW_IRON) && protectedOre.getCount()==3 && protectedOre.hasCustomHoverName() && protectedOre.getHoverName().getString().equals("Preserve shared named ore"),"named shared ore moved or changed");
            h.assertTrue(WayfolkTests.stored(h,near,Items.RAW_IRON)==3,"ordinary shared input not actually consumed or extra ore created");
            h.assertTrue(plain(name,Items.IRON_INGOT)==3 && custom(name,Items.IRON_INGOT)==3,"other ingredient reserve or named ingots moved");
            h.assertTrue(custom(name,Items.COAL)==1 && plain(name,Items.COAL)==0 && WayfolkTests.count(name,Items.STONE_PICKAXE)==1,"custom fuel/tool or actual plain fuel consumption changed");
            h.assertTrue(ItemStack.matches(woodSource.getItem(0), named(woodItem, 1, "Preserve shared named wood"))
                && WayfolkTests.stored(h, wood, woodItem) == 1,
                "shared named wood moved or ordinary wood was not consumed");
            if(logs) {
                h.assertTrue(restarted.contains("conversion"),"new fuel before batch creation not cold-restored");
                h.assertTrue(custom(name,Items.OAK_LOG)==1&&custom(name,Items.OAK_PLANKS)==2,"personal named conversion stock changed");
                h.assertTrue(plain(name,Items.OAK_PLANKS)==2,"actual2logs->8planks minus6fuel remainder not conserved");
            }
            h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0 && WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0,"furnace input/output not settled");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=fixtureSmelt();local a,b;for _,q in ipairs(memory.get('requests')) do if q.id==900 then a=q elseif q.id==901 then b=q end end;return r.recipient=='"+recipient+"' and r.id==1 and a.status=='blocked' and a.count==4 and a.yield.raw_iron==4 and (a.stored.raw_iron or 0)==0 and a.recipient=='00000000-0000-0000-0000-000000000043' and a.retryClockTick==a.retryAt and a.retryClock>wallClock() and b.status=='blocked' and b.retryClockTick==b.retryAt and b.retryClock>wallClock() and b.outputs[1].delivered==0 and b.outputs[1].ingredientReserve.iron_ingot==3 and memory.get('metal_batch')==nil and memory.get('__transfer')==nil")),"private/other-receipt custody or final transfer changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkSmeltWoodFuel").info("PASS real ordinary wood-fuel smelt: conversion={}, plain8 input+plain6plank fuel consumed, shared/personal named wood preserved; old1+new8 stored9/delivered8, mining/ingredient/custom custody and four cold transfers preserved; no main mining claim",logs);
            finished[0]=true;owner.server.getPlayerList().remove(owner);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static ItemStack named(Item item,int count,String text) {var s=new ItemStack(item,count);s.setHoverName(Component.literal(text));return s;}
    private static String point(BlockPos p) {return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";}
    private static int plain(String name,Item item) {int n=0;for(var s:Folks.get(name).getInventory().items) if(s.is(item)&&!s.hasTag()) n+=s.getCount();return n;}
    private static int custom(String name,Item item) {int n=0;for(var s:Folks.get(name).getInventory().items) if(s.is(item)&&s.hasCustomHoverName()) n+=s.getCount();return n;}
}
