package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Ordinary shared-food sorting, with actual transfers and interrupted custody. */
@GameTestHolder("wayfolk_meal_storage")
@PrefixGameTestTemplate(false)
public class MealStorageTests {
    @GameTest(template="empty16",timeoutTicks=2400)
    public static void cookedMealsReachFoodStorageWhileReservedAndUnknownStockStayIntact(GameTestHelper h) {
        if (!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        BlockPos input=new BlockPos(3,1,3),food=new BlockPos(11,1,3),o=h.absolutePos(BlockPos.ZERO);
        h.setBlock(input,Blocks.CHEST);h.setBlock(food,Blocks.CHEST);
        Container chest=(Container)h.getBlockEntity(input);
        chest.setItem(0,new ItemStack(Items.COOKED_BEEF,6));
        chest.setItem(1,new ItemStack(Items.COOKED_CHICKEN,4));
        chest.setItem(2,new ItemStack(Items.CHICKEN,2));
        chest.setItem(3,new ItemStack(Items.NAUTILUS_SHELL));chest.setChanged();
        String policy="jobs.register('meal_storage',function() local ok,why=storage.sortDropOff(); if not ok then memory.set('failure',why) end; return ok end)\n"
            +"function update() if not memory.get('meal_initialized') then "
            +"memory.set('storage',{inbox={{x="+(o.getX()+3)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"}},food={{x="+(o.getX()+11)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"}}}); "
            +"memory.set('survival_food',{bread=2}); memory.set('requests',{{id=77,kind='mine_ore',status='blocked',actor='other-owner',recipient='other-owner',retryClock=777777,item='diamond',count=4,yield={diamond=4},stored={}}}); memory.set('meal_initialized',true) end "
            +"if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('meal_storage',{}) end;tasks.step() end\n"
            +"function on_task_done(name,ok) memory.set('done',ok) end";
        String name=WayfolkTests.spawn(h,new BlockPos(6,1,7),policy);
        ItemStack bread=new ItemStack(Items.BREAD,2);bread.setHoverName(Component.literal("Kept expedition meals"));
        Folks.get(name).getInventory().add(bread);Folks.get(name).getInventory().add(new ItemStack(Items.DIAMOND,4));
        boolean[] requested={false};int before=ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=WayfolkTests.lua(name,"memory.get('failure')");if(!failure.equals("nil"))h.fail(failure);
            if(!requested[0]&&WayfolkTests.stored(h,food,Items.COOKED_BEEF)==6) {
                requested[0]=true;ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0]&&WayfolkTests.reloaded(h,Folks.get(name),before),"owned food-sort reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('done')")),"food sorting unfinished");
            h.assertTrue(WayfolkTests.stored(h,food,Items.COOKED_BEEF)==6&&WayfolkTests.stored(h,food,Items.COOKED_CHICKEN)==4,"cooked food was lost or left unsorted");
            h.assertTrue(WayfolkTests.stored(h,input,Items.COOKED_BEEF)==0&&WayfolkTests.stored(h,input,Items.COOKED_CHICKEN)==0,"cooked food remained in Drop Off");
            h.assertTrue(chest.getItem(2).is(Items.CHICKEN)&&chest.getItem(2).getCount()==2&&chest.getItem(3).is(Items.NAUTILUS_SHELL),"raw or unknown items moved");
            h.assertTrue(WayfolkTests.count(name,Items.BREAD)==2&&WayfolkTests.count(name,Items.DIAMOND)==4,"reserved meals or another request's ingredients moved");
            h.assertTrue(Folks.get(name).getInventory().items.stream().anyMatch(s->s.is(Items.BREAD)&&s.hasCustomHoverName()&&s.getHoverName().getString().equals("Kept expedition meals")&&s.getCount()==2),"custom meal data changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.id==77 and r.kind=='mine_ore' and r.actor=='other-owner' and r.recipient=='other-owner' and r.status=='blocked' and r.retryClock==777777 and r.item=='diamond' and r.count==4 and r.yield.diamond==4 and next(r.stored)==nil and memory.get('__transfer')==nil")),"private receipt, deadline or transfer custody changed");
            h.assertTrue(Folks.get(name).onGround(),"food delivery did not finish grounded");
            WayfolkTests.despawn(h,name);
        });
    }
}
