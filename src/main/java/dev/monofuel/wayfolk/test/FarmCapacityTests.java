package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.CropBlock;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Isolated real harvest/replant/storage/reload, never a main-world order. */
@GameTestHolder("wayfolk_farm_capacity")
@PrefixGameTestTemplate(false)
public class FarmCapacityTests {
    private static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }
    private static int count(String name, Item item) {
        return Folks.get(name).getInventory().items.stream().filter(s -> s.is(item)).mapToInt(ItemStack::getCount).sum();
    }
    private static int stored(Container c, Item item) {
        int n=0;
        for(int i=0;i<c.getContainerSize();i++) if(c.getItem(i).is(item)) n+=c.getItem(i).getCount();
        return n;
    }
    @GameTest(template="empty16",timeoutTicks=5000,batch="farm_full_capacity")
    public static void fullFoodPreservesMatureCropsButReplantsAndRecoversAfterReload(GameTestHelper h) {
        farm(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=5000,batch="farm_stock_reserve")
    public static void stockedReserveReplantsWithoutHarvestThenResumesAfterConsumption(GameTestHelper h) {
        farm(h,true);
    }
    @GameTest(template="empty16",timeoutTicks=5000,batch="farm_named_custody")
    public static void namedWheatStaysCarriedThroughOrdinaryStorageAndReload(GameTestHelper h) {
        farm(h,true,true);
    }
    private static void farm(GameTestHelper h,boolean stocked) {
        farm(h,stocked,false);
    }
    private static void farm(GameTestHelper h,boolean stocked,boolean protectWheat) {
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_RANDOMTICKING).set(0,h.getLevel().getServer());
        BlockPos food=new BlockPos(2,1,3);
        h.setBlock(food,Blocks.CHEST);
        Container chest=(Container)h.getBlockEntity(food);
        for(int i=0;i<(stocked?8:27);i++) chest.setItem(i,new ItemStack(Items.WHEAT,64));
        h.setBlock(8,0,6,Blocks.WATER);
        h.setBlock(8,1,8,Blocks.TORCH);
        for(int x=7;x<=9;x++) {
            h.setBlock(x,0,7,Blocks.FARMLAND);
            h.setBlock(x,1,7,x==8?Blocks.AIR.defaultBlockState():Blocks.WHEAT.defaultBlockState().setValue(CropBlock.AGE,7));
        }
        BlockPos origin=h.absolutePos(BlockPos.ZERO),c=h.absolutePos(food);
        String name="P79"+Long.toString(System.nanoTime(),36);
        h.assertTrue(Folks.spawn(h.getLevel().getServer(),name),"spawn failed");
        var folk=Folks.get(name);
        Vec3 at=Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(6,1,7)));
        folk.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        folk.getInventory().setItem(0,new ItemStack(Items.WOODEN_HOE));
        folk.getInventory().setItem(1,new ItemStack(Items.WHEAT_SEEDS,8));
        folk.getInventory().setItem(2,new ItemStack(Items.WHEAT,8));
        folk.getInventory().setItem(3,new ItemStack(Items.RAW_IRON,4));
        ItemStack named=new ItemStack(Items.IRON_INGOT,2);named.setHoverName(Component.literal("preserved"));
        folk.getInventory().setItem(4,named);
        ItemStack keptWheat=new ItemStack(Items.WHEAT,5);keptWheat.setHoverName(Component.literal("Keep this wheat"));
        if(protectWheat) folk.getInventory().setItem(0,keptWheat.copy());
        String policy="""
            jobs.register('r79_farm',function(payload)
            if not memory.get('r79_init') then
              memory.set('storage',{food={{x=%d,y=%d,z=%d}}})
              memory.set('farm',{x0=%d,x1=%d,z0=%d,z1=%d,floorY=%d})
              memory.set('requests',{{id=99,kind='mine_ore',status='parked',actor='other-owner',recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={}}})
              memory.set('r79_phase','blocked');memory.set('r79_init',true)
            end
              local chest={x=%d,y=%d,z=%d}
              if payload.phase=='blocked' then
                if %s then
                  assert(assert(storage.loadedIngredients()).wheat.count>=128)
                  assert(maintainAllFarms(false))
                else
                  assert(storage.transfer(chest,'wheat','deposit',1)==0,'fixture food chest was not full')
                  assert(memory.get('storage_capacity_needed').food,'actual refusal did not retain capacity pressure')
                  assert(maintainFarm(memory.get('farm'),true))
                end
                memory.set('r79_blocked_done',true)
              else
                local seen=assert(inspectBlock(chest.x,chest.y,chest.z))
                storage.observeCapacity('food',chest,seen)
                assert(not (memory.get('storage_capacity_needed') or {}).food,'newly observed room was not usable')
                assert(maintainAllFarms())
                memory.set('r79_recovered',true)
              end
              return true
            end)
            update=function()
              local phase=memory.get('r79_phase') or 'blocked'
              if not memory.get('r79_failure') and not tasks.current() and memory.get('r79_started')~=phase and not memory.get(phase=='blocked' and 'r79_blocked_done' or 'r79_recovered') then
                memory.set('r79_started',phase);jobs.start('r79_farm',{phase=phase})
              end
              tasks.step()
            end
            local finished=on_task_done
            on_task_done=function(name,ok,result,payload)
              if finished then finished(name,ok,result,payload) end
              if name=='r79_farm' and not ok then memory.set('r79_failure',tostring(result)) end
            end
            """.formatted(c.getX(),c.getY(),c.getZ(),origin.getX()+7,origin.getX()+9,origin.getZ()+7,origin.getZ()+7,origin.getY(),c.getX(),c.getY(),c.getZ(),stocked?"true":"false");
        String err=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy);
        h.assertTrue(err.isEmpty(),"policy: "+err);
        boolean[] requested={false},opened={false};
        int before=ReloadCoordinator.generation();
        h.onEachTick(() -> {
            String failure=lua(name,"memory.get('r79_failure')");
            if(failure.equals("error: no snapshot yet")) return;
            h.assertTrue(failure.equals("nil"),"physical farm task failed: "+failure);
            if(protectWheat) h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,keptWheat)).mapToInt(ItemStack::getCount).sum()==5,"ordinary farm storage moved named wheat");
            if(stocked&&!requested[0]) h.assertTrue(count(name,Items.WHEAT)<=8+(protectWheat?5:0),"stocked reserve still harvested extra wheat");
            if(!requested[0] && lua(name,"memory.get('r79_blocked_done')==true and not tasks.current()").equals("true")) {
                h.assertTrue(count(name,Items.WHEAT)==(stocked?0:8)+(protectWheat?5:0),"initial wheat was not conserved");
                h.assertTrue(count(name,Items.WHEAT_SEEDS)==7,"empty cell did not consume exactly one seed");
                h.assertTrue(stored(chest,Items.WHEAT)==(stocked?8*64+8:27*64),"unneeded harvest changed the stored wheat total");
                h.assertTrue(h.getBlockState(new BlockPos(7,1,7)).getValue(CropBlock.AGE)==7 && h.getBlockState(new BlockPos(9,1,7)).getValue(CropBlock.AGE)==7,"mature crops changed while full");
                h.assertBlockPresent(Blocks.WHEAT,new BlockPos(8,1,7));
                requested[0]=true;ReloadCoordinator.request("lua");
            }
            if(requested[0] && !opened[0] && WayfolkTests.reloaded(h,folk,before)) {
                h.assertTrue(lua(name,"memory.get('r79_blocked_done')==true and "+(stocked?"not (memory.get('storage_capacity_needed') or {}).food":"memory.get('storage_capacity_needed').food==true")).equals("true"),"reload lost capacity/checkpoint");
                // The existing capacity predicate reserves one slot. A consumer
                // takes two owned stacks, providing room for wheat AND seeds.
                h.assertTrue(chest.getItem(0).getCount()==64 && chest.getItem(1).getCount()==64,"fixture removal changed");
                if(stocked) {
                    chest.clearContent();chest.setItem(0,new ItemStack(Items.WHEAT,64));chest.setItem(1,new ItemStack(Items.WHEAT,32));
                } else { chest.setItem(0,ItemStack.EMPTY);chest.setItem(1,ItemStack.EMPTY); }
                opened[0]=true;
                lua(name,"memory.set('r79_phase','recover')");
            }
            if(opened[0] && lua(name,"memory.get('r79_recovered')==true and not tasks.current()").equals("true")) {
                h.assertTrue(count(name,Items.WHEAT)==(protectWheat?5:0) && stored(chest,Items.WHEAT)==(stocked?98:25*64+10),"actual two-crop harvest/storage was not conserved");
                for(int x=7;x<=9;x++) h.assertBlockPresent(Blocks.WHEAT,new BlockPos(x,1,7));
                h.assertBlockPresent(Blocks.WATER,new BlockPos(8,0,6));
                h.assertBlockPresent(Blocks.TORCH,new BlockPos(8,1,8));
                h.assertTrue(count(name,Items.RAW_IRON)==4 && count(name,Items.IRON_INGOT)==2,"other request/custom custody changed");
                h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_INGOT)&&s.hasCustomHoverName()&&s.getHoverName().getString().equals("preserved")&&s.getCount()==2),"named stock changed");
                h.assertTrue(lua(name,"local r=memory.get('requests')[1];return r.id==99 and r.status=='parked' and r.recipient=='other-owner' and r.yield.raw_iron==4 and memory.get('__transfer')==nil").equals("true"),"other receipt or pending transfer changed");
                System.out.println("PASS farm-capacity actual mature2 preserved/empty1 replanted/"+(stocked?"reserve512+oldCarry8/consumer424 removed/final98":"full27x64/consumer128 removed/newHarvest2 stored10")+"/reload/otherRaw4+named2 preserved"+(protectWheat?"/namedWheat5 exact NBT preserved":""));
                Folks.despawn(h.getLevel().getServer(),name);h.succeed();
            }
        });
    }
}
