package dev.monofuel.wayfolk.test;

import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.nim.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.FenceGateBlock;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Isolated ordinary dispatcher and physical enclosure; no live procurement claim. */
@GameTestHolder("wayfolk_pasture_request")
@PrefixGameTestTemplate(false)
public class PastureRequestTests {
    private enum LivestockScenario { DEFAULT, UNREACHABLE_COW, ALTERNATIVE_COW, AT_LIMIT }

    private static void surfaceReport(GameTestHelper h,String phase) {
        int floor=0,air=0;String first="none";
        for(int x=4;x<=14;x++) for(int z=1;z<=14;z++) {
            var b=h.getBlockState(new BlockPos(x,0,z));
            if(b.is(Blocks.GRASS_BLOCK)||b.is(Blocks.DIRT)||b.is(Blocks.PODZOL)) floor++;
            for(int y=1;y<=3;y++) {
                var s=h.getBlockState(new BlockPos(x,y,z));
                if(s.isAir()) air++;else if(first.equals("none")) first=x+","+y+","+z+":"+s;
            }
        }
        org.slf4j.LoggerFactory.getLogger("WayfolkPastureOuterGround").info("{} actual floor={}/154 air={}/462 firstObstruction={}",phase,floor,air,first);
    }
    private static void report(String name,java.util.List<net.minecraft.world.entity.animal.Animal> animals,String phase) {
        var folk=Folks.get(name);
        var log=org.slf4j.LoggerFactory.getLogger("WayfolkPastureLureBoundary");
        log.info("{} bot feet={} held={} selected={} playerListed={}",phase,folk.position(),folk.getMainHandItem().getItem(),folk.getInventory().selected,folk.serverLevel().players().contains(folk));
        for(var a:animals) log.info("{} animal={} uuid={} feet={} noAI={} navigationDone={} navigationTarget={}",phase,a.getType(),a.getUUID(),a.position(),a.isNoAi(),a.getNavigation().isDone(),a.getNavigation().getTargetPos());
    }
    @GameTest(template="empty16",timeoutTicks=16000)
    public static void ordinaryRequestBuildsAndRetainsEnclosureAndTruthfulMissingAnimals(GameTestHelper h) throws java.io.IOException {
        run(h,false);
    }
    @GameTest(template="empty16",timeoutTicks=20000,batch="pasture_all_species")
    public static void actuallyLeadsAllThreeSpeciesAndRetainsThemAcrossNativeReload(GameTestHelper h) throws java.io.IOException {
        run(h,true);
    }
    private static int plainWoodUnits(ItemStack s) {
        if(s.isEmpty() || s.hasTag() || s.hasCustomHoverName()) return 0;
        int unit=s.is(Items.OAK_LOG)?24:s.is(Items.OAK_PLANKS)?6:s.is(Items.STICK)?3:s.is(Items.OAK_FENCE)?10:s.is(Items.OAK_FENCE_GATE)?24:s.is(Items.CHEST)?48:0;
        return s.getCount()*unit;
    }
    private static void run(GameTestHelper h,boolean gather) throws java.io.IOException {
        run(h,gather,false);
    }
    static void run(GameTestHelper h,boolean gather,boolean craft) throws java.io.IOException {
        run(h,gather,craft,false);
    }
    static void run(GameTestHelper h,boolean gather,boolean craft,boolean outlying) throws java.io.IOException {
        run(h,gather,craft,outlying,false);
    }
    static void run(GameTestHelper h,boolean gather,boolean craft,boolean outlying,boolean outer) throws java.io.IOException {
        run(h,gather,craft,outlying,outer,false);
    }
    static void run(GameTestHelper h,boolean gather,boolean craft,boolean outlying,boolean outer,boolean partial) throws java.io.IOException {
        run(h,gather,craft,outlying,outer,partial,false);
    }
    static void run(GameTestHelper h,boolean gather,boolean craft,boolean outlying,boolean outer,boolean partial,boolean sharedSearch) throws java.io.IOException {
        run(h,gather,craft,outlying,outer,partial,sharedSearch,LivestockScenario.DEFAULT);
    }
    static void unreachableCow(GameTestHelper h) throws java.io.IOException {
        run(h,true,false,false,false,true,false,LivestockScenario.UNREACHABLE_COW);
    }
    static void alternativeCow(GameTestHelper h) throws java.io.IOException {
        run(h,true,false,false,false,false,false,LivestockScenario.ALTERNATIVE_COW);
    }
    static void atPopulationLimit(GameTestHelper h) throws java.io.IOException {
        run(h,true,false,false,false,true,false,LivestockScenario.AT_LIMIT);
    }
    private static void run(GameTestHelper h,boolean gather,boolean craft,boolean outlying,boolean outer,boolean partial,boolean sharedSearch,LivestockScenario scenario) throws java.io.IOException {
        boolean unreachableCow=scenario==LivestockScenario.UNREACHABLE_COW;
        boolean alternativeCow=scenario==LivestockScenario.ALTERNATIVE_COW;
        boolean atLimit=scenario==LivestockScenario.AT_LIMIT;
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer)) throw new IllegalStateException("isolated world required");
        WayfolkTests.floor(h);
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) if(!outlying || (x>=4 && x<=14 && z>=1 && z<=14)) h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
        if(sharedSearch) for(int x=-14;x<=30;x++) for(int z=-14;z<=30;z++) {
            h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
            for(int y=1;y<=5;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        if(outlying) {
            for(int x=-1;x<=16;x++) for(int z=-1;z<=16;z++) h.setBlock(x,9,z,Blocks.AIR);
            for(int z=2;z<=4;z++) for(int y=1;y<=3;y++) h.setBlock(-1,y,z,Blocks.AIR);
            for(int x=outer?-30:-20;x<0;x++) for(int z=outer?-20:-4;z<=16;z++) {
                h.setBlock(x,0,z,Blocks.STONE);
                for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
            }
            for(int x=-18;x<=-14;x++) for(int z=8;z<=12;z++) {
                if(x==-18 || x==-14 || z==8 || z==12) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.COBBLESTONE);
                h.setBlock(x,4,z,Blocks.OAK_PLANKS);
            }
        }
        BlockPos source=new BlockPos(1,1,1),target=new BlockPos(8,1,10);
        h.setBlock(source,Blocks.CHEST);
        var stock=(Container)h.getBlockEntity(source);
        stock.setItem(0,new ItemStack(Items.OAK_FENCE,40));
        stock.setItem(1,new ItemStack(Items.OAK_FENCE_GATE,6));
        stock.setItem(2,new ItemStack(Items.CHEST,1));
        stock.setItem(3,new ItemStack(Items.WHEAT,20));
        stock.setItem(4,new ItemStack(Items.WHEAT_SEEDS,20));
        var named=new ItemStack(Items.OAK_FENCE,2);named.setHoverName(net.minecraft.network.chat.Component.literal("Keep custom fence"));
        stock.setItem(5,named.copy());stock.setItem(6,new ItemStack(Items.OAK_LOG,16));
        ItemStack recipeBoards=new ItemStack(Items.OAK_PLANKS,2);recipeBoards.setHoverName(net.minecraft.network.chat.Component.literal("Preserve recipe boards"));
        ItemStack recipeLogs=new ItemStack(Items.OAK_LOG,2);recipeLogs.setHoverName(net.minecraft.network.chat.Component.literal("Preserve recipe logs"));
        if(craft) {
            stock.setItem(0,recipeBoards.copy());stock.setItem(1,new ItemStack(Items.OAK_PLANKS,32));stock.setItem(2,ItemStack.EMPTY);
            stock.setItem(7,recipeLogs.copy());h.setBlock(new BlockPos(1,1,4),Blocks.CRAFTING_TABLE);
        }
        java.util.List<net.minecraft.world.entity.animal.Animal> animals=new java.util.ArrayList<>();
        java.util.List<net.minecraft.world.entity.animal.Animal> residents=new java.util.ArrayList<>();
        if(gather) {
            if(alternativeCow) for(int x=1;x<=3;x++) for(int z=4;z<=6;z++) h.setBlock(x,1,z,Blocks.GRASS_BLOCK);
            int z=5;
            for(var type:java.util.List.of(net.minecraft.world.entity.EntityType.COW,net.minecraft.world.entity.EntityType.SHEEP,net.minecraft.world.entity.EntityType.CHICKEN)) {
                if(partial && type==net.minecraft.world.entity.EntityType.COW) continue;
                if(atLimit && type!=net.minecraft.world.entity.EntityType.CHICKEN) continue;
                if(alternativeCow && type!=net.minecraft.world.entity.EntityType.COW) continue;
                var animal=type.create(h.getLevel());animal.setNoAi(true);
                var at=h.absoluteVec(new net.minecraft.world.phys.Vec3(2.5,alternativeCow?2:1,z+.5));animal.moveTo(at.x,at.y,at.z);
                h.getLevel().addFreshEntity(animal);animals.add(animal);z+=3;
            }
        }
        final net.minecraft.world.entity.animal.Cow isolatedCow;
        int islandEdge=alternativeCow?19:22;
        if(unreachableCow || alternativeCow) {
            // A dry, visible island with a wide void between it and the pasture.
            for(int x=16;x<=26;x++) for(int z=-5;z<=17;z++) for(int y=-4;y<=4;y++)
                h.setBlock(x,y,z,Blocks.AIR);
            for(int x=islandEdge;x<=25;x++) for(int z=0;z<=6;z++)
                h.setBlock(x,alternativeCow?1:0,z,Blocks.GRASS_BLOCK);
            isolatedCow=net.minecraft.world.entity.EntityType.COW.create(h.getLevel());
            isolatedCow.setNoAi(true);
            var at=h.absoluteVec(new net.minecraft.world.phys.Vec3(islandEdge+1.5,alternativeCow?2:1,3.5));
            isolatedCow.moveTo(at.x,at.y,at.z);
            h.getLevel().addFreshEntity(isolatedCow);
        } else isolatedCow=null;
        String policy=OrdinaryCraftSupplyTests.requestPolicy("build_pasture", "{items={},name='"+(outlying?"our shared base":"")+"'}");
        // Controlled empty taught-place lookup, matching the native location
        // fixture; the physical test does not start a memory-provider service.
        if(outlying) policy+="\nrecallLocation=function() return nil,'unknown' end\n";
        if(outer) policy+="\nlocal observe=regionBlocks;_r94={calls=0,missing=0,rows=0};regionBlocks=function(...) local b=observe(...);_r94.calls=_r94.calls+1;if not b then _r94.missing=_r94.missing+1 else _r94.rows=_r94.rows+#b end;return b end\n";
        if(sharedSearch) policy+="\nlocal walk=goTo;goTo=function(x,z,d,t,...) local ok,why=walk(x,z,d,t,...);if ok and d==.5 and t==600 then local counts=memory.get('_r97_actual_walks') or {};local k=math.floor(x)..','..math.floor(z);counts[k]=(counts[k] or 0)+1;memory.set('_r97_actual_walks',counts) end;return ok,why end\n";
        if(alternativeCow) policy+="\n"+"""
            local observe=pasture.observe
            pasture.observe=function(r)
              local view,why=observe(r)
              local first,second
              for _,a in ipairs(view and view.animals or {}) do
                if a.type=='cow' and a.visible then
                  if not first then first=a.uuid elseif not second then second=a.uuid end
                end
              end
              if first=='%s' and second=='%s' then memory.set('fixture_island_first',true) end
              return view,why
            end
            local walk=goTo
            goTo=function(x,z,d,...)
              local ok,why=walk(x,z,d,...)
              if d==3 and math.abs(x-(%s))<1 and math.abs(z-(%s))<1 then
                memory.set('fixture_island_refused',ok==false)
              elseif d==3 and math.abs(x-(%s))<1 and math.abs(z-(%s))<1 and ok then
                memory.set('fixture_cow_reached',true)
              end
              return ok,why
            end
            """.formatted(isolatedCow.getUUID(),animals.get(0).getUUID(),isolatedCow.getX(),isolatedCow.getZ(),
                animals.get(0).getX(),animals.get(0).getZ());
        String name=WayfolkTests.spawn(h,new BlockPos(outer?-20:outlying?-12:2,1,outer?-13:3),policy);
        var folk=Folks.get(name);
        var carried=new ItemStack(Items.OAK_FENCE,2);carried.setHoverName(net.minecraft.network.chat.Component.literal("Keep carried fence"));
        folk.getInventory().setItem(0,carried.copy());folk.getInventory().setItem(1,new ItemStack(Items.RAW_IRON,2));
        folk.getInventory().setItem(2,new ItemStack(Items.WHEAT_SEEDS,8));
        int before=ReloadCoordinator.generation();boolean[] sent={false},reload={false},released={false},finalReload={false};
        int[] finalGeneration={0};java.util.Set<String> baits=new java.util.HashSet<>();
        long[] nextReport={0};
        h.runAfterDelay(3,()->{
            BlockPos supply=h.absolutePos(source);
            if(craft) h.assertTrue(h.getLevel().hasChunkAt(supply),"fixture ingredient chest is not loaded");
            else WayfolkTests.lua(name,"storage.registerShared({x="+supply.getX()+",y="+supply.getY()+",z="+supply.getZ()+"},'fixture communal supplies')");
            if(craft) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"return #storage.chests('wood')==0 and #(memory.get('shared_storage') or {})==0")),
                    "the pasture recipe depended on chest registration");
                BlockPos table=h.absolutePos(new BlockPos(1,1,4));
                WayfolkTests.lua(name,"memory.set('crafting_table',{x="+table.getX()+",y="+table.getY()+",z="+table.getZ()+"})");
            }
            BlockPos t=h.absolutePos(target);
            if(outlying) {
                if(outer) surfaceReport(h,"before dispatch");
                BlockPos base=h.absolutePos(new BlockPos(outer?-24:-16,1,outer?-16:10));
                WayfolkTests.lua(name,"memory.set('house',{x0="+(base.getX()-2)+",x1="+(base.getX()+2)+",z0="+(base.getZ()-2)+",z1="+(base.getZ()+2)+",floorY="+(base.getY()-1)+"})");
                ReloadCoordinator.chat(42,"monofuel",name+" build a pasture for cows, sheep and chickens near our shared base");
            } else ReloadCoordinator.chat(42,"monofuel",name+" build a pasture for cows, sheep and chickens at "+t.getX()+", "+t.getY()+", "+t.getZ());
            sent[0]=true;
        });
        h.onEachTick(()->{
            if(!sent[0]) return;
            if(outlying && "true".equals(WayfolkTests.lua(name,"#(memory.get('clarifications') or {})>0")))
                h.fail("pasture not accepted: "+WayfolkTests.lua(name,"memory.get('clarifications')[1].question"));
            String state=WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status or 'none'");
            if(state.equals("blocked") && !"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.pasture and r.pasture.enclosed or false")))
            {
                if(outer) {surfaceReport(h,"before failure");org.slf4j.LoggerFactory.getLogger("WayfolkPastureOuterGround").info("native observations {}",WayfolkTests.lua(name,"return _r94.calls..' calls '.._r94.missing..' missing '.._r94.rows..' rows'"));}
                if(craft) org.slf4j.LoggerFactory.getLogger("WayfolkPastureRecipe").info("recipe blocked; namedSourceBoards={} namedSourceLogs={} actualCarried={}",stock.getItem(0).getCount(),stock.getItem(7).getCount(),folk.getInventory().items.stream().filter(s->s.hasCustomHoverName()).map(s->s.getItem()+":"+s.getCount()).toList());
                h.fail("pasture blocked before enclosure: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            }
            String blockedReason=state.equals("blocked")?WayfolkTests.lua(name,"memory.get('requests')[1].error"):"";
            String expectedBlocker=atLimit?"modest population":
                unreachableCow?"the observed cow has no safe walking approach":"no safely reachable free";
            if(alternativeCow && state.equals("blocked") && blockedReason.contains("the observed cow has no safe walking approach")
                    && "true".equals(WayfolkTests.lua(name,"memory.get('fixture_island_first') and memory.get('fixture_island_refused')")))
                h.fail("unreachable nearest cow masked a second visible cow");
            if(partial && !atLimit && state.equals("blocked") && (!blockedReason.contains(expectedBlocker) ||
                    !"true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local n=0;for _ in pairs(r.pasture.animals) do n=n+1 end;return n==2"))))
                h.fail((unreachableCow?"unreachable cow":"missing cow")+" prevented actual partial-species collection: "+blockedReason);
            if(state.equals("blocked") && ((gather && !partial) || !blockedReason.contains(expectedBlocker))) {
                if(gather) report(name,animals,"terminal blocked");
                h.fail("pasture stopped before its missing-animal boundary: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            }
            if(!reload[0] && "true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.pasture and r.pasture.cells[10].placed or false"))) {
                ReloadCoordinator.request("lua");reload[0]=true;
            }
            if(gather && !released[0] && "true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.pasture and r.pasture.enclosed or false"))) {
                for(var animal:animals) {
                    h.assertTrue(animal.getX()<h.absolutePos(new BlockPos(5,1,0)).getX(),"staged animal entered before actual leading");
                    if(atLimit) {
                        h.assertTrue(folk.hasLineOfSight(animal) && folk.distanceTo(animal)<24,
                            "missing species was outside the ordinary visible livestock observation");
                    } else if(!alternativeCow) animal.setNoAi(false);
                }
                if(atLimit) {
                    for(int x=7;x<=9;x++) {
                        for(var type:java.util.List.of(net.minecraft.world.entity.EntityType.COW,net.minecraft.world.entity.EntityType.SHEEP)) {
                            var resident=type.create(h.getLevel());
                            resident.setNoAi(true);
                            double z=type==net.minecraft.world.entity.EntityType.COW?10.5:11.5;
                            var pos=h.absoluteVec(new net.minecraft.world.phys.Vec3(x+.5,1,z));
                            resident.moveTo(pos.x,pos.y,pos.z);
                            h.getLevel().addFreshEntity(resident);
                            residents.add(resident);
                        }
                    }
                }
                if(isolatedCow!=null && !alternativeCow) {
                    h.assertTrue(folk.hasLineOfSight(isolatedCow) && folk.distanceTo(isolatedCow)<24,
                        "isolated cow was outside the ordinary visible livestock observation");
                    isolatedCow.setNoAi(false);
                }
                if(alternativeCow) {
                    var sheep=net.minecraft.world.entity.EntityType.SHEEP.create(h.getLevel());
                    var chicken=net.minecraft.world.entity.EntityType.CHICKEN.create(h.getLevel());
                    double x=7.5;
                    for(var animal:java.util.List.of(sheep,chicken)) {
                        var cell=h.absoluteVec(new net.minecraft.world.phys.Vec3(x,1,11.5));
                        animal.moveTo(cell.x,cell.y,cell.z);animal.setNoAi(true);
                        h.getLevel().addFreshEntity(animal);residents.add(animal);x+=2;
                    }
                }
                released[0]=true;
            }
            if(alternativeCow && animals.get(0).isNoAi()
                    && "true".equals(WayfolkTests.lua(name,"memory.get('fixture_cow_reached')")))
                animals.get(0).setNoAi(false);
            if(gather) {
                String bait=WayfolkTests.lua(name,"local p=memory.get('pasture_luring');return p and p.food or ''");
                if(finalReload[0] && bait.startsWith("error: no folk named ")) return;
                if(atLimit && !bait.isEmpty()) h.fail("pasture at six selected bait for a seventh animal: "+bait);
                if(!bait.isEmpty()) baits.add(bait);
                if(!bait.isEmpty() && h.getTick()>=nextReport[0]) {
                    report(name,animals,"lure tick"+h.getTick());nextReport[0]=h.getTick()+200;
                }
                if(!finalReload[0] && (state.equals("done") || (partial && state.equals("blocked")))) {
                    h.getLevel().getServer().saveEverything(true,false,true);
                    finalGeneration[0]=ReloadCoordinator.generation();ReloadCoordinator.request("native");finalReload[0]=true;
                }
            }
        });
        h.succeedWhen(()->{
            h.assertTrue(reload[0] && WayfolkTests.reloaded(h,folk,before),"mid-enclosure reload not committed");
            if(gather) {
                h.assertTrue(finalReload[0] && WayfolkTests.reloaded(h,folk,finalGeneration[0]),"final native reload not committed");
                String terminal=atLimit?"r.status=='blocked' and not r.pasture.complete and not r.pasture.target and r.error:find('modest population',1,true)":
                    unreachableCow?"r.status=='blocked' and not r.pasture.complete and not r.pasture.target and r.pasture.search.cow.next==1":
                    partial?"r.status=='blocked' and not r.pasture.complete and r.pasture.search.cow.next==9 and r.error:find('free%-roaming cow')~=nil":"r.status=='done' and r.pasture.complete";
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return "+terminal+" and memory.get('__transfer')==nil and memory.get('pasture_luring')==nil")),"actual partial/all-species terminal state not retained");
                if(partial) h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local b=settlement.get().buildings[r.buildingId];local e=settlement.endpoints()[r.buildingId];return b.state=='shell' and b.pastureRequest==r.id and e and e.x==b.entrance.x and e.z==b.entrance.z and not r.pasture.complete")),"actual verified enclosure is not available for its separate access road");
                if(atLimit) {
                    h.assertTrue(residents.size()==6 && baits.isEmpty(),"six pen residents or no-lure boundary was lost");
                    var chicken=animals.get(0);
                    h.assertTrue(h.relativeVec(chicken.position()).x<5 && chicken.isAlive() && chicken.getHealth()==chicken.getMaxHealth() && !chicken.isLeashed(),
                        "outside chicken was disturbed");
                } else h.assertTrue(baits.contains("wheat") && (alternativeCow || baits.contains("wheat_seeds")),
                    "the necessary actual vanilla lure items were not held");
                for(var animal:atLimit?residents:animals) {
                    var pos=h.relativeVec(animal.position());
                    h.assertTrue(animal.isAlive() && animal.getHealth()==animal.getMaxHealth() && !animal.isLeashed() && pos.x>5 && pos.x<12 && pos.z>2 && pos.z<14,"actual staged animal not retained unharmed within the secure enclosure");
                }
                if(isolatedCow!=null) {
                    var cow=h.relativeVec(isolatedCow.position());
                    h.assertTrue(isolatedCow.isAlive() && cow.x>=islandEdge && isolatedCow.getHealth()==isolatedCow.getMaxHealth() && !isolatedCow.isLeashed(),
                        "isolated cow was disturbed or brought into the pasture");
                    if(alternativeCow) {
                        for(var resident:residents) {
                            var pos=h.relativeVec(resident.position());
                            h.assertTrue(resident.isAlive() && pos.x>5 && pos.x<12 && pos.z>7 && pos.z<13,
                                "a resident sheep or chicken was lost");
                        }
                        String kept="local r=memory.get('requests')[1];return memory.get('fixture_island_first') and memory.get('fixture_island_refused')"
                            +" and r.pasture.search.cow.next==1 and r.pasture.animals['"+animals.get(0).getUUID()+"']"
                            +" and not r.pasture.animals['"+isolatedCow.getUUID()+"']";
                        h.assertTrue("true".equals(WayfolkTests.lua(name,kept)),
                            "nearest cow failure, unchanged search or correct acquired cow was not confirmed");
                        var signals = JsonParser.parseString(Wayfolk.devSignals()).getAsJsonObject().getAsJsonObject(name);
                        var pasture = signals.getAsJsonArray("requests").get(0).getAsJsonObject().getAsJsonObject("pasture");
                        var recorded = pasture.getAsJsonObject("animals");
                        h.assertTrue(pasture.get("enclosed").getAsBoolean() && pasture.getAsJsonArray("cells").size() == 38
                            && recorded.getAsJsonObject(animals.get(0).getStringUUID()).get("type").getAsString().equals("cow")
                            && !recorded.has(isolatedCow.getStringUUID()),
                            "typed observation lost the actual enclosure or animal receipt");
                    }
                }
            } else h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=(memory.get('requests') or {})[1];return r and r.status=='blocked' and r.pasture and r.pasture.enclosed and r.error:find('no safely reachable free',1,true)~=nil and not r.pasture.complete and r.source and r.materials[r.pasture.wood..'_fence'].used==31")),"no durable truthful missing-animal state after real construction");
            if(sharedSearch) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local n=0;for _,count in pairs(memory.get('_r97_actual_walks') or {}) do if count~=1 then return false end;n=n+1 end;local r=memory.get('requests')[1];return n>=5 and r.pasture.search.cow.next==9 and r.pasture.search.sheep.next==9 and r.pasture.search.chicken.next==9")),"actual empty search route was repeated per species or finite cursors lost");
                org.slf4j.LoggerFactory.getLogger("WayfolkPastureSharedSearch").info("actual grounded empty search arrivals each used once across all three finite species searches; {}",WayfolkTests.lua(name,"local n,total=0,0;for _,count in pairs(memory.get('_r97_actual_walks') or {}) do n=n+1;total=total+count end;return 'unique='..n..' actualWalks='..total"));
            }
            for(int x=5;x<=11;x++) for(int z=7;z<=13;z++) if((x==5 || x==11 || z==7 || z==13) && !(x>=7 && x<=9 && z==7)) h.assertBlockPresent(Blocks.OAK_FENCE,new BlockPos(x,1,z));
            for(int z=2;z<=6;z++) {h.assertBlockPresent(Blocks.OAK_FENCE,new BlockPos(6,1,z));h.assertBlockPresent(Blocks.OAK_FENCE,new BlockPos(10,1,z));}
            for(int z:new int[]{2,7}) for(int x=7;x<=9;x++) {
                var g=h.getBlockState(new BlockPos(x,1,z));h.assertTrue(g.is(Blocks.OAK_FENCE_GATE) && !g.getValue(FenceGateBlock.OPEN),"actual airlock barrier not closed");
            }
            var feed=(Container)h.getBlockEntity(new BlockPos(13,1,6));
            h.assertTrue(feed!=null && WayfolkTests.stored(h,new BlockPos(13,1,6),Items.WHEAT)==(gather && !partial?10:8) && WayfolkTests.stored(h,new BlockPos(13,1,6),Items.WHEAT_SEEDS)==(gather && !partial?10:8),"ordinary feed not actually stored");
            if(craft) {
                h.assertTrue(ItemStack.isSameItemSameTags(stock.getItem(0),recipeBoards) && stock.getItem(0).getCount()==2,"named recipe planks moved or consumed");
                h.assertTrue(ItemStack.isSameItemSameTags(stock.getItem(7),recipeLogs) && stock.getItem(7).getCount()==2,"named recipe logs moved or consumed");
                int units=31*10+6*24+48;
                for(int i=0;i<stock.getContainerSize();i++) units+=plainWoodUnits(stock.getItem(i));
                for(var stack:folk.getInventory().items) units+=plainWoodUnits(stack);
                h.assertTrue(units==96*6,"actual ordinary wood/recipe/output conservation failed: "+units);
                h.assertBlockPresent(Blocks.CRAFTING_TABLE,new BlockPos(1,1,4));
            } else h.assertTrue(stock.getItem(0).getCount()==9 && stock.getItem(1).isEmpty() && stock.getItem(2).isEmpty(),"fixture debits do not equal 31fence/6gate/1chest");
            h.assertTrue(ItemStack.isSameItemSameTags(stock.getItem(5),named) && stock.getItem(5).getCount()==2,"stored named fences spent");
            h.assertTrue(ItemStack.isSameItemSameTags(folk.getInventory().getItem(0),carried) && folk.getInventory().getItem(0).getCount()==2,"carried named fences spent");
            h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==2 && WayfolkTests.count(name,Items.WHEAT_SEEDS)==(gather && !partial?8:10),"original raw2/working seeds8 plus retained bait not conserved");
            if(!craft) h.assertTrue(stock.getItem(6).getCount()==16,"existing fixtures caused unnecessary wood crafting");
            if(outlying) {
                h.assertBlockPresent(Blocks.COBBLESTONE,new BlockPos(-18,1,10));
                h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(-16,4,10));
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.exact==false and #r.siteSurvey>1 and r.target.x<r.pasture.x-16 and r.locationSource=='shared base survey'")),"outlying site was not found from the unchanged original base anchor");
                if(outer) h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return #r.siteSurvey>5 and #r.siteSurvey<=13 and (r.pasture.x+.5-r.target.x)^2+(r.pasture.z+.5-r.target.z)^2<=48^2")),"outer site lost original anchor or exceeded bounded survey");
            }
            org.slf4j.LoggerFactory.getLogger("WayfolkPastureRequest").info("actual ordinary pasture request gather={};31fences6gates1chest, verified feed, originalraw2/workingseed8/customfences2+2/log16 conserved; mid-enclosure reload; full vanilla staged-animal luring/native reload or explicit missing-animal blocker",gather);
            if(atLimit) org.slf4j.LoggerFactory.getLogger("WayfolkPasturePopulation").info("six healthy animals retained; visible outside chicken untouched; no bait and both barriers closed after save and native reload");
            else if(partial) org.slf4j.LoggerFactory.getLogger("WayfolkPasturePartialSpecies").info("actual staged sheep+chicken retained alive/unleashed inside closed pen after save+native reload; cow {}; SAME request blocked; both vanilla bait types and quantity/custom custody verified",unreachableCow?"on a visible unreachable island":"absent after retained search8");
            else if(alternativeCow) System.out.println("PASS skipped the refused island cow and led the reachable cow into the secure pen with its sheep and chicken after native reload");
            WayfolkTests.despawn(h,name);
        });
    }
}
