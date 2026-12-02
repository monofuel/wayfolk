package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.npc.Villager;
import net.minecraft.world.entity.npc.VillagerProfession;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.item.trading.MerchantOffers;
import net.minecraft.world.item.trading.MerchantOffer;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Actual NPC reads must not open menus, generate offers or interrupt another trader. */
@GameTestHolder("wayfolk_villager_observation")
@PrefixGameTestTemplate(false)
public class VillagerObservationTests {
    private static final class ObservedVillager extends Villager {
        int generated;
        ObservedVillager(Level level) {super(EntityType.VILLAGER,level);}
        @Override public MerchantOffers getOffers() {
            if(offers==null)generated++;
            return super.getOffers();
        }
        boolean hasOffers() {return offers!=null;}
    }

    private static final class ShopVillager extends Villager {
        int generated;
        ShopVillager(Level level) {super(EntityType.VILLAGER,level);}
        @Override public MerchantOffers getOffers() {
            if(offers==null) {
                generated++;offers=new MerchantOffers();
                MerchantOffer offer=new MerchantOffer(new ItemStack(Items.WHEAT,20),new ItemStack(Items.EMERALD),12,1,.05F);
                offer.increaseUses();offer.increaseUses();offers.add(offer);
            }
            return offers;
        }
    }

