package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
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

/** Opt-in production-model rehearsal in a disposable survival fixture. */
@GameTestHolder("wayfolk_rehearsal")
@PrefixGameTestTemplate(false)
public class ProductionRehearsalTests {
    @GameTest(template="empty16",timeoutTicks=20000,batch="production_legacy_road_budget")
    public static void legacyRaisedRoadKeepsExistingMaterialBudget(GameTestHelper h) {
        WayfolkTests.raisedRoadIsReplacedWithBottomSlabsAcrossReload(h);
    }
    @GameTest(template="empty16",timeoutTicks=600000,batch="production_library_prerequisites")
    public static void realBookshelfRequestBuildsPaperAndBooksAcrossReload(GameTestHelper h) throws java.io.IOException {
        WayfolkTests.floor(h);
        BlockPos wood=new BlockPos(5,1,3),food=new BlockPos(7,1,3),inbox=new BlockPos(9,1,3);
        for(var p:new BlockPos[]{wood,food,inbox}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,16));
        ((Container)h.getBlockEntity(food)).setItem(0,new ItemStack(Items.SUGAR_CANE,21));
        ((Container)h.getBlockEntity(food)).setItem(1,new ItemStack(Items.LEATHER,8));
        var server=h.getLevel().getServer();
        var visitor=new net.minecraft.server.level.ServerPlayer(server,h.getLevel(),new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(),"BookRehearsal"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(),visitor);
        Vec3 at=h.absoluteVec(new Vec3(4.5,1,9.5));
        visitor.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String production=java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),production);
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"inbox",inbox));
            server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" [Isolated rehearsal] Please craft two bookshelves for the library and put them in shared storage.");
        });
        h.succeedWhen(()->{
            String failure=WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status=='blocked' and r[1].error or 'none'");
            if(!failure.equals("none")) h.fail(failure);
            if(!requested[0] && WayfolkTests.count(name,Items.PAPER)>=3) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            }
            h.assertTrue(requested[0] && dev.monofuel.wayfolk.ReloadCoordinator.generation()>before && dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"prerequisite reload not observed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].status=='done' and r[1].outputs[1].delivered==2")),"normal bookshelves not delivered");
            h.assertTrue(WayfolkTests.stored(h,inbox,Items.BOOKSHELF)==2,"bookshelves were not physically stored");
            h.assertTrue(WayfolkTests.stored(h,food,Items.SUGAR_CANE)+WayfolkTests.count(name,Items.SUGAR_CANE)==3,"paper prerequisites lost or duplicated cane");
            h.assertTrue(WayfolkTests.stored(h,food,Items.LEATHER)+WayfolkTests.count(name,Items.LEATHER)==2,"book prerequisites lost or duplicated leather");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==4,"bookshelves used incorrect planks");
            h.assertTrue(WayfolkTests.count(name,Items.BOOK)+WayfolkTests.count(name,Items.PAPER)==0,"intermediate crafts duplicated across reload");
            org.slf4j.LoggerFactory.getLogger("WayfolkRehearsal").info("single production request made and stored two bookshelves from raw cane/leather/planks across Lua reload: {}",name);
            server.getPlayerList().remove(visitor); WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=600000,batch="production_here_storage")
    public static void realStorageRequestCapturesHereAndCompletesRoad(GameTestHelper h) {
        WayfolkTests.requestedConstruction(h,"storage",true);
    }

    @GameTest(template="empty16",timeoutTicks=600000,batch="production_here_house")
    public static void realHouseRequestCapturesHereAndCompletesRoad(GameTestHelper h) {
        WayfolkTests.requestedConstruction(h,"house",true);
    }

    @GameTest(template="empty16",timeoutTicks=600000,batch="production_here_farm")
    public static void realFarmRequestCapturesHereAndCompletesRoad(GameTestHelper h) {
        WayfolkTests.requestedConstruction(h,"farm",true);
    }
    @GameTest(template="empty16",timeoutTicks=600000,batch="production_kit_and_busy_followup")
    public static void realWhispersCraftQuantitiesAndQueueBusyFollowup(GameTestHelper h) throws java.io.IOException {
        WayfolkTests.floor(h);
        BlockPos wood=new BlockPos(5,1,3),stone=new BlockPos(7,1,3),tools=new BlockPos(9,1,3);
        for(var at:new BlockPos[]{wood,stone,tools}) h.setBlock(at,Blocks.CHEST);
        h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,64));
        ((Container)h.getBlockEntity(wood)).setItem(1,new ItemStack(Items.STICK,20));
        ((Container)h.getBlockEntity(stone)).setItem(0,new ItemStack(Items.COBBLESTONE,16));
        var server=h.getLevel().getServer();
        var visitor=new net.minecraft.server.level.ServerPlayer(server,h.getLevel(),new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(),"Rehearsal"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(),visitor);
        Vec3 at=h.absoluteVec(new Vec3(4.5,1,9.5));
        visitor.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String production=java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),production);
        var own=new ItemStack(Items.STONE_SHOVEL); own.setDamageValue(45);
        own.setHoverName(net.minecraft.network.chat.Component.literal("Working shovel"));
        Folks.get(name).getInventory().setItem(0,own);
        long started=System.nanoTime();
        h.startSequence().thenExecuteAfter(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"stone",stone)+WayfolkTests.chestRegistration(h,"tools",tools));
            WayfolkTests.lua(name,"local nativeSay=say; say=function(message,key) nativeSay(message,key); if key==memory.get('test_activity_key') then memory.set('test_activity_answer',message) end end; local nativeDecision=on_decision; on_decision=function(key,choice,details) if key:match('^chat_route:') and choice=='activity' then memory.set('test_activity_key',key:gsub('^chat_route:','intent:')) end return nativeDecision(key,choice,details) end");
            server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" [Isolated rehearsal] Please craft a supply kit: two chests, four oak signs and two stone shovels. Put them in shared storage.");
        }).thenWaitUntil(()->h.assertTrue("1".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r")),"production kit not accepted"))
          .thenExecute(()->{
            h.assertTrue(!"done".equals(WayfolkTests.lua(name,"memory.get('requests')[1].status")),"busy follow-up missed the active kit");
            server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" [Isolated rehearsal] What are you working on, and is anything queued?");
            server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" [Isolated rehearsal] Could you also make one furnace and put it in shared storage?");
          }).thenWaitUntil(()->{
              h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==2 and r[1].status=='done' and r[2].status=='done' and memory.get('__transfer')==nil and memory.get('test_activity_answer')~=nil")),"production requests or truthful activity reply not completed");
              long delivered=dev.monofuel.wayfolk.DevLog.since(0).stream().filter(e->e.line().equals("private reply from "+name+" to "+visitor.getUUID()+" delivered")).count();
              h.assertTrue(delivered>=5,"kit/furnace acknowledgements, completions and activity answer did not reach the real private recipient");
          })
          .thenExecute(()->{
            h.assertTrue(WayfolkTests.stored(h,stone,Items.CHEST)==2,"wrong delivered chest count");
            h.assertTrue(WayfolkTests.stored(h,tools,Items.STONE_SHOVEL)==2 && WayfolkTests.count(name,Items.STONE_SHOVEL)==1,"lost or duplicated shovels");
            h.assertTrue(WayfolkTests.stored(h,stone,Items.FURNACE)==1,"furnace follow-up not delivered");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_SIGN)+WayfolkTests.count(name,Items.OAK_SIGN)==6,"sign recipe multiples were lost or duplicated");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"for _,o in ipairs(memory.get('requests')[1].outputs) do if o.item=='oak_sign' then return o.count==4 and o.delivered==4 end end return false")),"sign delivery did not retain the requested quantity");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==36,"wrong plank consumption");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.STICK)+WayfolkTests.count(name,Items.STICK)==14,"wrong stick consumption");
            h.assertTrue(WayfolkTests.stored(h,stone,Items.COBBLESTONE)+WayfolkTests.count(name,Items.COBBLESTONE)==6,"wrong stone consumption");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('craft_skills')==nil and #(memory.get('pending_chats') or {})==0")),"ordinary production left a routine or interpretation");
            for(var item:Folks.get(name).getInventory().items) if(item.is(Items.STONE_SHOVEL)) h.assertTrue(item.getDamageValue()==45 && item.hasCustomHoverName(),"working shovel changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkRehearsal").info("production kit and queued furnace delivered by {} in {} ms; exact receipts, recipe multiples and materials conserved",name,(System.nanoTime()-started)/1000000);
            org.slf4j.LoggerFactory.getLogger("WayfolkRehearsal").info("actual normal-route busy status: {}",WayfolkTests.lua(name,"memory.get('test_activity_answer')"));
            server.getPlayerList().remove(visitor); WayfolkTests.despawn(h,name);
          }).thenSucceed();
    }
}
