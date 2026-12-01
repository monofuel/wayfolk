package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.*;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.*;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.item.*;
import net.minecraft.world.level.block.*;
import net.minecraft.world.level.block.entity.SignBlockEntity;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.*;

/** Owned disposable fixture: real dispatch/physics, scripted already-proven interpretation. No LLM calls. */
@GameTestHolder("wayfolk_new_owner")
@PrefixGameTestTemplate(false)
public class NewOwnerWoodTests {
    static void label(GameTestHelper h,BlockPos chest,String text) {
        var at=chest.north();
        h.setBlock(at,Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(WallSignBlock.FACING,Direction.NORTH));
        var sign=(SignBlockEntity)h.getBlockEntity(at);
        sign.setText(sign.getFrontText().setMessage(0,Component.literal(text)),true);
        sign.setChanged();
    }
    static ServerPlayer player(GameTestHelper h,String name,BlockPos at) {
        var server=h.getLevel().getServer();
        var p=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),name));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),p);
        var v=Vec3.atBottomCenterOf(h.absolutePos(at));p.teleportTo(h.getLevel(),v.x,v.y,v.z,0,0);return p;
    }
    @GameTest(template="empty64",timeoutTicks=4500,batch="new_owner_wood")
    public static void emptySecondOwnerDiscoversStorageHarvestsAndStores(GameTestHelper h) {
        run(h,0);
    }
    @GameTest(template="empty64",timeoutTicks=4500,batch="new_owner_full")
    public static void fullFirstWoodChestUsesNextSharedDestination(GameTestHelper h) { run(h,1); }
    @GameTest(template="empty64",timeoutTicks=4500,batch="new_owner_sealed")
    public static void sealedFirstWoodChestUsesNextSharedDestination(GameTestHelper h) { run(h,2); }
    @GameTest(template="empty64",timeoutTicks=4500,batch="new_owner_reload")
    public static void woodCustodySurvivesBusyStatusStopResumeAndReload(GameTestHelper h) { run(h,3); }
    @GameTest(template="empty64",timeoutTicks=1800,batch="new_owner_noaxe")
    public static void noPlainAxeBlocksBeforeFellingWithoutFiction(GameTestHelper h) { run(h,4); }
    static void run(GameTestHelper h,int variant) {
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        var wood=new BlockPos(3,1,7);var tools=new BlockPos(5,1,7);var personal=new BlockPos(8,1,12);
        var alternate=new BlockPos(7,1,7);
        var destination=variant==1 || variant==2 ? alternate : wood;
        for(var p:new BlockPos[]{wood,tools,personal}) h.setBlock(p,Blocks.CHEST);
        label(h,wood,"Wood");label(h,tools,"Tools");label(h,personal,"Wood");
        // Crowded real-base geometry: unrelated supports beside an attached
        // sign must not obscure or replace its actual chest support.
        h.setBlock(wood.north().east(),Blocks.SPRUCE_DOOR.defaultBlockState());
        h.setBlock(tools.north().east(),Blocks.SPRUCE_PLANKS);
        var privateSign=(SignBlockEntity)h.getBlockEntity(personal.north());
        privateSign.setText(privateSign.getBackText().setMessage(0,Component.literal("Private")),false);
        if(variant==1 || variant==2) {h.setBlock(alternate,Blocks.CHEST);label(h,alternate,"Wood");}
        if(variant==1) for(int i=0;i<27;i++) ((Container)h.getBlockEntity(wood)).setItem(i,new ItemStack(Items.COBBLESTONE,64));
        ((Container)h.getBlockEntity(destination)).setItem(0,new ItemStack(Items.OAK_SAPLING,6));
        var customSeed=new ItemStack(Items.OAK_SAPLING,2);customSeed.setHoverName(Component.literal("Keep named saplings"));
        ((Container)h.getBlockEntity(destination)).setItem(1,customSeed);
        var stone=new BlockPos(9,1,7);
        if(variant==6) {
            ((Container)h.getBlockEntity(wood)).setItem(2,new ItemStack(Items.OAK_PLANKS,4));
            ((Container)h.getBlockEntity(wood)).setItem(3,new ItemStack(Items.OAK_LOG,4));
            h.setBlock(stone,Blocks.CHEST);label(h,stone,"Stone & Building");
            h.setBlock(9,1,9,Blocks.CRAFTING_TABLE);
        }
        var toolBox=(Container)h.getBlockEntity(tools);if(variant!=4) toolBox.setItem(0,new ItemStack(Items.IRON_AXE));
        var custom=new ItemStack(Items.DIAMOND_AXE);custom.setHoverName(Component.literal("Preserve personal axe"));toolBox.setItem(1,custom);
        ((Container)h.getBlockEntity(personal)).setItem(0,new ItemStack(Items.DIAMOND,3));
        var sideChest=new BlockPos(11,1,6);h.setBlock(sideChest,Blocks.CHEST);
        ((Container)h.getBlockEntity(sideChest)).setItem(0,new ItemStack(Items.DIAMOND,2));
        h.setBlock(10,1,7,Blocks.STONE);h.setBlock(10,1,6,Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(WallSignBlock.FACING,Direction.NORTH));
        var elsewhere=(SignBlockEntity)h.getBlockEntity(new BlockPos(10,1,6));elsewhere.setText(elsewhere.getFrontText().setMessage(0,Component.literal("Wood")),true);
        // The standard floor is roofed underground: an unlit crop cannot
        // survive there. Keep a real lit, irrigated patch for observation.
        h.setBlock(10,1,10,Blocks.TORCH);
        h.setBlock(10,0,11,Blocks.FARMLAND.defaultBlockState().setValue(FarmBlock.MOISTURE,7));
        h.setBlock(8,0,11,Blocks.WATER);h.setBlock(9,0,11,Blocks.SAND);h.setBlock(9,1,11,Blocks.SUGAR_CANE);h.setBlock(9,2,11,Blocks.SUGAR_CANE);
        h.setBlock(12,0,3,Blocks.GRASS_BLOCK);
        for(int y=1;y<=4;y++) h.setBlock(12,y,3,Blocks.OAK_LOG);
        for(int x=11;x<=13;x++) for(int z=2;z<=4;z++) h.setBlock(x,5,z,Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT,true));
        var suffix=Long.toString(System.nanoTime()%1000000,36);
        var ownerA=player(h,"Wa"+suffix,new BlockPos(1,1,14));
        var ownerB=player(h,"Wb"+suffix,new BlockPos(14,1,14));
        var first=WayfolkTests.spawn(h,new BlockPos(1,1,12),"function update() end");
        var marker=new ItemStack(Items.IRON_PICKAXE);marker.setHoverName(Component.literal("First owner's pick"));Folks.get(first).getInventory().setItem(0,marker);
        var policy=WayfolkTests.normalPolicy("wait")+"\nlocal actualSay=say; say=function(text,...) memory.set('fixture_speech',text);local h=memory.get('fixture_speech_history') or {};h[#h+1]=text;memory.set('fixture_speech_history',h);return actualSay(text,...) end\n"+
          "decide=function(key) if key:match('^chat_route:') then on_decision(key,memory.get('fixture_choice')=='activity' and 'activity' or 'task') "+
          "elseif key:match('^intent:') then on_decision(key,memory.get('fixture_choice') or 'gather_wood',{items={},name=''}) end return true end\n";
        if(variant==6) policy+="local actualRequest=jobs.resumers.request; jobs.resumers.request=function(p,progress) memory.set('fixture_dispatched_request',p.id); return actualRequest(p,progress) end\n";
        var second=WayfolkTests.spawn(h,new BlockPos(4,1,4),policy);
        var server=h.getLevel().getServer();
        boolean[] cropReady={false},sent={false},stopped={false},sealed={false},interrupted={false},resumed={false},reload={false},askedBlocked={false};long[] stoppedAt={0};
        boolean[] craftSent={false},craftRan={false},busyAsked={false},busyAnswered={false},craftReload={false};
        boolean[] unsafeResumeChecked={false};
        int generation=ReloadCoordinator.generation();
        h.runAfterDelay(2,()->{
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+first+" "+ownerA.getGameProfile().getName())==1,"first owner assignment failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+second+" "+ownerB.getGameProfile().getName())==1,"second owner assignment failed");
        });
        h.onEachTick(()->{
            // Lighting is asynchronous. Plant only after the real torch light
            // reaches this cell, before sending any bot request. Placing wheat
            // during initial darkness causes vanilla to remove it immediately.
            if(!cropReady[0]) {
                int light=h.getLevel().getMaxLocalRawBrightness(h.absolutePos(new BlockPos(10,1,11)));
                if(light<9) {h.assertTrue(h.getTick()<200,"fixture torch lighting did not settle");return;}
                h.setBlock(10,1,11,Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE,7));
                cropReady[0]=true;return;
            }
            if(!sent[0]) {
                h.assertTrue(h.getBlockState(new BlockPos(10,1,11)).is(Blocks.WHEAT),"fixture crop did not survive before the request");
                if(!"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(second,ownerB.getUUID().toString()))) return;
                h.assertTrue(Folks.get(second).getInventory().isEmpty(),"fresh bot was given working supplies");
                h.assertTrue("true".equals(WayfolkTests.lua(second,"memory.get('storage')==nil and memory.get('chest')==nil")),"fixture seeded private storage knowledge");
                if(variant==3 || variant==6) {
                    Folks.get(second).getInventory().setItem(4,new ItemStack(Items.OAK_LOG,3));
                    var privateLogs=new ItemStack(Items.OAK_LOG,2);privateLogs.setHoverName(Component.literal("Keep named logs"));Folks.get(second).getInventory().setItem(5,privateLogs);
                }
                sent[0]=true;
                ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" please gather some trees",ownerB.getUUID().toString());
                return;
            }
            String state=WayfolkTests.lua(second,"local r=memory.get('requests') or {};return r[1] and r[1].status or 'none'");
            if(variant==2 && !sealed[0] && "true".equals(WayfolkTests.lua(second,"#storage.chests('wood')==2"))) {
                for(var d:Direction.Plane.HORIZONTAL) h.setBlock(wood.relative(d),Blocks.BEDROCK);
                h.setBlock(wood.above(),Blocks.BEDROCK);sealed[0]=true;
            }
            if(variant==4 && state.equals("blocked")) {
                h.assertTrue("true".equals(WayfolkTests.lua(second,"memory.get('requests')[1].error:find('usable axe',1,true)~=nil")),"wrong missing-tool reason");
                if(!askedBlocked[0]) {WayfolkTests.lua(second,"memory.set('fixture_choice','activity')");ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" what are you doing?",ownerB.getUUID().toString());askedBlocked[0]=true;return;}
                if(!"true".equals(WayfolkTests.lua(second,"(memory.get('fixture_speech') or ''):find('usable axe',1,true)~=nil"))) return;
                h.assertTrue(WayfolkTests.stored(h,destination,Items.OAK_SAPLING)==8 && h.getBlockState(new BlockPos(12,1,3)).is(Blocks.OAK_LOG),"missing-tool preflight spent saplings or cut a tree");
                server.getPlayerList().remove(ownerA);server.getPlayerList().remove(ownerB);WayfolkTests.despawn(h,first);WayfolkTests.despawn(h,second);h.succeed();return;
            }
            if(state.equals("blocked")) h.fail("normal fresh-owner wood blocked: "+WayfolkTests.lua(second,"memory.get('requests')[1].error"));
            if((variant==3 || variant==6) && !interrupted[0] && WayfolkTests.count(second,Items.OAK_LOG)>5) {
                WayfolkTests.lua(second,"memory.set('fixture_choice','stay')");ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" stop here",ownerB.getUUID().toString());
                interrupted[0]=true;stoppedAt[0]=h.getTick();return;
            }
            if((variant==3 || variant==6) && interrupted[0] && !resumed[0]) {
                if(h.getTick()-stoppedAt[0]<5) return;
                h.assertTrue("stay".equals(WayfolkTests.lua(second,"memory.get('mode')")),"mid-harvest stop failed");
                WayfolkTests.lua(second,"memory.set('fixture_choice','gather_wood')");ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" continue the same wood work",ownerB.getUUID().toString());
                resumed[0]=true;return;
            }
            if((variant==3 || variant==6) && resumed[0] && !reload[0]) {
                if(!"request".equals(WayfolkTests.lua(second,"tasks.current()"))) return;
                if(variant==6) {
                    h.assertTrue("harvesting".equals(WayfolkTests.lua(second,"memory.get('requests')[1].wood.phase")),"fixture missed unfinished harvest before queued craft/reload");
                    if(!craftSent[0]) {
                        WayfolkTests.lua(second,"memory.set('fixture_choice','craft_items'); decide=function(key) local c=memory.get('fixture_choice'); if key:match('^chat_route:') then on_decision(key,c=='activity' and 'activity' or 'task') elseif key:match('^intent:') then on_decision(key,c,{items=c=='craft_items' and {{item='chest',count=2},{item='stick',count=8}} or {},name=''}) end return true end");
                        ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" please craft two chests and eight sticks and put them in shared storage",ownerB.getUUID().toString());
                        craftSent[0]=true;return;
                    }
                    if(!"true".equals(WayfolkTests.lua(second,"local r=memory.get('requests');return r[2] and r[2].status=='queued'"))) return;
                    WayfolkTests.lua(second,"memory.set('fixture_dispatched_request',nil)");
                }
                ReloadCoordinator.request("lua");reload[0]=true;return;
            }
            if(variant==6 && reload[0] && ReloadCoordinator.generation()>generation) {
                if(!unsafeResumeChecked[0]) {
                    if("true".equals(WayfolkTests.lua(second,"memory.get('fixture_dispatched_request')==nil"))) return;
                    h.assertTrue("true".equals(WayfolkTests.lua(second,"local r=memory.get('requests');return memory.get('fixture_dispatched_request')==r[1].id and r[1].wood.phase=='harvesting' and r[2].status=='queued'")),"reload bypassed unfinished wood checkpoint for queued craft");
                    unsafeResumeChecked[0]=true;
                }
                if(craftSent[0] && "true".equals(WayfolkTests.lua(second,"local r=memory.get('requests');local j=memory.get('__job');return r[2] and r[2].status=='working' and j and j.kind=='request' and j.payload.id==r[2].id"))) {
                    craftRan[0]=true;
                    if(!busyAsked[0]) {
                        WayfolkTests.lua(second,"memory.set('fixture_choice','activity');memory.set('fixture_speech',nil)");
                        ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" what are you doing right now?",ownerB.getUUID().toString());
                        busyAsked[0]=true;return;
                    }
                    if("true".equals(WayfolkTests.lua(second,"local s=memory.get('fixture_speech') or '';return s:find(\"I'm working on\",1,true)~=nil and s:find('chest',1,true)~=nil and s:find('stick',1,true)~=nil"))) busyAnswered[0]=true;
                    if(!craftReload[0] && (WayfolkTests.count(second,Items.CHEST)>0 || WayfolkTests.count(second,Items.STICK)>0)) {
                        ReloadCoordinator.request("lua");craftReload[0]=true;return;
                    }
                }
            }
            if(!stopped[0]) {
                if(WayfolkTests.stored(h,destination,Items.OAK_LOG)!=4 || !h.getBlockState(new BlockPos(12,1,3)).is(Blocks.OAK_SAPLING) || !state.equals("done")) return;
                h.assertTrue(WayfolkTests.stored(h,destination,Items.OAK_SAPLING)+WayfolkTests.count(second,Items.OAK_SAPLING)+1==8,"plain/named saplings were lost or duplicated");
                h.assertTrue(((Container)h.getBlockEntity(destination)).getItem(1).hasCustomHoverName() && ((Container)h.getBlockEntity(destination)).getItem(1).getCount()==2,"named saplings were spent");
                h.assertTrue("true".equals(WayfolkTests.lua(second,"local s=memory.get('storage');for _,c in ipairs(s.wood) do if c.x=="+h.absolutePos(personal).getX()+" or c.x=="+h.absolutePos(sideChest).getX()+" then return false end end;return #s.tools==1 and #(memory.get('shared_storage') or {})==0")),"private/elsewhere-supported storage adopted or fixture storage scopes overlapped");
                h.assertTrue("true".equals(WayfolkTests.lua(second,"#(memory.get('observed_farms') or {})>0")),"actual lit crop not discovered");
                h.assertTrue("true".equals(WayfolkTests.lua(second,"for _,s in ipairs(memory.get('fixture_speech_history') or {}) do if s:find('I stored 4 logs',1,true) then return true end end;return false")),"confirmed wood completion was not spoken");
                if(variant==1) h.assertTrue(WayfolkTests.stored(h,wood,Items.COBBLESTONE)==1728,"full original chest contents changed");
                if(variant==2) h.assertTrue(sealed[0] && h.getBlockState(wood.above()).is(Blocks.BEDROCK),"unreachable chest not exercised/preserved");
                if(variant==3 || variant==6) h.assertTrue(interrupted[0] && resumed[0] && reload[0] && ReloadCoordinator.generation()>generation && WayfolkTests.count(second,Items.OAK_LOG)==5,"interruption/reload changed original logs or failed to run");
                h.assertTrue("true".equals(WayfolkTests.lua(second,"local r=memory.get('requests');return #r=="+(variant==6?2:1)+" and r[1].delivered==4 and r[1].wood.stored.oak_log==4 and memory.get('__transfer')==nil")),"completion/receipt/request accounting wrong");
                if(variant==6) {
                    h.assertTrue(craftSent[0] && craftRan[0] && busyAnswered[0] && craftReload[0] && unsafeResumeChecked[0],"actual queued-unsafe reload/priority craft/busy answer/craft reload not exercised");
                    h.assertTrue("true".equals(WayfolkTests.lua(second,"local r=memory.get('requests');return r[2].kind=='craft' and r[2].status=='done' and r[2].completionOrder<r[1].completionOrder and r[2].outputs[1].delivered==r[2].outputs[1].count and r[2].outputs[2].delivered==r[2].outputs[2].count")),"urgent craft did not finish exactly before resuming wood");
                    h.assertTrue(WayfolkTests.stored(h,stone,Items.CHEST)==2 && WayfolkTests.stored(h,wood,Items.STICK)==8,"exact crafted output did not reach shared storage");
                    h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.count(second,Items.OAK_PLANKS)==0,"craft did not conserve4planks+4sharedlogs converted to20spent planks");
                    int plain=0,named=0;var inv=Folks.get(second).getInventory();
                    for(int i=0;i<inv.getContainerSize();i++) if(inv.getItem(i).is(Items.OAK_LOG)) {if(inv.getItem(i).hasCustomHoverName()) named+=inv.getItem(i).getCount();else plain+=inv.getItem(i).getCount();}
                    h.assertTrue(plain==3 && named==2,"priority craft consumed original plain/custom logs");
                }
                h.assertTrue(toolBox.getItem(0).isEmpty() && toolBox.getItem(1).hasCustomHoverName(),"tool custody changed");
                h.assertTrue(WayfolkTests.count(second,Items.IRON_AXE)==1,"the real shared axe was not acquired");
                WayfolkTests.lua(second,"memory.set('fixture_choice','stay'); decide=function(key) if key:match('^chat_route:') then on_decision(key,'task') elseif key:match('^intent:') then on_decision(key,'stay',{items={},name=''}) end return true end");
                ReloadCoordinator.chat(ownerB.getId(),ownerB.getGameProfile().getName(),second+" stop and wait here",ownerB.getUUID().toString());
                stopped[0]=true;stoppedAt[0]=h.getTick();return;
            }
            if(h.getTick()-stoppedAt[0]<5) return;
            h.assertTrue("stay".equals(WayfolkTests.lua(second,"memory.get('mode')")),"normal owner stop failed");
            h.assertTrue(Folks.get(first).getInventory().getItem(0).getHoverName().getString().equals("First owner's pick"),"first bot/player work was changed");
            h.assertTrue(WayfolkTests.stored(h,personal,Items.DIAMOND)==3,"personal chest contents were spent");
            h.assertTrue(WayfolkTests.stored(h,sideChest,Items.DIAMOND)==2,"elsewhere-supported label exposed a personal chest");
            h.assertTrue(h.getBlockState(new BlockPos(10,1,11)).is(Blocks.WHEAT) && h.getBlockState(new BlockPos(8,0,11)).is(Blocks.WATER) && h.getBlockState(new BlockPos(9,2,11)).is(Blocks.SUGAR_CANE),"read-only crop bootstrap altered crops/cane/water");
            org.slf4j.LoggerFactory.getLogger("NewOwnerWood").info("PASS variant{} normal second owner: real4logs stored,8total saplings conserved including2named+1planted, actualsharedironaxe1, custom/private/otherbot preserved, owner stop",variant);
            server.getPlayerList().remove(ownerA);server.getPlayerList().remove(ownerB);WayfolkTests.despawn(h,first);WayfolkTests.despawn(h,second);h.succeed();
        });
    }
}