    @GameTest(template="empty16",timeoutTicks=500)
    public static void singlePurchaseRetainsExactPaymentAndLostResultReceipt(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);ShopVillager trader=new ShopVillager(h.getLevel());
        BlockPos p=h.absolutePos(new BlockPos(5,1,3));trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);trader.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER));h.getLevel().addFreshEntity(trader);
        String policy="local started=false;function update() if not started then started=true;"
            +"if not memory.get('trade_setup') then memory.set('other_receipt',{id=34,recipient='other-owner',retryClock=999999,ingredientReserve={wheat=12}});memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}});memory.set('trade_setup',true) end;task('purchase',function() "
            +"local p=memory.get('trade_plan');if not p then local seen=assert(inspectVillagerOffers("+trader.getId()+",'"+trader.getUUID()+"'));local o=seen.offers[1];"
            +"local inventory=assert(inspectInventory());p=assert(trading.prepare({id="+trader.getId()+",uuid='"+trader.getUUID()+"'},o,inventory,{item='minecraft:emerald',count=1},{wheat=20},'fixture:'..me.name));assert(p.sources[1].slot==10);"
            +"p.cost.count=19;local wrong=tradeVillager(p);assert(not wrong,'changed price was accepted');p.cost.count=20;"
            +"p.sources[1]={slot=9,count_before=8};local named=tradeVillager(p);assert(not named,'named payment was accepted');p.sources[1]={slot=10,count_before=40};"
            +"memory.set('trade_plan',p);end;local paid,why=tradeVillager(p);assert(paid,why);assert(paid.uses_before==2 and paid.uses_after==3 and paid.received.count==1);"
            +"memory.set('purchase_reply',paid);memory.set('purchase_checked',true);end) end;tasks.step() end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        ItemStack named=new ItemStack(Items.WHEAT,8);named.setHoverName(Component.literal("Protected food"));
        Folks.get(name).getInventory().setItem(9,named);Folks.get(name).getInventory().setItem(10,new ItemStack(Items.WHEAT,40));
        Folks.get(name).getInventory().setItem(11,new ItemStack(Items.WHEAT,12));
        boolean[] requested={false};int generation=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            if(!requested[0]&&"true".equals(WayfolkTests.lua(name,"memory.get('purchase_checked')"))) {
                h.assertTrue(trader.getOffers().get(0).getUses()==3,"first purchase did not consume exactly one use");
                WayfolkTests.lua(name,"memory.set('purchase_checked',nil);memory.set('purchase_reply',nil)");
                requested[0]=true;dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0]&&WayfolkTests.reloaded(h,Folks.get(name),generation),"purchase reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('purchase_checked')")),"retained operation did not recover result");
            h.assertTrue(trader.getOffers().get(0).getUses()==3&&WayfolkTests.count(name,Items.EMERALD)==1,"lost result repeated the purchase");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==40&&Folks.get(name).getInventory().getItem(10).getCount()==20&&Folks.get(name).getInventory().getItem(11).getCount()==12,"payment used another reserved slot or wrong quantity");
            h.assertTrue(Folks.get(name).getInventory().getItem(9).getCount()==8&&ItemStack.isSameItemSameTags(named,Folks.get(name).getInventory().getItem(9)),"custom food was spent or mutated");
            h.assertTrue(Folks.get(name).containerMenu==Folks.get(name).inventoryMenu&&trader.getTradingPlayer()==null,"merchant custody not released");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('other_receipt');local accepted=memory.get('requests')[1];return r.id==34 and r.recipient=='other-owner' and r.retryClock==999999 and r.ingredientReserve.wheat==12 and accepted.id==34 and accepted.status=='blocked' and accepted.retryClock==999999 and accepted.outputs[1].ingredientReserve.wheat==12 and memory.get('__transfer')==nil")),"other private receipt/deadline changed");
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=300)
    public static void reachedOffersUseOrdinaryMenuAndNeverPay(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        ShopVillager trader=new ShopVillager(h.getLevel());
        BlockPos p=h.absolutePos(new BlockPos(5,1,3));
        trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);trader.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER));
        h.getLevel().addFreshEntity(trader);
        String policy="local started=false;function update() if not started then started=true;"
            +"memory.set('other_receipt',{id=34,count=4,recipient='other-owner',retryClock=999999});"
            +"task('offers',function() local v,why=inspectVillagerOffers("+trader.getId()+",'"+trader.getUUID()+"');"
            +"if v then memory.set('seen',v) else memory.set('failure',why) end;memory.set('checked',true) end) end;tasks.step() end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        ItemStack named=new ItemStack(Items.WHEAT,8);named.setHoverName(Component.literal("Protected food"));
        // Main hand remains empty; carried plain/custom stock must not pay.
        Folks.get(name).getInventory().setItem(9,named);
        Folks.get(name).getInventory().setItem(10,new ItemStack(Items.WHEAT,40));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('checked')")),"offers interaction not complete");
            h.assertTrue("nil".equals(WayfolkTests.lua(name,"memory.get('failure')")),"ordinary menu failed: "+WayfolkTests.lua(name,"memory.get('failure')"));
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local v=memory.get('seen');local o=v and v.offers[1];return v and v.offers_known and #v.offers==1 and o.index==0 and o.cost.item=='minecraft:wheat' and o.cost.count==20 and o.cost_b.count==0 and o.result.item=='minecraft:emerald' and o.result.count==1 and o.uses==2 and o.max_uses==12 and not o.out_of_stock")),"actual offer/cost/uses not returned");
            h.assertTrue(trader.generated==1&&trader.getTradingPlayer()==null,"ordinary menu not released");
            h.assertTrue(Folks.get(name).containerMenu==Folks.get(name).inventoryMenu,"owned menu not closed");
            h.assertTrue(trader.getOffers().get(0).getUses()==2,"inspection bought an offer");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==48&&WayfolkTests.count(name,Items.EMERALD)==0&&ItemStack.isSameItemSameTags(named,Folks.get(name).getInventory().getItem(9))&&Folks.get(name).getInventory().getItem(9).getCount()==8,"inspection spent or mutated stock");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('other_receipt');return r.id==34 and r.count==4 and r.recipient=='other-owner' and r.retryClock==999999 and memory.get('__transfer')==nil")),"other receipt/custody changed");
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=300)
    public static void visibleTraderFactsDoNotGenerateOrOpenOffers(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        for(int y=1;y<=4;y++)for(int z=0;z<=7;z++)h.setBlock(9,y,z,Blocks.STONE);
        ObservedVillager trader=new ObservedVillager(h.getLevel()),hidden=new ObservedVillager(h.getLevel());
        BlockPos p=h.absolutePos(new BlockPos(6,1,3)),behind=h.absolutePos(new BlockPos(12,1,3));
        trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);hidden.setPos(behind.getX()+.5,behind.getY(),behind.getZ()+.5);
        trader.setNoAi(true);hidden.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER));
        trader.setCustomName(Component.literal("Retained trader"));
        h.getLevel().addFreshEntity(trader);h.getLevel().addFreshEntity(hidden);
        String other=WayfolkTests.spawn(h,new BlockPos(5,1,5),"function update() end");
        trader.setTradingPlayer(Folks.get(other));
        String policy="local started=false;function update() if not started then started=true;"
            +"memory.set('other_receipt',{id=34,recipient='other-owner',retryClock=999999,count=4});"
            +"task('observe villagers',function() local v,why=inspectVillagers();if not v then memory.set('failure',why) else memory.set('seen',v) end;"
            +"local offers,blocked=inspectVillagerOffers("+trader.getId()+",'"+trader.getUUID()+"');assert(not offers and blocked=='that trader is already serving someone');"
            +"local stale,changed=inspectVillagerOffers("+trader.getId()+",'00000000-0000-0000-0000-000000000000');assert(not stale and changed=='the observed trader changed; look again');memory.set('refusals_checked',true) end) end;tasks.step() end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        ItemStack stock=new ItemStack(Items.WHEAT,8);stock.setHoverName(Component.literal("Protected food"));
        Folks.get(name).getInventory().add(stock);
        h.succeedWhen(()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('refusals_checked')")),"busy/stale interactions not checked");
            h.assertTrue("nil".equals(WayfolkTests.lua(name,"memory.get('failure')")),"villager read failed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local v=memory.get('seen');return v and v.ok and v.radius==24 and #v.villagers==1 and v.villagers[1].uuid=='"+trader.getUUID()+"' and v.villagers[1].profession=='farmer' and v.villagers[1].busy and v.villagers[1].named and not v.offers_known and v.offers==nil")),"visible scope, busy state or unknown offers were fabricated");
            h.assertTrue(trader.generated==0&&hidden.generated==0&&!trader.hasOffers()&&!hidden.hasOffers(),"inspection generated offers");
            h.assertTrue(trader.getTradingPlayer()==Folks.get(other),"inspection interrupted another trader");
            h.assertTrue(Folks.get(name).containerMenu==Folks.get(name).inventoryMenu,"inspection opened a menu");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==8&&Folks.get(name).getInventory().items.stream().anyMatch(s->s.is(Items.WHEAT)&&s.hasCustomHoverName()&&s.getHoverName().getString().equals("Protected food")&&s.getCount()==8),"inventory/NBT changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('other_receipt');return r.id==34 and r.recipient=='other-owner' and r.retryClock==999999 and r.count==4 and memory.get('__transfer')==nil")),"private receipt or custody changed");
            trader.setTradingPlayer(null);trader.discard();hidden.discard();
            WayfolkTests.despawn(h,name);WayfolkTests.despawn(h,other);
        });
    }
}
