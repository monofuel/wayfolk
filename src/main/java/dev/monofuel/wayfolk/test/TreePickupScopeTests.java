package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.entity.item.ItemEntity;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled pre-staged stock pickup, NOT fresh harvest or the original R29 random path. */
@GameTestHolder("wayfolk_tree_scope")
@PrefixGameTestTemplate(false)
public class TreePickupScopeTests {
    @GameTest(template="empty16",timeoutTicks=1500)
    public static void movingCollectorKeepsTheOriginalTreePickupScope(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("pickup scope requires the owned isolated world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        var origin=h.absolutePos(new BlockPos(8,1,8));
        String body="jobs.register('tree_scope_test',function() memory.set('scope_gain',chopTree("+origin.getX()+","+origin.getY()+","+origin.getZ()+"));return true end)\n"+
            "function update() if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('tree_scope_test') end tasks.step() end\n"+
            "function on_task_done(name,ok,result) memory.set('done',ok);if not ok then memory.set('failure',tostring(result)) end end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(6,1,8),body);
        var bot=Folks.get(name);
        bot.getInventory().setItem(0,new ItemStack(Items.STONE_AXE));
        bot.getInventory().setItem(1,new ItemStack(Items.DIRT,8));
        bot.getInventory().setItem(2,new ItemStack(Items.OAK_LOG,1));
        var custom=new ItemStack(Items.OAK_LOG,2);custom.setHoverName(net.minecraft.network.chat.Component.literal("Preserve personal logs"));
        bot.getInventory().setItem(3,custom);
        // Initial fixture stock only. No item moves/rescue after spawn. Both
        // groups are3.6blocks from the same origin, but7.2apart from each other.
        ItemEntity west=stock(h,new Vec3(4.9,1.05,8.5),6);
        ItemEntity east=stock(h,new Vec3(12.1,1.05,8.5),1);
        boolean[] finished={false};long started=System.nanoTime();
        h.onEachTick(()->{
            if(finished[0]) return;
            String failure=WayfolkTests.lua(name,"memory.get('failure') or 'none'");
            if(!failure.equals("none") && !failure.equals("error: no snapshot yet")) h.fail("controlled pickup executor failed: "+failure);
            if(!"true".equals(WayfolkTests.lua(name,"memory.get('done') or false"))) return;
            int ground=0;
            for(var item:List.of(west,east)) if(item.isAlive()) ground+=item.getItem().getCount();
            int plain=0,named=0;
            for(var item:bot.getInventory().items) if(item.is(Items.OAK_LOG)) {if(item.hasCustomHoverName()) named+=item.getCount();else plain+=item.getCount();}
            org.slf4j.LoggerFactory.getLogger("WayfolkTreeScope").info("controlled stock pickup: staged7, blocksBroken0, plain={}, named={}, ground={}, actualPosition={}, gain={}, elapsedMs={}",plain,named,ground,bot.position(),WayfolkTests.lua(name,"memory.get('scope_gain')"),(System.nanoTime()-started)/1000000);
            h.assertTrue(plain==8 && named==2 && ground==0,"staged tree-scope stock abandoned: expected7collected/0ground, observed "+(plain-1)+"collected/"+ground+"ground");
            h.assertTrue(WayfolkTests.count(name,Items.STONE_AXE)==1 && WayfolkTests.count(name,Items.DIRT)==8,"pickup spent tools or filler");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local m=memory.get('minecraft_navigation_metrics');return m and m.paths>0")),"stock collection did not use real navigation");
            finished[0]=true;WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static ItemEntity stock(GameTestHelper h,Vec3 local,int count) {
        Vec3 at=h.absoluteVec(local);
        var item=new ItemEntity(h.getLevel(),at.x,at.y,at.z,new ItemStack(Items.OAK_LOG,count));
        item.setDeltaMovement(Vec3.ZERO); // staged starting velocity, before spawning
        h.getLevel().addFreshEntity(item);
        return item;
    }
}
