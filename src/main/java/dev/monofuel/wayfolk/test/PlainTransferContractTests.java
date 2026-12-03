package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.entity.ChestBlockEntity;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Generic transfer compatibility, separate from the restarting request world. */
@GameTestHolder("wayfolk_plain_transfer_contract")
@PrefixGameTestTemplate(false)
public class PlainTransferContractTests {
    @GameTest(template="empty64x16",timeoutTicks=1200)
    public static void ordinaryFilterIsOptionalTypedAndChecksBothLiveSources(GameTestHelper h) throws Exception {
        WayfolkTests.floor(h);
        BlockPos chest=new BlockPos(5,1,3),at=h.absolutePos(chest);
        BlockPos neighbor=chest.east(2);
        h.setBlock(chest,Blocks.CHEST);
        h.setBlock(neighbor,Blocks.CHEST);
        ((ChestBlockEntity)h.getBlockEntity(neighbor)).setItem(0,new ItemStack(Items.RAW_IRON,7));
        ItemStack named=new ItemStack(Items.RAW_IRON);named.setHoverName(Component.literal("Explicit named transfer"));
        ((ChestBlockEntity)h.getBlockEntity(chest)).setItem(0,named);
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+
            "\nupdate=function() tasks.step() end\nfunction on_task_done(name,ok,result) memory.set('contract_result',{ok=ok,reason=tostring(result)}) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(5,1,5),policy);
        boolean[] started={false},finished={false};
        h.onEachTick(()->{
            if(finished[0] || WayfolkTests.lua(name,"tick").startsWith("error:")) return;
            if(!started[0]) {
                String task="task('ordinary_contract',function() local chest={x="+at.getX()+",y="+at.getY()+",z="+at.getZ()+"};"+
                    "local moved,why=storage.transfer(chest,'raw_iron','withdraw',1,nil,nil,true);assert(moved==0 and why and why:find('exact source slot',1,true),'unpinned ordinary request accepted');"+
                    "assert(storage.transfer(chest,'raw_iron','withdraw',1,0,nil,true)==0,'ordinary-only withdrawal moved named stock');"+
                    "assert(storage.transfer(chest,'raw_iron','withdraw',1,0)==1,'legacy omitted filter stopped explicit named transfer');"+
                    "assert(tools.observe());local source;for _,s in ipairs(inventory) do if s.item=='raw_iron' and s.count>0 then source=s.slot end end;assert(source~=nil,'named stock not observed carried');"+
                    "assert(storage.transfer(chest,'raw_iron','deposit',1,nil,source,true)==0,'ordinary-only deposit moved named stock');"+
                    "assert(next(memory.get('storage_capacity_needed') or {})==nil,'source rejection invented full storage');"+
                    "assert(storage.transfer(chest,'raw_iron','deposit',1,nil,nil,false)==1,'explicit false stopped named transfer');"+
                    "moved,why=storage.transfer(chest,'raw_iron','withdraw',1,0,nil,'yes');assert(moved==0 and why and why:find('must be a boolean',1,true),'malformed filter accepted');"+
                    "assert(countItem('^raw_iron$')==0,'contract left carried stock');end)";
                h.assertTrue(!WayfolkTests.lua(name,task).startsWith("error:"),"contract setup failed");started[0]=true;return;
            }
            String result=WayfolkTests.lua(name,"local r=memory.get('contract_result');return r and (r.ok and 'pass' or 'failed:'..r.reason) or 'pending'");
            if(result.startsWith("failed:")) h.fail(result);
            if(!result.equals("pass")) return;
            ItemStack retained=((ChestBlockEntity)h.getBlockEntity(chest)).getItem(0);
            h.assertTrue(retained.is(Items.RAW_IRON) && retained.getCount()==1 && retained.hasCustomHoverName() && retained.getHoverName().getString().equals("Explicit named transfer"),"named NBT/count changed");
            h.assertTrue(((ChestBlockEntity)h.getBlockEntity(neighbor)).countItem(Items.RAW_IRON)==7,"transfer touched the neighboring chest");
            org.slf4j.LoggerFactory.getLogger("WayfolkPlainContract").info("PASS real transfer contract: pinned ordinary-only withdraw/deposit reject changed named stock without false capacity; legacy omitted/false preserve explicit named transfer; unpinned/malformed flags reject before movement");
            finished[0]=true;WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
