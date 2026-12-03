package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.gametest.framework.GameTestServer;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_craft_delivery")
@PrefixGameTestTemplate(false)
public class CraftDeliveryTests {
    @GameTest(template="empty16",timeoutTicks=2600)
    public static void privateCraftStoresOrdinaryOutputAndKeepsNamedStock(GameTestHelper h) {
        var server=h.getLevel().getServer();
        h.assertTrue(server instanceof GameTestServer,"requires an isolated test world");
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false,server);
        WayfolkTests.floor(h);
        var wood=new BlockPos(9,1,6);
        var fallback=new BlockPos(2,1,11);
        h.setBlock(wood,Blocks.CHEST);
        h.setBlock(fallback,Blocks.CHEST);
        var container=(Container)h.getBlockEntity(wood);
        var fallbackContainer=(Container)h.getBlockEntity(fallback);
        var owner=NewOwnerWoodTests.player(h,"CraftStockCheck",new BlockPos(6,1,12));
        var actor=owner.getUUID().toString();
        var request="Make four sticks and put them in shared storage.";
        var name=WayfolkTests.spawn(h,new BlockPos(4,1,6),WayfolkTests.normalPolicy("wait")+"""
            survival.poll=function() end
            local normalDecide=decide
            decide=function(key,instructions,options)
              if key:match('^chat_route:') then on_decision(key,'task')
              elseif key:match('^intent:') then on_decision(key,'craft_items',{items={{item='stick',count=4}}})
              else return normalDecide(key,instructions,options) end
              return true
            end
            local transfer=jobs.transfer
            jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if handler=='request_delivery' and not memory.get('fixture_swap_done') then
                memory.set('fixture_slot',fromSlot or -2)
                while not memory.get('fixture_swap_done') do coroutine.yield() end
              end
              local moved,why=transfer(handler,target,item,direction,count,slot,payload,fromSlot,...)
              if not memory.get('fixture_first') then memory.set('fixture_first',{moved=moved,why=why or ''}) end
              return moved,why
            end
            """);
        var inventory=Folks.get(name).getInventory();
        var named=new ItemStack(Items.STICK,2);
        named.setHoverName(Component.literal("Personal walking sticks"));
        inventory.setItem(0,new ItemStack(Items.STICK,2));
        inventory.setItem(1,named.copy());
        inventory.setItem(5,new ItemStack(Items.OAK_PLANKS,2));
        inventory.setItem(6,new ItemStack(Items.RAW_GOLD,4));

        h.runAfterDelay(3,()->{
            var setup=WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"wood",fallback)+"""
                local due=tick+20000
                memory.set('request_sequence',700)
                memory.set('requests',{{id=700,kind='craft',status='blocked',blockedAt=tick,retryAt=due,
                  retryClock=wallClock()+1000,retryClockTick=due,actor='%s',recipient='%s',
                  outputs={{item='raw_gold',count=4,delivered=0}}}})
                memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)
                return true
                """.formatted(actor,actor);
            h.assertTrue("true".equals(WayfolkTests.lua(name,setup)),"fixture storage setup failed");
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"fixture owner setup failed");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),request,actor);
        });
        int[] generation={-1},changedSlot={-1};
        h.onEachTick(()->{
            if(changedSlot[0]<0){
                var slotText=WayfolkTests.lua(name,"memory.get('fixture_slot') or -1");
                if(slotText.equals("error: no snapshot yet")||slotText.equals("-1")) return;
                int slot=(int) Double.parseDouble(slotText);
                int namedSlot=-1;
                for(int i=0;i<inventory.items.size();i++){
                    if(ItemStack.matches(inventory.getItem(i),named)) namedSlot=i;
                }
                if(slot==-2){
                    for(int i=0;i<inventory.items.size();i++){
                        if(inventory.getItem(i).is(Items.STICK)) {slot=i;break;}
                    }
                }
                h.assertTrue(slot>=0&&namedSlot>=0&&slot!=namedSlot&&WayfolkTests.count(name,Items.OAK_PLANKS)==0,
                    "fixture named or newly crafted sticks were missing before deposit");
                var selected=inventory.getItem(slot);
                h.assertTrue(selected.is(Items.STICK)&&!selected.hasCustomHoverName(),"the selected stick stack was not ordinary");
                inventory.setItem(slot,inventory.getItem(namedSlot));
                inventory.setItem(namedSlot,selected);
                changedSlot[0]=slot;
                WayfolkTests.lua(name,"memory.set('fixture_swap_done',true)");
                return;
            }
            HarvestDepositTests.assertOrdinaryStorage(h,container,"new craft delivered preexisting named sticks");
            HarvestDepositTests.assertOrdinaryStorage(h,fallbackContainer,"new craft delivered preexisting named sticks");
            var state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked")) h.fail("private craft blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(!state.equals("done")) return;
            if(generation[0]<0){
                server.saveEverything(true,false,true);
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");return;
            }
            if(!WayfolkTests.reloaded(h,Folks.get(name),generation[0])) return;
            int namedCopies=0,ordinary=0;
            for(var stack:inventory.items){
                if(ItemStack.matches(stack,named)) namedCopies++;
                if(stack.is(Items.STICK)&&!stack.hasCustomHoverName()) ordinary+=stack.getCount();
            }
            h.assertTrue(ordinary==2&&namedCopies==1&&WayfolkTests.stored(h,wood,Items.STICK)==0&&
                WayfolkTests.stored(h,fallback,Items.STICK)==4,
                "actual delivery or starting named and ordinary stick totals changed");
            h.assertTrue(WayfolkTests.count(name,Items.OAK_PLANKS)==0&&WayfolkTests.count(name,Items.RAW_GOLD)==4,
                "recipe inputs or the other request's carried stock were not conserved");
            var at=h.absolutePos(fallback);
            h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local rows=memory.get('requests');local r=rows[2];local o=r.outputs[1];local d=o.destination
                local first=memory.get('fixture_first')
                return #rows==2 and r.id==701 and r.status=='done' and r.source.text=='%s'
                  and r.actor=='%s' and r.recipient=='%s' and o.item=='stick' and o.count==4 and o.delivered==4 and o.plainBaseline==2
                  and first.moved==0 and first.why:find('the selected ordinary source changed',1,true)~=nil
                  and d.x==%d and d.y==%d and d.z==%d and rows[1].id==700
                  and rows[1].retryClock==memory.get('fixture_other_clock')
                  and rows[1].outputs[1].delivered==0 and memory.get('__transfer')==nil
                """.formatted(request,actor,actor,at.getX(),at.getY(),at.getZ()))),"private craft, custody or reload receipt changed");
            System.out.println("PASS stored four new ordinary sticks with both starting stacks and other request intact after reload");
            server.getPlayerList().remove(owner);
            WayfolkTests.despawn(h,name);
            h.succeed();
        });
    }
}
