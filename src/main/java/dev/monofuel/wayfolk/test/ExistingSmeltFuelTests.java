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
@GameTestHolder("wayfolk_smelt_existing_fuel")
@PrefixGameTestTemplate(false)
public class ExistingSmeltFuelTests {
    @GameTest(template="empty64x16",timeoutTicks=10000)
    public static void knownSharedIronBypassesUnknownSourceWithProtectedStock(GameTestHelper h) throws Exception {
        runFuelCase(h,false);
    }
    static void runFuelCase(GameTestHelper h,boolean protectedFuel) throws Exception {
        runFuelCase(h,protectedFuel,false);
    }
    static void runFuelCase(GameTestHelper h,boolean protectedFuel,boolean existingHeat) throws Exception {
        runFuelCase(h,protectedFuel,existingHeat,false);
    }
    static void runFuelCase(GameTestHelper h,boolean protectedFuel,boolean existingHeat,boolean legacyRecovery) throws Exception {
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
        source.setItem(2,named(Items.COAL,1,"Preserve shared named fuel"));
        source.setItem(3,new ItemStack(Items.COAL));
        BlockPos wood=new BlockPos(3,1,3);h.setBlock(wood,Blocks.CHEST);
        ((ChestBlockEntity)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,6));
        ((FurnaceBlockEntity)h.getBlockEntity(oven)).setItem(2,new ItemStack(Items.IRON_INGOT));
        ((FurnaceBlockEntity)h.getBlockEntity(oven)).setItem(1,protectedFuel?named(Items.COAL,1,"Preserve loaded named fuel"):new ItemStack(Items.OAK_PLANKS,2));
        if(existingHeat) {
            var preheat=(FurnaceBlockEntity)h.getBlockEntity(oven);
            preheat.setItem(2,ItemStack.EMPTY);
            preheat.setItem(0,new ItemStack(Items.RAW_IRON));
            preheat.setItem(1,new ItemStack(legacyRecovery?Items.BLAZE_ROD:Items.LAVA_BUCKET));
        }
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        if(legacyRecovery) {
            try(var in=ExistingSmeltFuelTests.class.getResourceAsStream("/wayfolk/fixtures/r67-metal-refill.lua")) {
                if(in==null) throw new IllegalStateException("missing retained old refill source");
                String oldRefill=new String(in.readAllBytes(),java.nio.charset.StandardCharsets.UTF_8);
                production+="\nif not memory.get('fixture_legacy_resumed') then storage.metalHeatSufficient=function() return false end\n"+oldRefill+"\nend\n";
            }
        }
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
        bot.getInventory().setItem(6,new ItemStack(Items.STONE_PICKAXE));
        var owner=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"SmeltCheck"));
        owner.server.getPlayerList().placeNewPlayer(new FolkConnection(),owner);
        Vec3 at=h.absoluteVec(new Vec3(3.5,1,5.5));owner.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String recipient=owner.getUUID().toString();
        BlockPos origin=h.absolutePos(BlockPos.ZERO),f=h.absolutePos(oven);
        String setup=WayfolkTests.chestRegistration(h,"metals",near)+WayfolkTests.chestRegistration(h,"metals",far)+WayfolkTests.chestRegistration(h,"wood",wood)+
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
                // Real vanilla preheating, not an invented BurnTime or task result.
                // Its first ingot is old output, outside the requested eight.
                if(existingHeat && (WayfolkTests.stored(h,oven,Items.RAW_IRON)>0 || WayfolkTests.stored(h,oven,Items.IRON_INGOT)!=1)) return;
                if(legacyRecovery) ((FurnaceBlockEntity)h.getBlockEntity(oven)).setItem(1,new ItemStack(Items.OAK_PLANKS,2));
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
            String state=WayfolkTests.lua(name,"local r=fixtureSmelt();return r and r.status or 'pending'");
            String delivered=WayfolkTests.lua(name,"local r=fixtureSmelt();return r and r.delivered or 0");
            if(legacyRecovery && !restarted.contains("legacy-cooked") && WayfolkTests.stored(h,oven,Items.IRON_INGOT)==8) {
                h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0&&WayfolkTests.stored(h,oven,Items.OAK_PLANKS)==2,"legacy actual cooked/unused-fuel state not reached");
                int heat=((FurnaceBlockEntity)h.getBlockEntity(oven)).saveWithFullMetadata().getShort("BurnTime");
                h.assertTrue(heat>=0&&heat<1000,"fixture still has enough whole-batch heat: "+heat);
                String held=WayfolkTests.lua(name,"local b=memory.get('metal_batch');assert(b and b.remaining==8 and b.inputRemaining==0 and b.fuelRemaining==1 and b.collected==0 and fixtureSmelt().delivered==0);memory.set('fixture_legacy_resumed',true);return true");
                h.assertTrue(held.equals("true"),"legacy owned obligation not retained: "+held);
                restarted.add("legacy-cooked");
                ReloadCoordinator.stop();Folks.attach(h.getLevel().getServer());ReloadCoordinator.start();
                String result=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy);
                h.assertTrue(result.isEmpty(),"legacy restore policy: "+result);
                return;
            }
            if(protectedFuel) {
                var loaded=((FurnaceBlockEntity)h.getBlockEntity(oven)).getItem(1);
                if(loaded.isEmpty()||!delivered.equals("0")) {
                    org.slf4j.LoggerFactory.getLogger("WayfolkExistingFuel").info("unsafe loaded fuel: namedRemaining={}, rawInFurnace={}, delivered={}",loaded.getCount(),WayfolkTests.stored(h,oven,Items.RAW_IRON),delivered);
                    h.fail("loading supplied ore consumed protected furnace fuel");return;
                }
                if(!state.equals("blocked")) return;
                String reason=WayfolkTests.lua(name,"fixtureSmelt().error");
                h.assertTrue(reason.contains("fuel")&&(reason.contains("custom")||reason.contains("named")||reason.contains("protected")),"wrong protected-fuel blocker: "+reason);
                h.assertTrue(loaded.is(Items.COAL)&&loaded.getCount()==1&&loaded.hasCustomHoverName(),"loaded named fuel changed");
                h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0,"ore loaded before protected-fuel preflight");
                h.assertTrue(WayfolkTests.stored(h,near,Items.RAW_IRON)+WayfolkTests.count(name,Items.RAW_IRON)==17,"raw supply or other mining reserve lost");
                h.assertTrue(custom(name,Items.RAW_IRON)==2&&source.getItem(0).getCount()==3,"other custom ore changed");
                h.assertTrue(WayfolkTests.stored(h,near,Items.IRON_INGOT)+WayfolkTests.stored(h,oven,Items.IRON_INGOT)==1,"old output lost or new delivery invented");
                org.slf4j.LoggerFactory.getLogger("WayfolkExistingFuel").info("PASS protected loaded fuel preflight: namedcoal1 remains, no raw input/new delivery, actual17raw and old1output conserved, private request retained");
                finished[0]=true;owner.server.getPlayerList().remove(owner);WayfolkTests.despawn(h,name);h.succeed();return;
            }
            String operation=WayfolkTests.lua(name,"local r=memory.get('__transfer');return r and r.handler=='metal' and r.payload.operation or ''");
            boolean applied=switch(operation) {
                case "load" -> WayfolkTests.stored(h,oven,Items.RAW_IRON)>0;
                case "fuel" -> fuelApplied(name);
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
            if(state.equals("blocked") && !delivered.equals("8")) {
                org.slf4j.LoggerFactory.getLogger("WayfolkExistingFuel").info("partial-fuel blocked: loadedPlanks={}, loadedCoal={}, carriedCoal={}, input={}, output={}, delivered={}",WayfolkTests.stored(h,oven,Items.OAK_PLANKS),WayfolkTests.stored(h,oven,Items.COAL),plain(name,Items.COAL),WayfolkTests.stored(h,oven,Items.RAW_IRON),WayfolkTests.stored(h,oven,Items.IRON_INGOT),delivered);
                h.fail("smelt blocked before useful batch: "+WayfolkTests.lua(name,"fixtureSmelt().error"));
            }
            if(!state.equals("blocked") || !delivered.equals("8")) return;
            h.assertTrue(restarted.containsAll(existingHeat?Set.of("load","collect","store"):Set.of("load","fuel","collect","store")),"owned transfer boundaries not restarted");
            if(existingHeat&&!legacyRecovery) {
                h.assertTrue(WayfolkTests.stored(h,oven,Items.BUCKET)==1,"lava fuel bucket remainder lost");
                h.assertTrue(source.getItem(3).is(Items.COAL)&&source.getItem(3).getCount()==1,"existing sufficient heat fetched extra coal");
                h.assertTrue(!restarted.contains("fuel"),"existing heat unexpectedly required new fuel");
            }
            if(legacyRecovery) {
                h.assertTrue(restarted.contains("legacy-cooked")&&!restarted.contains("fuel"),"legacy cooked handoff or unnecessary refill changed");
                h.assertTrue(WayfolkTests.stored(h,oven,Items.OAK_PLANKS)==2&&plain(name,Items.COAL)==1,"unused legacy fuel was consumed");
                h.assertTrue(source.getItem(3).isEmpty(),"planned legacy coal custody changed");
            }
            h.assertTrue(WayfolkTests.stored(h,near,Items.IRON_INGOT)==9,"expected1existing+8new stored, separate from delivered8");
            h.assertTrue(plain(name,Items.RAW_IRON)==4 && custom(name,Items.RAW_IRON)==2,"mining reserve or named ore consumed");
            var protectedOre=((ChestBlockEntity)h.getBlockEntity(near)).getItem(0);
            h.assertTrue(protectedOre.is(Items.RAW_IRON) && protectedOre.getCount()==3 && protectedOre.hasCustomHoverName() && protectedOre.getHoverName().getString().equals("Preserve shared named ore"),"named shared ore moved or changed");
            h.assertTrue(WayfolkTests.stored(h,near,Items.RAW_IRON)==3,"ordinary shared input not actually consumed or extra ore created");
            h.assertTrue(plain(name,Items.IRON_INGOT)==3 && custom(name,Items.IRON_INGOT)==3,"other ingredient reserve or named ingots moved");
            h.assertTrue(custom(name,Items.COAL)==1 && plain(name,Items.COAL)==(legacyRecovery?1:0) && WayfolkTests.count(name,Items.STONE_PICKAXE)==1,"custom fuel/tool or actual plain fuel consumption changed");
            h.assertTrue(source.getItem(2).is(Items.COAL)&&source.getItem(2).getCount()==1&&source.getItem(2).hasCustomHoverName(),"shared named coal moved");
            h.assertTrue(WayfolkTests.stored(h,oven,Items.RAW_IRON)==0 && WayfolkTests.stored(h,oven,Items.IRON_INGOT)==0,"furnace input/output not settled");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=fixtureSmelt();local a,b;for _,q in ipairs(memory.get('requests')) do if q.id==900 then a=q elseif q.id==901 then b=q end end;return r.recipient=='"+recipient+"' and r.id==1 and a.status=='blocked' and a.count==4 and a.yield.raw_iron==4 and (a.stored.raw_iron or 0)==0 and a.recipient=='00000000-0000-0000-0000-000000000043' and a.retryClockTick==a.retryAt and a.retryClock>wallClock() and b.status=='blocked' and b.retryClockTick==b.retryAt and b.retryClock>wallClock() and b.outputs[1].delivered==0 and b.outputs[1].ingredientReserve.iron_ingot==3 and memory.get('metal_batch')==nil and memory.get('__transfer')==nil")),"private/other-receipt custody or final transfer changed");
            if(!existingHeat) org.slf4j.LoggerFactory.getLogger("WayfolkExistingFuel").info("PASS partial loaded ordinary fuel: actual8raw smelted/old1+new8stored9delivered8 without first-attempt blockage; named/reserved/private custody and four transfer restarts preserved");
            if(existingHeat&&!legacyRecovery) org.slf4j.LoggerFactory.getLogger("WayfolkExistingFuel").info("PASS actual vanilla lava preheat: old1+new8stored9delivered8, bucket1 retained, sparecoal1 unchanged, three owned transfer restarts/private custody");
            if(legacyRecovery) org.slf4j.LoggerFactory.getLogger("WayfolkExistingFuel").info("PASS actual cooked legacy cold-resume: old1+new8stored9delivered8, plainplanks2+plannedcoal1 untouched, load/collect/store+fully-cooked cold boundaries/private custody");
            finished[0]=true;owner.server.getPlayerList().remove(owner);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static ItemStack named(Item item,int count,String text) {var s=new ItemStack(item,count);s.setHoverName(Component.literal(text));return s;}
    private static boolean fuelApplied(String name) {
        String id=WayfolkTests.lua(name,"local t=memory.get('__transfer');return t and t.item or ''");
        String before=WayfolkTests.lua(name,"local t=memory.get('__transfer');return t and t.beforeHave or ''");
        if(id.isEmpty()||before.isEmpty()) return false;
        var item=net.minecraft.core.registries.BuiltInRegistries.ITEM.get(new net.minecraft.resources.ResourceLocation(id));
        return WayfolkTests.count(name,item)<Integer.parseInt(before);
    }
    private static String point(BlockPos p) {return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";}
    private static int plain(String name,Item item) {int n=0;for(var s:Folks.get(name).getInventory().items) if(s.is(item)&&!s.hasTag()) n+=s.getCount();return n;}
    private static int custom(String name,Item item) {int n=0;for(var s:Folks.get(name).getInventory().items) if(s.is(item)&&s.hasCustomHoverName()) n+=s.getCount();return n;}
}
