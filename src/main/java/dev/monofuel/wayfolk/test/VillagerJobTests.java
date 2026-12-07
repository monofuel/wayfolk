package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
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
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Full owned job: visible NPC discovery, real walking, buying and shared delivery. */
@GameTestHolder("wayfolk_villager_jobs")
@PrefixGameTestTemplate(false)
public class VillagerJobTests {
    private static final class Farmer extends Villager {
        private final ItemStack cost,result;
        private final int stock;
        Farmer(Level level) {this(level,new ItemStack(Items.WHEAT,20),new ItemStack(Items.EMERALD),12);}
        Farmer(Level level,ItemStack cost,ItemStack result,int stock) {super(EntityType.VILLAGER,level);this.cost=cost;this.result=result;this.stock=stock;}
        @Override public MerchantOffers getOffers() {
            if(offers==null) {
                offers=new MerchantOffers();
                var offer=new MerchantOffer(cost.copy(),result.copy(),stock,1,.05F);
                offer.increaseUses();offer.increaseUses();offers.add(offer);
            }
            return offers;
        }
    }

    @GameTest(template="empty16",timeoutTicks=1400)
    public static void buyStoreAndResumeSameGoalAfterReload(GameTestHelper h) {run(h,false);}

    @GameTest(template="empty16",timeoutTicks=1400)
    public static void cancelAfterPurchaseStoresCustodyWithoutAnotherBuy(GameTestHelper h) {run(h,true);}

    @GameTest(template="empty16",timeoutTicks=1800)
    public static void upkeepBorrowsOnlyNeededCurrencyAndStoresSpare(GameTestHelper h) {currency(h,false,false);}

    @GameTest(template="empty16",timeoutTicks=1800)
    public static void cancelAfterWithdrawalReturnsExactSharedCurrency(GameTestHelper h) {currency(h,true,false);}

    private static void ready(GameTestHelper h,String name,Farmer trader) {
        h.runAfterDelay(10,()->{
            var folk=Folks.get(name);
            h.assertTrue(folk.hasLineOfSight(trader)&&h.getLevel().getEntitiesOfClass(Villager.class,folk.getBoundingBox().inflate(24)).contains(trader),"fixture NPC is not ordinarily observable before the goal");
            WayfolkTests.lua(name,"memory.set('fixture_ready',true)");
        });
    }

    static void currency(GameTestHelper h,boolean cancel,boolean loaded) {
        currency(h, cancel, loaded, SourceEdit.NONE);
    }

    enum SourceEdit { NONE, REPLACE, JOIN }

