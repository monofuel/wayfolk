package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.entity.npc.VillagerProfession;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.trading.MerchantOffer;
import net.minecraft.world.item.trading.MerchantOffers;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Full owned job: visible NPC discovery, real walking, buying and shared delivery. */
@GameTestHolder("wayfolk_villager_jobs")
@PrefixGameTestTemplate(false)
public class VillagerJobTests {
    private static final class Farmer extends Villager {
        Farmer(Level level) {super(EntityType.VILLAGER,level);}
        @Override public MerchantOffers getOffers() {
            if(offers==null) {
                offers=new MerchantOffers();
                var offer=new MerchantOffer(new ItemStack(Items.WHEAT,20),new ItemStack(Items.EMERALD),12,1,.05F);
                offer.increaseUses();offer.increaseUses();offers.add(offer);
            }
            return offers;
        }
    }

    @GameTest(template="empty16",timeoutTicks=1400)
    public static void buyStoreAndResumeSameGoalAfterReload(GameTestHelper h) {run(h,false);}

    @GameTest(template="empty16",timeoutTicks=1400)
    public static void cancelAfterPurchaseStoresCustodyWithoutAnotherBuy(GameTestHelper h) {run(h,true);}

    private static void run(GameTestHelper h,boolean cancel) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);h.setBlock(2,1,6,Blocks.CHEST);
        var chest=(ChestBlockEntity)h.getBlockEntity(new BlockPos(2,1,6));
        chest.setItem(0,new ItemStack(Items.EMERALD,5));
        var namedStored=new ItemStack(Items.EMERALD,3);namedStored.setHoverName(Component.literal("Retained gems"));chest.setItem(1,namedStored);
        Farmer trader=new Farmer(h.getLevel());BlockPos p=h.absolutePos(new BlockPos(11,1,3));
        trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);trader.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER));h.getLevel().addFreshEntity(trader);
        BlockPos storage=h.absolutePos(new BlockPos(2,1,6));
        String policy="function update() if not memory.get('setup') then memory.set('setup',true);"
            +"storage.register('metals',{x="+storage.getX()+",y="+storage.getY()+",z="+storage.getZ()+"});"
            +"memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}});end;"
            +"if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('trade',{id='settlement-supply',item='emerald',count=2,maxCosts={wheat=20},budget={wheat=40}}) end;tasks.step() end;"
            +"function on_task_done(name,ok,result) local s=memory.get('trade_status') or {};if ok or (s.cancelled and s.complete and s.stored==s.acquired) then memory.set('done',true) else memory.set('failure',s.blocker or tostring(result)) end end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        var named=new ItemStack(Items.WHEAT,8);named.setHoverName(Component.literal("Protected feed"));
        Folks.get(name).getInventory().setItem(9,named);Folks.get(name).getInventory().setItem(10,new ItemStack(Items.WHEAT,40));
        Folks.get(name).getInventory().setItem(11,new ItemStack(Items.WHEAT,12));Folks.get(name).getInventory().setItem(12,new ItemStack(Items.EMERALD,2));
        int generation=ReloadCoordinator.generation();boolean[] boundary={false},reached={false};
        h.succeedWhen(()->{
            var folk=Folks.get(name);if(folk.distanceToSqr(trader)<=9)reached[0]=true;
            String failure=WayfolkTests.lua(name,"memory.get('failure')");if(!failure.equals("nil"))h.fail(failure);
            if(!boundary[0]&&"true".equals(WayfolkTests.lua(name,"local j=memory.get('__job');local s=j and j.plan.trade;return s and s.acquired==1 and s.stored==0 and s.holding.count==1"))) {
                boundary[0]=true;
                if(cancel)WayfolkTests.lua(name,"trading.cancel();tasks.cancel()");
                else ReloadCoordinator.request("native");
            }
            h.assertTrue(boundary[0]&&reached[0],"did not reach trader and own one fresh output");
            if(!cancel)h.assertTrue(WayfolkTests.reloaded(h,folk,generation),"trade reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('done')")),"trade delivery not complete");
            int bought=cancel?1:2;
            h.assertTrue(trader.getOffers().get(0).getUses()==2+bought,"purchase repeated or offer not consumed");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==60-20*bought&&folk.getInventory().getItem(11).getCount()==12,"payment or other ingredient reserve changed");
            h.assertTrue(folk.getInventory().getItem(9).getCount()==8&&ItemStack.isSameItemSameTags(named,folk.getInventory().getItem(9)),"custom feed changed");
            h.assertTrue(WayfolkTests.count(name,Items.EMERALD)==2&&chest.getItem(0).getCount()==5+bought&&chest.getItem(1).getCount()==3&&ItemStack.isSameItemSameTags(namedStored,chest.getItem(1)),"fresh output delivery changed original carried/stored gems");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('trade_status');local r=memory.get('requests')[1];return s.count==2 and s.acquired=="+bought+" and s.stored=="+bought+" and s.paid.wheat=="+(20*bought)+" and r.id==34 and r.status=='blocked' and r.recipient=='other-owner' and r.retryClock==999999 and r.outputs[1].ingredientReserve.wheat==12 and memory.get('__transfer')==nil and memory.get('__job')==nil")),"goal, receipt, private deadline or pending custody changed");
            h.assertTrue(folk.onGround()&&folk.distanceToSqr(storage.getX()+.5,storage.getY(),storage.getZ()+.5)<36,"did not physically return to shared storage");
            h.assertTrue(trader.getTradingPlayer()==null&&folk.containerMenu==folk.inventoryMenu,"merchant menu remained owned");
            System.out.println("PASS owned villager job: bought/stored="+bought+", exact plain/custom/private conservation, real route, "+(cancel?"cancel":"native reload"));
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }
}
