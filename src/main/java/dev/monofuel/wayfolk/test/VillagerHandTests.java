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
import net.minecraft.world.item.trading.MerchantOffer;
import net.minecraft.world.item.trading.MerchantOffers;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_villager_hand")
@PrefixGameTestTemplate(false)
public class VillagerHandTests {
    private static final class Shop extends Villager {
        Shop(Level level) {super(EntityType.VILLAGER,level);}
        @Override public MerchantOffers getOffers() {
            if(offers==null) {offers=new MerchantOffers();offers.add(new MerchantOffer(new ItemStack(Items.WHEAT,20),new ItemStack(Items.EMERALD),12,1,0F));}
            return offers;
        }
    }
    @GameTest(template="empty16",timeoutTicks=1200)
    public static void fullHotbarUsesFreeBackpackWithoutMovingCustomStacks(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);h.setBlock(2,1,6,Blocks.CHEST);var chest=(ChestBlockEntity)h.getBlockEntity(new BlockPos(2,1,6));
        chest.setItem(0,new ItemStack(Items.EMERALD,5));var named=new ItemStack(Items.EMERALD,3);named.setHoverName(Component.literal("Original gems"));chest.setItem(1,named);
        Shop trader=new Shop(h.getLevel());BlockPos p=h.absolutePos(new BlockPos(11,1,3));trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);trader.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.FARMER));h.getLevel().addFreshEntity(trader);
        BlockPos storage=h.absolutePos(new BlockPos(2,1,6));
        String policy="function update() if not memory.get('ready') then return end;if not memory.get('setup') then memory.set('setup',true);storage.register('metals',{x="+storage.getX()+",y="+storage.getY()+",z="+storage.getZ()+"});memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}});end;"
            +"if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('trade',{id='full-hotbar',item='emerald',count=1,maxCosts={wheat=20},budget={wheat=20}}) end;tasks.step() end;"
            +"function on_task_done(name,ok,result) if ok then memory.set('done',true) else memory.set('failure',(memory.get('trade_status') or {}).blocker or tostring(result)) end end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);ItemStack[] original=new ItemStack[9];
        for(int slot=0;slot<9;slot++) {
            original[slot]=new ItemStack(slot==1?Items.STONE_SHOVEL:Items.COBBLESTONE);
            if(slot!=1)original[slot].setHoverName(Component.literal("Protected hotbar "+slot));
            Folks.get(name).getInventory().setItem(slot,original[slot].copy());
        }
        Folks.get(name).getInventory().setItem(10,new ItemStack(Items.WHEAT,40));Folks.get(name).getInventory().setItem(11,new ItemStack(Items.WHEAT,12));Folks.get(name).getInventory().setItem(12,new ItemStack(Items.EMERALD,2));
        h.runAfterDelay(10,()->{h.assertTrue(Folks.get(name).hasLineOfSight(trader)&&h.getLevel().getEntitiesOfClass(Villager.class,Folks.get(name).getBoundingBox().inflate(24)).contains(trader),"fixture shop not observable");WayfolkTests.lua(name,"memory.set('ready',true)");});
        h.succeedWhen(()->{
            String failure=WayfolkTests.lua(name,"memory.get('failure')");if(!failure.equals("nil"))h.fail(failure);
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('done')")),"full-hotbar trade not delivered");
            var folk=Folks.get(name);
            for(int slot=0;slot<9;slot++)if(slot!=1)h.assertTrue(ItemStack.matches(original[slot],folk.getInventory().getItem(slot)),"custom hotbar slot changed: "+slot);
            h.assertTrue(ItemStack.matches(original[1],folk.getInventory().getItem(9))&&folk.getInventory().getItem(1).isEmpty(),"ordinary working shovel was not parked intact");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==32&&folk.getInventory().getItem(11).getCount()==12&&WayfolkTests.count(name,Items.EMERALD)==2&&chest.getItem(0).getCount()==6&&chest.getItem(1).getCount()==3&&ItemStack.isSameItemSameTags(named,chest.getItem(1)),"payment/output or original custom stock changed");
            h.assertTrue(trader.getOffers().get(0).getUses()==1&&trader.getTradingPlayer()==null&&folk.containerMenu==folk.inventoryMenu,"purchase or menu did not settle exactly once");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('trade_status');local r=memory.get('requests')[1];return s.count==1 and s.acquired==1 and s.stored==1 and s.paid.wheat==20 and r.recipient=='other-owner' and r.retryClock==999999 and r.outputs[1].ingredientReserve.wheat==12 and memory.get('__transfer')==nil and memory.get('__job')==nil")),"goal/private receipt/custody changed");
            System.out.println("PASS full9 hotbar + free backpack: real swap/approach/1buy/1stored; all8custom slots/shovel/private reserve/original stock exact");
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }
}
