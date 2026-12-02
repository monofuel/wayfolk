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
            +"task('observe villagers',function() local v,why=inspectVillagers();if not v then memory.set('failure',why) else memory.set('seen',v) end end) end;tasks.step() end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        ItemStack stock=new ItemStack(Items.WHEAT,8);stock.setHoverName(Component.literal("Protected food"));
        Folks.get(name).getInventory().add(stock);
        h.succeedWhen(()->{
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
