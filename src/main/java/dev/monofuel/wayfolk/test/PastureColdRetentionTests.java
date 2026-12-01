package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FenceGateBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Reopens a copy of the actually passed owned pasture world; never builds it. */
@GameTestHolder("wayfolk_pasture_cold_retention")
@PrefixGameTestTemplate(false)
public class PastureColdRetentionTests {
    @GameTest(template="empty16",timeoutTicks=600)
    public static void savedAnimalsBarriersFeedAndDoneReceiptReturnWithoutReplayingWork(GameTestHelper h) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("owned isolated world required");
        String source=System.getenv("WAYFOLK_PASTURE_RETAINED_PROOF");
        if(source==null) throw new IllegalStateException("original passing pasture proof is required");
        var proof=JsonParser.parseString(Files.readString(Path.of(source))).getAsJsonObject();
        var p=proof.getAsJsonObject("pasture");
        int x=p.get("x").getAsInt(),y=p.get("y").getAsInt(),z=p.get("z").getAsInt();
        BlockPos template=h.absolutePos(BlockPos.ZERO);
        h.assertTrue(x-3>template.getX()+16 || x+5<template.getX() || z-8>template.getZ()+16 || z+3<template.getZ(),"readback template overlaps retained pasture");
        h.getLevel().getChunk(x>>4,z>>4);
        String name=proof.get("bot").getAsString();
        h.assertTrue(Folks.spawn(h.getLevel().getServer(),name),"same saved bot could not rejoin");
        var folk=Folks.get(name);
        h.succeedWhen(()->{
            int cows=0,sheep=0,chickens=0;
            for(var entry:p.getAsJsonObject("animals").entrySet()) {
                var a=h.getLevel().getEntity(UUID.fromString(entry.getKey()));
                h.assertTrue(a!=null && a.isAlive(),"saved animal UUID did not load");
                h.assertTrue(a.getX()>x-3 && a.getX()<x+4 && a.getZ()>z-8 && a.getZ()<z+4 && Math.abs(a.getY()-y)<1.2,"saved animal escaped retained enclosure");
                if(a.getType()==net.minecraft.world.entity.EntityType.COW) cows++;
                else if(a.getType()==net.minecraft.world.entity.EntityType.SHEEP) sheep++;
                else if(a.getType()==net.minecraft.world.entity.EntityType.CHICKEN) chickens++;
            }
            h.assertTrue(cows==1 && sheep==1 && chickens==1,"saved three-species set changed");
            for(var value:p.getAsJsonArray("cells")) {
                var c=value.getAsJsonObject();var at=new BlockPos(c.get("x").getAsInt(),c.get("y").getAsInt(),c.get("z").getAsInt());
                var state=h.getLevel().getBlockState(at);
                h.assertTrue(net.minecraft.core.registries.BuiltInRegistries.BLOCK.getKey(state.getBlock()).getPath().equals(c.get("item").getAsString()),"saved pasture block changed");
                if(state.getBlock() instanceof FenceGateBlock) h.assertTrue(!state.getValue(FenceGateBlock.OPEN),"saved gate reopened");
            }
            var c=p.getAsJsonArray("cells").get(p.get("chest").getAsInt()-1).getAsJsonObject();
            var chest=(Container)h.getLevel().getBlockEntity(new BlockPos(c.get("x").getAsInt(),y,c.get("z").getAsInt()));
            int wheat=0,seeds=0;
            for(int i=0;i<chest.getContainerSize();i++) {
                var stack=chest.getItem(i);if(stack.is(Items.WHEAT)) wheat+=stack.getCount();if(stack.is(Items.WHEAT_SEEDS)) seeds+=stack.getCount();
            }
            h.assertTrue(wheat==10 && seeds==10,"saved feed changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.id==1 and r.kind=='pasture' and r.status=='done' and r.pasture.complete and memory.get('__transfer')==nil and memory.get('pasture_luring')==nil and tasks.current()==nil")),"saved completed receipt resumed work or lost custody");
            h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==2 && WayfolkTests.count(name,Items.WHEAT_SEEDS)==8,"cold carried stock changed");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.OAK_FENCE) && folk.getInventory().getItem(0).hasCustomHoverName() && folk.getInventory().getItem(0).getCount()==2,"cold named stock changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkPastureColdRetention").info("actual saved-world reload: same three original animal UUIDs, closed barriers/feed10+10, same DONE receipt/raw2/seed8/namedfence2, no work replay or animal respawn");
            WayfolkTests.despawn(h,name);
        });
    }
}
