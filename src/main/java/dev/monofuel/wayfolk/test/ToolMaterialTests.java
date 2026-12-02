package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Existing working-tool/upkeep and private mining paths, real vanilla costs. */
@GameTestHolder("wayfolk_tool_materials")
@PrefixGameTestTemplate(false)
public class ToolMaterialTests {
    @GameTest(template="empty16",timeoutTicks=6000,batch="required_diamond_tool")
    public static void privateDiamondGoalMakesItsRequiredIronToolFromUnreservedStock(GameTestHelper h) {
        MiningDiscoveryTests.run(h,true);
    }
    @GameTest(template="empty16",timeoutTicks=6000,batch="protected_working_tool")
    public static void workingReplacementKeepsNamedAndReservedRecipeIngredients(GameTestHelper h) {
        working(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=6000,batch="protected_tool_chain")
    public static void intermediateWoodRecipeKeepsInputsAcrossReload(GameTestHelper h) {
        working(h,true);
    }
    private static void working(GameTestHelper h,boolean wood) {
        WayfolkTests.floor(h);h.setBlock(7,1,10,Blocks.CRAFTING_TABLE);h.setBlock(10,1,5,Blocks.CHEST);
        var destination=(Container)h.getBlockEntity(new BlockPos(10,1,5));
        String policy=WayfolkTests.normalPolicy("wait")+"\n"+
            "jobs.register('working_tool_fixture',function() assert(ensureTool('pickaxe'));assert(ensureTool('pickaxe'));memory.set('tool_ready',true);return true end);"+
            "update=function() if memory.get('tool_go') and not memory.get('tool_ready') and not memory.get('tool_error') and not tasks.current() then jobs.start('working_tool_fixture',{}) end;tasks.step() end;"+
            "on_task_done=function(_,ok,result) if not ok then memory.set('tool_error',tostring(result)) end end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(6,1,6),policy);var folk=Folks.get(name);
        var worn=new ItemStack(Items.STONE_PICKAXE);worn.setDamageValue(worn.getMaxDamage()-1);
        var stone=new ItemStack(Items.COBBLESTONE,3);stone.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal stone"));
        var sticks=new ItemStack(Items.STICK,2);sticks.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal sticks"));
        folk.getInventory().setItem(0,worn.copy());folk.getInventory().setItem(1,stone.copy());folk.getInventory().setItem(2,new ItemStack(Items.COBBLESTONE,6));
        folk.getInventory().setItem(3,sticks.copy());folk.getInventory().setItem(4,new ItemStack(Items.STICK,wood?2:4));
        var namedLog=new ItemStack(Items.OAK_LOG);namedLog.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal log"));
        if(wood) {folk.getInventory().setItem(5,namedLog.copy());folk.getInventory().setItem(6,new ItemStack(Items.OAK_LOG));}
        boolean[] started={false},mid={false};int before=ReloadCoordinator.generation();
        h.runAfterDelay(3,()->{
            var t=h.absolutePos(new BlockPos(7,1,10));var d=h.absolutePos(new BlockPos(10,1,5));
            WayfolkTests.lua(name,"storage.register('tools',{x="+d.getX()+",y="+d.getY()+",z="+d.getZ()+"});memory.set('crafting_table',{x="+t.getX()+",y="+t.getY()+",z="+t.getZ()+"});memory.set('requests',{{id=99,kind='craft',status='blocked',retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,actor='other-owner',recipient='other-owner',outputs={{item='chest',count=1,delivered=0,ingredientReserve={cobblestone=3,stick=2}}}}});memory.set('tool_other_clock',memory.get('requests')[1].retryClock);memory.set('tool_go',true)");
            started[0]=true;
        });
        h.onEachTick(()->{
            if(!started[0])return;
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,stone)).mapToInt(ItemStack::getCount).sum()==3,"named stone consumed by working-tool preparation");
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,sticks)).mapToInt(ItemStack::getCount).sum()==2,"named sticks consumed by working-tool preparation");
            if(wood)h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedLog)).mapToInt(ItemStack::getCount).sum()==1,"named log consumed by intermediate recipe");
            String error=WayfolkTests.lua(name,"memory.get('tool_error') or ''");if(!error.isEmpty())h.fail(error);
            if(!mid[0]&&folk.getInventory().items.stream().anyMatch(s->wood?s.is(Items.OAK_PLANKS)&&s.getCount()==4:s.is(Items.STONE_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==0)) {ReloadCoordinator.request("lua");mid[0]=true;}
        });
        h.succeedWhen(()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('tool_ready') or false")),"working tool not ready");
            h.assertTrue(mid[0]&&WayfolkTests.reloaded(h,folk,before),"working tool reload not committed");
            h.assertTrue(destination.countItem(Items.STONE_PICKAXE)==1&&destination.getItem(0).getDamageValue()==worn.getDamageValue(),"old worn working tool was not retained");
            h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.STONE_PICKAXE)&&s.getDamageValue()==0&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==1,"working tool duplicated or missing");
            h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==3&&folk.getInventory().items.stream().filter(s->s.is(Items.STICK)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==(wood?4:2),"reserved plain tool materials consumed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.id==99 and r.outputs[1].delivered==0 and r.outputs[1].ingredientReserve.cobblestone==3 and r.outputs[1].ingredientReserve.stick==2 and r.retryClock==memory.get('tool_other_clock') and memory.get('__transfer')==nil")),"other receipt/custody changed");
            if(wood)h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.OAK_PLANKS)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==2,"wood recipe conservation changed");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
