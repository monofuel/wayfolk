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

/** Opt-in actual model/request/survival placement, in an owned disposable room. */
@GameTestHolder("wayfolk_requested_chests")
@PrefixGameTestTemplate(false)
public final class RequestedChestTests {
    @GameTest(template="empty16",timeoutTicks=10000,batch="normal_requested_double_chest")
    public static void placesExistingPairHereAcrossReload(GameTestHelper h) throws java.io.IOException {
        WayfolkTests.floor(h);
        h.onEachTick(()->java.util.concurrent.locks.LockSupport.parkNanos(50_000_000L));
        BlockPos source=new BlockPos(2,1,2),table=new BlockPos(12,1,10);
        h.setBlock(source,Blocks.CHEST);
        h.setBlock(table,Blocks.CRAFTING_TABLE);
        for(int z=0;z<16;z++) for(int y=1;y<=2;y++) h.setBlock(8,y,z,Blocks.STONE_BRICKS);
        h.setBlock(new BlockPos(8,1,9),Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.EAST));
        h.setBlock(new BlockPos(8,2,9),Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.EAST).setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        var supply=(Container)h.getBlockEntity(source);
        supply.setItem(0,new ItemStack(Items.CHEST,6));
        var named=new ItemStack(Items.CHEST);
        named.setHoverName(net.minecraft.network.chat.Component.literal("Preserve stored named chest"));
        supply.setItem(1,named.copy());
        supply.setItem(2,new ItemStack(Items.OAK_PLANKS,16));
        var server=h.getLevel().getServer();
        var visitor=new net.minecraft.server.level.ServerPlayer(server,h.getLevel(),new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(),"ChestRehearsal"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(),visitor);
        Vec3 at=h.absoluteVec(new Vec3(10.5,1,9.5));
        visitor.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        String production=java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),production);
        var carried=new ItemStack(Items.CHEST);
        carried.setHoverName(net.minecraft.network.chat.Component.literal("Preserve carried named chest"));
        Folks.get(name).getInventory().setItem(0,carried.copy());
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        boolean[] requested={false},walkedAway={false};
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"stone",source));
            WayfolkTests.lua(name,"local original=jobs.checkpoint; jobs.checkpoint=function(p) if p and p.phase=='placing requested chests' and p.placed==1 then while not reloadRequested do coroutine.yield() end end return original(p) end");
            WayfolkTests.lua(name,"local original=on_decision; on_decision=function(key,choice,details) if key:match('^intent:') then local d=type(details)=='table' and details or {}; local i=type(d.items)=='table' and d.items[1]; log('CHEST_DECISION '..key..' choice='..choice..' items='..tostring(type(d.items)=='table' and #d.items)..' malformed='..tostring(d.malformed)..' first='..tostring(i and i.item)..' count='..tostring(i and i.count)) end return original(key,choice,details) end");
            server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" [Isolated chest rehearsal] Please place a double chest here by the crafting table using our existing chests.");
        });
        h.succeedWhen(()->{
            String rejected=WayfolkTests.lua(name,"for _,c in ipairs(memory.get('pending_chats') or {}) do if c.suspended then return c.validationError or 'interpretation failed' end end return 'none'");
            h.assertTrue(!rejected.startsWith("error:"),"waiting for the first bot snapshot");
            if(!rejected.equals("none")) throw new IllegalStateException("terminal normal interpretation failure: "+rejected);
            String kind=WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].kind or 'none'");
            if(!kind.equals("none")) {
                h.assertTrue(kind.equals("place_chests"),"normal request was substituted with "+kind);
                if(!walkedAway[0]) {
                    walkedAway[0]=true;
                    Vec3 away=h.absoluteVec(new Vec3(3.5,1,10.5));
                    visitor.teleportTo(h.getLevel(),away.x,away.y,away.z,0,0);
                }
            }
            String failure=WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status=='blocked' and r[1].error or 'none'");
            if(!failure.equals("none")) throw new IllegalStateException("terminal placement failure: "+failure);
            if(!requested[0] && WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].chestConsumed or 0").equals("1")) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; return r.chestPlan.cells[1].placed and not r.chestPlan.cells[2].placed")),"reload was not triggered between physical placements");
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].status=='done'")),"normal placement request unfinished");
            h.assertTrue(requested[0] && dev.monofuel.wayfolk.ReloadCoordinator.generation()>before && dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"reload after first owned placement not confirmed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; return r.actor=='"+visitor.getUUID()+"' and r.recipient=='"+visitor.getUUID()+"' and r.count==2 and #r.chestPlan.cells==2 and r.chestConsumed==2 and r.chestFetched==2 and r.target.x=="+at.x+" and r.target.z=="+at.z)),"lost quantity, private identity, captured target or exact placement debit");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; for _,c in ipairs(r.chestPlan.cells) do if not c.placed then return false end end return true")),"placement receipts missing");
            String locations=WayfolkTests.lua(name,"local c=memory.get('requests')[1].chestPlan.cells; return c[1].x..','..c[1].y..','..c[1].z..';'..c[2].x..','..c[2].y..','..c[2].z");
            BlockPos[] placed=new BlockPos[2]; int i=0;
            for(String row:locations.split(";")) {
                String[] xyz=row.split(","); placed[i++]=new BlockPos(Integer.parseInt(xyz[0]),Integer.parseInt(xyz[1]),Integer.parseInt(xyz[2]));
            }
            h.assertTrue(placed[0].distManhattan(placed[1])==1,"chests are not side by side");
            for(var pos:placed) {
                h.assertTrue(h.getLevel().getBlockState(pos).is(Blocks.CHEST),"physical chest absent");
                h.assertTrue(h.getLevel().isEmptyBlock(pos.above()),"chest lid blocked");
                var block=(net.minecraft.world.level.block.ChestBlock)net.minecraft.world.level.block.Blocks.CHEST;
                h.assertTrue(net.minecraft.world.level.block.ChestBlock.getContainer(block,h.getLevel().getBlockState(pos),h.getLevel(),pos,false).getContainerSize()==54,"physical joined chest is not usable54slots");
            }
            h.assertTrue(supply.getItem(0).is(Items.CHEST)&&supply.getItem(0).getCount()==4,"shared chest count changed incorrectly");
            h.assertTrue(ItemStack.isSameItemSameTags(supply.getItem(1),named)&&supply.getItem(1).getCount()==1,"stored named chest changed");
            h.assertTrue(ItemStack.isSameItemSameTags(Folks.get(name).getInventory().getItem(0),carried),"carried named chest was consumed or changed");
            h.assertTrue(supply.getItem(2).getCount()==16,"placement crafted extra chests");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE,table);
            h.assertTrue(h.getBlockState(new BlockPos(8,1,9)).is(Blocks.OAK_DOOR) && h.getBlockState(new BlockPos(8,1,9)).getValue(net.minecraft.world.level.block.DoorBlock.OPEN),"normal Minecraft route did not open the room door");
            org.slf4j.LoggerFactory.getLogger("WayfolkRehearsal").info("normal double-chest request physically placed{}; two actual supply debits acrossreload; customitems and16planks conserved",locations);
            server.getPlayerList().remove(visitor); WayfolkTests.despawn(h,name);
        });
    }
}