    static void currency(GameTestHelper h, boolean cancel, boolean loaded, SourceEdit edit) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);h.setBlock(2,1,6,Blocks.CHEST);h.setBlock(4,1,7,Blocks.CHEST);
        var tools=(ChestBlockEntity)h.getBlockEntity(new BlockPos(2,1,6));var metals=(ChestBlockEntity)h.getBlockEntity(new BlockPos(4,1,7));
        var namedTool=new ItemStack(Items.WOODEN_HOE);namedTool.setHoverName(Component.literal("Owner's hoe"));tools.setItem(0,namedTool);
        metals.setItem(0,new ItemStack(Items.EMERALD,4));var namedCash=new ItemStack(Items.EMERALD,2);namedCash.setHoverName(Component.literal("Owner's emeralds"));metals.setItem(1,namedCash);
        NewOwnerWoodTests.label(h,new BlockPos(2,1,6),"Tools");
        if(!loaded) NewOwnerWoodTests.label(h,new BlockPos(4,1,7),"Metals & Fuel");
        BlockPos otherPos=new BlockPos(5,1,9);
        var otherCash=new ItemStack(Items.EMERALD,5);otherCash.setHoverName(Component.literal("Leave this chest alone"));
        if(loaded) {
            h.setBlock(otherPos,Blocks.CHEST);NewOwnerWoodTests.label(h,otherPos,"Metals & Fuel");
            ((ChestBlockEntity)h.getBlockEntity(otherPos)).setItem(0,otherCash.copy());
        }
        Farmer trader=new Farmer(h.getLevel(),new ItemStack(Items.EMERALD),new ItemStack(Items.STONE_HOE),12);
        BlockPos p=h.absolutePos(new BlockPos(11,1,3));trader.setPos(p.getX()+.5,p.getY(),p.getZ()+.5);trader.setNoAi(true);
        trader.setVillagerData(trader.getVillagerData().setProfession(VillagerProfession.TOOLSMITH));h.getLevel().addFreshEntity(trader);
        BlockPos t=h.absolutePos(new BlockPos(2,1,6)),m=h.absolutePos(new BlockPos(4,1,7));
        String registration=loaded?"":StorageMemoryFixture.hint("tools", t) + StorageMemoryFixture.hint("metals", m);
        String policy=WayfolkTests.normalPolicy("wait")+"\njobs.register('trade',function() local s=memory.get('__job').plan.trade;local goal=s and s.goal or trading.upkeepGoal(tools.upkeepNeeds());assert(goal,'no actual useful spare need');memory.set('trade_goal',goal);return upkeep.run('trade_supplies') end);"
            +"function update() if not memory.get('fixture_ready') then return end;if not memory.get('setup') then memory.set('setup',true);"+registration
            +"memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='clock',count=1,ingredientReserve={emerald=2}}}}});end;"
            +"if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('trade',{id='needed-shared-spare'}) end;tasks.step() end;"
            +"function on_task_done(name,ok,result) local s=memory.get('trade_status') or {};if ok or (s.cancelled and s.complete and s.stored==s.acquired) then memory.set('done',true) else memory.set('failure',s.blocker or tostring(result)) end end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        Folks.get(name).getInventory().setItem(10,new ItemStack(Items.EMERALD,2));
        var namedCarried=new ItemStack(Items.EMERALD,3);namedCarried.setHoverName(Component.literal("Private carried gems"));Folks.get(name).getInventory().setItem(9,namedCarried);
        ready(h,name,trader);
        boolean[] boundary={false};int generation=ReloadCoordinator.generation();
        int[] refundReload={-1};
        BlockPos currencyPos=new BlockPos(4,1,7);
        BlockPos peerPos=currencyPos.east();
        h.succeedWhen(()->{
            var folk=Folks.get(name);
            if (refundReload[0]>=0) h.assertTrue(WayfolkTests.reloaded(h,folk,refundReload[0]),"retained refund reload pending");
            String failure=WayfolkTests.lua(name,"memory.get('failure')");
            if(!boundary[0]&&"true".equals(WayfolkTests.lua(name,"local j=memory.get('__job');local s=j and j.plan.trade;return s and s.funds and s.funds.emerald==1 and not s.pending"))) {
                boundary[0]=true;h.assertTrue(trader.getOffers().get(0).getUses()==2,"currency boundary was after purchase");
                h.assertTrue(metals.getItem(0).getCount()==3,"the original source did not fund exactly one emerald");
                if (edit==SourceEdit.REPLACE) {
                    var other=(ChestBlockEntity)h.getBlockEntity(otherPos);
                    other.setItem(2,metals.getItem(0).copy());
                    other.setItem(3,metals.getItem(1).copy());
                    metals.clearContent();
                    h.setBlock(currencyPos,Blocks.AIR);
                    h.setBlock(currencyPos,Blocks.CHEST);
                    ((ChestBlockEntity)h.getBlockEntity(currencyPos)).setItem(0,new ItemStack(Items.GOLD_INGOT));
                } else if (edit==SourceEdit.JOIN) {
                    var left=Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING,Direction.NORTH).setValue(ChestBlock.TYPE,ChestType.LEFT);
                    h.setBlock(currencyPos,left);
                    h.setBlock(peerPos,left.setValue(ChestBlock.TYPE,ChestType.RIGHT));
                    ((ChestBlockEntity)h.getBlockEntity(peerPos)).setItem(0,new ItemStack(Items.GOLD_INGOT));
                }
                if(cancel)WayfolkTests.lua(name,"trading.cancel();tasks.cancel()");else ReloadCoordinator.request("native");
            }
            h.assertTrue(boundary[0],"did not acquire exact shared payment currency");
            if (edit!=SourceEdit.NONE) {
                BlockPos editedChest=edit==SourceEdit.REPLACE?currencyPos:peerPos;
                int refundInEditedChest=WayfolkTests.stored(h,editedChest,Items.EMERALD);
                h.assertTrue(refundInEditedChest==0 && !"true".equals(WayfolkTests.lua(name,"memory.get('done')")),
                    "the changed currency source received the refund or the job claimed delivery; edited chest emeralds="+refundInEditedChest);
                String blocker=edit==SourceEdit.REPLACE?"the currency source chest was replaced":"the currency source chest connection changed";
                h.assertTrue(failure.contains(blocker),"waiting for the exact currency source blocker: "+failure);
                h.assertTrue(WayfolkTests.count(name,Items.EMERALD)==6 && ItemStack.matches(folk.getInventory().getItem(9),namedCarried)
                    && trader.getOffers().get(0).getUses()==2,
                    "the retained refund, other carried stock or offer changed");
                h.assertTrue(WayfolkTests.stored(h,editedChest,Items.GOLD_INGOT)==1
                    && WayfolkTests.stored(h,edit==SourceEdit.REPLACE?otherPos:currencyPos,Items.EMERALD)==(edit==SourceEdit.REPLACE?10:5),
                    "the moved or neighboring stock changed");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                    local j=memory.get('__job');local s=j and j.plan.trade;local r=memory.get('requests')[1]
                    return s and s.cancelled and not s.complete and s.funds.emerald==1 and s.fundOrigins[1].count==1
                      and r.recipient=='other-owner' and r.retryClock==999999 and r.outputs[1].ingredientReserve.emerald==2
                      and not memory.get('__transfer')
                    """)),"the retained refund or another request changed");
                if (refundReload[0]<0) {
                    h.getLevel().getServer().saveEverything(true,false,true);
                    refundReload[0]=ReloadCoordinator.generation();
                    h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"refund reload not admitted");
                    h.assertTrue(false,"waiting for the retained refund reload");
                }
                trader.discard();WayfolkTests.despawn(h,name);
                return;
            }
            if(!failure.equals("nil"))h.fail(failure);
            if(!cancel)h.assertTrue(WayfolkTests.reloaded(h,folk,generation),"currency reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('done')")),"currency/spare settlement unfinished");
            h.assertTrue(metals.getItem(0).getCount()==(cancel?4:3)&&metals.getItem(1).getCount()==2&&ItemStack.isSameItemSameTags(namedCash,metals.getItem(1)),"shared payment/change or named cash changed");
            h.assertTrue(folk.getInventory().getItem(10).getCount()==2&&folk.getInventory().getItem(9).getCount()==3&&ItemStack.isSameItemSameTags(namedCarried,folk.getInventory().getItem(9)),"other private currency reserve changed");
            int bought=cancel?0:1;int stored=0;for(int i=0;i<tools.getContainerSize();i++)if(tools.getItem(i).is(Items.STONE_HOE))stored+=tools.getItem(i).getCount();
            h.assertTrue(stored==bought&&tools.getItem(0).getCount()==1&&ItemStack.isSameItemSameTags(namedTool,tools.getItem(0))&&trader.getOffers().get(0).getUses()==2+bought,"useful plain tool, existing custom tool or offer use changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('trade_status');local r=memory.get('requests')[1];return s.count==1 and s.acquired=="+bought+" and s.stored=="+bought+" and r.id==34 and r.recipient=='other-owner' and r.retryClock==999999 and r.outputs[1].ingredientReserve.emerald==2 and memory.get('__transfer')==nil and memory.get('__job')==nil")),"trade goal/currency/private receipt custody changed");
            if(loaded) {
                var other=(ChestBlockEntity)h.getBlockEntity(otherPos);
                h.assertTrue(ItemStack.matches(other.getItem(0),otherCash)&&other.getItem(1).isEmpty(),"refund or payment changed another loaded chest");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"return #((memory.get('storage') or {}).tools or {})==0 and #((memory.get('storage') or {}).metals or {})==0")),
                    "ordinary trade recreated chest registrations");
                other.clearContent();tools.clearContent();metals.clearContent();
            }
            h.assertTrue(folk.onGround()&&trader.getTradingPlayer()==null&&folk.containerMenu==folk.inventoryMenu,"currency job left movement/menu unsettled");
            System.out.println("PASS useful upkeep trade/shared currency: stored="+bought+", "+(cancel?"cancel/refund":"native reload"));
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }

    static void priority(GameTestHelper h) {run(h,false,true);}

    private static void run(GameTestHelper h,boolean cancel) {run(h,cancel,false);}

    private static void run(GameTestHelper h,boolean cancel,boolean priority) {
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
        String policy="jobs.register('priority_fixture',function() memory.set('priority_ran',true);return true end);jobs.shouldInterrupt=function(kind) return memory.get('priority_requested') and kind=='trade' end;"
            +"function update() if not memory.get('fixture_ready') then return end;if not memory.get('setup') then memory.set('setup',true);"
            +StorageMemoryFixture.hint("metals", storage)
            +"memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}});end;"
            +"if tasks.interrupted() then jobs.suspend();memory.set('priority_requested',nil);jobs.start('priority_fixture',{id='urgent'}) end;"
            +"if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('trade',{id='settlement-supply',item='emerald',count=2,maxCosts={wheat=20},budget={wheat=40}});if not memory.get('original_trade_id') then memory.set('original_trade_id',memory.get('__job').id) end end;tasks.step() end;"
            +"function on_task_done(name,ok,result) if name=='priority_fixture' then assert(ok);local b=assert(memory.get('background_job'));assert(b.id==memory.get('original_trade_id') and b.plan.trade.goal.id=='settlement-supply' and b.plan.trade.goal.count==2);memory.set('background_job',nil);memory.set('__job',b);return end;local s=memory.get('trade_status') or {};if ok or (s.cancelled and s.complete and s.stored==s.acquired) then memory.set('done',true) else memory.set('failure',s.blocker or tostring(result)) end end";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        var named=new ItemStack(Items.WHEAT,8);named.setHoverName(Component.literal("Protected feed"));
        Folks.get(name).getInventory().setItem(9,named);Folks.get(name).getInventory().setItem(10,new ItemStack(Items.WHEAT,40));
        Folks.get(name).getInventory().setItem(11,new ItemStack(Items.WHEAT,12));Folks.get(name).getInventory().setItem(12,new ItemStack(Items.EMERALD,2));
        ready(h,name,trader);
        int generation=ReloadCoordinator.generation();boolean[] boundary={false},reached={false};
        h.succeedWhen(()->{
            var folk=Folks.get(name);if(folk.distanceToSqr(trader)<=9)reached[0]=true;
            String failure=WayfolkTests.lua(name,"memory.get('failure')");if(!failure.equals("nil"))h.fail(failure);
            if(!boundary[0]&&"true".equals(WayfolkTests.lua(name,"local j=memory.get('__job');local s=j and j.plan.trade;return s and s.acquired==1 and s.stored==0 and s.holding.count==1"))) {
                boundary[0]=true;
                if(priority)WayfolkTests.lua(name,"memory.set('priority_requested',true)");
                else if(cancel)WayfolkTests.lua(name,"trading.cancel();tasks.cancel()");
                else ReloadCoordinator.request("native");
            }
            h.assertTrue(boundary[0]&&reached[0],"did not reach trader and own one fresh output");
            if(!cancel&&!priority)h.assertTrue(WayfolkTests.reloaded(h,folk,generation),"trade reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('done')")),"trade delivery not complete");
            int bought=cancel?1:2;
            h.assertTrue(trader.getOffers().get(0).getUses()==2+bought,"purchase repeated or offer not consumed");
            h.assertTrue(WayfolkTests.count(name,Items.WHEAT)==60-20*bought&&folk.getInventory().getItem(11).getCount()==12,"payment or other ingredient reserve changed");
            h.assertTrue(folk.getInventory().getItem(9).getCount()==8&&ItemStack.isSameItemSameTags(named,folk.getInventory().getItem(9)),"custom feed changed");
            h.assertTrue(WayfolkTests.count(name,Items.EMERALD)==2&&chest.getItem(0).getCount()==5+bought&&chest.getItem(1).getCount()==3&&ItemStack.isSameItemSameTags(namedStored,chest.getItem(1)),"fresh output delivery changed original carried/stored gems");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('trade_status');local r=memory.get('requests')[1];return s.count==2 and s.acquired=="+bought+" and s.stored=="+bought+" and s.paid.wheat=="+(20*bought)+" and r.id==34 and r.status=='blocked' and r.recipient=='other-owner' and r.retryClock==999999 and r.outputs[1].ingredientReserve.wheat==12 and memory.get('__transfer')==nil and memory.get('__job')==nil")),"goal, receipt, private deadline or pending custody changed");
            if(priority)h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=memory.get('trade_status');return memory.get('priority_ran') and not s.cancelled and s.job==memory.get('original_trade_id') and memory.get('background_job')==nil")),"priority work cancelled or replaced the original trade goal");
            h.assertTrue(folk.onGround()&&folk.distanceToSqr(storage.getX()+.5,storage.getY(),storage.getZ()+.5)<36,"did not physically return to shared storage");
            h.assertTrue(trader.getTradingPlayer()==null&&folk.containerMenu==folk.inventoryMenu,"merchant menu remained owned");
            System.out.println("PASS owned villager job: bought/stored="+bought+", exact plain/custom/private conservation, real route, "+(priority?"priority/resume":cancel?"cancel":"native reload"));
            trader.discard();WayfolkTests.despawn(h,name);
        });
    }
}
