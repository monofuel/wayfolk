package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Existing input/query bridge capability, not an implemented portal request.
 * Frame/items are explicitly fixture supplies. Only lighting and travel use
 * actual survival inputs; no production teleport, portal-block injection or
 * main-world change. This determines the required implementation boundary. */
@GameTestHolder("wayfolk_portal_bridge")
@PrefixGameTestTemplate(false)
public class PortalBridgeTests {
    private static void report(dev.monofuel.wayfolk.FolkPlayer folk,String phase) {
        boolean touching=false;
        for(BlockPos p:BlockPos.betweenClosed(folk.blockPosition().offset(-1,-1,-1),folk.blockPosition().offset(1,2,1)))
            if(folk.serverLevel().getBlockState(p).is(Blocks.NETHER_PORTAL) && folk.getBoundingBox().intersects(new net.minecraft.world.phys.AABB(p))) touching=true;
        org.slf4j.LoggerFactory.getLogger("WayfolkPortalBridgeState").info("phase={} dimension={} pos={} motion={} cooldown={} changing={} bodyTouchesPortal={} entityTicks={} serverTicks={}",phase,folk.serverLevel().dimension().location(),folk.position(),folk.getDeltaMovement(),folk.getPortalCooldown(),folk.isChangingDimension(),touching,folk.tickCount,folk.server.getTickCount());
    }
    @GameTest(template="empty16",timeoutTicks=6000)
    public static void existingInputsLightAndNaturallyTraversePortalThereAndBack(GameTestHelper h) throws Exception {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        h.assertTrue(h.getLevel().getServer().getLevel(Level.NETHER)!=null,"fixture has no Nether dimension");
        WayfolkTests.floor(h);
        for(int x=6;x<=9;x++) for(int y=1;y<=5;y++)
            h.setBlock(x,y,6,(x==6 || x==9 || y==1 || y==5)?Blocks.OBSIDIAN:Blocks.AIR);
        BlockPos base=h.absolutePos(new BlockPos(6,1,6));
        String prototype;
        try(var input=PortalBridgeTests.class.getResourceAsStream("/wayfolk/fixtures/r99-portal-cross.lua")) {
            if(input==null) throw new IllegalStateException("missing isolated portal controller fixture");
            prototype=new String(input.readAllBytes(),java.nio.charset.StandardCharsets.UTF_8);
        }
        String policy=WayfolkTests.normalPolicy("wait")+"\n"+prototype+"\ndecide=function() return true end;survival.poll=function() end\n"+
            "update=function() tasks.step() end;on_task_done=function(name,ok,result) if not ok or result~=true then memory.set('portal_bridge_error',tostring(result)) end end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(7,1,3),policy);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.FLINT_AND_STEEL));
        var named=new ItemStack(Items.DIAMOND,2);named.setHoverName(net.minecraft.network.chat.Component.literal("Preserve original diamonds"));
        folk.getInventory().setItem(1,named.copy());folk.getInventory().setItem(2,new ItemStack(Items.WHEAT_SEEDS,8));
        boolean[] sent={false},entered={false};String[] lastPhase={""};
        h.runAfterDelay(3,()->{
            String lua="""
                local x,y,z=%d,%d,%d
                task('portal-bridge',function()
                  local function phase(s) memory.set('portal_bridge_phase',s) end
                  local function dimension() local v,e=inspectSurvival();assert(v,e);return v.dimension end
                  phase('approaching the staged frame')
                  assert(goTo(x+1.5,z-1.5,.2,600,nil,y),'no ordinary frame approach')
                  phase('lighting through survival use input')
                  selectSlot(0);lookAt(x+1.5,y+.99,z+.5)
                  assert(waitUntil(function() selectSlot(0);lookAt(x+1.5,y+.99,z+.5);return lookingAt(x+1,y,z) and me.look.face==1 end,40),'bottom frame top face is not in actual sight')
                  use();waitTicks(3)
                  local v,e=inspectBlock(x+1,y+1,z);assert(v,e);assert(v.block=='nether_portal','survival use did not light the actual frame')
                  phase('walking into the lit portal')
                  local entered,why=portal.enter({x=x+1,y=y+1,z=z,axis='x'},'minecraft:overworld',tick+600);assert(entered,why)
                  local there=false
                  for i=1,120 do if dimension()=='minecraft:the_nether' then there=true;break end;coroutine.yield() end
                  assert(there,'no natural Nether transition observed')
                  phase('observing a safe actual destination exit')
                  local portals=assert(findBlocks('nether_portal',6),'destination portal observation unavailable')
                  local lo,hi
                  for _,p in ipairs(portals) do
                    if not lo then lo={x=p.x,y=p.y,z=p.z};hi={x=p.x,y=p.y,z=p.z}
                    else lo.x=math.min(lo.x,p.x);lo.y=math.min(lo.y,p.y);lo.z=math.min(lo.z,p.z);hi.x=math.max(hi.x,p.x);hi.y=math.max(hi.y,p.y);hi.z=math.max(hi.z,p.z) end
                  end
                  assert(lo and #portals==6 and hi.y-lo.y==2,'destination portal is not one observed six-cell portal')
                  local axisX=hi.x-lo.x==1 and hi.z==lo.z
                  assert(axisX or hi.z-lo.z==1 and hi.x==lo.x,'destination portal orientation unknown')
                  local site=Site.new();assert(site:scan(lo.x-2,lo.y-1,lo.z-2,hi.x+2,lo.y+2,hi.z+2),'destination exit ground unavailable')
                  local exits=axisX and {{lo.x,lo.z-1},{lo.x,lo.z+1},{hi.x,lo.z-1},{hi.x,lo.z+1}} or {{lo.x-1,lo.z},{lo.x+1,lo.z},{lo.x-1,hi.z},{lo.x+1,hi.z}}
                  local left=false
                  for _,p in ipairs(exits) do
                    if mining.standable(site,p[1],lo.y,p[2]) and goTo(p[1]+.5,p[2]+.5,.15,600,nil,lo.y) then left=true;break end
                  end
                  assert(left,'no observed supported portal exit was actually reached')
                  phase('outside the portal during bounded vanilla cooldown')
                  waitTicks(320)
                  phase('returning through the same observed portal')
                  local entered,why=portal.enter({x=lo.x,y=lo.y,z=lo.z,axis=axisX and 'x' or 'z'},'minecraft:the_nether',tick+600);assert(entered,why)
                  local back=false
                  for i=1,120 do if dimension()=='minecraft:overworld' then back=true;break end;coroutine.yield() end
                  assert(back,'no natural Overworld return observed')
                  phase('returned');memory.set('portal_bridge_returned',true);return true
                end)
                return 'started existing-input bridge control only'
                """.formatted(base.getX(),base.getY(),base.getZ());
            h.assertTrue("started existing-input bridge control only".equals(WayfolkTests.lua(name,lua)),"could not start owned control");
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0]) return;
            String phase=WayfolkTests.lua(name,"memory.get('portal_bridge_phase') or ''");
            if(!phase.equals(lastPhase[0])) {
                report(folk,phase);lastPhase[0]=phase;
                if(phase.equals("observing a safe actual destination exit")) h.assertTrue(!folk.isChangingDimension(),"clientless dimension handoff stayed unfinished");
                if(phase.equals("returning through the same observed portal")) h.assertTrue(folk.getPortalCooldown()==0,"cooldown did not tick naturally while outside");
            }
            String error=WayfolkTests.lua(name,"memory.get('portal_bridge_error') or ''");
            if(!error.isEmpty()) {report(folk,"failure "+phase);h.fail("bridge control at "+phase+": "+error);}
            if(folk.serverLevel().dimension().equals(Level.NETHER)) entered[0]=true;
            if(!"true".equals(WayfolkTests.lua(name,"memory.get('portal_bridge_returned') or false"))) return;
            h.assertTrue(entered[0] && folk.serverLevel().dimension().equals(Level.OVERWORLD) && !folk.isChangingDimension(),"actual Java dimension entry/return and handoff not observed");
            h.assertTrue(folk.position().distanceToSqr(net.minecraft.world.phys.Vec3.atCenterOf(base.offset(1,1,0)))<16,"return did not use the original physical portal");
            h.assertTrue(folk.isAlive() && folk.getHealth()==folk.getMaxHealth(),"actual portal trip did not retain healthy bot");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.FLINT_AND_STEEL) && folk.getInventory().getItem(0).getDamageValue()==1,"ignition tool debit was not one survival use");
            h.assertTrue(ItemStack.isSameItemSameTags(folk.getInventory().getItem(1),named) && folk.getInventory().getItem(1).getCount()==2 && WayfolkTests.count(name,Items.WHEAT_SEEDS)==8,"starting item/NBT custody changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkPortalBridge").info("actual survival ignition; Java+native Nether entry/Overworld return; observed supported exit; one flint wear/named2/seeds8 retained. STAGED FRAME/input capability ONLY, not production request/construction/main acceptance");
            WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
