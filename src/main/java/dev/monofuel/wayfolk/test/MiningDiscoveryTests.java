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

/** Ordinary private mining admission; controlled interpretation, actual world actions. */
@GameTestHolder("wayfolk_mining_discovery")
@PrefixGameTestTemplate(false)
public class MiningDiscoveryTests {
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void diamondGoalDiscoversWithoutOwnerChoosingASite(GameTestHelper h) {
        run(h,false);
    }
    static void run(GameTestHelper h,boolean craftTool) { run(h,craftTool,false); }
    static void run(GameTestHelper h,boolean craftTool,boolean smeltTool) {
        WayfolkTests.floor(h);
        for(int x=0;x<=34;x++)for(int z=0;z<=10;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++)h.setBlock(x,y,z,(z==0||z==10||x==0||x==34)?Blocks.BEDROCK:Blocks.AIR);
            h.setBlock(x,9,z,Blocks.BEDROCK);
        }
        var ore=new BlockPos(28,1,4);h.setBlock(ore,Blocks.DIAMOND_ORE);
        var wet=new BlockPos(23,1,8);h.setBlock(wet,Blocks.DIAMOND_ORE);h.setBlock(24,1,8,Blocks.WATER);
        h.setBlock(25,1,8,Blocks.STONE);h.setBlock(24,1,7,Blocks.STONE);
        h.setBlock(24,1,9,Blocks.STONE);h.setBlock(24,2,8,Blocks.STONE);
        var unstable=new BlockPos(25,1,2);h.setBlock(unstable,Blocks.DIAMOND_ORE);h.setBlock(25,2,2,Blocks.SAND);
        var chestPos=new BlockPos(3,1,5);h.setBlock(chestPos,Blocks.CHEST);
        var tablePos=new BlockPos(7,1,7);if(craftTool)h.setBlock(tablePos,Blocks.CRAFTING_TABLE);
        var ovenPos=new BlockPos(7,1,8);if(smeltTool)h.setBlock(ovenPos,Blocks.FURNACE);
        var oven=smeltTool?(Container)h.getBlockEntity(ovenPos):null;
        if(smeltTool)oven.setItem(1,new ItemStack(Items.COAL));
        var chest=(Container)h.getBlockEntity(chestPos);chest.setItem(0,new ItemStack(Items.OAK_PLANKS,8));
        var owner=NewOwnerWoodTests.player(h,"Dm"+Long.toString(System.nanoTime()%1000000,36),new BlockPos(1,1,9));
        String policy=OrdinaryCraftSupplyTests.requestPolicy("mine_ore","{items={{item='diamond',count=1}}}");
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,4),policy);var folk=Folks.get(name);
        var personal=new ItemStack(Items.DIAMOND,2);personal.setHoverName(Component.literal("Keep personal diamonds"));
        folk.getInventory().setItem(0,new ItemStack(Items.DIAMOND,2));folk.getInventory().setItem(1,personal.copy());
        folk.getInventory().setItem(2,new ItemStack(Items.IRON_PICKAXE));folk.getInventory().setItem(3,new ItemStack(Items.TORCH,4));
        var namedIron=new ItemStack(Items.IRON_INGOT,3);namedIron.setHoverName(Component.literal("Keep personal iron"));
        var namedStick=new ItemStack(Items.STICK,2);namedStick.setHoverName(Component.literal("Keep personal sticks"));
        if(craftTool) {
            folk.getInventory().setItem(2,namedIron.copy());folk.getInventory().setItem(3,new ItemStack(Items.IRON_INGOT,smeltTool?3:6));
            folk.getInventory().setItem(4,namedStick.copy());folk.getInventory().setItem(5,new ItemStack(Items.STICK,4));
            folk.getInventory().setItem(6,new ItemStack(Items.TORCH,4));
        }
        var namedRaw=new ItemStack(Items.RAW_IRON,3);namedRaw.setHoverName(Component.literal("Keep personal raw iron"));
        if(smeltTool) {folk.getInventory().setItem(7,new ItemStack(Items.RAW_IRON,3));folk.getInventory().setItem(8,namedRaw.copy());}
        boolean[] smeltReload={false};
        boolean[] sent={false},walkReload={false},pickupReload={false},toolReload={false};int[] generation={0};
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();String actor=owner.getUUID().toString();var p=h.absolutePos(chestPos);
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),"wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            WayfolkTests.lua(name,StorageMemoryFixture.hint("metals", p) + "memory.set('request_sequence',34);"+
                "memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+"',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='oak_planks',count=8,delivered=0}}}});memory.set('fixture_clock',memory.get('requests')[1].retryClock)");
            if(craftTool) {
                var t=h.absolutePos(tablePos);
                WayfolkTests.lua(name,"memory.set('crafting_table',{x="+t.getX()+",y="+t.getY()+",z="+t.getZ()+"});local r=memory.get('requests');r[1].outputs[1].ingredientReserve={iron_ingot=3,stick=2};memory.set('requests',r)");
            }
            if(smeltTool) {var o=h.absolutePos(ovenPos);WayfolkTests.lua(name,"memory.set('furnace',{x="+o.getX()+",y="+o.getY()+",z="+o.getZ()+"})");}
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),"Mine one diamond",actor);sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0])return;
            if(smeltTool&&!smeltReload[0]&&!oven.getItem(0).isEmpty()) {ReloadCoordinator.request("lua");smeltReload[0]=true;}
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked"))h.fail("ordinary diamond goal blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(craftTool&&!toolReload[0]&&folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==0)) {
                ReloadCoordinator.request("lua");toolReload[0]=true;
            }
            if(!walkReload[0]&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r and r.discovery;return a and a.search.backtrack~=nil or false"))) {
                WayfolkTests.lua(name,"local a=memory.get('requests')[2].discovery;memory.set('fixture_backtrack_index',a.search.backtrack.index)");
                ReloadCoordinator.request("lua");walkReload[0]=true;
            }
            if((walkReload[0]||craftTool&&toolReload[0])&&!pickupReload[0]&&ReloadCoordinator.status().get("phase").getAsString().equals("committed")&&
                "true".equals(WayfolkTests.lua(name,"local a=memory.get('requests')[2].discovery;return a and a.step.cut and a.step.cut.stage=='pickup' or false"))) {
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");pickupReload[0]=true;
            }
        });
        h.succeedWhen(()->{
            h.assertTrue("done".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'")),"diamond goal unfinished");
            h.assertTrue((craftTool?toolReload[0]:walkReload[0])&&pickupReload[0]&&WayfolkTests.reloaded(h,folk,generation[0]),"tool-or-branch/pickup reloads not committed");
            if(!craftTool) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                    local search=memory.get('requests')[2].discovery.search
                    local index=memory.get('fixture_backtrack_index')
                    return index and search.visited[index] and search.backtracked[tostring(index)]==true and search.backtrack==nil
                    """)), "the original saved backtrack row was not settled after reload");
            }
            h.assertTrue(chest.countItem(Items.DIAMOND)==1&&chest.countItem(Items.OAK_PLANKS)==8,"fresh diamond storage or other reserve changed");
            h.assertTrue(WayfolkTests.count(name,Items.DIAMOND)==4,"starting diamonds moved or duplicated");
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,personal)).mapToInt(ItemStack::getCount).sum()==2,"personal diamonds changed");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&s.getDamageValue()==1&&!s.hasCustomHoverName()),"real one-break tool receipt missing");
            h.assertTrue(WayfolkTests.count(name,Items.TORCH)==4,"unrelated torches changed");
            if(craftTool) {
                h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedIron)).mapToInt(ItemStack::getCount).sum()==3&&folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedStick)).mapToInt(ItemStack::getCount).sum()==2,"named tool materials were spent");
                h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.IRON_INGOT)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==3&&folk.getInventory().items.stream().filter(s->s.is(Items.STICK)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==2,"other request tool-material reserves were spent");
            }
            if(smeltTool) {
                h.assertTrue(smeltReload[0],"smelting checkpoint not reloaded");
                h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,namedRaw)).mapToInt(ItemStack::getCount).sum()==3,"named raw iron spent");
                h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.RAW_IRON)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==0&&oven.getItem(0).isEmpty()&&oven.getItem(2).isEmpty(),"supplied raw/tool furnace accounting changed");
                h.assertTrue(chest.countItem(Items.IRON_INGOT)==0&&WayfolkTests.lua(name,"memory.get('metal_batch')==nil").equals("true"),"tool smelting batch was stranded or overproduced");
            }
            h.assertBlockPresent(Blocks.AIR,ore);h.assertBlockPresent(Blocks.DIAMOND_ORE,wet);h.assertBlockPresent(Blocks.WATER,new BlockPos(24,1,8));
            h.assertBlockPresent(Blocks.DIAMOND_ORE,unstable);h.assertBlockPresent(Blocks.SAND,new BlockPos(25,2,2));
            String actor=owner.getUUID().toString();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local other,r=table.unpack(memory.get('requests'));local a=r.discovery;return r.id==35 and r.kind=='mine_ore' and r.autoDiscover and r.item=='diamond' and r.count==1 and r.recipient=='"+actor+"' and r.actor=='"+actor+"' and r.source.text=='Mine one diamond' and r.original.diamond==2 and r.minedBlocks==1 and r.yield.diamond==1 and r.stored.diamond==1 and a.returned and a.step.cut==nil and a.search.workHops<=6 and #a.search.visited<=24 and a.origin.x==r.target.x and a.origin.y==r.target.y and a.origin.z==r.target.z and other.retryClock==memory.get('fixture_clock') and other.outputs[1].delivered==0 and memory.get('__transfer')==nil")),"original goal/domain/private route/other receipt/custody changed");
            System.out.println("PASS ordinary implicit-site diamond goal: actual discovery + known-branch return/reload + fresh ore1/pickup reload + diamond1 stored; original plain2/named2/tool1/torch4/reserve8/other request retained; unsafe ores untouched");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }
}
