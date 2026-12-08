package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.ChestBlock;
import net.minecraft.world.level.block.state.properties.ChestType;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled interpretation of an ordinary private request; actual survival
 * construction/ignition/approach and custody, no provider or main-world claim. */
@GameTestHolder("wayfolk_portal_request")
@PrefixGameTestTemplate(false)
public class PortalRequestTests {
    private enum PortalChallenge { NONE, IGNITION_SLOT, FRAME, MATERIAL_SLOT, FLEXIBLE_SITE }

    @GameTest(template="empty16",timeoutTicks=12000)
    public static void ordinaryPrivateRequestBuildsLightsAndRetainsPortalAcrossReload(GameTestHelper h) {
        run(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=12000,batch="portal_ignition_slot")
    public static void rechecksTheOrdinaryIgnitionToolAfterItsSlotChanges(GameTestHelper h) {
        run(h,false,false,false,false,false,false,false,PortalChallenge.IGNITION_SLOT);
    }
    @GameTest(template="empty16",timeoutTicks=12000,batch="portal_ignition_frame")
    public static void leavesTheApertureUnlitAfterAnAcceptedFrameCornerChanges(GameTestHelper h) {
        run(h,false,false,false,false,false,false,false,PortalChallenge.FRAME);
    }
    @GameTest(template="empty16",timeoutTicks=12000,batch="portal_material_slot")
    public static void retainsNamedObsidianSwappedIntoThePlacementSlot(GameTestHelper h) {
        run(h,false,false,false,false,false,false,false,PortalChallenge.MATERIAL_SLOT);
    }
    static void snowCover(GameTestHelper h) {
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) h.setBlock(x,1,z,Blocks.SNOW);
    }
    static void adjacentCrops(GameTestHelper h) {
        h.setBlock(14,0,14,Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE,7));
        h.setBlock(14,1,14,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,7));
        h.setBlock(14,0,13,Blocks.DIRT);h.setBlock(15,0,13,Blocks.WATER);h.setBlock(15,1,13,Blocks.AIR);
        h.setBlock(14,1,13,Blocks.SUGAR_CANE);
    }
    static void run(GameTestHelper h,boolean remote) {run(h,remote,false);}
    static void run(GameTestHelper h,boolean remote,boolean covered) {
        run(h,remote,covered,false);
    }
    static void run(GameTestHelper h,boolean remote,boolean covered,boolean mineSupplies) {
        run(h,remote,covered,mineSupplies,false);
    }
    static void run(GameTestHelper h,boolean remote,boolean covered,boolean mineSupplies,boolean trip) { run(h,remote,covered,mineSupplies,trip,false); }
    static void run(GameTestHelper h,boolean remote,boolean covered,boolean mineSupplies,boolean trip,boolean craftDiamond) {
        run(h,remote,covered,mineSupplies,trip,craftDiamond,false);
    }
    static void mineToolMaterials(GameTestHelper h) {run(h,false,false,true,false,true,true);}
    static void restockAfterSearch(GameTestHelper h) {run(h,true,false,false,false,false,false,true);}
    static void nearBase(GameTestHelper h) {
        run(h,false,false,false,false,false,false,false,PortalChallenge.FLEXIBLE_SITE);
    }
    private static void run(GameTestHelper h,boolean remote,boolean covered,boolean mineSupplies,boolean trip,boolean craftDiamond,boolean mineTool) {
        run(h,remote,covered,mineSupplies,trip,craftDiamond,mineTool,false);
    }
    private static void run(GameTestHelper h,boolean remote,boolean covered,boolean mineSupplies,boolean trip,boolean craftDiamond,boolean mineTool,boolean restocked) {
        run(h,remote,covered,mineSupplies,trip,craftDiamond,mineTool,restocked,PortalChallenge.NONE);
    }
    private static void run(GameTestHelper h,boolean remote,boolean covered,boolean mineSupplies,boolean trip,boolean craftDiamond,boolean mineTool,boolean restocked,PortalChallenge challenge) {
        boolean swapIgnition = challenge == PortalChallenge.IGNITION_SLOT;
        boolean swapMaterial = challenge == PortalChallenge.MATERIAL_SLOT;
        boolean flexibleSite = challenge == PortalChallenge.FLEXIBLE_SITE;
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        if (flexibleSite) {
            // The enclosure must leave the whole vertical survey observable.
            for (int x = -1; x <= 16; x++) for (int z = -1; z <= 16; z++) {
                h.setBlock(x,11,z,Blocks.BEDROCK);
                boolean wall = x == -1 || x == 16 || z == -1 || z == 16;
                for (int y = 9; y <= 10; y++) h.setBlock(x,y,z,wall ? Blocks.BEDROCK : Blocks.AIR);
            }
        }
        if(remote) {
            for(int x=16;x<=36;x++) for(int z=0;z<16;z++) {
                h.setBlock(x,0,z,Blocks.STONE);
                h.setBlock(x,9,z,Blocks.BEDROCK);
                boolean edge=x==36||z==0||z==15;
                for(int y=1;y<=8;y++) h.setBlock(x,y,z,edge?Blocks.BEDROCK:Blocks.AIR);
            }
        }
        if(covered) {snowCover(h);h.setBlock(13,1,14,Blocks.TORCH);}
        if(mineSupplies)for(int x=1;x<=14;x++) {
            h.setBlock(x,2,13,Blocks.OBSIDIAN);h.setBlock(x,3,13,Blocks.STONE);h.setBlock(x,2,14,Blocks.STONE);
        }
        if(mineTool) {
            for(int x=16;x<=30;x++)for(int z=0;z<16;z++) {
                h.setBlock(x,0,z,Blocks.STONE);
                for(int y=1;y<=8;y++)h.setBlock(x,y,z,Blocks.AIR);
            }
            for(int z=3;z<=5;z++)h.setBlock(24,1,z,Blocks.DIAMOND_ORE);
        }
        BlockPos source=new BlockPos(remote?30:1,1,1),target=new BlockPos(flexibleSite?12:7,1,7);
        if (flexibleSite) h.setBlock(target,Blocks.GLASS);
        BlockPos available = new BlockPos(34, 1, 1);
        int reservedObsidian = restocked ? 16 : 2;
        h.setBlock(source,Blocks.CHEST);
        if (restocked) {
            var chest = Blocks.CHEST.defaultBlockState().setValue(ChestBlock.FACING, Direction.NORTH);
            h.setBlock(source, chest.setValue(ChestBlock.TYPE, ChestType.LEFT));
            h.setBlock(source.east(), chest.setValue(ChestBlock.TYPE, ChestType.RIGHT));
            h.setBlock(available, chest);
            ((Container) h.getBlockEntity(available)).setItem(0, new ItemStack(Items.OBSIDIAN, 14));
        }
        var stock=(Container)h.getBlockEntity(source);
        if(!mineSupplies)stock.setItem(0,new ItemStack(Items.OBSIDIAN,restocked ? 14 : 16));
        int usableIgnition = remote&&!restocked ? 7 : 1;
        stock.setItem(usableIgnition,new ItemStack(Items.FLINT_AND_STEEL));
        var named=new ItemStack(Items.OBSIDIAN,3);
        named.setHoverName(net.minecraft.network.chat.Component.literal("Keep original portal stock"));
        stock.setItem(2,named.copy());stock.setItem(3,new ItemStack(Items.DIRT,11));
        var protectedPick=new ItemStack(Items.DIAMOND_PICKAXE);protectedPick.setHoverName(net.minecraft.network.chat.Component.literal("Keep named mining tool"));
        var wornPick=new ItemStack(Items.DIAMOND_PICKAXE);wornPick.setDamageValue(1560);
        if(mineSupplies) {
            if(!craftDiamond)stock.setItem(4,new ItemStack(Items.DIAMOND_PICKAXE));stock.setItem(5,protectedPick.copy());stock.setItem(6,wornPick.copy());
        }
        var customTool=new ItemStack(Items.FLINT_AND_STEEL);
        customTool.setHoverName(net.minecraft.network.chat.Component.literal("Keep custom ignition tool"));
        customTool.setDamageValue(60);
        var worn=new ItemStack(Items.FLINT_AND_STEEL);worn.setDamageValue(63);
        if(remote&&!restocked) stock.setItem(1,worn.copy());
        String policy=OrdinaryCraftSupplyTests.requestPolicy(trip?"visit_nether":"build_portal", "{items={},name=''}");
        if(restocked) {
            policy += """
                local preparePortal=portal.prepare
                portal.prepare=function(r)
                  if not r.portalMining then
                    -- Stage the durable outcome of a previously exhausted,
                    -- grounded return. Actual supplies and construction remain vanilla.
                    local point={x=me.x,y=me.y,z=me.z,grounded=me.onGround}
                    assert(point.grounded)
                    r.portalMining={origin=r.target,returnTo=point,
                      trip={exhausted=true,returned=true,point=point},
                      search={workHops=6,visited={point},blocked={}},
                      step={item='obsidian',count=8,patterns={'obsidian'},harvested=0,breaks=0}}
                    portal.save(r)
                    log('staged exhausted obsidian return on the accepted portal')
                  end
                  return preparePortal(r)
                end
                """;
        }
        if (swapIgnition || challenge == PortalChallenge.FRAME) {
            policy += """
                local checkpoint=jobs.checkpoint
                jobs.checkpoint=function(progress)
                  checkpoint(progress)
                  if progress and progress.phase=='lighting the requested portal' and not memory.get('fixture_ignition_window') then
                    memory.set('fixture_ignition_window',true)
                    coroutine.yield()
                  end
                end
                """;
        }
        if (swapMaterial) {
            policy += """
                local beginPlacement=placeAt
                placeAt=function(site,x,y,z,pattern,options)
                  if pattern=='^obsidian$' and not options.perform and not memory.get('fixture_material_window') then
                    memory.set('fixture_material_window',options.slot)
                    waitTicks(2)
                  end
                  return beginPlacement(site,x,y,z,pattern,options)
                end
                local interact=interactBlock
                interactBlock=function(action,x,y,z,details)
                  if action=='placeOrdinaryBlock' and details.placement.item=='obsidian' and not memory.get('fixture_material_window') then
                    memory.set('fixture_material_window',details.placement.slot)
                    waitTicks(2)
                  end
                  return interact(action,x,y,z,details)
                end
                """;
        }
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,3),policy);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,named.copy());
        var customDirt=new ItemStack(Items.DIRT,2);customDirt.setHoverName(net.minecraft.network.chat.Component.literal("Keep custom scaffold"));
        folk.getInventory().setItem(1,customDirt.copy());
        folk.getInventory().setItem(2,new ItemStack(Items.OBSIDIAN,2));
        folk.getInventory().setItem(5,new ItemStack(Items.RAW_IRON,2));
        folk.getInventory().setItem(3,customTool.copy());
        folk.getInventory().setItem(4,worn.copy());
        var swappedTool = new ItemStack(Items.FLINT_AND_STEEL);
        swappedTool.setHoverName(net.minecraft.network.chat.Component.literal("Preserve the swapped tool"));
        if (swapIgnition) folk.getInventory().setItem(7, swappedTool.copy());
        var swappedObsidian = new ItemStack(Items.OBSIDIAN, 2);
        swappedObsidian.setHoverName(net.minecraft.network.chat.Component.literal("Preserve the swapped obsidian"));
        if (swapMaterial) folk.getInventory().setItem(7, swappedObsidian.copy());
        if(mineSupplies) {
            var workingPick=new ItemStack(Items.IRON_PICKAXE);if(!mineTool)workingPick.setDamageValue(workingPick.getMaxDamage()-1);
            folk.getInventory().setItem(6,workingPick);
        }
        var personalGems=new ItemStack(Items.DIAMOND,3);personalGems.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal gems"));
        var personalSticks=new ItemStack(Items.STICK,2);personalSticks.setHoverName(net.minecraft.network.chat.Component.literal("Keep personal tool sticks"));
        var table=new BlockPos(4,1,2);
        if(craftDiamond) {
            h.setBlock(table,Blocks.CRAFTING_TABLE);
            folk.getInventory().setItem(7,new ItemStack(Items.DIAMOND,mineTool?2:5));folk.getInventory().setItem(8,personalGems.copy());
            folk.getInventory().setItem(9,new ItemStack(Items.STICK,4));folk.getInventory().setItem(10,personalSticks.copy());
        }
        boolean[] toolMid={false},inputMid={false};
        boolean[] cornerChanged={false};
        int[] swappedSlot={-1};
        int[] materialSlot={-1};
        int initialGeneration=ReloadCoordinator.generation();
        boolean[] sent={false},mid={false},last={false},miningMid={false},entered={false},tripMid={false};int[] generation={0};
        String owner="11111111-1111-1111-1111-111111111111";
        Runnable dispatch=()->{
            BlockPos s=h.absolutePos(source),t=h.absolutePos(target);
            if(remote) h.assertTrue(h.getLevel().hasChunkAt(s),"fixture source chest is not loaded");
            String origin = chestPosition(s);
            String stone = origin;
            if (restocked) stone += "," + chestPosition(h.absolutePos(source.east())) + "," + chestPosition(h.absolutePos(available));
            if(!remote||restocked) WayfolkTests.lua(name,"memory.set('storage',{stone={"+stone+"},tools={"+origin+"}})");
            WayfolkTests.lua(name,"memory.set('request_sequence',34);memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',source={key='intent:other'},outputs={{item='enchanting_table',count="+(restocked ? 4 : 1)+",delivered=0,ingredientReserve={obsidian="+reservedObsidian+"}}}}});memory.set('portal_other_clock',memory.get('requests')[1].retryClock)");
            if(craftDiamond) {
                var b=h.absolutePos(table);
                WayfolkTests.lua(name,"memory.set('crafting_table',{x="+b.getX()+",y="+b.getY()+",z="+b.getZ()+"});local q=memory.get('requests');q[1].outputs[1].ingredientReserve.diamond=2;q[1].outputs[2]={item='stone_shovel',count=1,delivered=0,ingredientReserve={stick=2,cobblestone=1}};memory.set('requests',q)");
            }
            if (flexibleSite) {
                WayfolkTests.lua(name,"memory.set('house',{x0="+t.getX()+",x1="+t.getX()+",z0="+t.getZ()
                    +",z1="+t.getZ()+",floorY="+(t.getY()-1)+",wood='oak',door='west'})");
            }
            String message = flexibleSite ? "Please build and light a Nether portal near our base"
                : (trip?"Please visit the Nether and return to my departure, using our base at ":"Please build and light a Nether portal at ")
                    +t.getX()+", "+t.getY()+", "+t.getZ();
            ReloadCoordinator.privateChat(name,42,"Alice",message,owner);
            sent[0]=true;
        };
        if(covered) h.onEachTick(()->{
            if(sent[0]||h.getTick()<3) return;
            BlockPos crop=h.absolutePos(new BlockPos(14,1,14));
            if(h.getLevel().getRawBrightness(crop,0)<8) return;
            adjacentCrops(h);
            h.assertTrue(h.getLevel().getBlockState(crop).is(Blocks.WHEAT)&&h.getLevel().getBlockState(crop).canSurvive(h.getLevel(),crop),"fixture crop is not initially viable before any bot task");
            dispatch.run();
        });
        else h.runAfterDelay(3,dispatch);
        h.onEachTick(()->{
            if(!sent[0]) return;
            if (challenge == PortalChallenge.FRAME &&
                    "true".equals(WayfolkTests.lua(name,"return memory.get('fixture_ignition_window')==true"))) {
                if (!cornerChanged[0]) {
                    h.assertTrue(h.getBlockState(target).is(Blocks.OBSIDIAN),"accepted corner was never placed");
                    h.setBlock(target,Blocks.GOLD_BLOCK);
                    cornerChanged[0]=true;
                }
                h.assertTrue(h.getBlockState(target).is(Blocks.GOLD_BLOCK),"ignition overwrote the changed corner");
                for (int x=1;x<=2;x++) for (int y=1;y<=3;y++)
                    h.assertTrue(h.getBlockState(target.offset(x,y,0)).isAir(),"the portal lit after an accepted frame corner changed");
                h.assertTrue(folk.getInventory().items.stream().anyMatch(stack ->
                    stack.is(Items.FLINT_AND_STEEL) && !stack.hasCustomHoverName() && stack.getDamageValue()==0),
                    "the changed frame used the original ignition tool");
            }
            if (swapIgnition && swappedSlot[0] < 0 &&
                    "true".equals(WayfolkTests.lua(name,"return memory.get('fixture_ignition_window')==true"))) {
                var inventory=folk.getInventory();
                for (int slot=0;slot<9;slot++) {
                    var tool=inventory.getItem(slot);
                    if (tool.is(Items.FLINT_AND_STEEL) && !tool.hasCustomHoverName() && tool.getDamageValue()==0) {
                        var namedSwap=inventory.getItem(7);
                        h.assertTrue(ItemStack.matches(namedSwap,swappedTool),"the named tool moved before the slot challenge");
                        inventory.setItem(7,tool);
                        inventory.setItem(slot,namedSwap);
                        swappedSlot[0]=slot;
                        break;
                    }
                }
                h.assertTrue(swappedSlot[0]>=0,"no ordinary hotbar ignition tool could be swapped");
            }
            if (swappedSlot[0]>=0) {
                h.assertTrue(ItemStack.matches(folk.getInventory().getItem(swappedSlot[0]),swappedTool),
                    "the changed slot used or displaced the named flint and steel");
            }
            if (swapMaterial) {
                var inventory=folk.getInventory();
                if (materialSlot[0]<0) {
                    String selected = WayfolkTests.lua(name,"return memory.get('fixture_material_window') or 'pending'");
                    if (!selected.equals("pending") && !selected.equals("error: no snapshot yet")) {
                        int slot = Integer.parseInt(selected);
                        var material = inventory.getItem(slot);
                        h.assertTrue(material.is(Items.OBSIDIAN) && !material.hasTag()
                            && ItemStack.matches(inventory.getItem(7),swappedObsidian),"fixture had no exact ordinary hotbar selection to change");
                        inventory.setItem(slot,swappedObsidian.copy());
                        inventory.setItem(7,material);
                        materialSlot[0]=slot;
                    }
                }
                if (materialSlot[0]>=0) {
                    h.assertTrue(ItemStack.matches(inventory.getItem(materialSlot[0]),swappedObsidian),
                        "a frame placement consumed the named stack selected after planning");
                }
            }
            if(mineTool&&!inputMid[0]&&"true".equals(WayfolkTests.lua(name,"local w=memory.get('requests')[2].toolPreparation;local a=w and w.toolAcquisition;return a and (a.step.harvested or 0)>=1 and not a.returned or false"))) {ReloadCoordinator.request("lua");inputMid[0]=true;}
            if(craftDiamond&&!toolMid[0]&&folk.getInventory().items.stream().anyMatch(s->s.is(Items.DIAMOND_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==0)) {ReloadCoordinator.request("lua");toolMid[0]=true;}
            String status=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.status or 'none'");
            if (challenge == PortalChallenge.FRAME && cornerChanged[0] && status.equals("blocked")) {
                String savedFrame = "local r=memory.get('requests')[2];local other=memory.get('requests')[1];"
                    +"return r.id==35 and r.recipient=='"+owner+"' and r.portal.framed and not r.portal.lit "
                    +"and r.materials.obsidian.used==14 and other.retryClock==memory.get('portal_other_clock') "
                    +"and other.outputs[1].ingredientReserve.obsidian==2";
                h.assertTrue("true".equals(WayfolkTests.lua(name,savedFrame)),"the changed frame lost the original construction or other request");
                h.assertTrue(WayfolkTests.lua(name,"return memory.get('requests')[2].error").contains("frame changed"),
                    "the blocked request did not explain the changed frame");
                if (!last[0]) {
                    h.getLevel().getServer().saveEverything(true,false,true);
                    generation[0]=ReloadCoordinator.generation();
                    ReloadCoordinator.request("native");
                    last[0]=true;
                } else if (ReloadCoordinator.generation()>generation[0]
                    && ReloadCoordinator.status().get("phase").getAsString().equals("committed")) h.succeed();
                return;
            }
            if(status.equals("blocked")||status.equals("rejected")||status.equals("unsupported")) {
                String stockResult=restocked ? "; ordinary obsidian remaining="+stock.getItem(0).getCount() : "";
                h.fail("normal portal request blocked: "+WayfolkTests.lua(name,"return memory.get('requests')[2].error or ''")+stockResult);
            }
            if(!trip)h.assertTrue(folk.serverLevel().dimension().equals(Level.OVERWORLD),"construction accidentally entered another dimension");
            if(trip&&folk.serverLevel().dimension().equals(Level.NETHER))entered[0]=true;
            if(trip&&!tripMid[0]&&"true".equals(WayfolkTests.lua(name,"local t=(memory.get('requests')[2] or {}).trip;return t and t.stage=='cooldown' and t.remaining<250 or false"))) {
                h.assertTrue(entered[0]&&!folk.isChangingDimension(),"cooldown began without completed actual dimension handoff");
                ReloadCoordinator.request("lua");tripMid[0]=true;
            }
            if(mineSupplies&&!miningMid[0]&&"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r.materials and r.materials.obsidian and (r.materials.obsidian.mined or 0)>=4"))) {
                ReloadCoordinator.request("lua");miningMid[0]=true;
            }
            if(!mid[0] && "true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[2];return r and r.materials and r.materials.obsidian and r.materials.obsidian.used>=4 or false"))) {
                ReloadCoordinator.request("lua");mid[0]=true;
            }
            if(!status.equals("done")) return;
            if(trip) {
                h.assertTrue(entered[0]&&tripMid[0]&&folk.serverLevel().dimension().equals(Level.OVERWORLD)&&!folk.isChangingDimension(),"actual Nether visit/return/reload was not observed");
                var start=h.absolutePos(new BlockPos(3,1,3));
                h.assertTrue(folk.position().distanceToSqr(new net.minecraft.world.phys.Vec3(start.getX()+.5,start.getY(),start.getZ()+.5))<.15,"trip did not return to actual recorded departure");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];return r.tripRequested and r.trip.entered and r.trip.returned and r.trip.stage=='complete' and r.trip.remaining==0")),"done receipt lost original round-trip outcome");
            }
            if(!last[0]) {
                h.assertTrue(ReloadCoordinator.generation()>initialGeneration,"mid-frame Lua reload not committed");
                h.getLevel().getServer().saveEverything(true,false,true);
                generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");last[0]=true;return;
            }
            if(ReloadCoordinator.generation()<=generation[0] || !ReloadCoordinator.status().get("phase").getAsString().equals("committed")) return;
            BlockPos t=h.absolutePos(target);
            if (flexibleSite) {
                h.assertBlockPresent(Blocks.GLASS,target);
                var savedSite = WayfolkTests.lua(name,"local r=memory.get('requests')[2];local p=r.portal;"
                    +"assert(not r.exact and r.target.x=="+t.getX()+" and r.target.y=="+t.getY()+" and r.target.z=="+t.getZ()+");"
                    +"return p.x..','..p.y..','..p.z");
                h.assertTrue(!savedSite.startsWith("error:"),"the flexible request lost its original base");
                var cell=savedSite.split(",");
                t=new BlockPos(Integer.parseInt(cell[0]),Integer.parseInt(cell[1]),Integer.parseInt(cell[2]));
            }
            int frame=0,opening=0;
            for(int x=0;x<4;x++) for(int y=0;y<5;y++) {
                var b=h.getLevel().getBlockState(t.offset(x,y,0));
                if(x==0||x==3||y==0||y==4) {h.assertTrue(b.is(Blocks.OBSIDIAN),"actual frame cell missing");frame++;}
                else {h.assertTrue(b.is(Blocks.NETHER_PORTAL),"actual opening is not lit");opening++;}
            }
            h.assertTrue(frame==14&&opening==6,"independent frame/opening count changed");
            if (swapIgnition) h.assertTrue(swappedSlot[0]>=0,"the exact ignition slot change did not occur");
            if (swapMaterial) h.assertTrue(materialSlot[0]>=0,"the exact portal material slot change did not occur");
            var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
            var saved = signals.getAsJsonArray("requests").get(1).getAsJsonObject();
            h.assertTrue(saved.get("recipient").getAsString().equals(owner)
                && saved.getAsJsonObject("portal").getAsJsonArray("cells").size() == frame
                && saved.getAsJsonObject("portal").get("lit").getAsBoolean()
                && saved.getAsJsonObject("materials").getAsJsonObject("obsidian").get("used").getAsInt() == frame,
                "typed observation lost the actual portal construction receipt");
            if (trip) {
                var journey = saved.getAsJsonObject("trip");
                h.assertTrue(journey.get("returned").getAsBoolean() && journey.get("remaining").getAsInt() == 0
                    && journey.getAsJsonObject("entry").has("axis") && journey.getAsJsonObject("arrival").has("axis"),
                    "typed observation lost the confirmed round trip");
            }
            h.assertTrue(mid[0]&&ReloadCoordinator.generation()>generation[0],"mid-build and terminal reload not committed");
            if (restocked) {
                int reserved = stock.getItem(0).getCount();
                int unused = ((Container) h.getBlockEntity(available)).getItem(0).getCount();
                h.assertTrue(reserved==14 && unused==0,
                    "aliased portal source broke the reserve: original=" + reserved + " available=" + unused);
            }
            h.assertTrue((mineSupplies?stock.getItem(0).isEmpty():stock.getItem(0).is(Items.OBSIDIAN)&&stock.getItem(0).getCount()==(restocked ? 14 : 2))&&stock.getItem(usableIgnition).isEmpty(),"exact ordinary supply debit changed");
            h.assertTrue(ItemStack.matches(stock.getItem(2),named)&&ItemStack.matches(folk.getInventory().getItem(0),named),"custom source/carried obsidian changed");
            h.assertTrue(ItemStack.matches(folk.getInventory().getItem(1),customDirt)&&ItemStack.matches(folk.getInventory().getItem(3),customTool)&&ItemStack.matches(folk.getInventory().getItem(4),worn),"custom or last-use ignition spare changed");
            if(remote&&!restocked) {
                h.assertTrue(ItemStack.matches(stock.getItem(1),worn),"last-use ignition tool was withdrawn");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"return #((memory.get('storage') or {}).stone or {})==0 and #((memory.get('storage') or {}).tools or {})==0")),
                    "the unlabeled supplies depended on chest registration");
            }
            int ordinaryObsidian=0,usableTool=0;
            for(var s:folk.getInventory().items) {
                if(s.is(Items.OBSIDIAN)&&!s.hasTag()) ordinaryObsidian+=s.getCount();
                if(s.is(Items.FLINT_AND_STEEL)&&!s.hasCustomHoverName()&&s.getDamageValue()==1) usableTool+=s.getCount();
            }
            h.assertTrue(ordinaryObsidian==2&&usableTool==1&&WayfolkTests.count(name,Items.RAW_IRON)==2&&WayfolkTests.count(name,Items.DIRT)==5&&stock.getItem(3).is(Items.DIRT)&&stock.getItem(3).getCount()==8,"plain reserve/tool-wear/raw custody changed");
            for(int x=-2;x<=5;x++) for(int z=-3;z<=3;z++) for(int y=0;y<=4;y++)
                if(z!=0) {
                    var block=h.getLevel().getBlockState(t.offset(x,y,z));
                    h.assertTrue(block.isAir()||(covered&&y==0&&block.is(Blocks.SNOW)),"owned portal scaffold was not recovered");
                }
            h.assertTrue(folk.isAlive()&&folk.getHealth()==20&&folk.onGround()&&folk.getZ()<t.getZ()-.5&&Math.abs(folk.getY()-t.getY())<.3,"safe grounded approach/health not physically reached");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local other=memory.get('requests')[1];return r.id==35 and r.kind=='portal' and r.status=='done' and r.actor=='"+owner+"' and r.recipient==r.actor and r.portal.lit and r.materials.obsidian.used==14 and r.materials.obsidian.fetched=="+(mineSupplies?0:14)+" and memory.get('__transfer')==nil and other.id==34 and other.recipient=='22222222-2222-2222-2222-222222222222' and other.retryClock==memory.get('portal_other_clock') and other.outputs[1].ingredientReserve.obsidian=="+reservedObsidian)),"request/private/other-receipt/custody changed");
            if(restocked) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r.portalMining;return a.trip.exhausted and a.trip.returned and not a.returned and a.step.harvested==0 and a.step.breaks==0 and a.search.workHops==6 and #a.search.visited==1 and (r.materials.obsidian.mined or 0)==0")),"restock reset the search or credited supplied stock as mined");
                System.out.println("PASS portal used 14 distinct obsidian; joined reserve14, own2 and exhausted search retained across reload");
            }
            if(mineSupplies) {
                if(craftDiamond) {
                    h.assertTrue(toolMid[0],"new diamond tool checkpoint was not reloaded");
                    h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.DIAMOND)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==2,"reserved ordinary diamonds were spent");
                    h.assertTrue(folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,personalGems)).mapToInt(ItemStack::getCount).sum()==3,"personal diamonds were spent");
                    h.assertTrue(folk.getInventory().items.stream().filter(s->s.is(Items.STICK)&&!s.hasCustomHoverName()).mapToInt(ItemStack::getCount).sum()==2&&folk.getInventory().items.stream().filter(s->ItemStack.isSameItemSameTags(s,personalSticks)).mapToInt(ItemStack::getCount).sum()==2,"reserved or personal sticks were spent");
                    h.assertTrue("true".equals(WayfolkTests.lua(name,"local q=memory.get('requests');return q[1].outputs[1].ingredientReserve.diamond==2 and q[1].outputs[2].ingredientReserve.stick==2 and q[1].outputs[2].delivered==0 and q[2].toolPreparation==nil")),"other recipe or current prerequisite custody changed");
                    h.assertBlockPresent(Blocks.CRAFTING_TABLE,table);
                }
                h.assertTrue(miningMid[0],"mining prerequisite reload was not exercised");
                for(int x=1;x<=14;x++) {h.assertBlockPresent(Blocks.AIR,new BlockPos(x,2,13));h.assertBlockPresent(Blocks.STONE,new BlockPos(x,3,13));}
                h.assertTrue(stock.getItem(4).isEmpty()&&ItemStack.matches(stock.getItem(5),protectedPick)&&ItemStack.matches(stock.getItem(6),wornPick),"mining tool source custody changed");
                h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.DIAMOND_PICKAXE)&&!s.hasCustomHoverName()&&s.getDamageValue()==14),"fourteen real tool uses missing");
                h.assertTrue(folk.getInventory().items.stream().anyMatch(s->s.is(Items.IRON_PICKAXE)&&s.getDamageValue()==(mineTool?3:s.getMaxDamage()-1)),"ordinary diamond mining cost or protected worn pick changed");
                if(mineTool) {
                    h.assertTrue(inputMid[0],"owned tool-ingredient pickup was not interrupted");
                    for(int z=3;z<=5;z++)h.assertBlockPresent(Blocks.AIR,new BlockPos(24,1,z));
                    System.out.println("PASS SAME private portal goal: actual3diamond/ironwear3 -> required tool -> actual14obsidian/diamondwear14 ->14frame/6lit; owned tool-input/mining/build/terminal reloads, named/plain reserves/private receipt retained; no free supplied diamonds or main-world claim");
                }
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[2];local a=r.portalMining;if not(a.returned and a.step.harvested==14 and a.step.breaks==14 and r.materials.obsidian.mined==14 and a.origin.x==r.target.x and a.origin.y==r.target.y and a.origin.z==r.target.z) then return false end;for _,c in ipairs(r.portal.cells) do if not a.reservedBlocks[c.x..','..c.y..','..c.z] then return false end end;return true")),"portal material acquisition goal/quantity/domain/build protection changed");
                org.slf4j.LoggerFactory.getLogger("WayfolkPortalRequest").info("same private portal goal: actual14obsidianMine/14toolWear ->14frame+6lit; no supplied ordinary obsidian, mined14/fetched0/used14; mining+frame+terminal reloads and original/reserved/custom/ignition/scaffold/private custody retained");
            }
            if(covered) {
                h.assertTrue(h.getBlockState(new BlockPos(14,1,14)).is(Blocks.WHEAT)&&h.getBlockState(new BlockPos(14,1,14)).getValue(net.minecraft.world.level.block.CropBlock.AGE)==7,"adjacent mature crop changed");
                h.assertTrue(h.getBlockState(new BlockPos(14,1,13)).is(Blocks.SUGAR_CANE)&&h.getBlockState(new BlockPos(15,0,13)).is(Blocks.WATER),"adjacent cane root/water changed");
                h.assertTrue(h.getBlockState(new BlockPos(2,1,13)).is(Blocks.SNOW),"unrelated snow was cleared");
            }
            if(!mineSupplies||trip)org.slf4j.LoggerFactory.getLogger("WayfolkPortalRequest").info(trip?"ordinary SAME private visit goal: actual14frame/6lit -> natural Nether entry/supported exit/outside cooldown -> same portal Overworld return/original departure; mid-frame+Nether cooldown+terminal native reload, exact14 supply/ignition1wear/plain2/named3/other private reserve2/clock/scaffold custody retained. STAGED resources/controlled interpretation; no main or hostile expedition claim":"ordinary private request: actual14-frame/6lit; exact14 shared obsidian; reserve2/custom source+carried3/raw2/custom+worn tools retained; ignition wear1/scaffold3 reclaimed/shared dirt reserve8 retained; grounded approach; mid-Lua and terminal save/native reload. STAGED shared supplies, no real-model/main acquisition/travel claim");
            WayfolkTests.despawn(h,name);h.succeed();
        });
    }
    private static String chestPosition(BlockPos p) {
        return "{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"}";
    }
}
