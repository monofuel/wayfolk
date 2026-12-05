package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_mine_return_storage")
@PrefixGameTestTemplate(false)
public final class MineReturnStorageTests {
    @GameTest(template="empty16",timeoutTicks=3000,batch="mine_return_lower_chest")
    public static void lowerChestDoesNotCompleteTheRecordedReturn(GameTestHelper h) {
        run(h,false);
    }

    @GameTest(template="empty16",timeoutTicks=3000,batch="mine_return_already_home")
    public static void alreadyAtTheActualBaseDoesNotRequireAStoredChest(GameTestHelper h) {
        run(h,true);
    }

    private static String feet(GameTestHelper h,int x,int y,int z) {
        var pos=h.absolutePos(new BlockPos(x,y,z));
        return "{x="+(pos.getX()+0.5)+",y="+pos.getY()+",z="+(pos.getZ()+0.5)+"}";
    }

    private static void run(GameTestHelper h, boolean alreadyHome) {
        WayfolkTests.floor(h);
        for(int x=5;x<=12;x++) {
            for(int z=4;z<=8;z++) {
                for(int y=1;y<=Math.min(3,x-4);y++) h.setBlock(x,y,z,Blocks.STONE);
            }
        }
        var lower=new BlockPos(4,1,5);
        var target=new BlockPos(11,4,7);
        h.setBlock(lower,Blocks.CHEST);
        h.setBlock(target,Blocks.CHEST);
        NewOwnerWoodTests.label(h,target,"Return Order");
        h.setBlock(10,4,5,Blocks.CRAFTING_TABLE);
        var name=WayfolkTests.spawn(h,alreadyHome?new BlockPos(9,4,6):new BlockPos(4,1,6),"");
        var folk=Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS,8));
        var ore=new ItemStack(Items.RAW_IRON,2);
        ore.setHoverName(net.minecraft.network.chat.Component.literal("Keep old ore"));
        folk.getInventory().add(ore.copy());
        var home=h.absolutePos(new BlockPos(7,3,4));
        var exit=feet(h,8,4,6);
        var recipient="00000000-0000-4000-8000-000000000046";
        String setup="""
            local exit=%s
            local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
            memory.set('settlement',{schema=1,roads={},buildings={home={id='home',state='complete',plan=plan,
              footprint=plan,entrance={x=plan.x0-1,y=plan.floorY+1,z=plan.doorZ}}}})
            memory.set('requests',{{id=1,kind='mine_ore',item='raw_iron',count=4,status='blocked',retryAt=tick+20000,
              target=exit,dimension='minecraft:overworld',minedBlocks=0,yield={},stored={},actor='%s',recipient='%s'},
              {id=2,kind='craft',status='queued',sender='FixtureOwner',actor='%s',recipient='%s',
               destination='Return Order',outputs={{item='chest',count=1,delivered=0}}}})
            memory.set('mine_exit',{schema=1,request=1,at=tick,dimension='minecraft:overworld',
              entrance=exit,points={exit,%s,%s,%s},next=4})
            """.formatted(exit,home.getX(),home.getZ(),home.getX()+5,home.getZ()+4,home.getY(),
                recipient,recipient,recipient,recipient,feet(h,6,3,6),feet(h,5,2,6),feet(h,4,1,6));
        if (!alreadyHome) {
            var at=h.absolutePos(lower);
            setup+="memory.set('storage',{wood={{x="+at.getX()+",y="+at.getY()+",z="+at.getZ()+"}}})";
        }
        String accepted=setup;
        boolean[] started={false};
        boolean[] wrongFloor={false};
        int[] reload={-1};
        h.runAfterDelay(3,()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,accepted+"\nreturn true")),"fixture setup failed");
            started[0]=true;
        });
        h.succeedWhen(()->{
            h.assertTrue(started[0],"fixture is starting");
            if(reload[0]>=0 && !WayfolkTests.reloaded(h,folk,reload[0])) {
                try { Thread.sleep(5); }
                catch (InterruptedException error) { Thread.currentThread().interrupt(); throw new IllegalStateException(error); }
                h.assertTrue(false,"awaiting the actual native reload");
            }
            double y=h.relativeVec(folk.position()).y;
            String returning=WayfolkTests.lua(name,"memory.get('mine_exit')~=nil");
            if ((alreadyHome && y<3.4) || (!alreadyHome && y<3.4 && returning.equals("false"))) wrongFloor[0]=true;
            h.assertTrue(!wrongFloor[0],alreadyHome
                ?"walked back into the shaft from the occupied base floor"
                :"an underground chest incorrectly completed the return");
            if (!alreadyHome && reload[0]<0 && y>1.4 && y<3.9 && returning.equals("true")) {
                reload[0]=ReloadCoordinator.generation();
                ReloadCoordinator.request("native");
                h.assertTrue(false,"interrupting the route after a real ascent");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local a=memory.get('requests');return #a==2 and a[1].status=='blocked' "
                +"and a[1].count==4 and a[1].minedBlocks==0 and a[1].returnedFromMine==true and a[2].status=='done' "
                +"and a[2].recipient=='"+recipient+"' and memory.get('mine_exit')==nil and memory.get('__transfer')==nil")),
                "the original mine and chest requests did not complete their expected transitions");
            h.assertTrue((alreadyHome || reload[0]>=0) && y>=3.4 && WayfolkTests.stored(h,target,Items.CHEST)==1
                && WayfolkTests.stored(h,lower,Items.CHEST)==0 && WayfolkTests.count(name,Items.OAK_PLANKS)==0
                && folk.getInventory().items.stream().anyMatch(stack->ItemStack.matches(stack,ore)),
                "actual arrival, chest delivery or protected ore was incorrect");
            System.out.println("PASS grounded mine return to the actual base and exact private chest delivery");
            WayfolkTests.despawn(h,name);
        });
    }
}
