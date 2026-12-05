package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Queries;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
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

@GameTestHolder("wayfolk_mining_approach")
@PrefixGameTestTemplate(false)
public class MiningApproachTests {
    @GameTest(template="empty16",timeoutTicks=2200)
    public static void privateIronGoalDetoursAndResumes(GameTestHelper h) {
        ironGoal(h, false);
    }

    @GameTest(template="empty16",timeoutTicks=2200,batch="named_mine_delivery")
    public static void privateIronGoalUsesTheExactLabeledChest(GameTestHelper h) {
        ironGoal(h, true);
    }

    private static void ironGoal(GameTestHelper h, boolean named) {
        WayfolkTests.floor(h);
        for(int x=4;x<=10;x++) for(int y=1;y<=3;y++) {
            h.setBlock(x,y,5,Blocks.STONE);
            h.setBlock(x,y,7,Blocks.STONE);
        }
        var ore=new BlockPos(7,1,6);
        var nearest=new BlockPos(2,1,4);
        var chestAt=named ? new BlockPos(12,1,4) : nearest;
        var protectedFloor=new BlockPos(4,0,6);
        h.setBlock(ore,Blocks.IRON_ORE);
        h.setBlock(chestAt,Blocks.CHEST);
        if (named) {
            h.setBlock(nearest,Blocks.CHEST);
            NewOwnerWoodTests.label(h,chestAt,"Blue Crate");
        }
        h.setBlock(protectedFloor,Blocks.POLISHED_ANDESITE);
        var chest=(Container)h.getBlockEntity(chestAt);
        chest.setItem(0,new ItemStack(Items.OAK_PLANKS,8));
        var owner=NewOwnerWoodTests.player(h,"Mr"+Long.toString(System.nanoTime()%1000000,36),new BlockPos(1,1,9));
        String message=named ? "Mine one raw iron and put it in the chest labeled Blue Crate." : "Mine one raw iron";
        String policy=OrdinaryCraftSupplyTests.requestPolicy("mine_ore",
            "{items={{item='raw_iron',count=1}},destination='" + (named ? "Blue Crate" : "") + "'}");
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,6),policy);
        var folk=Folks.get(name);
        var personal=new ItemStack(Items.RAW_IRON,2);personal.setHoverName(Component.literal("Keep personal raw iron"));
        folk.getInventory().setItem(0,new ItemStack(Items.RAW_IRON,2));
        folk.getInventory().setItem(1,personal.copy());
        folk.getInventory().setItem(9,new ItemStack(Items.IRON_PICKAXE));
        var target=h.absolutePos(ore);
        var pastOre=h.absolutePos(new BlockPos(10,1,6));
        String actor=owner.getUUID().toString();
        boolean[] sent={false},detoured={false},reachedEast={false},reload={false};
        int generation=ReloadCoordinator.generation();
        h.runAfterDelay(3,()->{
            var server=h.getLevel().getServer();
            h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                "wayfolk owner "+name+" "+owner.getGameProfile().getName())==1,"owner assignment failed");
            var unrestricted=path(folk,pastOre,null);
            h.assertTrue(standsOn(unrestricted,target),"the short vanilla path did not exercise the ore step");
            var excluded=path(folk,pastOre,target);
            h.assertTrue(!standsOn(excluded,target),"the calculated detour still stands on the ore");
            var chestPos=h.absolutePos(chestAt);
            var floorPos=h.absolutePos(protectedFloor);
            WayfolkTests.lua(name,(named ? "" : "storage.register('metals',{x="+chestPos.getX()+",y="+chestPos.getY()+",z="+chestPos.getZ()+"});")+
                "memory.set('settlement',{schema=1,roads={},buildings={existing={footprint={x0="+floorPos.getX()+",x1="+floorPos.getX()+
                ",z0="+floorPos.getZ()+",z1="+floorPos.getZ()+"}}}});"+
                "local clock=wallClock()+5000;memory.set('fixture_clock',clock);memory.set('request_sequence',34);"+
                "memory.set('requests',{{id=34,kind='craft',status='blocked',sender='FixtureOwner',actor='"+actor+
                "',recipient='"+actor+"',blockedAt=tick,retryAt=tick+100000,retryClock=clock,retryClockTick=tick+100000,"+
                "outputs={{item='oak_planks',count=8,delivered=0}}}})");
            ReloadCoordinator.privateChat(name,owner.getId(),owner.getGameProfile().getName(),message,actor);
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0]) return;
            h.assertTrue(!(folk.onGround() && folk.blockPosition().below().equals(target)),"the companion stood on its mining target");
            if(h.getLevel().getBlockState(target).is(Blocks.IRON_ORE)) {
                var relative=h.relativeVec(folk.position());
                detoured[0]|=Math.abs(relative.z-6.5)>1.5;
                reachedEast[0]|=relative.x>8 && Math.abs(relative.z-6.5)<0.4;
            }
            var state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if(state.equals("blocked")) h.fail("ordinary raw iron goal blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            if(!reload[0] && WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];local s=r and r.discovery and r.discovery.step;return s and s.cut and s.cut.stage=='breaking' or false").equals("true")) {
                ReloadCoordinator.request("lua");reload[0]=true;
            }
        });
        h.succeedWhen(()->{
            h.assertTrue(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status=='done' or false").equals("true"),
                "private iron goal unfinished");
            h.assertTrue(detoured[0]&&reachedEast[0]&&reload[0]&&WayfolkTests.reloaded(h,folk,generation),"actual detour, east stance or reload missing");
            int sentElsewhere=named ? WayfolkTests.stored(h,nearest,Items.RAW_IRON) : 0;
            h.assertTrue(chest.countItem(Items.RAW_IRON)==1 && chest.countItem(Items.OAK_PLANKS)==8 && sentElsewhere==0,
                "selected chest got "+chest.countItem(Items.RAW_IRON)+" raw iron; the nearer unrelated chest got "+sentElsewhere);
            h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,personal)).mapToInt(ItemStack::getCount).sum()==2
                && WayfolkTests.count(name,Items.RAW_IRON)==4,"original plain or named raw iron changed");
            h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&s.getDamageValue()==1),"single observed tool use missing");
            h.assertBlockPresent(Blocks.AIR,ore);
            h.assertBlockPresent(Blocks.POLISHED_ANDESITE,protectedFloor);
            h.assertTrue(WayfolkTests.lua(name,"""
                local other,r=table.unpack(memory.get('requests'))
                local a=r.discovery
                return r.id==35 and r.autoDiscover and r.item=='raw_iron' and r.count==1
                  and r.source.text=='%s' and r.original.raw_iron==2
                  and r.minedBlocks==1 and r.yield.raw_iron==1 and r.stored.raw_iron==1
                  and a.returned and a.step.cut==nil and memory.get('__transfer')==nil
                  and other.retryClock==memory.get('fixture_clock') and other.outputs[1].delivered==0
                """.formatted(message)).equals("true"),"goal, custody or other request clock changed");
            h.assertTrue(WayfolkTests.lua(name,"return memory.get('requests')[2].recipient").equals(actor),"private recipient changed");
            var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var saved = signals.getAsJsonArray("requests").get(1).getAsJsonObject();
            var discovery = saved.getAsJsonObject("discovery");
            h.assertTrue(saved.get("recipient").getAsString().equals(actor)
                && saved.getAsJsonObject("stored").get("raw_iron").getAsInt() == 1
                && discovery.get("returned").getAsBoolean()
                && discovery.getAsJsonObject("step").get("breaks").getAsInt() == 1
                && discovery.getAsJsonObject("travel").getAsJsonObject("edges").size() > 0,
                "typed observation lost the actual mined receipt or confirmed route");
            if (named) {
                var p=saved.getAsJsonObject("destinations").getAsJsonObject("raw_iron");
                var at=h.absolutePos(chestAt);
                h.assertTrue(saved.has("requestedDestination") && saved.get("requestedDestination").getAsString().equals("Blue Crate")
                    && p.get("x").getAsInt()==at.getX() && p.get("y").getAsInt()==at.getY() && p.get("z").getAsInt()==at.getZ(),
                    "the exact destination is missing from the typed receipt");
            }
            System.out.println("PASS companion private iron detour, actual reload, exact fresh break and storage, protected floor and old stock retained");
            Folks.despawn(h.getLevel().getServer(),name);
        });
    }

    private static JsonObject path(FolkPlayer folk,BlockPos target,BlockPos excluded) {
        var args=new JsonObject();
        args.addProperty("x",target.getX()+0.5);args.addProperty("z",target.getZ()+0.5);
        args.addProperty("targetY",target.getY());args.addProperty("radius",0.2);
        if(excluded!=null) {
            var support=new JsonObject();
            support.addProperty("x",excluded.getX());support.addProperty("y",excluded.getY());support.addProperty("z",excluded.getZ());
            args.add("avoidSupport",support);
        }
        var result=JsonParser.parseString(Queries.walkingPath(folk,args.toString())).getAsJsonObject();
        if(!result.get("ok").getAsBoolean()||!result.get("reached").getAsBoolean()) throw new AssertionError("fixture path unavailable: "+result);
        return result;
    }

    private static boolean standsOn(JsonObject path,BlockPos ore) {
        for(var entry:path.getAsJsonArray("nodes")) {
            var node=entry.getAsJsonObject();
            if(node.get("x").getAsDouble()==ore.getX()+0.5 && node.get("y").getAsDouble()==ore.getY()+1
                && node.get("z").getAsDouble()==ore.getZ()+0.5) return true;
        }
        return false;
    }
}
