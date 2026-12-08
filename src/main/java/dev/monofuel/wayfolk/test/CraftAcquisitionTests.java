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

/** Normal private request, real furnace/crafting/delivery. Interpretation is controlled. */
@GameTestHolder("wayfolk_craft_acquisition")
@PrefixGameTestTemplate(false)
public class CraftAcquisitionTests {
    @GameTest(template="empty16",timeoutTicks=200,batch="natural_access_facts")
    public static void naturalAccessFactsAreObservedAndHazardsStayUnsafe(GameTestHelper h) {
        WayfolkTests.floor(h);
        var front=new BlockPos(4,2,5);var hidden=new BlockPos(4,1,6);var wet=new BlockPos(8,1,5);
        h.setBlock(4,1,5,Blocks.STONE);h.setBlock(front,Blocks.STONE);h.setBlock(hidden,Blocks.STONE);
        h.setBlock(wet,Blocks.STONE);h.setBlock(9,1,5,Blocks.WATER);
        var f=h.absolutePos(front);var b=h.absolutePos(hidden);var w=h.absolutePos(wet);
        String body="local v=inspectBlock("+f.getX()+","+f.getY()+","+f.getZ()+");"+
            "local b=inspectBlock("+b.getX()+","+b.getY()+","+b.getZ()+");"+
            "local w=inspectBlock("+w.getX()+","+w.getY()+","+w.getZ()+");"+
            "local tool=false;for _,item in ipairs(v.harvestTools or {}) do tool=tool or item=='wooden_pickaxe' end;"+
            "assert(v.block=='stone' and v.visible==true and v.ore==false and v.requiresTool==true and tool and not mining.hazard(v));"+
            "assert(b.visible==false and w.fluidAdjacent==true and mining.hazard(w)=='fluid beside it');memory.set('facts_done',true)";
        String policy="local started=false;function update() if not started then started=true;task('access facts',function() "+body+" end) end;tasks.step() end;function on_task_done(_,ok) if not ok then memory.set('facts_failed',true) end end";
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,3),policy);
        h.succeedWhen(()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('facts_done')==true and not memory.get('facts_failed')")),"natural visibility/tool/hazard observation incomplete");
            h.assertBlockPresent(Blocks.STONE,front);h.assertBlockPresent(Blocks.STONE,hidden);
            h.assertBlockPresent(Blocks.STONE,wet);h.assertBlockPresent(Blocks.WATER,new BlockPos(9,1,5));
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
    private static ItemStack named(net.minecraft.world.item.Item item,int count,String name) {
        var s=new ItemStack(item,count);s.setHoverName(Component.literal(name));return s;
    }
    private static int plain(Container c,net.minecraft.world.item.Item item) {
        int n=0;for(int i=0;i<c.getContainerSize();i++){var s=c.getItem(i);if(s.is(item)&&(!s.hasTag()||(s.isDamageableItem()&&s.getTag().size()==1&&s.getTag().contains("Damage"))))n+=s.getCount();}return n;
    }
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void privatePickaxePreparesOnlyMissingIngotsAndKeepsItsReceipt(GameTestHelper h) {
        pickaxe(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=6000,batch="craft_mining")
    public static void privatePickaxeFindsAndMinesItsOwnIron(GameTestHelper h) {
        pickaxe(h,true);
    }
    private static void pickaxe(GameTestHelper h,boolean mine) {
        pickaxe(h,mine,false);
    }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace) {
        pickaxe(h,mine,missingFurnace,false);
    }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow) { pickaxe(h,mine,missingFurnace,narrow,false); }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow,boolean quarryTool) { pickaxe(h,mine,missingFurnace,narrow,quarryTool,false); }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow,boolean quarryTool,boolean sharedBasic) { pickaxe(h,mine,missingFurnace,narrow,quarryTool,sharedBasic,false); }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow,boolean quarryTool,boolean sharedBasic,boolean woodBootstrap) { pickaxe(h,mine,missingFurnace,narrow,quarryTool,sharedBasic,woodBootstrap,false); }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow,boolean quarryTool,boolean sharedBasic,boolean woodBootstrap,boolean timber) { pickaxe(h,mine,missingFurnace,narrow,quarryTool,sharedBasic,woodBootstrap,timber,false); }
    static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow,boolean quarryTool,boolean sharedBasic,boolean woodBootstrap,boolean timber,boolean woodFuel) {
        pickaxe(h,mine,missingFurnace,narrow,quarryTool,sharedBasic,woodBootstrap,timber,woodFuel,false);
    }
    static void handTimberPickaxe(GameTestHelper h) {
        pickaxe(h,true,false,false,true,false,true,true,false,true);
    }
    private static void pickaxe(GameTestHelper h,boolean mine,boolean missingFurnace,boolean narrow,boolean quarryTool,boolean sharedBasic,boolean woodBootstrap,boolean timber,boolean woodFuel,boolean parkHand) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        if(mine) {
            for(int x=0;x<=34;x++)for(int z=0;z<=10;z++) {
                h.setBlock(x,0,z,Blocks.STONE);
                for(int y=1;y<=8;y++)h.setBlock(x,y,z,(z==0||z==10||x==0||x==34)?Blocks.BEDROCK:Blocks.AIR);
                h.setBlock(x,9,z,Blocks.BEDROCK);
            }
            for(int z=3;z<=5;z++)h.setBlock(28,1,z,Blocks.IRON_ORE);
        }
        var source=new BlockPos(3,1,5);var tools=new BlockPos(10,1,5);var metals=new BlockPos(10,1,9);
        var table=new BlockPos(7,1,8);var furnacePos=new BlockPos(6,1,narrow?9:8);
        for(var p:new BlockPos[]{source,tools,metals})h.setBlock(p,Blocks.CHEST);
        NewOwnerWoodTests.label(h,tools,"Tools");
        NewOwnerWoodTests.label(h,metals,"Metals");
        h.setBlock(table,Blocks.CRAFTING_TABLE);if(!missingFurnace)h.setBlock(furnacePos,Blocks.FURNACE);
        var stock=(Container)h.getBlockEntity(source);var destination=(Container)h.getBlockEntity(tools);
        var metalStore=(Container)h.getBlockEntity(metals);var furnace=(Container)h.getBlockEntity(furnacePos);
        var namedSource=named(Items.RAW_IRON,2,"Keep named source ore");
        var namedRaw=named(Items.RAW_IRON,2,"Keep carried ore");
        var namedIngots=named(Items.IRON_INGOT,2,"Keep carried ingots");
        var namedPick=named(Items.IRON_PICKAXE,1,"Keep personal pickaxe");
        stock.setItem(0,namedSource.copy());if(!mine)stock.setItem(1,new ItemStack(Items.RAW_IRON,8));
        stock.setItem(2,new ItemStack(Items.COAL,woodFuel?0:2));stock.setItem(3,new ItemStack(Items.STICK,timber?0:woodBootstrap?6:4));
        stock.setItem(4,new ItemStack(Items.OAK_PLANKS,8));
        if(!mine&&!missingFurnace)furnace.setItem(2,new ItemStack(Items.IRON_INGOT,1));
        if(mine&&!quarryTool)destination.setItem(0,new ItemStack(Items.STONE_PICKAXE));
        var suffix=Long.toString(System.nanoTime()%1000000,36);
        var owner=NewOwnerWoodTests.player(h,"Ca"+suffix,new BlockPos(1,1,14));
        String policy=OrdinaryCraftSupplyTests.requestPolicy("craft_items","{items={{item='iron_pickaxe',count=1}}}")+"""
            survival.poll=function() end
            local acceptedAction=on_agent_action
            function on_agent_action(...)
              acceptedAction(...)
              local r=memory.get('requests')[2]
              memory.set('fixture_top_delivery',{has=r.delivered~=nil,value=r.delivered})
            end
            """;
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        folk.getInventory().setItem(0,namedRaw.copy());folk.getInventory().setItem(1,namedIngots.copy());
        folk.getInventory().setItem(2,namedPick.copy());folk.getInventory().setItem(3,new ItemStack(Items.TORCH,4));
        if(parkHand) {
            folk.getInventory().setItem(3,new ItemStack(Items.FLINT,7));
            folk.getInventory().setItem(15,new ItemStack(Items.TORCH,4));
        }
        var namedFurnace=named(Items.FURNACE,1,"Keep personal furnace");
        var namedCobble=named(Items.COBBLESTONE,8,"Keep personal stone");
        if(missingFurnace) {
            folk.getInventory().setItem(4,namedFurnace.copy());folk.getInventory().setItem(5,namedCobble.copy());
            folk.getInventory().setItem(6,new ItemStack(Items.COBBLESTONE,16));folk.getInventory().setItem(7,new ItemStack(Items.IRON_INGOT));
        }
        var quarryStone=named(Items.COBBLESTONE,3,"Keep personal recipe stone");
        if(quarryTool) {
            folk.getInventory().setItem(4,quarryStone.copy());folk.getInventory().setItem(5,new ItemStack(Items.DIRT,11));if(sharedBasic)stock.setItem(5,new ItemStack(Items.WOODEN_PICKAXE));else if(!woodBootstrap)folk.getInventory().setItem(6,new ItemStack(Items.WOODEN_PICKAXE));
            for(int x=0;x<=34;x++)for(int z=0;z<=10;z++)h.setBlock(x,-1,z,Blocks.STONE);
        }
        var namedLog=named(Items.OAK_LOG,1,"Keep personal bootstrap log");
        var namedCoal=named(Items.COAL,2,"Keep personal fuel");
        if(woodFuel) {stock.setItem(5,new ItemStack(Items.OAK_LOG));stock.setItem(6,namedLog.copy());stock.setItem(7,namedCoal.copy());}
        if(woodBootstrap) {if(!timber)stock.setItem(5,new ItemStack(Items.OAK_LOG));folk.getInventory().setItem(7,namedLog.copy());}
        var namedAxe=named(Items.STONE_AXE,1,"Keep personal forestry axe");
        var namedSaplings=named(Items.OAK_SAPLING,2,"Keep personal replant saplings");
        if(timber) {
            destination.setItem(0,namedAxe.copy());destination.setItem(1,new ItemStack(Items.STONE_AXE));stock.setItem(6,namedSaplings.copy());stock.setItem(7,new ItemStack(Items.OAK_SAPLING,2));
            h.setBlock(18,0,6,Blocks.GRASS_BLOCK);
            for(int y=1;y<=4;y++)h.setBlock(18,y,6,Blocks.OAK_LOG);
            for(int x=17;x<=19;x++)for(int z=5;z<=7;z++)if(x!=18||z!=6)h.setBlock(x,4,z,Blocks.OAK_LEAVES);
        }
        boolean[] timberReload={false};
        int[] fullBarGeneration={-1}, flint={0};
        boolean[] parkedFlint={false}, resumedFullBar={false};
        boolean[] basicReload={false};
        boolean[] quarryReload={false};
        boolean[] sent={false},reloaded={false},walkReloaded={false};int[] generation={0},walkGeneration={-1};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var dst=h.absolutePos(tools);var metal=h.absolutePos(metals);
            var station=h.absolutePos(table);var oven=h.absolutePos(furnacePos);String actor=owner.getUUID().toString();
            WayfolkTests.lua(name,StorageMemoryFixture.hint("metals", metal)+
                StorageMemoryFixture.hint("tools", dst)+
                "memory.set('crafting_table',{x="+station.getX()+",y="+station.getY()+",z="+station.getZ()+"});memory.set('furnace',{x="+oven.getX()+",y="+oven.getY()+",z="+oven.getZ()+"});"+
                "memory.set('house',{wood='oak'});memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+"',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='oak_planks',count=8,delivered=0}}}});memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)");
            if(missingFurnace) {
                var a=h.absolutePos(new BlockPos(narrow?5:4,0,7));var b=h.absolutePos(new BlockPos(narrow?7:8,0,narrow?10:12));
                WayfolkTests.lua(name,"memory.set('furnace',nil);memory.set('house',{wood='oak',x0="+a.getX()+",x1="+b.getX()+",z0="+a.getZ()+",z1="+b.getZ()+",floorY="+a.getY()+"});local r=memory.get('requests');r[1].outputs[1].ingredientReserve={cobblestone=8};memory.set('requests',r)");
            }
            if(quarryTool) {
                var a=h.absolutePos(new BlockPos(4,0,7));var b=h.absolutePos(new BlockPos(8,0,12));
                WayfolkTests.lua(name,"memory.set('house',{wood='oak',x0="+a.getX()+",x1="+b.getX()+",z0="+a.getZ()+",z1="+b.getZ()+",floorY="+a.getY()+"})");
            }
            if(woodFuel)WayfolkTests.lua(name,"memory.set('house',nil)");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Please make one iron pickaxe from our raw metal supplies and put it in shared storage.",actor);
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0])return;
            if(parkHand && !timberReload[0]) {
                int stillStanding = 0;
                for(int y=1;y<=4;y++) if(h.getBlockState(new BlockPos(18,y,6)).is(Blocks.OAK_LOG)) stillStanding++;
                if(stillStanding>0 && stillStanding<4 && "true".equals(WayfolkTests.lua(name,
                        "local c=forestry.pendingCut();return c~=nil and c.hand==true"))) {
                    for(int slot=0;slot<9;slot++) if(folk.getInventory().getItem(slot).isEmpty()) {
                        folk.getInventory().setItem(slot,new ItemStack(Items.FLINT));
                        flint[0]++;
                    }
                    fullBarGeneration[0]=ReloadCoordinator.generation();
                    ReloadCoordinator.request("lua");
                    timberReload[0]=true;
                }
            }
            if(parkHand && timberReload[0] && "true".equals(WayfolkTests.lua(name,
                    "local c=forestry.pendingCut();return c~=nil and c.hand==true"))) {
                for(int slot=9;slot<36;slot++) {
                    var stack=folk.getInventory().getItem(slot);
                    if(stack.is(Items.FLINT)&&stack.getCount()==7) parkedFlint[0]=true;
                }
                if(WayfolkTests.reloaded(h,folk,fullBarGeneration[0])) resumedFullBar[0]=true;
            }
            if(timber&&!parkHand&&!timberReload[0]&&"true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];local w=r and r.toolPreparation;return w and w.timber and forestry.pendingCut()~=nil and countItem('^oak_log$')>1 or false"))) {ReloadCoordinator.request("lua");timberReload[0]=true;}
            if(woodBootstrap&&!basicReload[0]&&"true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];local w=r and r.toolPreparation;return w and w.upgrade and countItem('^oak_planks$')>0 and countItem('^wooden_pickaxe$')==0 or false"))) {ReloadCoordinator.request("lua");basicReload[0]=true;}
            if(quarryTool&&!quarryReload[0]&&"true".equals(WayfolkTests.lua(name,"return (memory.get('surface_stone_mined') or 0)>0 and memory.get('surface_stone_batch')~=nil"))) {ReloadCoordinator.request("lua");quarryReload[0]=true;}
            if(missingFurnace) {
                h.assertTrue(ItemStack.matches(folk.getInventory().getItem(4),namedFurnace),"named furnace was used instead of preparing an ordinary workstation");
                h.assertTrue(ItemStack.matches(folk.getInventory().getItem(5),namedCobble),"named cobblestone was used to prepare the furnace");
            }
            if(!ItemStack.isSameItemSameTags(stock.getItem(0),namedSource)||stock.getItem(0).getCount()!=2)h.fail("named source ore changed");
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked")&&!"true".equals(WayfolkTests.lua(name,"""
                local r=memory.get('requests')[2]
                local a=r.outputs[1].metalAcquisition
                return a and a.step.item=='raw_iron' and a.trip and a.trip.returned and not a.trip.exhausted
                  and r.outputs[1].preparationBlocker=='the bounded resource trip ended; the same goal and reached progress are retained at base'
                """))) h.fail("normal craft prerequisite blocked: "+WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r.error..' '..tostring(r.outputs[1].preparationBlocker)"));
            if(mine&&!quarryTool&&walkGeneration[0]<0&&"true".equals(WayfolkTests.lua(name,"""
                local a=memory.get('requests')[2].outputs[1].metalAcquisition
                return a and #a.search.visited>1 and not a.returned and (a.step.harvested or 0)==0 or false
                """))) {
                walkGeneration[0]=ReloadCoordinator.generation();
                ReloadCoordinator.request("lua");
            }
            if(walkGeneration[0]>=0&&!walkReloaded[0]) walkReloaded[0]=WayfolkTests.reloaded(h,folk,walkGeneration[0]);
            if(!reloaded[0]&&"true".equals(WayfolkTests.lua(name,"local b=memory.get('metal_batch');return b and not b.startup and b.inputRemaining==0 and b.remaining>0 or false"))) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");reloaded[0]=true;
            }
        });
        h.succeedWhen(()->{
            h.assertTrue("done".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'")),"same craft is unfinished");
            if(missingFurnace) {
                h.assertBlockPresent(Blocks.FURNACE,furnacePos);
                h.assertTrue(folk.getInventory().getItem(6).is(Items.COBBLESTONE)&&folk.getInventory().getItem(6).getCount()==8,"other request stone reserve changed during furnace preparation");
                if(narrow)h.assertBlockPresent(Blocks.AIR,new BlockPos(6,1,8));
            }
            h.assertTrue(reloaded[0]&&WayfolkTests.reloaded(h,folk,generation[0]),"smelting reload not committed");
            h.assertTrue(plain(destination,Items.IRON_PICKAXE)==1,"requested plain pickaxe not delivered");
            h.assertTrue(plain(stock,Items.RAW_IRON)==(mine?0:6)&&plain(stock,Items.COAL)==(woodFuel?0:1)&&plain(stock,Items.STICK)==(quarryTool?0:2)&&(woodFuel?plain(stock,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==10:woodBootstrap?plain(stock,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==9:plain(stock,Items.OAK_PLANKS)==8),"source quantity/reserve conservation failed");
            h.assertTrue(plain(metalStore,Items.IRON_INGOT)==0,"unnecessary ingots produced or left behind");
            for(var original:new ItemStack[]{namedRaw,namedIngots,namedPick}) {
                int n=folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,original)).mapToInt(ItemStack::getCount).sum();
                h.assertTrue(n==original.getCount(),"custom carried stock changed: "+original.getHoverName().getString());
            }
            if(woodBootstrap) {
                h.assertTrue(basicReload[0],"basic tool recipe was not actually interrupted before completion");
                h.assertTrue(plain(stock,Items.OAK_LOG)==0,"ordinary bootstrap log was not consumed exactly once");
                h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedLog)).mapToInt(ItemStack::getCount).sum()==1,"named bootstrap log was consumed");
            }
            if(timber) {
                h.assertTrue(timberReload[0],"owned timber cut was not actually interrupted");
                h.assertTrue(ItemStack.matches(stock.getItem(6),namedSaplings)&&plain(stock,Items.OAK_SAPLING)==1,"named source saplings moved or ordinary replant withdrawal was not exactly one");
                h.assertTrue(ItemStack.matches(destination.getItem(0),namedAxe)
                    &&plain(destination,Items.STONE_AXE)==(parkHand?1:0),"named or ordinary axe moved unexpectedly");
                h.assertBlockPresent(Blocks.OAK_SAPLING,new BlockPos(18,1,6));
                for(int y=2;y<=4;y++)h.assertBlockPresent(Blocks.AIR,new BlockPos(18,y,6));
                h.assertTrue(plain(stock,Items.OAK_LOG)+plain(folk.getInventory(),Items.OAK_LOG)==2,"four tree logs minus two actual recipe inputs not conserved");
                if(parkHand) {
                    h.assertTrue(parkedFlint[0]&&resumedFullBar[0],"the interrupted hand cut did not park its ordinary flint and resume after reload");
                    h.assertTrue(WayfolkTests.count(name,Items.FLINT)==7+flint[0]&&plain(folk.getInventory(),Items.STONE_AXE)==0,
                        "fixture filler changed or an axe replaced the hand cut");
                } else {
                    h.assertTrue(folk.getInventory().items.stream().anyMatch(v->v.is(Items.STONE_AXE)&&!v.hasCustomHoverName()&&v.getDamageValue()==4),"four actual trunk axe uses not retained");
                }
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local l=memory.get('forestry_ledger');return l and l.felled==1 and l.planted==1 and forestry.pendingCut()==nil and memory.get('requests')[2].toolPreparation==nil")),"timber/replant/tool ownership was not settled");
                System.out.println(parkHand
                    ?"PASS full hotbar during hand cut: ordinary flint parked intact, original four trunk cuts/replant and iron pick delivered across reload, named stock and both axes retained"
                    :"PASS same private iron goal from natural timber: four actual trunk breaks/replant -> two ordinary log recipes -> wood/stone/iron tool progression; shared plain axe and one replant sapling fetched with named source stock retained, no supplied ordinary logs/sticks, original named/reserved/private receipts retained through owned-cut reload");
            }
            if(woodFuel) {
                h.assertTrue(ItemStack.matches(stock.getItem(6),namedLog)&&ItemStack.matches(stock.getItem(7),namedCoal),"named wood or fuel changed");
                h.assertTrue(plain(stock,Items.OAK_LOG)==0,"one ordinary log was not converted exactly once");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('house')==nil")),"fixture acquired an unrequested house record");
                System.out.println("PASS fresh-owner private iron pick without house/coal: ordinary1log ->4planks ->2fuel/2newleftover; actual2rawsmelt+startup1ingot ->1toolstored through reload; other8planks/named wood+fuel/private custody retained");
            }
            if(sharedBasic)h.assertTrue(plain(destination,Items.WOODEN_PICKAXE)==0&&plain(stock,Items.WOODEN_PICKAXE)==0,"explicit shared prerequisite was not fetched or was duplicated");
            if(quarryTool) {
                h.assertTrue(quarryReload[0],"surface stone pickup checkpoint was not reloaded");
                h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,quarryStone)).mapToInt(ItemStack::getCount).sum()==3,"named stone was spent instead of fresh quarry supply");
                h.assertTrue(WayfolkTests.count(name,Items.DIRT)==8,"owned quarry ground was not restored with exactly three dirt");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"return memory.get('surface_stone_mined')==3 and memory.get('surface_stone_batch')==nil and next((memory.get('__job') or {}).excavations or {})==nil")),"quarry completion/custody changed");
                h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.WOODEN_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==3),"three real wooden-pick surface breaks not retained");
            }
            h.assertTrue(WayfolkTests.count(name,Items.TORCH)==4,"unrelated torch stock changed");
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local other,r=table.unpack(memory.get('requests'));local old=memory.get('fixture_top_delivery');return r.id==35 and r.kind=='craft' and r.actor=='"+actor+"' and r.recipient=='"+actor+"' and r.outputs[1].item=='iron_pickaxe' and r.outputs[1].count==1 and r.outputs[1].delivered==1 and (r.delivered~=nil)==old.has and r.delivered==old.value and other.id==34 and other.outputs[1].delivered==0 and other.retryClock==memory.get('fixture_other_clock') and memory.get('metal_batch')==nil and memory.get('__transfer')==nil")),"request identity/delivery/custody changed");
            if(mine) {
                for(int z=3;z<=5;z++)h.assertBlockPresent(Blocks.AIR,new BlockPos(28,1,z));
                h.assertTrue(quarryTool?quarryReload[0]:walkReloaded[0],"required quarry-or-known-branch checkpoint was not reloaded");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r.outputs[1].metalAcquisition;return a and a.returned and a.step.breaks==3 and a.step.harvested==3 and #a.search.visited>1 and #a.search.visited<=24 and a.search.workHops>0 and a.search.workHops<=6 and a.search.backtrack==nil and a.origin.x==r.materialOrigin.x and a.origin.y==r.materialOrigin.y and a.origin.z==r.materialOrigin.z")),"no actual discovery/mining/return receipt");
                h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.STONE_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==3),"three real mining tool uses not retained");
                System.out.println("PASS same private pickaxe goal: discovered iron beyond initial scan, actual3 ore breaks/pickups -> smelt3 -> tool1 stored; actual return, original custom/private/reserve/reload custody retained");
            }
            if(!mine&&!woodFuel)System.out.println("PASS private iron pickaxe: existing plain ingot1 + fresh smelt2 -> correct tool1 stored; raw6/coal1/stick2/plank8/custom source2+carried2+2+1/other receipt/committed mid-smelt reload retained");
            if(quarryTool)System.out.println("PASS tool prerequisite: fresh surface stone3/restored ground/dirt3/wooden-pick wear3 -> stone tool -> same private iron goal3 ore/smelt3/tool1 stored; named stock/other receipt/quarry+smelt reloads retained");
            if(narrow)System.out.println("PASS managed narrow-room access: original inside-door6,8 stays clear; actual ordinary furnace6,9; same private pickaxe finishes actual source walks/smelting/crafting/delivery through reload, named and reserved stock retained");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
