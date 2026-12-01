package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Real-model normal requests in an owned disposable survival world only. */
@GameTestHolder("wayfolk_mining")
@PrefixGameTestTemplate(false)
public class MiningRehearsalTests {
    @GameTest(template="empty16",timeoutTicks=9000,batch="mine_named_iron")
    public static void taughtMineProducesRealStoredIronAcrossReload(GameTestHelper h) throws java.io.IOException {
        runMining(h,false);
    }

    @GameTest(template="empty16",timeoutTicks=9000,batch="mine_preexisting_iron")
    public static void preexistingPlainGroundStockIsNotFreshMining(GameTestHelper h) throws java.io.IOException {
        runMining(h,true);
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="mine_passage_iron")
    public static void taughtMineFollowsExistingPassageToIron(GameTestHelper h) throws java.io.IOException {
        runPassageMining(h);
    }

    private static void carve(GameTestHelper h,int x0,int x1,int y0,int y1,int z0,int z1) {
        for(int x=x0;x<=x1;x++) for(int y=y0;y<=y1;y++) for(int z=z0;z<=z1;z++) h.setBlock(x,y,z,Blocks.AIR);
    }

    private static int groundItems(GameTestHelper h,BlockPos from,BlockPos to,net.minecraft.world.item.Item item) {
        return h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,
            new net.minecraft.world.phys.AABB(h.absolutePos(from),h.absolutePos(to)))
            .stream().filter(e->e.getItem().is(item)).mapToInt(e->e.getItem().getCount()).sum();
    }

    /**
     * Synthetic solid-stone mine. The taught entrance survey sees no exposed
     * ore; a corridor with a single down-step leads past the survey radius to
     * four iron ores. A water hole guards a side branch with safe-looking ore
     * and ground stock, a sealed stub hides buried ore and dropped logs, and one
     * ore sits under sand. Lua reloads are requested during the frontier walk
     * and after fresh ore is carried. The bot's settlement memory holds the
     * synthetic grown registry from {@link #largeRegistry}, so the same
     * conversation, paths, breaks, pickup, storage and reloads also run every
     * protection check against nine buildings and nine recorded roads.
     */
    private static void runPassageMining(GameTestHelper h) throws java.io.IOException {
        runPassageMining(h,false);
    }

    static void runPassageMining(GameTestHelper h,boolean descending) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("mining rehearsal requires its isolated GameTest server");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        for(int x=0;x<16;x++) for(int y=1;y<=(descending?12:8);y++) for(int z=0;z<16;z++) h.setBlock(x,y,z,Blocks.STONE);
        final int oreStart=descending?9:12,oreZ=descending?10:7;
        carve(h,0,4,1,4,0,2);      // storage room, floor y0
        if(descending) {
            h.setBlock(2,1,2,Blocks.STONE); // first stair's floor, outside the carved room
            for(int y=2;y<=8;y++) carve(h,2,2,y,y+2,y,y);
            // Same-level passage competes with a tight three-step descent
            // inside the existing five-block survey-spacing radius.
            carve(h,2,14,8,10,8,8);
            for(int i=1;i<=6;i++) carve(h,2+i,2+i,8-i,10-i,9,9);
            carve(h,9,12,2,4,9,9);
            // All four wall ores are below the first survey's minimum y4.
            for(int x=9;x<=12;x++) h.setBlock(x,3,10,Blocks.IRON_ORE);
        } else {
        carve(h,2,2,2,5,3,3);      // two single-block steps up
        carve(h,2,2,3,6,4,4);
        carve(h,1,3,3,6,5,7);      // taught entrance chamber, floor y2
        carve(h,4,9,3,5,6,6);      // corridor inside the entrance survey
        carve(h,10,10,2,5,6,6);    // single-block down-step
        carve(h,11,15,2,4,6,6);    // lower corridor beyond the entrance survey
        // Ordinary visible wall ores. A foot-height row under a solid wall
        // needs a lower aiming ray than the existing centre-ray miner supports;
        // retain that limitation in the native negative instead of assuming
        // every exposed block has a usable standing/aiming position.
        for(int x=12;x<=15;x++) h.setBlock(x,3,7,Blocks.IRON_ORE);
        h.setBlock(14,3,5,Blocks.IRON_ORE); h.setBlock(14,4,5,Blocks.SAND);
        carve(h,11,11,2,4,1,5);    // side branch crossed by a water hole
        h.setBlock(11,1,4,Blocks.WATER); h.setBlock(11,2,0,Blocks.IRON_ORE);
        carve(h,6,6,3,4,7,9);      // sealed dead end with buried ore
        h.setBlock(6,3,11,Blocks.IRON_ORE);
        h.setBlock(7,4,6,Blocks.WALL_TORCH);
        }
        BlockPos metal=new BlockPos(1,1,0),tools=new BlockPos(3,1,0);
        h.setBlock(metal,Blocks.CHEST); h.setBlock(tools,Blocks.CHEST);
        Vec3 behindWater=h.absoluteVec(new Vec3(11.5,2,1.5)),deadEnd=h.absoluteVec(new Vec3(6.5,3,9.5));
        var oldOre=new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),behindWater.x,behindWater.y,behindWater.z,new ItemStack(Items.RAW_IRON,3));
        var oldLog=new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),deadEnd.x,deadEnd.y,deadEnd.z,new ItemStack(Items.OAK_LOG,2));
        oldOre.setUnlimitedLifetime(); oldLog.setUnlimitedLifetime();
        if(!descending) { h.getLevel().addFreshEntity(oldOre); h.getLevel().addFreshEntity(oldLog); }
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        production+="\nlocal enqueueReply=reply; reply=function(...) local a=table.pack(...); local r=table.pack(enqueueReply(...)); "+
            "if r[1] and type(a[2])=='string' and a[2]:find('Remember that this is our mine entrance.',1,true) then "+
            "memory.set('rehearsal_teach_access',a[5] or 'no memory access') end return table.unpack(r,1,r.n) end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(2,1,1),production);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        var custom=new ItemStack(Items.RAW_IRON,2); custom.setHoverName(net.minecraft.network.chat.Component.literal("Keep this personal ore"));
        folk.getInventory().setItem(1,custom);
        folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"PassageCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 mine=h.absoluteVec(new Vec3(2.5,descending?8:3,descending?8.5:6.5));
        player.teleportTo(h.getLevel(),mine.x,mine.y,mine.z,0,0);
        boolean[] ordered={false},finished={false},observedSnapshot={false},walkReload={false},mineReload={false},hopSeen={false};
        boolean[] groundedDescent={false};
        int generation=ReloadCoordinator.generation();
        int[] walkGeneration={0};
        long started=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"metals",metal)+WayfolkTests.chestRegistration(h,"tools",tools));
            String registry=WayfolkTests.lua(name,largeRegistry(h));
            if(!registry.equals("true")) h.fail("synthetic settlement registry was not installed: "+registry);
            player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                " [Isolated mining rehearsal] Remember that this is our mine entrance.");
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"mining bot died");
            h.assertTrue(!folk.isInWater(),"mining bot entered the water hole");
            Vec3 at=h.relativeVec(folk.position());
            if(!descending) h.assertTrue(!(at.x>=10.7 && at.x<=12.3 && at.z<4.0),"mining bot crossed the water hole into the side branch");
            if(descending && at.x>=4.5 && at.z>=8.4 && at.y<=5.3 && folk.onGround()) groundedDescent[0]=true;
            if(!ordered[0]) {
                String access=WayfolkTests.lua(name,"memory.get('rehearsal_teach_access') or 'pending'");
                if(!observedSnapshot[0] && access.equals("error: no snapshot yet")) return;
                observedSnapshot[0]=true;
                if(!access.equals("pending") && !access.equals("remember")) h.fail("explicit memory command routed without save access: "+access);
                String known=WayfolkTests.lua(name,"local p=recallLocation('mine entrance','"+player.getUUID()+"',true);return p and math.abs(p.x-"+mine.x+")<0.2 and math.abs(p.z-"+mine.z+")<0.2 or false");
                if(known.equals("true")) {
                    h.assertTrue("true".equals(WayfolkTests.lua(name,"#(memory.get('requests') or {})==0")),"remembering started physical work");
                    ordered[0]=true;
                    Vec3 near=h.absoluteVec(new Vec3(3.5,1,1.5)); player.teleportTo(h.getLevel(),near.x,near.y,near.z,0,0);
                    player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                        " [Isolated mining rehearsal] Please mine four raw iron at the mine entrance and put what you collect in shared storage.");
                }
                return;
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(state.equals("blocked")) h.fail("passage mining blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!hopSeen[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); local e=r and r[1] and r[1].explore; return e~=nil and e.hops>=1"))) {
                for(int x=oreStart;x<oreStart+4;x++) h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(x,3,oreZ));
                hopSeen[0]=true;
            }
            // Reload while the bot walks the real path to its first frontier.
            if(!walkReload[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); local e=r and r[1] and r[1].explore; return e~=nil and e.pending~=nil"))) {
                if(descending) {
                    BlockPos expected=h.absolutePos(new BlockPos(5,5,9));
                    h.assertTrue("true".equals(WayfolkTests.lua(name,"local p=memory.get('requests')[1].explore.pending;return p.x=="+expected.getX()+" and p.y=="+expected.getY()+" and p.z=="+expected.getZ())),
                        "first descending frontier did not select the tight lower stair");
                }
                walkReload[0]=true; ReloadCoordinator.request("lua"); walkGeneration[0]=ReloadCoordinator.generation();
            }
            // Reload again once fresh ore is carried and the frontier walk reload has committed.
            if(walkReload[0] && !mineReload[0] && ReloadCoordinator.generation()>walkGeneration[0] &&
                    ReloadCoordinator.status().get("phase").getAsString().equals("committed") &&
                    "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; return ((r.yield or {}).raw_iron or 0)>=1 and r.active==nil"))) {
                mineReload[0]=true; ReloadCoordinator.request("lua");
            }
            if(!state.equals("done")) return;
            int broken=0;
            for(int x=oreStart;x<oreStart+4;x++) if(!h.getBlockState(new BlockPos(x,3,oreZ)).is(Blocks.IRON_ORE)) broken++;
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningRehearsal").info("passage mining: actualOreBroken={}, carriedRaw={}, storedRaw={}, recordedMined={}, navigation={}",
                broken,WayfolkTests.count(name,Items.RAW_IRON),WayfolkTests.stored(h,metal,Items.RAW_IRON),WayfolkTests.lua(name,"memory.get('requests')[1].minedBlocks"),
                WayfolkTests.lua(name,"local m=memory.get('minecraft_navigation_metrics') or {}; return (m.paths or 0)..' paths/'..(m.nodes or 0)..' nodes'"));
            h.assertTrue(hopSeen[0],"the request never followed the passage beyond the entrance survey");
            if(descending) h.assertTrue(groundedDescent[0],"no actual grounded lower-passage arrival was observed");
            h.assertTrue(broken==4,"passage request completed after only "+broken+" actual breaks");
            h.assertTrue(walkReload[0] && mineReload[0] && ReloadCoordinator.generation()>generation+1 && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"frontier-walk and mining reloads were not both committed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local m=memory.get('minecraft_navigation_metrics'); return m~=nil and m.paths>0")),"exploration did not use Minecraft paths");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests');local t=r[1].target;return #r==1 and r[1].kind=='mine_ore' and r[1].item=='raw_iron' and r[1].count==4 and "+
                "math.abs(t.x-("+mine.x+"))<0.2 and math.abs(t.y-("+mine.y+"))<0.2 and math.abs(t.z-("+mine.z+"))<0.2 and r[1].minedBlocks==4 and r[1].yield.raw_iron==4 and r[1].stored.raw_iron==4 and "+
                "r[1].original.raw_iron==2 and ((r[1].preexisting or {}).raw_iron or 0)==0")),"passage request target/quantities/attribution changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.active==nil and r.explore==nil and memory.get('__transfer')==nil")),"mining or delivery receipt did not complete exactly once");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local s=settlement.get();local roads,nodes,buildings=0,0,0;"+
                "for id,road in pairs(s.roads) do if id:find('^rehearsal_fixture_road_') then roads=roads+1;nodes=nodes+#settlement.recordedRoadNodes(road) end end;"+
                "for id in pairs(s.buildings) do if id:find('^rehearsal_fixture_building_') then buildings=buildings+1 end end;"+
                "return roads==9 and buildings==9 and nodes>=423 and memory.get('requests')[1].failures==nil")),
                "the synthetic settlement registry changed or the passage request failed during work");
            h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==4,"four mined raw iron were not actually stored");
            h.assertTrue(WayfolkTests.stored(h,metal,Items.IRON_INGOT)==0,"mining silently smelted the requested ore");
            h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==4 && folk.getInventory().getItem(1).hasCustomHoverName(),"starting/personal ore was consumed, deposited or duplicated");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.STONE_PICKAXE) && folk.getInventory().getItem(0).getDamageValue()>0,"correct real pickaxe was not used");
            if(!descending) {
            h.assertBlockPresent(Blocks.WATER,new BlockPos(11,1,4)); h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(11,2,0));
            h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(14,3,5)); h.assertBlockPresent(Blocks.SAND,new BlockPos(14,4,5));
            h.assertBlockPresent(Blocks.STONE,new BlockPos(6,3,10)); h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(6,3,11));
            h.assertBlockPresent(Blocks.WALL_TORCH,new BlockPos(7,4,6));
            h.assertBlockPresent(Blocks.STONE,new BlockPos(2,1,3)); h.assertBlockPresent(Blocks.STONE,new BlockPos(2,2,4)); h.assertBlockPresent(Blocks.STONE,new BlockPos(10,1,6));
            h.assertTrue(groundItems(h,new BlockPos(10,1,0),new BlockPos(13,4,4),Items.RAW_IRON)==3,"ground ore behind the water hole was moved or collected");
            h.assertTrue(groundItems(h,new BlockPos(5,2,8),new BlockPos(8,5,10),Items.OAK_LOG)==2,"ground logs in the sealed dead end were moved or collected");
            } else {
                h.assertBlockPresent(Blocks.STONE,new BlockPos(5,4,9));
                h.assertBlockPresent(Blocks.STONE,new BlockPos(8,1,9));
                h.assertBlockPresent(Blocks.STONE,new BlockPos(10,7,8));
            }
            CompoundTag nbt=new CompoundTag(); folk.saveWithoutId(nbt);
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningRehearsal").info("passage mining/reload: rawIronStored=4, privateOrePreserved=2, elapsedMs={}, inventory={}",
                (System.nanoTime()-started)/1000000,nbt.getList("Inventory",10));
            finished[0]=true; player.server.getPlayerList().remove(player); WayfolkTests.despawn(h,name); h.succeed();
        });
    }

    /**
     * Clearly synthetic settlement metadata with a grown registry's shape:
     * nine buildings and nine roads holding 447 route, shoulder and retained
     * tiles. Nothing is built. Everything lies far from the mine except one
     * inert retained tile in the solid stone of the structure's far corner,
     * whose protected columns contain no ore, passage or standing cell.
     */
    static String largeRegistry(GameTestHelper h) {
        BlockPos o=h.absolutePos(new BlockPos(0,1,0)),inert=h.absolutePos(new BlockPos(14,4,12));
        return "local ox,oy,oz="+o.getX()+","+o.getY()+","+o.getZ()+"\n"+
            "local function rows(x0,z0,n,block) local t={} for i=0,n-1 do t[#t+1]=(x0+i)..','..oy..','..z0..((block and i%3==0) and (','..block) or '') end return table.concat(t,';') end\n"+
            "local value=settlement.get()\n"+
            "for i=1,9 do\n"+
            " local x,z=ox+400+i*40,oz+400\n"+
            " local id='rehearsal_fixture_road_'..i\n"+
            " value.roads[id]={id=id,destination=id,state='complete',width=2,block='oak_planks',steps={},\n"+
            "  route=rows(x,z,34,'oak_slab'),shoulder=rows(x,z+1,12),retained=i==9 and '"+inert.getX()+","+inert.getY()+","+inert.getZ()+"' or rows(x,z+2,4)}\n"+
            " local plan=housePlan(x,z+20,x+5,z+25,oy,'oak','east')\n"+
            " value.buildings['rehearsal_fixture_building_'..i]={id='rehearsal_fixture_building_'..i,purpose='rehearsal metadata fixture',plan=plan,state='existing',\n"+
            "  footprint={x0=x,x1=x+5,z0=z+20,z1=z+25,y0=oy,y1=oy+4},entrance={x=x+6,y=oy+1,z=plan.doorZ}}\n"+
            "end\n"+
            "memory.set('settlement',value)\n"+
            "return true\n";
    }

    private static void runMining(GameTestHelper h,boolean oldGroundStock) throws java.io.IOException {
        runMining(h,oldGroundStock,false);
    }

    static void runMining(GameTestHelper h,boolean oldGroundStock,boolean repairArguments) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("mining rehearsal requires its isolated GameTest server");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        BlockPos metal=new BlockPos(3,1,7),tools=new BlockPos(5,1,7);
        h.setBlock(metal,Blocks.CHEST); h.setBlock(tools,Blocks.CHEST);
        for(int z=8;z<=11;z++) {
            h.setBlock(12,1,z,Blocks.IRON_ORE); h.setBlock(12,2,z,Blocks.STONE);
            h.setBlock(13,1,z,Blocks.STONE); h.setBlock(13,2,z,Blocks.STONE);
        }
        // Two additional exposed ores must remain: fluid and a falling ceiling.
        h.setBlock(12,1,5,Blocks.IRON_ORE); h.setBlock(13,1,5,Blocks.WATER);
        for(var p:new BlockPos[]{new BlockPos(14,1,5),new BlockPos(13,1,4),new BlockPos(13,1,6),new BlockPos(13,2,5)}) h.setBlock(p,Blocks.STONE);
        h.setBlock(12,1,14,Blocks.IRON_ORE); h.setBlock(12,2,14,Blocks.SAND);
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        production+="\nlocal enqueueReply=reply; reply=function(...) local a=table.pack(...); local r=table.pack(enqueueReply(...)); "+
            "if r[1] and type(a[2])=='string' and a[2]:find('Remember that this is our mine entrance.',1,true) then "+
            "memory.set('rehearsal_teach_access',a[5] or 'no memory access') end return table.unpack(r,1,r.n) end\n";
        if(repairArguments) production+="""

            -- Controlled reproduction of the retained empty-items reply. The
            -- real client/model still routes, retries and repairs the request;
            -- no successful action or item is injected by this fixture.
            local nativeSubmit=decide
            decide=function(key,instructions,options,state,extract)
              if key:match('^intent:') and extract and extract.requiredItems==true then
                local n=0;for _ in pairs(options) do n=n+1 end
                assert(n==1 and options.mine_ore,'argument retry changed action')
                memory.set('rehearsal_strict_argument_key',key)
              end
              return nativeSubmit(key,instructions,options,state,extract)
            end
            local dispatch=on_decision
            on_decision=function(key,choice,details)
              local injected=key:match('^intent:') and choice=='mine_ore' and not memory.get('rehearsal_empty_argument_key')
              local before=#(memory.get('requests') or {})
              if injected then
                memory.set('rehearsal_original_items_empty',not details or not details.items or #details.items==0)
                memory.set('rehearsal_empty_argument_key',key)
                details={items={},name=details and details.name or ''}
              end
              local result=table.pack(dispatch(key,choice,details))
              if injected then
                assert(#(memory.get('requests') or {})==before,'empty arguments accepted physical work')
                memory.set('rehearsal_empty_arguments_rejected',true)
              end
              return table.unpack(result,1,result.n)
            end
            """;
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,5),production);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        var custom=new ItemStack(Items.RAW_IRON,2); custom.setHoverName(net.minecraft.network.chat.Component.literal("Keep this personal ore"));
        folk.getInventory().setItem(1,custom);
        if(oldGroundStock) {
            folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
            Vec3 oldAt=h.absoluteVec(new Vec3(10.5,1,11.75));
            // Ordinary pre-existing stock, with natural merge/pickup physics.
            h.getLevel().addFreshEntity(new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),oldAt.x,oldAt.y,oldAt.z,new ItemStack(Items.RAW_IRON,3)));
        }
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),repairArguments?"wftArgOre":"OreCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 mine=h.absoluteVec(new Vec3(10.5,1,9.5));
        player.teleportTo(h.getLevel(),mine.x,mine.y,mine.z,0,0);
        boolean[] ordered={false},reloaded={false},finished={false},observedSnapshot={false},oldGroundVerified={false},teachSent={false};
        int generation=ReloadCoordinator.generation();
        long started=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"metals",metal)+WayfolkTests.chestRegistration(h,"tools",tools));
            if(repairArguments) {
                int accepted=player.server.getCommands().performPrefixedCommand(player.server.createCommandSourceStack(),
                    "wayfolk owner "+name+" "+player.getGameProfile().getName());
                h.assertTrue(accepted==1,"fixture owner assignment was not accepted");
            } else {
                player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                    " [Isolated mining rehearsal] Remember that this is our mine entrance.");
                teachSent[0]=true;
            }
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"mining bot died");
            if(repairArguments && !teachSent[0]) {
                if(!"owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(name,player.getUUID().toString()))) return;
                player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                    " [Isolated argument-recovery rehearsal] Remember that this is our mine entrance.");
                teachSent[0]=true;return;
            }
            if(!ordered[0]) {
                String access=WayfolkTests.lua(name,"memory.get('rehearsal_teach_access') or 'pending'");
                if(!observedSnapshot[0] && access.equals("error: no snapshot yet")) return;
                observedSnapshot[0]=true;
                if(!access.equals("pending") && !access.equals("remember")) h.fail("explicit memory command routed without save access: "+access);
                String known=WayfolkTests.lua(name,"local p=recallLocation('mine entrance','"+player.getUUID()+"',true);return p and math.abs(p.x-"+mine.x+")<0.2 and math.abs(p.z-"+mine.z+")<0.2 or false");
                if(known.equals("true")) {
                    h.assertTrue("true".equals(WayfolkTests.lua(name,"#(memory.get('requests') or {})==0")),"remembering started physical work");
                    ordered[0]=true;
                    Vec3 near=h.absoluteVec(new Vec3(3.5,1,3.5)); player.teleportTo(h.getLevel(),near.x,near.y,near.z,0,0);
                    player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                        " [Isolated mining rehearsal] Please mine four raw iron at the mine entrance and put what you collect in shared storage.");
                }
                return;
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(state.equals("blocked")) h.fail("normal mining blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(oldGroundStock && !oldGroundVerified[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].active~=nil or false"))) {
                h.assertTrue("2".equals(WayfolkTests.lua(name,"memory.get('requests')[1].active.baseline.raw_iron")),"plain ground case was picked up before the mining receipt; coverage invalid");
                int oldCount=h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,
                    new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(9,0,10)),h.absolutePos(new BlockPos(12,3,14))))
                    .stream().filter(e->e.getItem().is(Items.RAW_IRON)).mapToInt(e->e.getItem().getCount()).sum();
                h.assertTrue(oldCount==3,"three ordinary pre-existing ground ore were not still physically present");
                oldGroundVerified[0]=true;
            }
            if(!reloaded[0] && WayfolkTests.count(name,Items.RAW_IRON)>(oldGroundStock?4:2) && !h.getBlockState(new BlockPos(12,1,8)).is(Blocks.IRON_ORE)) {reloaded[0]=true;ReloadCoordinator.request("lua");}
            if(!state.equals("done")) return;
            if(repairArguments) {
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local key=memory.get('rehearsal_empty_argument_key');local r=memory.get('requests')[1];return key~=nil and memory.get('rehearsal_empty_arguments_rejected')==true and memory.get('rehearsal_strict_argument_key')==key and r.source.key==key and r.actor=='"+player.getUUID()+"' and r.recipient=='"+player.getUUID()+"'")),
                    "same owner/private request did not survive empty arguments and strict repair");
                h.assertTrue("owner".equals(dev.monofuel.wayfolk.nim.Wayfolk.authority(name,player.getUUID().toString())),"owner changed during recovery");
            }
            int broken=0;
            for(int z=8;z<=11;z++) if(!h.getBlockState(new BlockPos(12,1,z)).is(Blocks.IRON_ORE)) broken++;
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningRehearsal").info("physical attribution: preexistingCase={}, oldGroundVerified={}, actualOreBroken={}, carriedRaw={}, storedRaw={}, recordedMined={}",
                oldGroundStock,oldGroundVerified[0],broken,WayfolkTests.count(name,Items.RAW_IRON),WayfolkTests.stored(h,metal,Items.RAW_IRON),WayfolkTests.lua(name,"memory.get('requests')[1].minedBlocks"));
            h.assertTrue(broken==4,"four-new-ore request completed after only "+broken+" actual breaks; old plain ground stock was credited as fresh mining");
            if(oldGroundStock) {
                h.assertTrue(oldGroundVerified[0],"pre-break old ground attribution edge was not exercised");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; return r.original.raw_iron==2 and r.preexisting.raw_iron==3 and r.yield.raw_iron==4 and r.stored.raw_iron==4")),"starting/old ground stock was not accounted separately from new mining through reload and delivery");
            }
            h.assertTrue(reloaded[0] && ReloadCoordinator.generation()>generation && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"active mining reload not committed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests');return #r==1 and r[1].kind=='mine_ore' and r[1].count==4 and r[1].stored.raw_iron==4 and r[1].active==nil and memory.get('__transfer')==nil")),"mining quantities/receipt did not complete exactly once");
            h.assertTrue(WayfolkTests.stored(h,metal,Items.RAW_IRON)==4,"four mined raw iron were not actually stored");
            h.assertTrue(WayfolkTests.stored(h,metal,Items.IRON_INGOT)==0,"mining silently smelted the requested ore");
            for(int z=8;z<=11;z++) h.assertBlockNotPresent(Blocks.IRON_ORE,new BlockPos(12,1,z));
            h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(12,1,5)); h.assertBlockPresent(Blocks.WATER,new BlockPos(13,1,5));
            h.assertBlockPresent(Blocks.IRON_ORE,new BlockPos(12,1,14)); h.assertBlockPresent(Blocks.SAND,new BlockPos(12,2,14));
            h.assertTrue(WayfolkTests.count(name,Items.RAW_IRON)==(oldGroundStock?7:2) && folk.getInventory().getItem(1).hasCustomHoverName(),"starting/old ground/personal ore was consumed, deposited or duplicated");
            h.assertTrue(folk.getInventory().getItem(0).is(Items.STONE_PICKAXE) && folk.getInventory().getItem(0).getDamageValue()>0,"correct real pickaxe was not used");
            CompoundTag nbt=new CompoundTag(); folk.saveWithoutId(nbt);
            org.slf4j.LoggerFactory.getLogger("WayfolkMiningRehearsal").info("normal named mining/reload: rawIronStored=4, privateOrePreserved=2, elapsedMs={}, inventory={}",
                (System.nanoTime()-started)/1000000,nbt.getList("Inventory",10));
            finished[0]=true; player.server.getPlayerList().remove(player); WayfolkTests.despawn(h,name); h.succeed();
        });
    }
}
