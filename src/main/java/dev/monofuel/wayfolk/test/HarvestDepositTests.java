package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.LeavesBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_harvest_deposit")
@PrefixGameTestTemplate(false)
public class HarvestDepositTests {
    static String pauseSelectedSlot(String kind) {
        return """
            local perform=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='%s' and not memory.get('fixture_swap_done') then
                memory.set('fixture_selected_slot',fromSlot)
                while not memory.get('fixture_swap_done') do coroutine.yield() end
              end
              local moved,why=perform(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='%s' and not memory.get('fixture_first_result') then
                memory.set('fixture_first_result',{moved=moved,reason=why or ''})
              end
              return moved,why
            end
            """.formatted(kind,kind);
    }

    static int swapSelectedSlot(GameTestHelper h, String name, Item item, int namedSlot, ItemStack named) {
        String value=WayfolkTests.lua(name,"memory.get('fixture_selected_slot') or -1");
        if(value.equals("error: no snapshot yet")) return -1;
        int slot=(int) Double.parseDouble(value);
        if(slot<0) return -1;
        var inventory=Folks.get(name).getInventory();
        var selected=inventory.getItem(slot);
        h.assertTrue(slot!=namedSlot&&selected.is(item)&&!selected.hasCustomHoverName(),"the selected harvest stock was not ordinary");
        h.assertTrue(ItemStack.matches(inventory.getItem(namedSlot),named),"the fixture's named stock changed before the swap");
        inventory.setItem(slot,inventory.getItem(namedSlot));
        inventory.setItem(namedSlot,selected);
        WayfolkTests.lua(name,"memory.set('fixture_swap_done',true)");
        return slot;
    }

    static void assertOrdinaryStorage(GameTestHelper h, Container chest, String failure) {
        for(int slot=0;slot<chest.getContainerSize();slot++) {
            h.assertTrue(!chest.getItem(slot).hasCustomHoverName(),failure);
        }
    }

    @GameTest(template="empty32x16", timeoutTicks=7000, batch="harvest_deposit_cane")
    public static void changedCaneSlotIsRefusedBeforeReloadAndRealDelivery(GameTestHelper h) {
        h.assertTrue(h.getLevel().getServer() instanceof GameTestServer,"requires an isolated test world");
        CaneCustodyTests.run(h,true);
    }

    @GameTest(template="empty16", timeoutTicks=4200, batch="harvest_deposit_wood")
    public static void changedWoodSlotKeepsNamedLogsAndUsesFallback(GameTestHelper h) {
        var server=h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer,"requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false,server);
        WayfolkTests.floor(h);
        var primary=new BlockPos(8,1,7);
        var fallback=new BlockPos(2,1,9);
        var tools=new BlockPos(6,1,7);
        for(var chest:new BlockPos[]{primary,fallback,tools}) h.setBlock(chest,Blocks.CHEST);
        NewOwnerWoodTests.label(h,primary,"Wood");
        NewOwnerWoodTests.label(h,fallback,"Wood");
        NewOwnerWoodTests.label(h,tools,"Tools");
        var tree=new BlockPos(12,1,3);
        h.setBlock(tree.below(),Blocks.GRASS_BLOCK);
        for(int y=1;y<=4;y++) h.setBlock(12,y,3,Blocks.OAK_LOG);
        for(int x=11;x<=13;x++) for(int z=2;z<=4;z++) {
            h.setBlock(x,5,z,Blocks.OAK_LEAVES.defaultBlockState().setValue(LeavesBlock.PERSISTENT,true));
        }
        var owner=NewOwnerWoodTests.player(h,"WoodDepositCheck",new BlockPos(9,1,12));
        String request="Harvest four oak logs and put them in a chest.";
        var policy=WayfolkTests.normalPolicy("wait")+"""
            survival.poll=function() end
            local normalUpdate=update
            local pending
            function agentTurn(key,_,_,actions)
              assert(actions.gather_wood)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'gather_wood',{items={{item='oak_log',count=4}}})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """+pauseSelectedSlot("wood_delivery");
        var name=WayfolkTests.spawn(h,new BlockPos(5,1,8),policy);
        var folk=Folks.get(name);
        var inventory=folk.getInventory();
        var named=new ItemStack(Items.OAK_LOG,2);
        named.setHoverName(Component.literal("Keep my oak logs"));
        inventory.setItem(0,new ItemStack(Items.IRON_AXE));
        inventory.setItem(1,named.copy());
        inventory.setItem(2,new ItemStack(Items.OAK_LOG,3));
        inventory.setItem(3,new ItemStack(Items.OAK_SAPLING,1));
        h.runAfterDelay(3,()->{
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner assignment failed");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),request,owner.getUUID().toString());
        });
        int[] changedSlot={-1}, generation={-1};
        h.onEachTick(()->{
            if (changedSlot[0]<0) {
                changedSlot[0]=swapSelectedSlot(h,name,Items.OAK_LOG,1,named);
                return;
            }
            assertOrdinaryStorage(h,(Container)h.getBlockEntity(primary),"stale wood slot deposited named logs");
            assertOrdinaryStorage(h,(Container)h.getBlockEntity(fallback),"stale wood slot deposited named logs");
            String status=WayfolkTests.lua(name,"memory.get('requests')[1].status");
            if(status.equals("blocked")) h.fail("wood delivery blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!status.equals("done")) return;
            if(generation[0]<0) {
                server.saveEverything(true,false,true);
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");return;
            }
            if(!WayfolkTests.reloaded(h,folk,generation[0])) {
                try { Thread.sleep(5); }
                catch (InterruptedException error) { Thread.currentThread().interrupt(); throw new IllegalStateException(error); }
                return;
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,
                "local d=memory.get('fixture_first_result');return d.moved==0 and d.reason:find('the selected ordinary source changed',1,true)~=nil")),
                "the first real transfer did not refuse the stale named slot");
            h.assertBlockPresent(Blocks.OAK_SAPLING,tree);
            for(int y=2;y<=4;y++) h.assertBlockPresent(Blocks.AIR,new BlockPos(12,y,3));
            h.assertTrue(inventory.getItem(0).getDamageValue()>0,"the tree did not use the real axe");
            h.assertTrue(ItemStack.matches(inventory.getItem(changedSlot[0]),named)&&WayfolkTests.count(name,Items.OAK_LOG)==5,
                "named or starting ordinary logs changed");
            h.assertTrue(WayfolkTests.stored(h,primary,Items.OAK_LOG)==0&&WayfolkTests.stored(h,fallback,Items.OAK_LOG)==4,
                "the distinct fallback did not receive exactly the real tree yield");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local rows=memory.get('requests');local r=rows[1]
                return #rows==1 and r.id==1 and r.kind=='wood' and r.status=='done' and r.delivered==4
                  and r.wood.original.oak_log==3 and r.wood.yield.oak_log==4 and r.wood.stored.oak_log==4
                  and r.source.text=='%s' and r.actor=='%s' and r.recipient=='%s' and memory.get('__transfer')==nil
                """.formatted(request,owner.getUUID(),owner.getUUID()))),"private wood receipt changed");
            System.out.println("PASS wood rejected the changed slot, stored four logs in fallback and retained the replanted stump after reload");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
