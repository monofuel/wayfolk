package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.entity.npc.VillagerProfession;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.trading.MerchantOffer;
import net.minecraft.world.item.trading.MerchantOffers;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled stock transition; does not claim natural villager worksite timing. */
@GameTestHolder("wayfolk_villager_stock")
@PrefixGameTestTemplate(false)
public class VillagerStockTests {
    private static final class Shop extends Villager {
        int opens,completed;
        Shop(Level level) {super(EntityType.VILLAGER,level);}
        @Override public MerchantOffers getOffers() {
            if(offers==null) {offers=new MerchantOffers();offers.add(new MerchantOffer(new ItemStack(Items.WHEAT,20),new ItemStack(Items.EMERALD),1,1,0F));}
            return offers;
        }
        @Override public InteractionResult mobInteract(Player player,InteractionHand hand) {opens++;return super.mobInteract(player,hand);}
        @Override public void notifyTrade(MerchantOffer offer) {completed++;super.notifyTrade(offer);}
    }

    @GameTest(template="empty16",timeoutTicks=1600)
    public static void soldOutGoalRetainsCooldownThenObservesRealRestock(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);h.setBlock(2,1,6,Blocks.CHEST);
        var chest=(ChestBlockEntity)h.getBlockEntity(new BlockPos(2,1,6));chest.setItem(0,new ItemStack(Items.EMERALD,5));
        var namedStored=new ItemStack(Items.EMERALD,3);namedStored.setHoverName(Component.literal("Retained gems"));chest.setItem(1,namedStored);
        Shop trader=new Shop(h.getLevel());BlockPos p=h.absolutePos(new BlockPos(11,1,3));trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);trader.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER));h.getLevel().addFreshEntity(trader);
        BlockPos storage=h.absolutePos(new BlockPos(2,1,6));
        String policy="wallClock=function() return memory.get('fixture_clock') or 1000 end;"
            +"function update() if not memory.get('ready') then return end;if not memory.get('setup') then memory.set('setup',true);storage.register('metals',{x="+storage.getX()+",y="+storage.getY()+",z="+storage.getZ()+"});memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}});end;"
            +"if not memory.get('done') and not memory.get('failure') and not tasks.current() and (not memory.get('cooled') or memory.get('allow_once')) then memory.set('allow_once',nil);jobs.start('trade',{id='same-stock-goal',item='emerald',count=2,maxCosts={wheat=20},budget={wheat=40}});if not memory.get('original_job') then memory.set('original_job',memory.get('__job').id) end end;tasks.step() end;"
            +"function on_task_done(name,ok,result) local s=memory.get('trade_status') or {};if ok then memory.set('done',true) elseif s.acquired==1 and s.stored==1 and s.retryClock>wallClock() then memory.set('cooled',true);memory.set('cool_checks',(memory.get('cool_checks') or 0)+1) else memory.set('failure',s.blocker or tostring(result)) end end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        var named=new ItemStack(Items.WHEAT,8);named.setHoverName(Component.literal("Protected feed"));Folks.get(name).getInventory().setItem(9,named);
        Folks.get(name).getInventory().setItem(10,new ItemStack(Items.WHEAT,40));Folks.get(name).getInventory().setItem(11,new ItemStack(Items.WHEAT,12));Folks.get(name).getInventory().setItem(12,new ItemStack(Items.EMERALD,2));
        h.runAfterDelay(10,()->{h.assertTrue(Folks.get(name).hasLineOfSight(trader),"fixture shop is not visible");WayfolkTests.lua(name,"memory.set('ready',true)");});
        int before=ReloadCoordinator.generation();int[] phase={0},opens={0};
        h.succeedWhen(()->{
            String failure=WayfolkTests.lua(name,"memory.get('failure')");if(!failure.equals("nil"))h.fail(failure);
            if(phase[0]==0&&"1".equals(WayfolkTests.lua(name,"memory.get('cool_checks')"))) {
                h.assertTrue(trader.completed==1&&trader.getOffers().get(0).isOutOfStock(),"did not exhaust actual stock after one purchase");
                opens[0]=trader.opens;phase[0]=1;ReloadCoordinator.request("native");
            }
            if(phase[0]==1&&WayfolkTests.reloaded(h,Folks.get(name),before)) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local j=memory.get('__job');return j.id==memory.get('original_job') and j.plan.trade.retryClock==1300 and j.plan.trade.goal.count==2 and j.plan.trade.acquired==1 and j.plan.trade.stored==1")),"stock wait did not survive reload");
                phase[0]=2;WayfolkTests.lua(name,"memory.set('allow_once',true)");
            }
            if(phase[0]==2&&"2".equals(WayfolkTests.lua(name,"memory.get('cool_checks')"))) {
                h.assertTrue(trader.opens==opens[0]&&trader.completed==1,"cooldown reopened or bought from the shop");
                // Isolated external-condition setup, not a production resetUses
                // action or a claim about naturally scheduled NPC work.
                trader.restock();h.assertTrue(!trader.getOffers().get(0).isOutOfStock(),"vanilla restock did not expose new stock");
                WayfolkTests.lua(name,"memory.set('fixture_clock',1301);memory.set('allow_once',true)");phase[0]=3;
            }
            h.assertTrue(phase[0]==3&&"true".equals(WayfolkTests.lua(name,"memory.get('done')")),"same stock goal is not complete");
            h.assertTrue(trader.completed==2&&trader.getOffers().get(0).getUses()==1,"restock retry repeated or skipped a purchase");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==20&&Folks.get(name).getInventory().getItem(11).getCount()==12&&Folks.get(name).getInventory().getItem(9).getCount()==8&&ItemStack.isSameItemSameTags(named,Folks.get(name).getInventory().getItem(9)),"stock retry spent reserved/custom input");
            h.assertTrue(WayfolkTests.count(name,Items.EMERALD)==2&&chest.getItem(0).getCount()==7&&chest.getItem(1).getCount()==3&&ItemStack.isSameItemSameTags(namedStored,chest.getItem(1)),"stock retry did not deliver exactly two fresh outputs");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('trade_status');local r=memory.get('requests')[1];return s.job==memory.get('original_job') and s.count==2 and s.acquired==2 and s.stored==2 and s.paid.wheat==40 and r.recipient=='other-owner' and r.retryClock==999999 and r.outputs[1].ingredientReserve.wheat==12 and memory.get('__transfer')==nil and memory.get('__job')==nil")),"stock retry changed goal/receipt/custody");
            System.out.println("PASS actual sold-out offers/cooldown/native reload/controlled vanilla restock: same goal,2 buys/2 stored, exact private/plain/custom conservation; natural worksite timing unclaimed");
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }
}
