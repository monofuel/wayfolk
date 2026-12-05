package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.FolkPlayer;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Queries;
import dev.monofuel.wayfolk.Wayfolk;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/**
 * Skill tests: each builds a small scene in an empty arena, spawns a folk,
 * runs a Lua task, and checks the world (not the folk's own report).
 */
@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public class WayfolkTests {
    private static int counter;
    private static final long RUN = System.currentTimeMillis() % 1_000_000;

    static void floor(GameTestHelper h) {
        String prefix = "T" + Long.toString(RUN, 36);
        for (String name : Folks.names().toArray(new String[0])) {
            FolkPlayer folk = Folks.get(name);
            Vec3 relative = h.relativeVec(folk.position());
            if (name.startsWith(prefix) && folk.serverLevel() == h.getLevel()
                    && relative.x >= -2 && relative.x <= 18 && relative.z >= -2 && relative.z <= 18
                    && relative.y >= -4 && relative.y <= 18) {
                Folks.despawn(h.getLevel().getServer(), name);
            }
        }
        h.getLevel().getServer().setDifficulty(net.minecraft.world.Difficulty.PEACEFUL, true);
        var bounds = new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,-4,0)), h.absolutePos(new BlockPos(16,16,16)));
        for (var drop : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class, bounds)) drop.discard();
        for (int x = 0; x < 16; x++) {
            for (int z = 0; z < 16; z++) {
                h.setBlock(x, 0, z, Blocks.STONE);
                for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
            }
        }
        for(int x=-1;x<=16;x++) for(int z=-1;z<=16;z++) {
            h.setBlock(x,9,z,Blocks.BEDROCK);
            if(x==-1 || x==16 || z==-1 || z==16) for(int y=0;y<=8;y++) h.setBlock(x,y,z,Blocks.BEDROCK);
        }
    }

    /** A policy that runs `body` once as a task and records the result in `done`. */
    private static String taskPolicy(String body) {
        return "local started = false\n"
            + "function update()\n"
            + "  if not started then\n"
            + "    started = true\n"
            + "    task('test', function()\n" + body + "\n    end)\n"
            + "  end\n"
            + "  tasks.step()\n"
            + "end\n"
            + "function on_task_done(name, ok) done = ok end\n";
    }

    private static String jobPolicy(String kind, String body) {
        return "jobs.register('" + kind + "', function(payload, progress)\n" + body + "\nend)\n"
            + "function update() if not memory.get('done') and not memory.get('failure') and not tasks.current() then jobs.start('" + kind + "') end tasks.step() end\n"
            + "function on_task_done(name, ok) memory.set('done', ok) end\n";
    }

    static boolean reloaded(GameTestHelper h, FolkPlayer folk, int before) {
        var status = dev.monofuel.wayfolk.ReloadCoordinator.status();
        String phase = status.get("phase").getAsString();
        if (phase.equals("rejected") || phase.equals("rolled_back")) h.fail("reload: " + status.get("reason").getAsString());
        if (dev.monofuel.wayfolk.ReloadCoordinator.detached()) h.assertTrue(folk.inputsNeutral(), "paused bot kept movement inputs");
        return phase.equals("committed") && dev.monofuel.wayfolk.ReloadCoordinator.generation() > before;
    }

    static String normalPolicy(String preferred) {
        try {
            return java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua"))
                +"\nchooseHomesteadChore=function(options) return options['"+preferred+"'] and '"+preferred+"' or next(options) end\n";
        } catch(java.io.IOException e) { throw new IllegalStateException(e); }
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="requested_connected_storage")
    public static void requestedStorageUsesSpeakerSiteAndFinishesItsRoad(GameTestHelper h) {
        requestedConstruction(h,"storage");
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="requested_connected_house")
    public static void requestedHouseUsesSpeakerSiteAndFinishesItsRoad(GameTestHelper h) {
        requestedConstruction(h,"house");
    }

    @GameTest(template="empty16",timeoutTicks=9000,batch="requested_connected_farm")
    public static void requestedFarmUsesSpeakerSiteAndFinishesItsRoad(GameTestHelper h) {
        requestedConstruction(h,"farm");
    }

    private static void requestedConstruction(GameTestHelper h,String kind) {
        requestedConstruction(h,kind,false);
    }

    static void requestedConstruction(GameTestHelper h,String kind,boolean productionModel) {
        requestedConstruction(h,kind,productionModel,null);
    }

    static void requestedConstruction(GameTestHelper h,String kind,boolean productionModel,String material) {
        floor(h);
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) h.setBlock(x,0,z,kind.equals("house")?Blocks.STONE:Blocks.GRASS_BLOCK);
        // Cover the actual road-survey margin too, so this rehearsal exercises
        // slab steps rather than legitimately choosing an outside dirt path.
        if(kind.equals("house")) for(int x=-3;x<=20;x++) for(int z=-3;z<=17;z++) h.setBlock(x,0,z,Blocks.STONE);
        if(kind.equals("house")) for(int x=8;x<16;x++) for(int z=8;z<16;z++) h.setBlock(x,1,z,Blocks.STONE);
        if(kind.equals("storage")) {
            for(int z=3;z<=8;z++) for(int x=8;x<=9;x++) h.setBlock(x,0,z,Blocks.OAK_SLAB);
            for(int x=9;x<=11;x++) for(int z=7;z<=8;z++) h.setBlock(x,0,z,Blocks.OAK_SLAB);
        }
        var forced=new java.util.HashSet<net.minecraft.world.level.ChunkPos>();
        boolean remoteWood=productionModel && kind.equals("house");
        if(remoteWood) for(int x=16;x<=44;x++) for(int z=0;z<16;z++) {
            var chunk=new net.minecraft.world.level.ChunkPos(h.absolutePos(new BlockPos(x,0,z)));
            if(forced.add(chunk)) h.getLevel().setChunkForced(chunk.x,chunk.z,true);
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        if(remoteWood) {
            // Clearing a chest from a previous isolated run drops its contents.
            // Remove that old loot before seeding this fixture's exact supplies.
            var corridor=new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(16,-4,0)),h.absolutePos(new BlockPos(45,17,16)));
            for(var drop:h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,corridor)) drop.discard();
            h.assertTrue(h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,corridor).isEmpty(),"old corridor loot remains before fixture supplies");
        }
        BlockPos wood=new BlockPos(remoteWood?40:7,1,2),stone=new BlockPos(7,1,4),food=new BlockPos(7,1,6),tools=new BlockPos(7,1,8),metals=new BlockPos(7,1,10);
        for(BlockPos p:new BlockPos[]{wood,stone,food,tools,metals}) h.setBlock(p,Blocks.CHEST);
        if(remoteWood) h.setBlock(8,1,4,Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(net.minecraft.world.level.block.WallSignBlock.FACING,net.minecraft.core.Direction.EAST));
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_LOG,64));
        ((Container)h.getBlockEntity(wood)).setItem(1,new ItemStack(Items.OAK_PLANKS,64));
        ((Container)h.getBlockEntity(wood)).setItem(2,new ItemStack(Items.OAK_DOOR,3));
        ((Container)h.getBlockEntity(stone)).setItem(0,new ItemStack(Items.COBBLESTONE,32));
        if(material!=null) for(int slot=3;slot<6;slot++) ((Container)h.getBlockEntity(stone)).setItem(slot,new ItemStack(Items.COBBLESTONE,64));
        ((Container)h.getBlockEntity(stone)).setItem(1,new ItemStack(Items.TORCH,32));
        ((Container)h.getBlockEntity(stone)).setItem(2,new ItemStack(Items.DIRT,32));
        ((Container)h.getBlockEntity(food)).setItem(0,new ItemStack(Items.WHEAT_SEEDS,32));
        ((Container)h.getBlockEntity(metals)).setItem(0,new ItemStack(Items.COAL,16));
        h.setBlock(6,1,2,Blocks.CRAFTING_TABLE);
        var server=h.getLevel().getServer();
        var visitor=new net.minecraft.server.level.ServerPlayer(server,h.getLevel(),new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(),"Build"+kind));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(),visitor);
        int targetY=kind.equals("house")?2:1;
        Vec3 target=h.absoluteVec(new Vec3(11.5,targetY,11.5));
        visitor.teleportTo(h.getLevel(),target.x,target.y,target.z,0,0);
        String action=kind.equals("storage")?"build_storage":"build_"+kind;
        String policy=productionModel ? normalProductionPolicy() : normalPolicy("wait")+"\ndecide=function(key,instructions,options) "
            +"if key:match('^chat_route:') then on_decision(key,'task') "
            +"elseif key:match('^intent:') then on_decision(key,'"+action+"',{name='',items={}}) "
            +"elseif key:match('^road_surface:') then on_decision(key,'boardwalk') "
            +"elseif key:match('^homestead_plan:') then on_decision(key,options.wait and 'wait' or next(options)) end; return true end\n";
        String name=spawn(h,new BlockPos(8,1,4),policy);
        var bot=Folks.get(name);
        if(remoteWood) {
            h.assertTrue(bot.getInventory().isEmpty(),"isolated player loaded old supplies before fixture setup");
            h.assertTrue(stored(h,wood,Items.OAK_LOG)==64 && stored(h,wood,Items.OAK_PLANKS)==64,"initial wood ledger differs from 320 plank equivalents");
            org.slf4j.LoggerFactory.getLogger("WayfolkRehearsal").info("house starting ledger: logs64 planks64 =320; old corridor drops0; carried inventory empty");
        }
        bot.getInventory().add(new ItemStack(Items.STONE_AXE));
        bot.getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        bot.getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        bot.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        bot.getInventory().add(new ItemStack(Items.DIRT,8));
        bot.getInventory().add(new ItemStack(Items.TORCH,4));
        BlockPos origin=h.absolutePos(BlockPos.ZERO);
        String id="requested_"+(kind.equals("storage")?"store":kind)+"_1";
        String message="Please build a "+(kind.equals("storage")?"storage building":kind)+(material==null?"":" out of "+material)+" here";
        h.startSequence().thenExecuteAfter(3,()->{
            lua(name,"memory.set('house',{x0="+origin.getX()+",x1="+(origin.getX()+6)+",z0="+origin.getZ()+",z1="+(origin.getZ()+6)+",floorY="+origin.getY()+",wood='oak',door='east'}); "
                +chestRegistration(h,"wood",wood)+chestRegistration(h,"stone",stone)+chestRegistration(h,"food",food)+chestRegistration(h,"tools",tools)+chestRegistration(h,"metals",metals)
                +"memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); "+(productionModel ? "" : "memory.set('job','homestead'); jobs.start('homestead')"));
        }).thenExecuteAfter(3,()->server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" "+(productionModel?"[Isolated rehearsal] ":"")+message))
          .thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"local r=memory.get('requests'); if r and r[1] and r[1].target then return true end; for _,c in ipairs(memory.get('pending_chats') or {}) do if c.observed then return true end end; return false")),"speaker position not captured"))
          .thenExecute(()->{ Vec3 away=h.absoluteVec(new Vec3(3.5,1,13.5)); visitor.teleportTo(h.getLevel(),away.x,away.y,away.z,0,0); })
          .thenWaitUntil(()->{
            String state=lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status");
            if(state.equals("blocked")) h.fail(lua(name,"memory.get('requests')[1].error"));
            h.assertTrue(state.equals("done"),"requested "+kind+" and its road unfinished");
          }).thenExecute(()->{
            h.assertTrue("true".equals(lua(name,"local r=memory.get('requests')[1]; return r.actor=='"+visitor.getUUID()+"' and r.recipient=='"+visitor.getUUID()+"' and math.abs(r.target.x-"+target.x+")<0.01 and math.abs(r.target.z-"+target.z+")<0.01 and r.error==nil and r.notice==nil")),"lost speaker site, private identity or clean terminal state");
            h.assertTrue("true".equals(lua(name,"for _,r in pairs(settlement.get().roads) do if r.destination=='"+id+"' then return r.state=='complete' and r.width==2 end end; return false")),"construction completed without a usable connected road");
            if(kind.equals("house")) {
                String steps=lua(name,"local out={}; for _,r in pairs(settlement.get().roads) do if r.destination=='"+id+"' then for key in pairs(r.steps or {}) do out[#out+1]=key end end end; return table.concat(out,';')");
                h.assertTrue(!steps.isEmpty(),"raised road did not build half-height transitions");
                for(String key:steps.split(";")) {
                    String[] xyz=key.split(",");
                    var state=h.getLevel().getBlockState(new BlockPos(Integer.parseInt(xyz[0]),Integer.parseInt(xyz[1]),Integer.parseInt(xyz[2])));
                    h.assertTrue(state.is(Blocks.OAK_SLAB) && state.getValue(net.minecraft.world.level.block.SlabBlock.TYPE)==net.minecraft.world.level.block.state.properties.SlabType.DOUBLE,"road transition lacks its actual full slab between lower and upper half slabs");
                }
                if(productionModel) {
                    h.assertBlockPresent(Blocks.OAK_WALL_SIGN,new BlockPos(8,1,4));
                    int slabUnits=0;
                    for(int x=0;x<16;x++) for(int z=0;z<16;z++) for(int y=0;y<=2;y++) {
                        var state=h.getBlockState(new BlockPos(x,y,z));
                        if(state.is(Blocks.OAK_SLAB)) slabUnits+=state.getValue(net.minecraft.world.level.block.SlabBlock.TYPE)==net.minecraft.world.level.block.state.properties.SlabType.DOUBLE?2:1;
                    }
                    int madeSlabs=slabUnits+count(name,Items.OAK_SLAB)+stored(h,wood,Items.OAK_SLAB);
                    int shell=Integer.parseInt(lua(name,"local n=0; for _,cell in ipairs(houseCells(settlement.get().buildings['"+id+"'].plan)) do if not cell.floor then n=n+1 end end; return n"));
                    int woodLeft=4*(stored(h,wood,Items.OAK_LOG)+count(name,Items.OAK_LOG))+stored(h,wood,Items.OAK_PLANKS)+count(name,Items.OAK_PLANKS);
                    String ledger="expected320 observed"+(woodLeft+shell+20+3*(madeSlabs/6))+"; rawLeft="+woodLeft+" (storedLogs="+stored(h,wood,Items.OAK_LOG)+", carriedLogs="+count(name,Items.OAK_LOG)+", storedPlanks="+stored(h,wood,Items.OAK_PLANKS)+", carriedPlanks="+count(name,Items.OAK_PLANKS)+"); shell="+shell+"; furniture/sign/stick=20; slabUnits="+slabUnits+"; madeSlabs="+madeSlabs;
                    org.slf4j.LoggerFactory.getLogger("WayfolkRehearsal").info("house final ledger: {}",ledger);
                    h.assertTrue(madeSlabs%6==0 && woodLeft+shell+20+3*(madeSlabs/6)==320,"house/furniture/sign/stick/half-step recipe materials were lost or duplicated: "+ledger);
                }
            }
            if(kind.equals("farm")) {
                for(int x=10;x<=12;x++) for(int z=10;z<=12;z++) h.assertBlockPresent(x==11&&z==11?Blocks.TORCH:Blocks.WHEAT,new BlockPos(x,1,z));
            } else {
                for(int x:new int[]{9,13}) for(int z:new int[]{9,13}) for(int y=targetY;y<targetY+3;y++) h.assertBlockPresent(material==null?Blocks.OAK_PLANKS:Blocks.COBBLESTONE,new BlockPos(x,y,z));
                if(material!=null) h.assertTrue("true".equals(lua(name,"local r=memory.get('requests')[1];local b=settlement.get().buildings[r.buildingId]; return r.material=='cobblestone' and r.siteStrict and b.plan.material=='cobblestone' and b.state=='complete'")),"material was lost from request or actual furnished plan");
                if(kind.equals("storage")) {
                    for(int z=3;z<=8;z++) for(int x=8;x<=9;x++) h.assertBlockPresent(Blocks.OAK_SLAB,new BlockPos(x,0,z));
                    h.assertTrue("true".equals(lua(name,"local n=0; for _,r in pairs(settlement.get().roads) do if r.destination=='"+id+"' then for row in r.route:gmatch('[^;]+') do local x,y,z=row:match('(-?%d+),(-?%d+),(-?%d+)'); x,z=tonumber(x),tonumber(z); if x>= " +(origin.getX()+8)+" and x<= "+(origin.getX()+9)+" and z>= "+(origin.getZ()+3)+" and z<= "+(origin.getZ()+8)+" then n=n+1 end end end end; return n>=4")),"cut a parallel road instead of reusing the human road");
                }
                h.assertTrue(stored(h,wood,Items.OAK_DOOR)+count(name,Items.OAK_DOOR)==2,"ignored existing door recipe leftovers");
                h.assertTrue("true".equals(lua(name,"return (memory.get('crafting_metrics') or {}).workstationVisits==nil or memory.get('crafting_metrics').workstationVisits<=1")),"furnishing repeatedly visited the workstation");
            }
            server.getPlayerList().remove(visitor); despawn(h,name);
            for(var chunk:forced) h.getLevel().setChunkForced(chunk.x,chunk.z,false);
          }).thenSucceed();
    }

    private static String normalProductionPolicy() {
        try { return java.nio.file.Files.readString(java.nio.file.Path.of(Wayfolk.luaDir()).resolve("policy.lua")); }
        catch(java.io.IOException e) { throw new IllegalStateException(e); }
    }

    @GameTest(template="empty16",timeoutTicks=1600,batch="normal_player_approach")
    public static void ordinaryComeRequestUsesMinecraftPathAroundWallThroughDoor(GameTestHelper h) {
        floor(h);
        for(int z=0;z<16;z++) for(int y=1;y<=3;y++) h.setBlock(8,y,z,Blocks.STONE);
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.EAST);
        h.setBlock(8,1,10,door);
        h.setBlock(8,2,10,door.setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        for(int x=10;x<16;x++) for(int z=0;z<16;z++) h.setBlock(x,1,z,Blocks.STONE);
        BlockPos target=h.absolutePos(new BlockPos(13,2,4));
        String player="players={{id=42,name='Visitor',x="+(target.getX()+0.5)+",y="+target.getY()+",z="+(target.getZ()+0.5)+"}}; ";
        String policy=normalPolicy("wait")+"\nlocal normalUpdate=update; function update() "+player+" normalUpdate() end\n";
        String name=spawn(h,new BlockPos(4,1,4),policy);
        int[] generation={0};
        h.startSequence().thenExecuteAfter(2,()->lua(name,player
            +"decide=function(key) captured=key; return true end; on_chat(42,'Visitor','can you come here please?'); on_decision(captured,'task'); on_decision(captured,'come')"))
            .thenWaitUntil(()->h.assertTrue("approach_player".equals(lua(name,"tasks.current()")),"normal come did not start navigation"))
            .thenExecute(()->{ generation[0]=dev.monofuel.wayfolk.ReloadCoordinator.generation(); dev.monofuel.wayfolk.ReloadCoordinator.request("lua"); })
            .thenWaitUntil(()->h.assertTrue(reloaded(h,Folks.get(name),generation[0]),"come reload pending"))
            .thenWaitUntil(()->{
                var folk=Folks.get(name);
                h.assertTrue("stay".equals(lua(name,"memory.get('mode')")),"come did not reach the player");
                h.assertTrue(Math.hypot(folk.getX()-target.getX()-0.5,folk.getZ()-target.getZ()-0.5)<=3,"reported arrival without reaching player");
                h.assertTrue(folk.getY()>=target.getY()-0.2,"did not traverse elevation");
            }).thenExecute(()->{
                for(int z=0;z<16;z++) if(z!=10) for(int y=1;y<=3;y++) h.assertBlockPresent(Blocks.STONE,new BlockPos(8,y,z));
                h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(8,1,10));
                h.assertTrue(h.getBlockState(new BlockPos(8,1,10)).getValue(net.minecraft.world.level.block.DoorBlock.OPEN),"closed door not opened along route");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=3000,batch="normal_player_approach_legs")
    public static void ordinaryComeUsesMultipleBoundedMinecraftPaths(GameTestHelper h) {
        floor(h);
        var forced=new java.util.HashSet<net.minecraft.world.level.ChunkPos>();
        for(int x=0;x<=68;x++) for(int z=0;z<16;z++) {
            var chunk=new net.minecraft.world.level.ChunkPos(h.absolutePos(new BlockPos(x,0,z)));
            if(forced.add(chunk)) h.getLevel().setChunkForced(chunk.x,chunk.z,true);
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        // This arena extends beyond empty16. Give its extension the same dry
        // containment as floor(h), rather than exposing it to natural aquifers.
        for(int x=-1;x<=69;x++) for(int z=-1;z<=16;z++) {
            h.setBlock(x,9,z,Blocks.BEDROCK);
            if(x==-1 || x==69 || z==-1 || z==16)
                for(int y=0;y<=8;y++) h.setBlock(x,y,z,Blocks.BEDROCK);
        }
        // The first straight intermediate target is sealed, but the journey has a clear detour.
        for(int x=33;x<=39;x++) for(int z=2;z<=8;z++)
            if(x==33 || x==39 || z==2 || z==8) for(int y=1;y<=5;y++) h.setBlock(x,y,z,Blocks.STONE);
        BlockPos target=h.absolutePos(new BlockPos(64,1,5));
        String player="players={{id=42,name='Visitor',x="+(target.getX()+0.5)+",y="+target.getY()+",z="+(target.getZ()+0.5)+"}}; ";
        String policy=normalPolicy("wait")+"\nlocal normalUpdate=update; function update() "+player+" normalUpdate() end\n";
        String name=spawn(h,new BlockPos(4,1,5),policy);
        int originalEntity=Folks.get(name).getId();
        boolean[] completed={false};
        h.onEachTick(()->{
            if(completed[0]) return;
            var folk=Folks.get(name);
            if(folk==null || !folk.isAlive() || folk.getId()!=originalEntity)
                h.fail("long come died or respawned instead of traversing the dry arena");
            if(folk.isInLava()) h.fail("long come entered lava in the dry arena");
        });
        h.startSequence().thenExecuteAfter(2,()->lua(name,player
            +"decide=function(key) captured=key; return true end; on_chat(42,'Visitor','come here please'); on_decision(captured,'task'); on_decision(captured,'come')"))
          .thenWaitUntil(()->{
            h.assertTrue("stay".equals(lua(name,"memory.get('mode')")),"long come did not finish");
            h.assertTrue(Math.hypot(Folks.get(name).getX()-target.getX()-0.5,Folks.get(name).getZ()-target.getZ()-0.5)<=3,"long come falsely reported arrival");
            h.assertTrue("true".equals(lua(name,"(memory.get('minecraft_navigation_metrics') or {}).paths>=2")),"long travel did not use bounded Minecraft pathfinding legs");
            h.assertTrue("true".equals(lua(name,"(memory.get('minecraft_navigation_metrics') or {}).intermediateRejected>=1")),"sealed intermediate target did not exercise a bounded alternative");
          }).thenExecute(()->{
            completed[0]=true;
            despawn(h,name);
            for(int x=33;x<=39;x++) for(int z=2;z<=8;z++)
                if(x==33 || x==39 || z==2 || z==8) for(int y=1;y<=5;y++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,y,z));
            for(var chunk:forced) h.getLevel().setChunkForced(chunk.x,chunk.z,false);
          }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=100,batch="normal_player_approach")
    public static void minecraftPathReportsSealedDestinationWithoutMovingOrBreaking(GameTestHelper h) {
        floor(h);
        for(int x=9;x<=15;x++) for(int z=9;z<=15;z++)
            if(x==9 || x==15 || z==9 || z==15) for(int y=1;y<=5;y++) h.setBlock(x,y,z,Blocks.STONE);
        String name=spawn(h,new BlockPos(3,1,3),"");
        var folk=Folks.get(name); BlockPos target=h.absolutePos(new BlockPos(12,1,12));
        h.runAfterDelay(2,()->{
            var result=com.google.gson.JsonParser.parseString(Queries.walkingPath(folk,"{\"x\":"+(target.getX()+0.5)+",\"z\":"+(target.getZ()+0.5)+",\"radius\":0.2}")).getAsJsonObject();
            h.assertTrue(result.get("ok").getAsBoolean() && !result.get("reached").getAsBoolean(),"sealed destination was reported reachable");
            h.assertTrue(result.has("error"),"unreachable path did not explain its blocker");
            h.assertBlockPresent(Blocks.STONE,new BlockPos(9,1,12));
            despawn(h,name); h.succeed();
        });
    }

    @GameTest(template="empty16",timeoutTicks=1000,batch="normal_player_approach")
    public static void ordinaryComeStopsRetryingAndReportsUnreachablePlayer(GameTestHelper h) {
        floor(h);
        for(int x=9;x<=15;x++) for(int z=9;z<=15;z++)
            if(x==9 || x==15 || z==9 || z==15) for(int y=1;y<=5;y++) h.setBlock(x,y,z,Blocks.STONE);
        BlockPos target=h.absolutePos(new BlockPos(12,1,12));
        String player="players={{id=42,name='Visitor',x="+(target.getX()+0.5)+",y="+target.getY()+",z="+(target.getZ()+0.5)+"}}; ";
        String policy=normalPolicy("wait")+"\nlocal normalUpdate=update; function update() "+player+" normalUpdate() end\n";
        String name=spawn(h,new BlockPos(3,1,3),policy);
        Vec3 before=Folks.get(name).position();
        h.startSequence().thenExecuteAfter(2,()->lua(name,player
            +"decide=function(key) captured=key; return true end; on_chat(42,'Visitor','come here please'); on_decision(captured,'task'); on_decision(captured,'come')"))
            .thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"return memory.get('mode')=='stay' and memory.get('movement_attempts')==3 and tasks.current()==nil and memory.get('__job')==nil")),"unreachable request did not stop retrying"))
            .thenExecute(()->{
                h.assertTrue(lua(name,"memory.get('movement_blocker')").contains("no supported route"),"unreachable request lost its blocker");
                h.assertTrue(Folks.get(name).position().distanceTo(before)<0.2,"unreachable navigation moved the bot through walls");
                h.assertBlockPresent(Blocks.STONE,new BlockPos(9,1,12));
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=1200,batch="shallow_water_navigation")
    public static void minecraftPathCollectsIrrigationDropAndReturnsToDryGround(GameTestHelper h) {
        floor(h);
        h.setBlock(8,-1,8,Blocks.STONE); h.setBlock(8,0,8,Blocks.WATER);
        h.setBlock(7,0,8,Blocks.SAND); h.setBlock(7,1,8,Blocks.SUGAR_CANE);
        Vec3 dropAt=h.absoluteVec(new Vec3(8.5,0.4,8.5));
        var drop=new net.minecraft.world.entity.item.ItemEntity(h.getLevel(),dropAt.x,dropAt.y,dropAt.z,new ItemStack(Items.SUGAR_CANE));
        drop.setDeltaMovement(Vec3.ZERO); drop.setNoPickUpDelay(); h.getLevel().addFreshEntity(drop);
        BlockPos dry=h.absolutePos(new BlockPos(5,1,8));
        String name=spawn(h,new BlockPos(5,1,8),taskPolicy(
            "assert(collectDrops(6,600,{sugar_cane=true}),'could not collect the irrigation drop'); return goTo("+(dry.getX()+0.5)+","+(dry.getZ()+0.5)+",0.2,400)"));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"shallow-water pickup and dry return unfinished");
            h.assertTrue(count(name,Items.SUGAR_CANE)==1 && !drop.isAlive(),"did not physically pick up the irrigation drop");
            h.assertTrue(Folks.get(name).getY()>=dry.getY()-0.2,"did not leave the water");
            h.assertBlockPresent(Blocks.WATER,new BlockPos(8,0,8)); h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(7,1,8));
            h.assertBlockPresent(Blocks.SAND,new BlockPos(7,0,8));
            despawn(h,name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=2400,batch="real_player_requests")
    public static void vanillaPlayerWhispersDriveComeFollowAndStopThroughNormalSnapshot(GameTestHelper h) {
        floor(h);
        for(int z=0;z<=10;z++) for(int y=1;y<=3;y++) h.setBlock(8,y,z,Blocks.STONE);
        var server=h.getLevel().getServer();
        var visitor=new net.minecraft.server.level.ServerPlayer(server,h.getLevel(),new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(),"NavVisitor"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(),visitor);
        Vec3 target=h.absoluteVec(new Vec3(12.5,1,4.5));
        visitor.teleportTo(h.getLevel(),target.x,target.y,target.z,0,0);
        String policy=normalPolicy("wait")+"\ndecide=function(key,instructions,options) if key:match('^chat_route:') then on_decision(key,'task') "
            +"elseif key:match('^intent:') then if memory.get('test_intent')=='craft_items' then on_decision(key,'craft_items',{items={{item='chest',count=1}}}) "
            +"else on_decision(key,options.move_or_wait and 'move_or_wait' or memory.get('test_intent') or 'come') end "
            +"elseif key:match('^intent_args:') then if memory.get('test_intent')=='craft_items' then on_decision(key,'craft_items',{items={{item='chest',count=1}}}) "
            +"else on_decision(key,memory.get('test_intent') or 'come') end end; return true end\n";
        String name=spawn(h,new BlockPos(4,1,4),policy);
        BlockPos woodAt=new BlockPos(12,1,14),stoneAt=new BlockPos(10,1,14);
        h.setBlock(woodAt,Blocks.CHEST); h.setBlock(stoneAt,Blocks.CHEST); h.setBlock(14,1,14,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(woodAt)).setItem(0,new ItemStack(Items.OAK_PLANKS,8));
        h.startSequence().thenExecuteAfter(3,()->server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" can you come here please?"))
            .thenWaitUntil(()->{
                var bot=Folks.get(name);
                h.assertTrue("stay".equals(lua(name,"memory.get('mode')")) && bot.position().distanceTo(visitor.position())<=3.2,"normal whisper come did not reach the actual snapshotted player");
            }).thenExecute(()->{
                Vec3 at=h.absoluteVec(new Vec3(12.5,1,12.5)); visitor.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
                lua(name,"memory.set('test_intent','follow')");
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" please follow me");
            }).thenWaitUntil(()->h.assertTrue("follow".equals(lua(name,"memory.get('mode')")) && Folks.get(name).position().distanceTo(visitor.position())<=3.2,"normal follow did not track the actual player"))
            .thenExecute(()->{
                lua(name,"memory.set('test_intent','stay')");
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" stop please");
            }).thenWaitUntil(()->h.assertTrue("stay".equals(lua(name,"memory.get('mode')")) && "nil".equals(lua(name,"tasks.current()")),"normal stop did not cancel movement"))
            .thenExecute(()->{
                lua(name,chestRegistration(h,"wood",woodAt)+chestRegistration(h,"stone",stoneAt)+"memory.set('test_intent','craft_items')");
                server.getCommands().performPrefixedCommand(visitor.createCommandSourceStack(),"tell "+name+" please craft one chest");
            }).thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status")),"a newly accepted request stayed frozen behind the waiting mode"))
            .thenExecute(()->{
                h.assertTrue(visitor.getUUID().toString().equals(lua(name,"memory.get('movement_request').recipient")),"private request context lost its player UUID");
                h.assertTrue(stored(h,stoneAt,Items.CHEST)==1 && total(h,name,Items.OAK_PLANKS,woodAt)==0,"craft after stop did not consume and deliver real supplies once");
                for(int z=0;z<=10;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(8,1,z));
                server.getPlayerList().remove(visitor); despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 7000, batch = "normal_storage_capacity")
    public static void normalUpkeepExpandsFullWorksiteDespiteFreeRemoteChest(GameTestHelper h) {
        floor(h);
        for(int x=1;x<=12;x++) for(int z=1;z<=12;z++) if(x==1 || x==12 || z==1 || z==12)
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        h.setBlock(1,1,6,Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.WEST));
        h.setBlock(1,2,6,Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.WEST)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        BlockPos fullAt=new BlockPos(5,1,3),woodAt=new BlockPos(9,1,9),remoteAt=new BlockPos(14,1,14);
        for(BlockPos at:new BlockPos[]{fullAt,woodAt,remoteAt}) h.setBlock(at,Blocks.CHEST);
        for(BlockPos at:new BlockPos[]{new BlockPos(9,1,3),new BlockPos(9,1,5),new BlockPos(9,1,7)}) h.setBlock(at,Blocks.CHEST);
        h.setBlock(7,1,5,Blocks.CRAFTING_TABLE);
        var full=(net.minecraft.world.level.block.entity.ChestBlockEntity)h.getBlockEntity(fullAt);
        for(int i=0;i<27;i++) full.setItem(i,new ItemStack(Items.RAW_COPPER,64));
        full.getItem(0).setHoverName(net.minecraft.network.chat.Component.literal("Keep this copper"));
        var original=full.saveWithoutMetadata().getList("Items",10).copy();
        Container wood=(Container)h.getBlockEntity(woodAt); wood.setItem(0,new ItemStack(Items.OAK_LOG,4)); wood.setItem(1,new ItemStack(Items.OAK_SIGN,3));
        Container remote=(Container)h.getBlockEntity(remoteAt); remote.setItem(0,new ItemStack(Items.IRON_INGOT,7));
        BlockPos o=h.absolutePos(BlockPos.ZERO);
        String name=spawn(h,new BlockPos(6,1,5),normalPolicy("storage_capacity"));
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            "memory.set('house',{x0="+(o.getX()+1)+",x1="+(o.getX()+12)+",z0="+(o.getZ()+1)+",z1="+(o.getZ()+12)+",floorY="+o.getY()+",wood='oak',door='west'}); "
            +chestRegistration(h,"metals",fullAt)+chestRegistration(h,"metals",remoteAt)
            +chestRegistration(h,"wood",woodAt)+chestRegistration(h,"stone",new BlockPos(9,1,3))+chestRegistration(h,"tools",new BlockPos(9,1,5))+chestRegistration(h,"food",new BlockPos(9,1,7))
            +"memory.set('crafting_table',{x="+(o.getX()+7)+",y="+(o.getY()+1)+",z="+(o.getZ()+5)+"}); "
            +"memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); memory.set('job','homestead'); "
            +"decide=function(key,instructions,options) if key:match('^homestead_plan:') then local choice=options.storage_capacity and 'storage_capacity' or next(options); "
            +"if choice=='storage_capacity' then memory.set('normal_capacity_selected',true) end; on_decision(key,choice); return true end return false end"))
            .thenWaitUntil(()->{
                h.assertTrue("3".equals(lua(name,"#memory.get('storage').metals")),"normal loop did not add local capacity");
                h.assertTrue("true".equals(lua(name,"memory.get('storage_expansion')==nil")),"normal capacity still pending");
            }).thenExecute(()->{
                h.assertTrue(original.equals(full.saveWithoutMetadata().getList("Items",10)),"normal expansion changed original contents/NBT");
                h.assertTrue(stored(h,remoteAt,Items.IRON_INGOT)==7,"normal expansion altered remote storage");
                h.assertTrue("true".equals(lua(name,"local found; for _,c in ipairs(memory.get('storage').metals) do if not (c.x=="+(o.getX()+5)+" and c.z=="+(o.getZ()+3)+") and not (c.x=="+(o.getX()+14)+" and c.z=="+(o.getZ()+14)+") then found=c end end; return found and storage.capacityGroup(found)=='home'")),"capacity was not added at the full worksite");
                boolean label=false;
                for(int x=2;x<12;x++) for(int z=2;z<12;z++) if(h.getBlockEntity(new BlockPos(x,1,z)) instanceof net.minecraft.world.level.block.entity.SignBlockEntity sign)
                    if(sign.getFrontText().getMessage(0,false).getString().equals("Ores &") && sign.getFrontText().getMessage(1,false).getString().equals("Metals")) label=true;
                h.assertTrue(label,"normal expansion lacks its physical category label");
                h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(1,1,6));
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "storage_expansion")
    public static void fullManagedStorageAddsLabeledCapacityAcrossReload(GameTestHelper h) {
        floor(h);
        for(int x=1;x<=12;x++) for(int z=1;z<=12;z++) if(x==1 || x==12 || z==1 || z==12)
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        h.setBlock(1,1,6,Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.WEST)); h.setBlock(1,2,6,Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.WEST)
            .setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(9,1,9,Blocks.CHEST);
        h.setBlock(5,1,2,Blocks.OAK_WALL_SIGN);
        var humanLabel=(net.minecraft.world.level.block.entity.SignBlockEntity)h.getBlockEntity(new BlockPos(5,1,2));
        humanLabel.setText(humanLabel.getFrontText().setMessage(0,net.minecraft.network.chat.Component.literal("Monofuel label")),true);
        var original=(net.minecraft.world.level.block.entity.ChestBlockEntity)h.getBlockEntity(new BlockPos(5,1,3));
        for(int slot=0;slot<27;slot++) original.setItem(slot,new ItemStack(Items.RAW_COPPER,64));
        original.getItem(0).setHoverName(net.minecraft.network.chat.Component.literal("Keep this copper"));
        var originalItems=original.saveWithoutMetadata().getList("Items",10).copy();
        var wood=(Container)h.getBlockEntity(new BlockPos(9,1,9));
        wood.setItem(0,new ItemStack(Items.OAK_LOG,2)); wood.setItem(1,new ItemStack(Items.OAK_SIGN,3));
        h.setBlock(7,1,5,Blocks.CRAFTING_TABLE);
        BlockPos o=h.absolutePos(BlockPos.ZERO);
        String setup="if not memory.get('capacity_fixture_ready') then memory.set('house',{x0="+(o.getX()+1)+",x1="+(o.getX()+12)+",z0="+(o.getZ()+1)+",z1="+(o.getZ()+12)+",floorY="+o.getY()+",wood='oak',door='west'}); "
            +chestRegistration(h,"metals",new BlockPos(5,1,3))+chestRegistration(h,"wood",new BlockPos(9,1,9))
            +"memory.set('crafting_table',{x="+(o.getX()+7)+",y="+(o.getY()+1)+",z="+(o.getZ()+5)+"}); memory.set('capacity_fixture_ready',true); end; "
            +"local ok,reason=storage.put('metals','^iron_ingot$',8); if not ok then memory.set('failure',reason or 'capacity expansion failed'); return false end; assert(storage.expand('metals')); assert(assert(storage.loadedIngredients()).iron_ingot.count==8); assert(storage.pendingCategory()==nil); return true";
        String name=spawn(h,new BlockPos(6,1,5),jobPolicy("expand_storage",setup));
        Folks.get(name).getInventory().add(new ItemStack(Items.IRON_INGOT,8));
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && "true".equals(lua(name,"local p=memory.get('storage_expansion'); return p and p.phase=='placed'"))) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"capacity reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"capacity expansion unfinished");
            h.assertTrue(originalItems.equals(original.saveWithoutMetadata().getList("Items",10)),"full chest contents or item NBT changed");
            h.assertTrue(humanLabel.getFrontText().getMessage(0,false).getString().equals("Monofuel label"),"expansion rewrote a player label");
            h.assertTrue("2".equals(lua(name,"#memory.get('storage').metals")),"capacity duplicated or not registered");
            String[] c=lua(name,"local c=memory.get('storage').metals[2]; return c.x..','..c.y..','..c.z").split(",");
            BlockPos added=new BlockPos(Integer.parseInt(c[0]),Integer.parseInt(c[1]),Integer.parseInt(c[2]));
            var container=(Container)h.getLevel().getBlockEntity(added);
            int ingots=0; for(int slot=0;slot<container.getContainerSize();slot++) if(container.getItem(slot).is(Items.IRON_INGOT)) ingots+=container.getItem(slot).getCount();
            h.assertTrue(ingots==8 && count(name,Items.IRON_INGOT)==0,"overflow delivery lost or duplicated ingots");
            boolean labeled=false;
            for(var direction:net.minecraft.core.Direction.Plane.HORIZONTAL) if(h.getLevel().getBlockEntity(added.relative(direction)) instanceof net.minecraft.world.level.block.entity.SignBlockEntity sign) {
                for(boolean front:new boolean[]{true,false}) if(sign.getText(front).getMessage(0,false).getString().equals("Ores &")
                    && sign.getText(front).getMessage(1,false).getString().equals("Metals")) labeled=true;
            }
            h.assertTrue(labeled,"additional chest has no actual category label");
            h.assertTrue("true".equals(lua(name,"memory.get('storage_expansion')==nil")),"capacity transaction left pending");
            h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(1,1,6));
            h.assertTrue(added.getZ()!=o.getZ()+6,"capacity blocked the entrance corridor");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1800, batch = "storage_expansion_blocked")
    public static void fullStorageWithoutSafeSpacePreservesContentsAndMaterials(GameTestHelper h) {
        floor(h);
        for(int x=2;x<=11;x++) for(int z=2;z<=11;z++) if((x==2 || x==11 || z==2 || z==11) && z!=6)
            h.setBlock(x,1,z,Blocks.STONE_BRICKS);
        h.setBlock(5,1,6,Blocks.CHEST); h.setBlock(9,1,9,Blocks.CHEST);
        var metals=(Container)h.getBlockEntity(new BlockPos(5,1,6));
        for(int slot=0;slot<27;slot++) metals.setItem(slot,new ItemStack(Items.RAW_COPPER,64));
        ((Container)h.getBlockEntity(new BlockPos(9,1,9))).setItem(0,new ItemStack(Items.OAK_LOG,2));
        BlockPos o=h.absolutePos(BlockPos.ZERO);
        String body="memory.set('house',{x0="+(o.getX()+1)+",x1="+(o.getX()+12)+",z0="+(o.getZ()+1)+",z1="+(o.getZ()+12)+",floorY="+o.getY()+",wood='oak',door='west'}); "
            +chestRegistration(h,"metals",new BlockPos(5,1,6))+chestRegistration(h,"wood",new BlockPos(9,1,9))
            +"local ok,reason=storage.put('metals','^iron_ingot$',1); assert(not ok and reason:find('no safe storage space',1,true),tostring(reason)); return true";
        String name=spawn(h,new BlockPos(6,1,6),jobPolicy("blocked_capacity",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.IRON_INGOT));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"blocked-capacity check unfinished");
            h.assertTrue(stored(h,new BlockPos(5,1,6),Items.RAW_COPPER)==27*64,"blocked expansion disturbed original contents");
            h.assertTrue(stored(h,new BlockPos(9,1,9),Items.OAK_LOG)==2 && count(name,Items.IRON_INGOT)==1,"blocked expansion spent or lost materials");
            h.assertTrue("1".equals(lua(name,"#memory.get('storage').metals")),"blocked expansion registered fake capacity");
            h.assertBlockPresent(Blocks.STONE_BRICKS,new BlockPos(2,1,2));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 4500, batch = "inbox_capacity")
    public static void fullUnknownDropOffGetsAdditionalLabeledCapacity(GameTestHelper h) {
        floor(h);
        h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(9,1,9,Blocks.CHEST); h.setBlock(7,1,5,Blocks.CRAFTING_TABLE);
        NewOwnerWoodTests.label(h,new BlockPos(5,1,3),"Drop Off");
        var original=(net.minecraft.world.level.block.entity.ChestBlockEntity)h.getBlockEntity(new BlockPos(5,1,3));
        for(int slot=0;slot<27;slot++) original.setItem(slot,new ItemStack(Items.BONE,64));
        original.getItem(0).setHoverName(net.minecraft.network.chat.Component.literal("Keep this loot"));
        var before=original.saveWithoutMetadata().getList("Items",10).copy();
        var wood=(Container)h.getBlockEntity(new BlockPos(9,1,9));
        wood.setItem(0,new ItemStack(Items.OAK_LOG,2)); wood.setItem(1,new ItemStack(Items.OAK_SIGN));
        BlockPos o=h.absolutePos(BlockPos.ZERO);
        String body="if not memory.get('inbox_fixture') then memory.set('house',{x0="+(o.getX()+1)+",x1="+(o.getX()+12)+",z0="+(o.getZ()+1)+",z1="+(o.getZ()+12)+",floorY="+o.getY()+",wood='oak',door='west'}); "
            +chestRegistration(h,"inbox",new BlockPos(5,1,3))+chestRegistration(h,"wood",new BlockPos(9,1,9))
            +"memory.set('inbox_fixture',true); end; local seen=assert(storage.inboxState()); assert(seen.known==0 and seen.unknown==27*64); assert(storage.pendingCategory()=='inbox'); local ok,reason=storage.expand(storage.pendingCategory()); if not ok then memory.set('failure',reason); return false end; assert(storage.inboxState()); assert(storage.pendingCategory()==nil); return true";
        String name=spawn(h,new BlockPos(6,1,5),jobPolicy("inbox_capacity",body));
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"Drop Off capacity work unfinished");
            h.assertTrue(before.equals(original.saveWithoutMetadata().getList("Items",10)),"unknown loot or its NBT changed");
            h.assertTrue("2".equals(lua(name,"#memory.get('storage').inbox")),"Drop Off capacity was not registered exactly once");
            String[] c=lua(name,"local c=memory.get('storage').inbox[2]; return c.x..','..c.y..','..c.z").split(",");
            BlockPos added=new BlockPos(Integer.parseInt(c[0]),Integer.parseInt(c[1]),Integer.parseInt(c[2]));
            var container=(Container)h.getLevel().getBlockEntity(added);
            h.assertTrue(container!=null && container.isEmpty(),"new Drop Off capacity is not empty and usable");
            boolean labeled=false;
            for(var direction:net.minecraft.core.Direction.Plane.HORIZONTAL) if(h.getLevel().getBlockEntity(added.relative(direction)) instanceof net.minecraft.world.level.block.entity.SignBlockEntity sign)
                for(boolean front:new boolean[]{true,false}) if(sign.getText(front).getMessage(0,false).getString().equals("Drop Off")) labeled=true;
            h.assertTrue(labeled,"new Drop Off chest has no actual label");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_rejection")
    public static void luaReloadRejectsEveryBot(GameTestHelper h) {
        floor(h);
        String a = spawn(h, new BlockPos(3,1,3), "counter=0; function update() counter=counter+1 end");
        String b = spawn(h, new BlockPos(5,1,3),
            "if memory.get('reject_reload') then error('fixture rejects bootstrap') end; function update() end");
        int generation = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> {
                lua(a,"sentinel=9217");
                lua(b,"memory.set('reject_reload',true)");
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue("rejected".equals(dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString()),"rejection pending"))
            .thenExecute(() -> {
                h.assertTrue(generation==dev.monofuel.wayfolk.ReloadCoordinator.generation(),"failed bundle changed generation");
                h.assertTrue(Integer.parseInt(lua(a,"counter"))>2,"valid bot was replaced by partial reload");
                h.assertTrue("9217".equals(lua(a,"sentinel")),"failed bundle discarded an active Lua state");
                despawn(h,a); despawn(h,b);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_persistence")
    public static void luaReloadSurvivesPersistenceFailure(GameTestHelper h) {
        floor(h);
        String name = spawn(h,new BlockPos(3,1,3),"counter=0; function update() counter=counter+1 end");
        java.nio.file.Path path=java.nio.file.Path.of(dev.monofuel.wayfolk.Wayfolk.luaDir()).getParent().resolve("reloads/runtime.json");
        java.nio.file.Path backup=path.resolveSibling("test-runtime.json");
        int generation=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence()
            .thenExecuteAfter(2, () -> {
                try {
                    java.nio.file.Files.createDirectories(path.getParent());
                    java.nio.file.Files.deleteIfExists(backup);
                    if(java.nio.file.Files.exists(path)) java.nio.file.Files.move(path,backup);
                    java.nio.file.Files.createDirectory(path);
                } catch(java.io.IOException e) { throw new IllegalStateException(e); }
                dev.monofuel.wayfolk.ReloadCoordinator.request("lua");
            })
            .thenWaitUntil(() -> h.assertTrue("rejected".equals(dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString()),"persistence failure pending"))
            .thenExecute(() -> {
                try {
                    java.nio.file.Files.delete(path);
                    if(java.nio.file.Files.exists(backup)) java.nio.file.Files.move(backup,path);
                } catch(java.io.IOException e) { throw new IllegalStateException(e); }
                h.assertTrue(generation==dev.monofuel.wayfolk.ReloadCoordinator.generation(),"failed save changed generation");
                h.assertTrue(Integer.parseInt(lua(name,"counter"))>2,"failed save replaced running Lua state");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_house")
    public static void nativeReloadDuringHouse(GameTestHelper h) {
        floor(h);
        BlockPos a = h.absolutePos(new BlockPos(5, 0, 5));
        String name = spawn(h, new BlockPos(7, 1, 7), jobPolicy("house",
            "local plan = housePlan(" + a.getX() + "," + a.getZ() + "," + (a.getX()+4) + "," + (a.getZ()+4)
            + "," + a.getY() + ",'oak','west'); jobs.plan(plan); return buildHouse(plan,nil)"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS, 20));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR));
        folk.getInventory().add(new ItemStack(Items.DIRT, 8));
        boolean[] requested = {false};
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            if (!requested[0] && h.getBlockState(new BlockPos(6,1,5)).is(Blocks.OAK_PLANKS)) {
                requested[0] = true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h, folk, before), "native house reload pending");
            h.assertTrue(Folks.get(name) == folk, "reload replaced the player entity");
            for (int x=5; x<=9; x++) for (int z=5; z<=9; z++) {
                h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x,4,z));
                for (int y=1; y<=3; y++) {
                    boolean edge = x==5 || x==9 || z==5 || z==9;
                    if (x==5 && z==7 && y<=2) h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(x,y,z));
                    else if (edge) h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(x,y,z));
                    else h.assertTrue(!h.getBlockState(new BlockPos(x,y,z)).is(Blocks.DIRT), "owned pillar left behind");
                }
            }
            h.assertTrue(count(name,Items.OAK_PLANKS)==13, "reload duplicated or lost house materials");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "house job did not finish");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_tree")
    public static void nativeReloadOnTreePillar(GameTestHelper h) {
        floor(h);
        for (int y=1; y<=7; y++) h.setBlock(8,y,8,Blocks.OAK_LOG);
        BlockPos base = h.absolutePos(new BlockPos(8,1,8));
        String name = spawn(h,new BlockPos(5,1,8),jobPolicy("wood",
            "if not memory.get('climbed') then\n"
            + "  if not pillarStep() then return false end\n"
            + "  memory.set('climbed', true)\n"
            + "  while not reloadRequested do coroutine.yield() end\n"
            + "  jobs.checkpoint({phase='on_pillar'})\n"
            + "end\nchopTree("+xyz(base)+"); return true"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.STONE_AXE));
        folk.getInventory().setItem(20,new ItemStack(Items.DIRT,8));
        boolean[] requested = {false};
        String[] ledger = {""};
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            StringBuilder drops = new StringBuilder();
            for (var item : h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,
                    new net.minecraft.world.phys.AABB(base).inflate(12), net.minecraft.world.entity.Entity::isAlive)) {
                if (item.getItem().is(Items.OAK_LOG)) drops.append(item.getId()).append(':').append(item.getItem().getCount())
                    .append('@').append(item.position()).append(';');
            }
            String state=count(name,Items.OAK_LOG)+"|"+folk.position()+"|"+drops;
            if (!state.equals(ledger[0])) {
                ledger[0]=state;
                org.slf4j.LoggerFactory.getLogger("WayfolkTreeLedger").info("tree reload ledger tick={} inventory={} position={} drops={}",
                    h.getTick(),count(name,Items.OAK_LOG),folk.position(),drops);
            }
            if (!requested[0] && h.getLevel().getBlockState(folk.blockPosition().below()).is(Blocks.DIRT) && folk.onGround()) {
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before), "native tree reload pending");
            for (int y=1; y<=7; y++) h.assertTrue(!h.getBlockState(new BlockPos(8,y,8)).is(Blocks.OAK_LOG),"tree logs remain");
            h.assertTrue(count(name,Items.OAK_LOG)>=7,"tree inventory lost across reload");
            for (int y=1; y<=6; y++) for (int x=5; x<=9; x++) for (int z=6; z<=10; z++)
                h.assertTrue(!h.getBlockState(new BlockPos(x,y,z)).is(Blocks.DIRT), "owned tree pillar remains");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"tree job did not finish");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_farm")
    public static void luaReloadDuringFarm(GameTestHelper h) {
        floor(h);
        for(int x=5;x<=7;x++) for(int z=5;z<=7;z++) h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
        BlockPos base=h.absolutePos(new BlockPos(5,0,5));
        String name=spawn(h,new BlockPos(5,1,6),jobPolicy("farm", "return beginFarm({x0="+base.getX()+",x1="+(base.getX()+2)
            +",z0="+base.getZ()+",z1="+(base.getZ()+2)+",floorY="+base.getY()+"})"));
        FolkPlayer folk=Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS,4));
        folk.getInventory().add(new ItemStack(Items.TORCH));
        boolean[] requested={false};
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(() -> {
            int crops=0;
            for(int x=5;x<=7;x++) for(int z=5;z<=7;z++) if(h.getBlockState(new BlockPos(x,1,z)).is(Blocks.WHEAT)) crops++;
            if(!requested[0] && crops>0) { requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("lua"); }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"Lua farm reload pending");
            h.assertTrue(crops==4 && count(name,Items.WHEAT_SEEDS)==0,"farm progress or seeds lost across reload");
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(6,1,6));
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"farm job did not finish");
            despawn(h,name);
        });
    }

    static String spawn(GameTestHelper h, BlockPos rel, String policy) {
        // Unique per run so saved player data and memory from earlier runs
        // can't leak into a test.
        String name = "T" + Long.toString(RUN, 36) + (++counter);
        if (!Folks.spawn(h.getLevel().getServer(), name)) {
            h.fail("could not spawn " + name);
        }
        Vec3 at = Vec3.atBottomCenterOf(h.absolutePos(rel));
        Folks.get(name).teleportTo(h.getLevel(), at.x, at.y, at.z, 0, 0);
        String err = dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, policy);
        if (!err.isEmpty()) {
            h.fail("policy: " + err);
        }
        return name;
    }

    static int stored(GameTestHelper h, BlockPos pos, Item item) {
        Container chest = (Container) h.getBlockEntity(pos);
        int count = 0;
        for (int i = 0; i < chest.getContainerSize(); i++) {
            ItemStack stack = chest.getItem(i);
            if (stack.is(item)) count += stack.getCount();
        }
        return count;
    }

    static String chestRegistration(GameTestHelper h, String category, BlockPos pos) {
        BlockPos at = h.absolutePos(pos);
        return "storage.register('" + category + "', {x=" + at.getX() + ",y=" + at.getY() + ",z=" + at.getZ() + "})\n";
    }

    private static net.minecraft.world.level.block.entity.SignBlockEntity chestSign(GameTestHelper h, BlockPos chest) {
        for (var direction : net.minecraft.core.Direction.Plane.HORIZONTAL) {
            BlockPos pos=chest.relative(direction);
            var state=h.getBlockState(pos);
            if (state.getBlock() instanceof net.minecraft.world.level.block.WallSignBlock
                    && state.getValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING)==direction) {
                return (net.minecraft.world.level.block.entity.SignBlockEntity) h.getBlockEntity(pos);
            }
        }
        h.fail("sign is not attached to the chest side");
        return null;
    }

    @GameTest(template = "empty16", timeoutTicks = 1600)
    public static void harvestAndReplantFarm(GameTestHelper h) {
        floor(h);
        h.setBlock(5, 0, 5, Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE, 7));
        h.setBlock(6, 0, 5, Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE, 7));
        h.setBlock(7, 0, 5, Blocks.GRASS_BLOCK);
        h.setBlock(5, 0, 6, Blocks.WATER);
        h.setBlock(4, 1, 5, Blocks.TORCH);
        h.setBlock(10, 1, 5, Blocks.CHEST);
        BlockPos at = h.absolutePos(new BlockPos(5,0,5));
        String body = chestRegistration(h, "food", new BlockPos(10,1,5))
            + "local crop=assert(inspectBlock(" + at.getX() + "," + (at.getY()+1) + "," + at.getZ() + ")); assert(crop.age==7,'fixture crop missing or not mature: '..tostring(crop.block)..' age '..tostring(crop.age))\n"
            + "assert(maintainFarm({x0=" + at.getX() + ",x1=" + (at.getX()+2) + ",z0=" + at.getZ()
            + ",z1=" + at.getZ() + ",floorY=" + at.getY() + "}))";
        String[] name = {null};
        h.runAfterDelay(5, () -> {
            h.setBlock(5, 1, 5, Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE, 7));
            h.setBlock(6, 1, 5, Blocks.WHEAT);
            name[0] = spawn(h, new BlockPos(7,1,7), jobPolicy("harvest", body));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 4));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WOODEN_HOE));
        });
        h.succeedWhen(() -> {
            h.assertTrue(name[0] != null && "true".equals(lua(name[0], "memory.get('done')")), "farm maintenance unfinished");
            h.assertBlockPresent(Blocks.WHEAT, new BlockPos(5,1,5));
            h.assertBlockPresent(Blocks.WHEAT, new BlockPos(6,1,5));
            h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(7,0,5));
            h.assertBlockPresent(Blocks.WHEAT, new BlockPos(7,1,5));
            h.assertTrue(h.getBlockState(new BlockPos(5,1,5)).getValue(net.minecraft.world.level.block.CropBlock.AGE) < 7, "mature crop was not replanted");
            h.assertTrue(stored(h, new BlockPos(10,1,5), Items.WHEAT) == 1, "harvest did not reach shared storage");
            h.assertTrue("1".equals(lua(name[0], "memory.get('farm_harvested')")), "immature crop was harvested");
            despawn(h, name[0]);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "irrigated_farm_upkeep")
    public static void harvestIrrigatedFarmFromEnclosedStorageAcrossReload(GameTestHelper h) {
        floor(h);
        for(int x=9;x<=11;x++) for(int z=5;z<=7;z++) {
            if(x==10 && z==6) { h.setBlock(x,0,z,Blocks.GRASS_BLOCK); h.setBlock(x,1,z,Blocks.TORCH); }
            else h.setBlock(x,0,z,Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE,7));
        }
        var slab=Blocks.OAK_SLAB.defaultBlockState().setValue(net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM);
        for(int z=0;z<=12;z++) h.setBlock(8,0,z,slab);
        for(int x=2;x<=7;x++) for(int z=1;z<=11;z++) if(x==2 || x==7 || z==1 || z==11)
            for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.BRICKS);
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.WEST);
        h.setBlock(2,1,6,door); h.setBlock(2,2,6,door.setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        h.setBlock(12,1,4,Blocks.TORCH); h.setBlock(12,1,8,Blocks.TORCH);
        h.setBlock(12,0,6,Blocks.WATER);
        h.setBlock(5,1,2,Blocks.CHEST);
        BlockPos farm=h.absolutePos(new BlockPos(9,0,5));
        String body="if not memory.get('irrigated_fixture') then "
            +chestRegistration(h,"food",new BlockPos(5,1,2))
            +"memory.set('house',{x0="+(farm.getX()-7)+",x1="+(farm.getX()-2)+",z0="+(farm.getZ()-4)+",z1="+(farm.getZ()+6)+",floorY="+farm.getY()+",wood='oak',door='west'}); "
            +"memory.set('farm',{x0="+farm.getX()+",x1="+(farm.getX()+2)+",z0="+farm.getZ()+",z1="+(farm.getZ()+2)+",floorY="+farm.getY()+"}); memory.set('irrigated_fixture',true); end; "
            +"local ok,reason=maintainFarm(memory.get('farm')); if not ok then memory.set('failure',reason); return false end; return true";
        String[] name={null}; boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.runAfterDelay(5,()->{
            for(int x=9;x<=11;x++) for(int z=5;z<=7;z++) if(x!=10 || z!=6)
                h.setBlock(x,1,z,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,(x+z)%2==0?7:6));
            name[0]=spawn(h,new BlockPos(5,1,6),jobPolicy("irrigated_farm",body));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.WHEAT_SEEDS,8));
        });
        h.succeedWhen(()->{
            h.assertTrue(name[0]!=null,"farm bot not started");
            String failure=lua(name[0],"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && "true".equals(lua(name[0],"(memory.get('farm_harvested') or 0)>0"))) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,Folks.get(name[0]),before),"farm harvest reload pending");
            h.assertTrue("true".equals(lua(name[0],"memory.get('done')")),"irrigated farm upkeep unfinished");
            int harvested=Integer.parseInt(lua(name[0],"memory.get('farm_harvested')"));
            h.assertTrue(harvested>=4 && harvested<=8,"the original mature wheat was not harvested");
            h.assertTrue(stored(h,new BlockPos(5,1,2),Items.WHEAT)==harvested,"harvested wheat was lost or duplicated");
            for(int x=9;x<=11;x++) for(int z=5;z<=7;z++) if(x!=10 || z!=6) {
                h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(x,0,z));
                h.assertBlockPresent(Blocks.WHEAT,new BlockPos(x,1,z));
                if((x+z)%2==0) h.assertTrue(h.getBlockState(new BlockPos(x,1,z)).getValue(net.minecraft.world.level.block.CropBlock.AGE)<7,"mature wheat was not replanted");
            }
            h.assertBlockPresent(Blocks.WATER,new BlockPos(12,0,6));
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(10,1,6));
            for(int z=0;z<=12;z++) h.assertBlockPresent(Blocks.OAK_SLAB,new BlockPos(8,0,z));
            for(int x=2;x<=7;x++) for(int z=1;z<=11;z++) if(x==2 || x==7 || z==1 || z==11)
                for(int y=1;y<=3;y++) if(x!=2 || z!=6 || y==3) h.assertBlockPresent(Blocks.BRICKS,new BlockPos(x,y,z));
            h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(2,1,6));
            h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(2,2,6));
            despawn(h,name[0]);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1600)
    public static void craftAndLabelStorage(GameTestHelper h) {
        floor(h);
        h.setBlock(7,1,8, Blocks.CRAFTING_TABLE);
        String[] categories = {"wood", "stone", "food", "tools", "metals"};
        StringBuilder body = new StringBuilder();
        for (int i = 0; i < categories.length; i++) {
            BlockPos pos = new BlockPos(3 + 2 * i,1,3);
            h.setBlock(pos, Blocks.CHEST);
            for (var direction : net.minecraft.core.Direction.Plane.HORIZONTAL)
                h.setBlock(pos.relative(direction), Blocks.SNOW);
            var at = h.absolutePos(pos);
            body.append("storage.queueLabel('%s',{x=%d,y=%d,z=%d})\n"
                .formatted(categories[i], at.getX(), at.getY(), at.getZ()));
        }
        body.append("assert(labelStorage({wood='oak'}))");
        String name = spawn(h, new BlockPos(7,1,6), jobPolicy("labels", body.toString()));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS,12));
        Folks.get(name).getInventory().add(new ItemStack(Items.STICK,2));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "chest labeling unfinished");
            for (int i = 0; i < categories.length; i++) {
                var entity = chestSign(h,new BlockPos(3+2*i,1,3));
                h.assertTrue(entity instanceof net.minecraft.world.level.block.entity.SignBlockEntity, "chest sign missing");
                var sign = (net.minecraft.world.level.block.entity.SignBlockEntity) entity;
                String front = sign.getFrontText().getMessage(0,false).getString();
                String back = sign.getBackText().getMessage(0,false).getString();
                String expected = new String[] {"Wood", "Stone &", "Food &", "Tools", "Ores &"}[i];
                h.assertTrue(front.equals(expected) || back.equals(expected), "wrong chest label");
                h.assertBlockPresent(Blocks.AIR,new BlockPos(3+2*i,2,3));
            }
            h.assertTrue(count(name,Items.OAK_SIGN) == 1, "sign materials were lost");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1600, batch = "loaded_storage")
    public static void migrateChestLabelAndUseLoadedSupplies(GameTestHelper h) {
        floor(h);
        h.setBlock(3,1,3,Blocks.CHEST);
        ((Container)h.getBlockEntity(new BlockPos(3,1,3))).setItem(0,new ItemStack(Items.OAK_SIGN));
        h.setBlock(3,2,3,Blocks.OAK_SIGN);
        var old=(net.minecraft.world.level.block.entity.SignBlockEntity) h.getBlockEntity(new BlockPos(3,2,3));
        old.setText(old.getFrontText().setMessage(0,net.minecraft.network.chat.Component.literal("Wood")),true);
        h.setBlock(9,1,3,Blocks.CHEST);
        h.setBlock(9,1,4,Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(
            net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING,net.minecraft.core.Direction.SOUTH));
        var personal=(net.minecraft.world.level.block.entity.SignBlockEntity) h.getBlockEntity(new BlockPos(9,1,4));
        personal.setText(personal.getFrontText().setMessage(0,net.minecraft.network.chat.Component.literal("monofuel's stuff")),true);
        Container supplies=(Container) h.getBlockEntity(new BlockPos(9,1,3));
        supplies.setItem(0,new ItemStack(Items.OAK_LOG,3));
        supplies.setItem(1,new ItemStack(Items.RAW_IRON,2));
        supplies.setItem(2,new ItemStack(Items.COMPASS));
        var at = h.absolutePos(new BlockPos(3,1,3));
        String body="storage.queueLabel('wood',{x=%d,y=%d,z=%d})\n"
            .formatted(at.getX(), at.getY(), at.getZ())
            +"assert(memory.get('shared_storage')==nil); assert(assert(storage.loadedIngredients()).oak_log.count==3); assert(storage.smeltableStock()==2)\n"
            +"assert(labelStorage({wood='oak'})); assert(storage.fetch('wood','^oak_log$',2)); assert(storage.put('wood','^oak_log$',2)); return true";
        h.setBlock(6,1,6,Blocks.CHEST);
        String name=spawn(h,new BlockPos(6,2,6),jobPolicy("loaded_stock",body));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"loaded supply and label migration unfinished");
            h.assertBlockPresent(Blocks.AIR,new BlockPos(3,2,3));
            var label=chestSign(h,new BlockPos(3,1,3));
            h.assertTrue(label.getFrontText().getMessage(0,false).getString().equals("Wood"),"migrated label text missing");
            h.assertTrue(personal.getFrontText().getMessage(0,false).getString().equals("monofuel's stuff"),"personal label changed");
            h.assertTrue(stored(h,new BlockPos(3,1,3),Items.OAK_LOG)==2 && supplies.getItem(0).getCount()==1,"loaded logs lost or duplicated");
            h.assertTrue(supplies.getItem(1).getCount()==2 && supplies.getItem(2).is(Items.COMPASS),"unrequested items moved");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2000)
    public static void makeTorchesFromCommunityWood(GameTestHelper h) {
        floor(h);
        h.setBlock(4,1,5, Blocks.CHEST);
        h.setBlock(10,1,5, Blocks.CHEST);
        h.setBlock(7,1,5, Blocks.FURNACE);
        h.setBlock(7,1,7, Blocks.CRAFTING_TABLE);
        Container wood = (Container) h.getBlockEntity(new BlockPos(4,1,5));
        wood.setItem(0, new ItemStack(Items.OAK_LOG,16));
        wood.setItem(1, new ItemStack(Items.STICK,20));
        BlockPos furnace = h.absolutePos(new BlockPos(7,1,5));
        String body = chestRegistration(h,"wood",new BlockPos(4,1,5)) + chestRegistration(h,"stone",new BlockPos(10,1,5))
            + "memory.set('furnace',{x=" + furnace.getX() + ",y=" + furnace.getY() + ",z=" + furnace.getZ() + "})\n"
            + "assert(makeTorches(16)); assert(storage.put('stone','^torch$',16))";
        String name = spawn(h, new BlockPos(6,1,6), jobPolicy("torches",body));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "torch production unfinished");
            h.assertTrue(stored(h,new BlockPos(10,1,5),Items.TORCH) == 16, "crafted torches did not reach shared storage");
            h.assertTrue(stored(h,new BlockPos(4,1,5),Items.OAK_LOG) == 12, "too many logs taken");
            h.assertTrue(stored(h,new BlockPos(4,1,5),Items.STICK) == 8, "too many sticks taken");
            h.assertTrue(count(name,Items.OAK_LOG) == 0 && count(name,Items.CHARCOAL) == 0, "smelting ingredients were not consumed correctly");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1600)
    public static void reuseAndReplaceWorkingTools(GameTestHelper h) {
        floor(h);
        h.setBlock(4,1,5, Blocks.CHEST);
        h.setBlock(10,1,5, Blocks.CHEST);
        h.setBlock(7,1,3, Blocks.CHEST);
        h.setBlock(7,1,7, Blocks.CRAFTING_TABLE);
        ((Container) h.getBlockEntity(new BlockPos(4,1,5))).setItem(0,new ItemStack(Items.STICK,6));
        ((Container) h.getBlockEntity(new BlockPos(10,1,5))).setItem(0,new ItemStack(Items.STONE_AXE));
        ((Container) h.getBlockEntity(new BlockPos(7,1,3))).setItem(0,new ItemStack(Items.IRON_INGOT,2));
        String body = chestRegistration(h,"wood",new BlockPos(4,1,5))
            + chestRegistration(h,"tools",new BlockPos(10,1,5)) + chestRegistration(h,"metals",new BlockPos(7,1,3))
            + "assert(ensureTool('axe')); assert(ensureTool('hoe'))";
        String name = spawn(h,new BlockPos(6,1,6),jobPolicy("tools",body));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"tool replacement unfinished");
            h.assertTrue(count(name,Items.STONE_AXE)==1 && count(name,Items.IRON_HOE)==1,"tools were not reused or crafted");
            h.assertTrue(stored(h,new BlockPos(4,1,5),Items.STICK)==4 && stored(h,new BlockPos(7,1,3),Items.IRON_INGOT)==0,"tool crafting used wrong quantities");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1600, batch = "requests")
    public static void requestsPreemptAndResumeBackground(GameTestHelper h) {
        floor(h);
        h.setBlock(4,1,5, Blocks.CHEST);
        h.setBlock(10,1,5, Blocks.CHEST);
        h.setBlock(7,1,3, Blocks.CHEST);
        h.setBlock(7,1,7, Blocks.CRAFTING_TABLE);
        ((Container) h.getBlockEntity(new BlockPos(4,1,5))).setItem(0,new ItemStack(Items.STICK,16));
        ((Container) h.getBlockEntity(new BlockPos(7,1,3))).setItem(0,new ItemStack(Items.COAL,8));
        String name = spawn(h,new BlockPos(6,1,6),"");
        h.startSequence()
            .thenExecuteAfter(2, () -> {
                lua(name, chestRegistration(h,"wood",new BlockPos(4,1,5))
                    + chestRegistration(h,"stone",new BlockPos(10,1,5)) + chestRegistration(h,"metals",new BlockPos(7,1,3))
                    + "jobs.register('homestead',function(payload,progress) local n=progress.n or 0; while true do n=n+1; memory.set('background_steps',n); jobs.checkpoint({phase='working',n=n}); waitTicks(20) end end)\n"
                    + "decide=function(key) captured=key; return true end; memory.set('mode','idle'); memory.set('job','homestead')");
            })
            .thenWaitUntil(() -> h.assertTrue("true".equals(lua(name,"memory.get('background_steps') ~= nil")), "background job has not started"))
            .thenExecute(() -> {
                int before = Integer.parseInt(lua(name,"memory.get('background_steps')"));
                lua(name, "memory.set('before_request'," + before + "); on_chat(42,'monofuel','please make 8 torches'); on_decision(captured,'task'); on_decision(captured,'craft_torches'); on_chat(42,'monofuel','please make another 8 torches'); on_decision(captured,'task'); on_decision(captured,'craft_torches')");
            })
            .thenWaitUntil(() -> {
                h.assertTrue(stored(h,new BlockPos(10,1,5),Items.TORCH) == 16,"queued requests have not delivered exactly sixteen torches");
                h.assertTrue("true".equals(lua(name,"memory.get('requests')[1].status=='done' and memory.get('requests')[2].status=='done'")),"requests not completed");
                h.assertTrue("true".equals(lua(name,"memory.get('background_steps') > memory.get('before_request')")),"background checkpoint did not resume");
            })
            .thenExecute(() -> {
                h.assertTrue(count(name,Items.TORCH)==4,"working torches were not reserved");
                h.assertTrue(stored(h,new BlockPos(7,1,3),Items.COAL)==3,"requests duplicated crafting ingredients");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_torches")
    public static void nativeReloadDuringTorchSmelting(GameTestHelper h) {
        floor(h);
        h.setBlock(4,1,5, Blocks.CHEST);
        h.setBlock(10,1,5, Blocks.CHEST);
        h.setBlock(7,1,5, Blocks.FURNACE);
        h.setBlock(7,1,7, Blocks.CRAFTING_TABLE);
        Container wood = (Container) h.getBlockEntity(new BlockPos(4,1,5));
        wood.setItem(0,new ItemStack(Items.OAK_LOG,16));
        wood.setItem(1,new ItemStack(Items.STICK,20));
        BlockPos furnace = h.absolutePos(new BlockPos(7,1,5));
        String body = chestRegistration(h,"wood",new BlockPos(4,1,5)) + chestRegistration(h,"stone",new BlockPos(10,1,5))
            + "memory.set('furnace',{x=" + furnace.getX() + ",y=" + furnace.getY() + ",z=" + furnace.getZ() + "})\n"
            + "assert(makeTorches(16)); assert(storage.put('stone','^torch$',16))";
        String name = spawn(h,new BlockPos(6,1,6),jobPolicy("torches",body));
        FolkPlayer folk = Folks.get(name);
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        boolean[] requested = {false};
        h.onEachTick(() -> {
            if (!requested[0] && "true".equals(lua(name,"memory.get('charcoal_batch') ~= nil"))) {
                requested[0] = true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
        });
        h.succeedWhen(() -> {
            h.assertTrue(requested[0] && reloaded(h,folk,before),"native smelting reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"torch job did not resume");
            h.assertTrue(stored(h,new BlockPos(10,1,5),Items.TORCH)==16,"torches were lost or duplicated across reload");
            h.assertTrue(stored(h,new BlockPos(4,1,5),Items.OAK_LOG)==12 && stored(h,new BlockPos(4,1,5),Items.STICK)==8,
                "reload duplicated a charcoal batch");
            h.assertTrue("true".equals(lua(name,"memory.get('charcoal_batch') == nil")),"finished smelting journal remains");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1200)
    public static void sortSharedStorage(GameTestHelper h) {
        floor(h);
        String[] categories = {"wood", "stone", "food", "tools", "metals"};
        StringBuilder setup = new StringBuilder();
        for (int i = 0; i < categories.length; i++) {
            BlockPos pos = new BlockPos(3 + 2 * i, 1, 3);
            h.setBlock(pos, Blocks.CHEST);
            setup.append("storage.register('").append(categories[i]).append("', {x=")
                .append(h.absolutePos(pos).getX()).append(",y=").append(h.absolutePos(pos).getY())
                .append(",z=").append(h.absolutePos(pos).getZ()).append("})\n");
        }
        String name = spawn(h, new BlockPos(4, 1, 6), taskPolicy(setup + "assert(storage.sortInventory())"));
        var inventory = Folks.get(name).getInventory();
        inventory.add(new ItemStack(Items.OAK_LOG, 5));
        inventory.add(new ItemStack(Items.COBBLESTONE, 6));
        inventory.add(new ItemStack(Items.BREAD, 3));
        inventory.add(new ItemStack(Items.IRON_INGOT, 2));
        inventory.add(new ItemStack(Items.WOODEN_AXE));
        inventory.add(new ItemStack(Items.STONE_AXE));
        inventory.add(new ItemStack(Items.WHEAT_SEEDS, 4));
        inventory.add(new ItemStack(Items.DIRT, 8));
        inventory.add(new ItemStack(Items.TORCH, 3));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name, "done")), "sorting unfinished");
            h.assertTrue(stored(h, new BlockPos(3,1,3), Items.OAK_LOG) == 5, "wood routed incorrectly");
            h.assertTrue(stored(h, new BlockPos(5,1,3), Items.COBBLESTONE) == 6, "stone routed incorrectly");
            h.assertTrue(stored(h, new BlockPos(7,1,3), Items.BREAD) == 3, "food routed incorrectly");
            h.assertTrue(stored(h, new BlockPos(9,1,3), Items.WOODEN_AXE) == 1, "spare tool routed incorrectly");
            h.assertTrue(stored(h, new BlockPos(11,1,3), Items.IRON_INGOT) == 2, "metal routed incorrectly");
            h.assertTrue(count(name, Items.STONE_AXE) == 1 && count(name, Items.WHEAT_SEEDS) == 4
                && count(name, Items.DIRT) == 8 && count(name, Items.TORCH) == 3, "working kit was deposited");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1800)
    public static void craftAndLabelBuildingStorage(GameTestHelper h) {
        floor(h);
        h.setBlock(7, 1, 7, Blocks.CHEST);
        h.setBlock(7, 1, 6, Blocks.CRAFTING_TABLE);
        h.setBlock(5, 1, 5, Blocks.TORCH);
        var signPos=new BlockPos(8,1,7);
        h.setBlock(signPos,Blocks.OAK_WALL_SIGN.defaultBlockState().setValue(
            net.minecraft.world.level.block.WallSignBlock.FACING,net.minecraft.core.Direction.EAST));
        var woodSign=(net.minecraft.world.level.block.entity.SignBlockEntity)h.getBlockEntity(signPos);
        woodSign.setText(woodSign.getFrontText().setMessage(0,Component.literal("Wood")),true);
        BlockPos origin = h.absolutePos(new BlockPos(4,0,4));
        var cells=new BlockPos[]{new BlockPos(6,1,5),new BlockPos(8,1,5),new BlockPos(9,1,7),new BlockPos(8,1,9)};
        var categories=new String[]{"food","tools","stone","metals"};
        var pieces=new java.util.StringJoiner(",");
        for(int i=0;i<cells.length;i++) {
            var pos=h.absolutePos(cells[i]);
            pieces.add("{item='chest',category='"+categories[i]+"',x="+pos.getX()+",y="+pos.getY()+",z="+pos.getZ()+"}");
        }
        String body = """
            local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
            local buildings=settlement.get()
            local entry={id='fixture_storage_shed',state='complete',purpose='storage shed',plan=plan,
              footprint=plan,entrance={x=plan.x0-1,y=plan.floorY+1,z=plan.doorZ},furniture={%s}}
            buildings.buildings[entry.id]=entry
            memory.set('settlement',buildings)
            local ok,why=settlement.furnish(entry)
            if not ok then memory.set('failure',tostring(why));return false end
            assert(storage.sortInventory())
            """.formatted(origin.getX(),origin.getZ(),origin.getX()+6,origin.getZ()+6,origin.getY(),pieces);
        String name = spawn(h, new BlockPos(6,1,5), jobPolicy("storage", body));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS, 40));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_LOG, 12));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_SIGN,4));
        h.succeedWhen(() -> {
            String failure=lua(name,"memory.get('failure')");
            if (!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name, "memory.get('done')")), "storage construction unfinished");
            for (BlockPos pos : cells) {
                h.assertBlockPresent(Blocks.CHEST, pos);
                h.assertTrue(chestSign(h,pos)!=null,"ordinary chest has no descriptive sign at "+pos);
            }
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, new BlockPos(7,1,6));
            h.assertBlockPresent(Blocks.TORCH, new BlockPos(5,1,5));
            h.assertTrue(stored(h, new BlockPos(7,1,7), Items.OAK_PLANKS) == 8
                && stored(h, new BlockPos(7,1,7), Items.OAK_LOG) == 12, "storage materials were lost");
            h.assertTrue("true".equals(lua(name,"next(memory.get('storage') or {})==nil")),
                "furnishing added an unnecessary storage registration");
            System.out.println("PASS four crafted chest furnishings and labels, exact plank and log stock preserved");
            despawn(h, name);
        });
    }

    static void furnishesWorkshopFromItsLayout(GameTestHelper h, Item namedFixture) {
        floor(h);
        var origin=h.absolutePos(new BlockPos(4,0,4));
        var stockAt = new BlockPos(13, 1, 4);
        var table = new ItemStack(Items.CRAFTING_TABLE);
        var furnace = new ItemStack(Items.FURNACE);
        var torch = new ItemStack(Items.TORCH);
        boolean namedTable = namedFixture == Items.CRAFTING_TABLE;
        boolean namedFurnace = namedFixture == Items.FURNACE;
        boolean namedTorch = namedFixture == Items.TORCH;
        var namedPlanks = new ItemStack(Items.OAK_PLANKS, 2);
        namedPlanks.setHoverName(Component.literal("Keep the marked boards"));
        var namedStone = new ItemStack(Items.COBBLESTONE, 3);
        namedStone.setHoverName(Component.literal("Keep the marked cobblestone"));
        var namedCoal = new ItemStack(Items.COAL, 2);
        namedCoal.setHoverName(Component.literal("Keep the marked coal"));
        var namedStick = new ItemStack(Items.STICK, 3);
        namedStick.setHoverName(Component.literal("Keep the marked sticks"));
        if (namedTable) {
            table.setHoverName(Component.literal("Keep the travelling table"));
            h.setBlock(stockAt, Blocks.CHEST);
            var stock = (Container) h.getBlockEntity(stockAt);
            stock.setItem(0, namedPlanks.copy());
            stock.setItem(1, new ItemStack(Items.OAK_PLANKS, 6));
        }
        if (namedFurnace) {
            furnace.setHoverName(Component.literal("Keep the travelling furnace"));
            h.setBlock(stockAt, Blocks.CHEST);
            var stock = (Container) h.getBlockEntity(stockAt);
            stock.setItem(0, namedStone.copy());
            stock.setItem(1, new ItemStack(Items.COBBLESTONE, 10));
        }
        if (namedTorch) {
            torch.setHoverName(Component.literal("Keep the travelling torch"));
            h.setBlock(stockAt, Blocks.CHEST);
            var stock = (Container) h.getBlockEntity(stockAt);
            stock.setItem(0, namedCoal.copy());
            stock.setItem(1, new ItemStack(Items.COAL, 2));
            stock.setItem(2, namedStick.copy());
            stock.setItem(3, new ItemStack(Items.STICK, 2));
        }
        var torchCommitment = namedTorch ? """
            memory.set('requests',{{id=18,kind='craft',status='blocked',actor='previous-owner',recipient='previous-owner',
              retryAt=tick+24000,retryClock=wallClock()+1200,retryClockTick=tick+24000,
              outputs={{item='lantern',count=2,delivered=0,ingredientReserve={torch=2}}}}})
            memory.set('torch_fixture_clock',memory.get('requests')[1].retryClock)
            """ : "";
        var body=torchCommitment+"""
            local plan=housePlan(%d,%d,%d,%d,%d,'oak','west')
            local value=settlement.get()
            local entry={id='workshop',state='shell',plan=plan,footprint=plan,
              entrance={x=plan.x0-1,y=plan.floorY+1,z=plan.doorZ}}
            value.buildings.workshop=entry
            memory.set('settlement',value)
            local ok,why=settlement.furnish(entry)
            if not ok then memory.set('failure',tostring(why)) end
            return ok
            """.formatted(origin.getX(),origin.getZ(),origin.getX()+6,origin.getZ()+6,origin.getY());
        var name=spawn(h,new BlockPos(6,1,6),jobPolicy("furnish_workshop",body));
        var slots=Folks.get(name).getInventory();
        slots.add(table.copy());
        slots.add(new ItemStack(Items.CHEST,2));
        slots.add(furnace.copy());
        slots.add(torch.copy());
        if (namedTorch) slots.add(new ItemStack(Items.TORCH, 2));
        slots.add(new ItemStack(Items.OAK_SIGN,2));
        h.succeedWhen(()->{
            var failure=lua(name,"memory.get('failure')");
            if (!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name,"memory.get('done')")), "workshop layout unfinished");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE,new BlockPos(5,1,5));
            h.assertBlockPresent(Blocks.FURNACE,new BlockPos(7,1,5));
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(5,1,9));
            h.assertBlockPresent(Blocks.AIR,new BlockPos(5,1,7));
            if (namedTable) {
                h.assertTrue(slots.items.stream().anyMatch(stack -> ItemStack.matches(stack, table)),
                    "the workshop used the named travelling table");
                var stock = (Container) h.getBlockEntity(stockAt);
                h.assertTrue(ItemStack.matches(stock.getItem(0), namedPlanks)
                    && stock.getItem(1).is(Items.OAK_PLANKS) && stock.getItem(1).getCount() == 2
                    && count(name, Items.CRAFTING_TABLE) == 1,
                    "the workshop did not craft and place exactly one ordinary table from the loaded stock");
            }
            if (namedFurnace) {
                h.assertTrue(slots.items.stream().anyMatch(stack -> ItemStack.matches(stack, furnace)),
                    "the workshop used the named travelling furnace");
                var stock = (Container) h.getBlockEntity(stockAt);
                h.assertTrue(ItemStack.matches(stock.getItem(0), namedStone)
                    && stock.getItem(1).is(Items.COBBLESTONE) && stock.getItem(1).getCount() == 2
                    && count(name, Items.FURNACE) == 1,
                    "the workshop did not craft and place exactly one ordinary furnace from the loaded stock");
            }
            if (namedTorch) {
                h.assertTrue(slots.items.stream().anyMatch(stack -> ItemStack.matches(stack, torch)),
                    "the workshop used the named travelling torch");
                var stock = (Container) h.getBlockEntity(stockAt);
                h.assertTrue(ItemStack.matches(stock.getItem(0), namedCoal) && ItemStack.matches(stock.getItem(2), namedStick)
                    && ItemStack.matches(stock.getItem(1), new ItemStack(Items.COAL))
                    && ItemStack.matches(stock.getItem(3), new ItemStack(Items.STICK))
                    && count(name, Items.TORCH) == 6,
                    "one ordinary coal and one ordinary stick must make four torches, with three left after lighting"
                        + " (stock coal " + stock.getItem(1).getCount() + ", sticks " + stock.getItem(3).getCount()
                        + ", carried torches " + count(name, Items.TORCH) + ")");
                h.assertTrue("true".equals(lua(name, """
                    local r=memory.get('requests')[1]
                    return r.id==18 and r.status=='blocked' and r.recipient=='previous-owner'
                      and r.outputs[1].ingredientReserve.torch==2 and r.outputs[1].delivered==0
                      and r.retryClock==memory.get('torch_fixture_clock')
                    """)), "lighting changed the other request's torches or deadline");
            }
            for(var pos:new BlockPos[]{new BlockPos(9,1,5),new BlockPos(9,1,9)}) {
                h.assertBlockPresent(Blocks.CHEST,pos);
                h.assertTrue(chestSign(h,pos)!=null,"workshop chest label missing");
            }
            h.assertTrue("true".equals(lua(name,"next(memory.get('storage') or {})==nil and #settlement.get().buildings.workshop.furniture==5")),
                "layout changed or created a storage registration");
            h.assertTrue(count(name,Items.CHEST)==0 && count(name,Items.OAK_SIGN)==0,"workshop spent the wrong number of supplies");
            System.out.println("PASS planned and furnished actual workshop with clear entrance, two named categories, table and furnace");
            despawn(h,name);
        });
    }

    static void despawn(GameTestHelper h, String name) {
        Folks.despawn(h.getLevel().getServer(), name);
    }

    static String lua(String name, String code) {
        return dev.monofuel.wayfolk.nim.Wayfolk.evalLua(name, code);
    }

    static int count(String name, Item item) {
        FolkPlayer folk = Folks.get(name);
        int n = 0;
        for (ItemStack s : folk.getInventory().items) {
            if (s.is(item)) {
                n += s.getCount();
            }
        }
        return n;
    }

    private static String xyz(BlockPos p) {
        return p.getX() + ", " + p.getY() + ", " + p.getZ();
    }

    @GameTest(template = "empty16", timeoutTicks = 400, attempts = 3, requiredSuccesses = 2)
    public static void mineOneLog(GameTestHelper h) {
        floor(h);
        BlockPos log = new BlockPos(5, 1, 3);
        h.setBlock(log, Blocks.OAK_LOG);
        String name = spawn(h, new BlockPos(3, 1, 3),
            taskPolicy("return mineAt(" + xyz(h.absolutePos(log)) + ") and collectDrops(6)"));
        h.succeedWhen(() -> {
            h.assertBlockNotPresent(Blocks.OAK_LOG, log);
            h.assertTrue(count(name, Items.OAK_LOG) >= 1, "log not picked up");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 100)
    public static void findBlocks(GameTestHelper h) {
        floor(h);
        h.setBlock(14, 1, 2, Blocks.GOLD_BLOCK);
        String name = spawn(h, new BlockPos(1, 1, 2),
            taskPolicy("local r = findBlocks('gold_block', 20)\nfound = r and #r or -1\nreturn true"));
        h.succeedWhen(() -> {
            h.assertTrue("1".equals(lua(name, "found")), "gold block not found yet");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1200, attempts = 3, requiredSuccesses = 2)
    public static void chopTree(GameTestHelper h) {
        floor(h);
        for (int y = 1; y <= 4; y++) {
            h.setBlock(8, y, 8, Blocks.OAK_LOG);
        }
        for (int x = 7; x <= 9; x++) {
            for (int z = 7; z <= 9; z++) {
                for (int y = 4; y <= 5; y++) {
                    if (!(x == 8 && z == 8 && y == 4)) {
                        h.setBlock(x, y, z, Blocks.OAK_LEAVES);
                    }
                }
            }
        }
        BlockPos base = h.absolutePos(new BlockPos(8, 1, 8));
        String name = spawn(h, new BlockPos(5, 1, 8), taskPolicy("return chopTree(" + xyz(base) + ") >= 4"));
        h.succeedWhen(() -> {
            for (int y = 1; y <= 4; y++) {
                h.assertBlockNotPresent(Blocks.OAK_LOG, new BlockPos(8, y, 8));
            }
            h.assertTrue(count(name, Items.OAK_LOG) >= 4, "logs not collected");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2400, attempts = 3, requiredSuccesses = 2)
    public static void chopTallTree(GameTestHelper h) {
        floor(h);
        for (int y = 1; y <= 7; y++) {
            h.setBlock(8, y, 8, Blocks.OAK_LOG);
        }
        for (int x = 7; x <= 9; x++) {
            for (int z = 7; z <= 9; z++) {
                if (!(x == 8 && z == 8)) {
                    h.setBlock(x, 7, z, Blocks.OAK_LEAVES);
                }
            }
        }
        BlockPos base = h.absolutePos(new BlockPos(8, 1, 8));
        String name = spawn(h, new BlockPos(5, 1, 8), taskPolicy("return chopTree(" + xyz(base) + ") >= 7"));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.succeedWhen(() -> {
            for (int y = 1; y <= 7; y++) {
                h.assertBlockNotPresent(Blocks.OAK_LOG, new BlockPos(8, y, 8));
            }
            h.assertTrue(count(name, Items.OAK_LOG) >= 7, "logs not collected");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 400, attempts = 3, requiredSuccesses = 2)
    public static void depositLogs(GameTestHelper h) {
        floor(h);
        BlockPos chest = new BlockPos(6, 1, 3);
        h.setBlock(chest, Blocks.CHEST);
        String name = spawn(h, new BlockPos(3, 1, 3),
            taskPolicy("return depositInto(" + xyz(h.absolutePos(chest)) + ", '_log$')"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_LOG, 8));
        h.succeedWhen(() -> {
            Container c = (Container) h.getLevel().getBlockEntity(h.absolutePos(chest));
            h.assertTrue(c != null && c.countItem(Items.OAK_LOG) == 8, "chest doesn't hold 8 logs");
            h.assertTrue(count(name, Items.OAK_LOG) == 0, "folk still holds logs");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, attempts = 3, requiredSuccesses = 2)
    public static void craftWoodenAxe(GameTestHelper h) {
        floor(h);
        h.setBlock(6, 1, 3, Blocks.CRAFTING_TABLE);
        String name = spawn(h, new BlockPos(3, 1, 3), taskPolicy("return ensureAxe(nil)"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_LOG, 2));
        h.succeedWhen(() -> {
            h.assertTrue(count(name, Items.WOODEN_AXE) == 1, "no wooden axe crafted");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 400, attempts = 3, requiredSuccesses = 2)
    public static void takeAxeFromChest(GameTestHelper h) {
        floor(h);
        BlockPos chest = new BlockPos(6, 1, 3);
        h.setBlock(chest, Blocks.CHEST);
        ((Container) h.getLevel().getBlockEntity(h.absolutePos(chest))).setItem(4, new ItemStack(Items.STONE_AXE));
        BlockPos c = h.absolutePos(chest);
        String name = spawn(h, new BlockPos(3, 1, 3),
            taskPolicy("return ensureAxe({x = " + c.getX() + ", y = " + c.getY() + ", z = " + c.getZ() + "})"));
        h.succeedWhen(() -> {
            h.assertTrue(count(name, Items.STONE_AXE) == 1, "axe not taken");
            Container box = (Container) h.getLevel().getBlockEntity(c);
            h.assertTrue(box.countItem(Items.STONE_AXE) == 0, "axe still in the chest");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 200, attempts = 3, requiredSuccesses = 2)
    public static void placeBlock(GameTestHelper h) {
        floor(h);
        BlockPos target = new BlockPos(5, 1, 3);
        BlockPos t = h.absolutePos(target);
        BlockPos o = h.absolutePos(new BlockPos(0, 0, 0));
        String name = spawn(h, new BlockPos(3, 1, 3), taskPolicy(
            "local site = Site.new()\n"
            + "if not site:scan(" + xyz(o) + ", " + (o.getX() + 15) + ", " + (o.getY() + 3) + ", " + (o.getZ() + 15) + ") then return false end\n"
            + "return placeAt(site, " + xyz(t) + ", '_planks$')"));
        // In the main inventory, not the hotbar: placeAt swaps it up.
        Folks.get(name).getInventory().items.set(20, new ItemStack(Items.OAK_PLANKS, 4));
        h.succeedWhen(() -> {
            h.assertBlockPresent(Blocks.OAK_PLANKS, target);
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_surface_stone")
    public static void gatherSurfaceStoneRestoresGroundAcrossReload(GameTestHelper h) {
        floor(h);
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) h.setBlock(x,-1,z,Blocks.STONE);
        for(int x=6;x<=8;x++) for(int z=2;z<=4;z++) h.setBlock(x,0,z,Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE,7));
        h.setBlock(7,1,3,Blocks.TORCH);
        h.setBlock(6,1,8,Blocks.OAK_PLANKS);
        for(BlockPos snow:new BlockPos[]{new BlockPos(8,1,7),new BlockPos(8,1,8),new BlockPos(9,1,7)})
            h.setBlock(snow,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,7));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+2)+",z0="+o.getZ()+",z1="+(o.getZ()+2)+",floorY="+o.getY()+",wood='oak',door='east'})\n"
            +"memory.set('farm',{x0="+(o.getX()+6)+",x1="+(o.getX()+8)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+4)+",floorY="+o.getY()+"})\n"
            +"local value=settlement.get(); value.roads.example={route='"+(o.getX()+6)+","+(o.getY()+1)+","+(o.getZ()+8)+"',block='oak_planks',progress=1,state='complete',destination='farm'}; memory.set('settlement',value)\n"
            +"local ok,reason=gatherCobblestone(3); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(7,1,7),jobPolicy("stone",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.WOODEN_PICKAXE));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT,6));
        boolean[] requested={false};
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            FolkPlayer folk=Folks.get(name);
            if(!requested[0] && !lua(name,"memory.get('surface_stone_mined')").equals("nil")) {
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"stone gathering reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"stone gathering unfinished");
            h.assertTrue(count(name,Items.COBBLESTONE)==3,"gathered stone was lost or duplicated: "+count(name,Items.COBBLESTONE)+"; mined="+lua(name,"memory.get('surface_stone_mined')"));
            h.assertTrue(count(name,Items.DIRT)==3,"ground restoration used the wrong amount of dirt: "+count(name,Items.DIRT));
            h.assertTrue("3".equals(lua(name,"memory.get('surface_stone_mined')")),"stone gathering exceeded its target across reload");
            h.assertTrue("true".equals(lua(name,"memory.get('__job')==nil")),"owned excavation remained after gathering");
            int restored=0;
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) {
                h.assertTrue(!h.getBlockState(new BlockPos(x,0,z)).isAir(),"gathering left a hole");
                if(h.getBlockState(new BlockPos(x,0,z)).is(Blocks.DIRT)) restored++;
            }
            h.assertTrue(restored==3,"mined ground was not restored");
            for(int x=6;x<=8;x++) for(int z=2;z<=4;z++) h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(x,0,z));
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(6,1,8));
            h.assertBlockPresent(Blocks.STONE,new BlockPos(1,0,1));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "surface_stone_without_filler")
    public static void surfaceStoneRefusesToMineWithoutFiller(GameTestHelper h) {
        floor(h);
        String name=spawn(h,new BlockPos(7,1,7),taskPolicy("local ok,reason=gatherCobblestone(3); memory.set('refused',not ok and reason=='need dirt to restore the stone gathering site'); return true"));
        Folks.get(name).getInventory().add(new ItemStack(Items.WOODEN_PICKAXE));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"memory.get('refused')")),"stone gathering did not refuse missing filler");
            h.assertTrue(count(name,Items.COBBLESTONE)==0,"mined without filler");
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) h.assertBlockPresent(Blocks.STONE,new BlockPos(x,0,z));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_settlement")
    public static void buildWorkshopAcrossReload(GameTestHelper h) {
        buildWorkshop(h,new BlockPos(2,1,10),false);
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_settlement_inside")
    public static void buildWorkshopFromInsideAcrossReload(GameTestHelper h) {
        buildWorkshop(h,new BlockPos(10,1,10),false);
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_plank_scaffold")
    public static void buildWorkshopWithOwnedPlankScaffoldAcrossReload(GameTestHelper h) {
        buildWorkshop(h,new BlockPos(10,1,10),true);
    }

    private static void buildWorkshop(GameTestHelper h,BlockPos start,boolean plankScaffold) {
        floor(h);
        BlockPos base = h.absolutePos(new BlockPos(0,0,0));
        h.setBlock(2,1,2,Blocks.CHEST);
        h.setBlock(4,1,4,Blocks.BRICKS);
        var wood = (net.minecraft.world.level.block.entity.ChestBlockEntity) h.getBlockEntity(new BlockPos(2,1,2));
        wood.setItem(0,new ItemStack(Items.OAK_LOG,64));
        String name = spawn(h,start,jobPolicy("settlement",
            "memory.set('house',{x0="+base.getX()+",x1="+(base.getX()+4)+",z0="+base.getZ()+",z1="+(base.getZ()+4)+",floorY="+base.getY()+",wood='oak',door='west'})\n"
            + "storage.register('wood',{x="+(base.getX()+2)+",y="+(base.getY()+1)+",z="+(base.getZ()+2)+"})\n"
            + "local entry,reason=settlement.reserve('workshop','communal workshop',housePlan("+(base.getX()+8)+","+(base.getZ()+8)+","+(base.getX()+12)+","+(base.getZ()+12)+","+base.getY()+",'oak','east'))\n"
            + "if not entry then memory.set('failure',reason); return false end\nlocal ok,reason=settlement.work('workshop'); if not ok then memory.set('failure',tostring(reason)..' at '..me.x..','..me.y..','..me.z); return false end; return true"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS,64));
        folk.getInventory().add(new ItemStack(Items.OAK_PLANKS,32));
        folk.getInventory().add(new ItemStack(Items.OAK_DOOR));
        folk.getInventory().add(new ItemStack(Items.OAK_SIGN,6));
        folk.getInventory().add(new ItemStack(Items.COBBLESTONE,8));
        folk.getInventory().add(new ItemStack(Items.TORCH));
        if(!plankScaffold) folk.getInventory().add(new ItemStack(Items.DIRT,8));
        else folk.getInventory().add(new ItemStack(Items.STONE_AXE));
        int before = dev.monofuel.wayfolk.ReloadCoordinator.generation();
        boolean[] requested = {false};
        h.succeedWhen(() -> {
            String failure=lua(name,"memory.get('failure')");
            if(!failure.equals("nil")) h.fail(failure);
            boolean checkpoint=plankScaffold
                ? "true".equals(lua(name,"local j=memory.get('__job'); if j then for _,b in pairs(j.temporary or {}) do if b.block=='oak_planks' then return true end end end; return false"))
                : h.getBlockState(new BlockPos(9,1,8)).is(Blocks.OAK_PLANKS);
            if (!requested[0] && checkpoint) {
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"workshop reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"workshop job unfinished");
            h.assertTrue("complete".equals(lua(name,"settlement.get().buildings.workshop.state")),"workshop not verified complete");
            h.assertTrue("existing".equals(lua(name,"settlement.get().buildings.home.state")),"original house registry lost");
            h.assertTrue(Integer.parseInt(lua(name,"memory.get('house').x0"))==base.getX(),"original house plan replaced");
            h.assertBlockPresent(Blocks.BRICKS,new BlockPos(4,1,4));
            h.assertTrue(wood.getItem(0).getCount()==64,"building consumed unrelated stored supplies");
            h.assertBlockPresent(Blocks.CRAFTING_TABLE,new BlockPos(9,1,9));
            h.assertBlockPresent(Blocks.FURNACE,new BlockPos(10,1,9));
            h.assertBlockPresent(Blocks.CHEST,new BlockPos(11,1,9));
            h.assertBlockPresent(Blocks.CHEST,new BlockPos(11,1,11));
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(9,1,11));
            h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(12,1,10));
            for(int x=8;x<=12;x++) for(int z=8;z<=12;z++) h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(x,4,z));
            h.assertTrue(count(name,Items.OAK_PLANKS)==5,"workshop materials duplicated or lost");
            h.assertTrue(count(name,Items.COBBLESTONE)==0,"furnace materials not consumed");
            var sign=chestSign(h,new BlockPos(11,1,9));
            h.assertTrue(sign!=null && sign.getFrontText().getMessage(0,false).getString().equals("Stone &"),"workshop storage not labeled");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "snow_placement")
    public static void replaceThinSnowWithoutMining(GameTestHelper h) {
        placeInSnow(h,1);
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "snow_placement")
    public static void clearStackedSnowBeforePlacement(GameTestHelper h) {
        placeInSnow(h,7);
    }

    private static void placeInSnow(GameTestHelper h,int layers) {
        floor(h);
        h.setBlock(7,1,9,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,layers));
        BlockPos p=h.absolutePos(new BlockPos(7,1,9));
        String name=spawn(h,new BlockPos(7,1,7),taskPolicy(
            "local previous=mine; mine=function() memory.set('mining_issued',true); previous() end\n"
            +"local site=Site.new(); assert(site:scan("+(p.getX()-2)+","+(p.getY()-1)+","+(p.getZ()-2)+","+(p.getX()+2)+","+(p.getY()+2)+","+(p.getZ()+2)+"))\n"
            +"assert(placeAt(site,"+p.getX()+","+p.getY()+","+p.getZ()+",'^oak_planks$')); return true"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS,2));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"snow placement unfinished");
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(7,1,9));
            h.assertTrue(h.getBlockState(new BlockPos(7,2,9)).isAir(),"placed an unwanted block above the snow");
            h.assertTrue(count(name,Items.OAK_PLANKS)==1,"snow placement spent an extra board");
            h.assertTrue(lua(name,"memory.get('mining_issued')").equals(layers==1?"nil":"true"),"snow mining did not match layer thickness");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "drop_off")
    public static void doubleDropOffSortsBothHalvesAndKeepsUnknownItems(GameTestHelper h) {
        floor(h);
        for(var pos:new BlockPos[]{new BlockPos(3,1,3),new BlockPos(5,1,3),new BlockPos(7,1,3)}) h.setBlock(pos,Blocks.CHEST);
        NewOwnerWoodTests.label(h,new BlockPos(3,1,3),"Wood");
        NewOwnerWoodTests.label(h,new BlockPos(5,1,3),"Food & Seeds");
        NewOwnerWoodTests.label(h,new BlockPos(7,1,3),"Ores & Metals");
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('house',{wood='oak',x0="+o.getX()+",x1="+(o.getX()+2)+",z0="+o.getZ()+",z1="+(o.getZ()+2)+",floorY="+o.getY()+"}); local value={schema=1,buildings={storage_shed={id='storage_shed',state='complete',plan=housePlan("+(o.getX()+5)+","+(o.getZ()+5)+","+(o.getX()+9)+","+(o.getZ()+9)+","+o.getY()+",'oak','west'),furniture={}}},roads={}}; memory.set('settlement',value)\n"
            +"local ok,reason=settlement.setupDropOff(); if not ok then memory.set('failure',reason); return false end; memory.set('input_ready',true); while not memory.get('loaded') do waitTicks(10); jobs.checkpoint({phase='waiting for loot'}) end\n"
            +"ok,reason=storage.sortDropOff(); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(7,1,6),jobPolicy("drop_off",body));
        var namedChest=new ItemStack(Items.CHEST);
        namedChest.setHoverName(Component.literal("Keep this chest"));
        Folks.get(name).getInventory().setItem(0,namedChest.copy());
        Folks.get(name).getInventory().add(new ItemStack(Items.CHEST,2));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_SIGN,4));
        boolean[] loaded={false},requested={false};
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!loaded[0] && "true".equals(lua(name,"memory.get('input_ready')"))) {
                var first=h.getBlockState(new BlockPos(7,1,8));
                var second=h.getBlockState(new BlockPos(8,1,8));
                h.assertTrue(first.is(Blocks.CHEST) && second.is(Blocks.CHEST),"drop-off chests missing");
                h.assertTrue(first.getValue(net.minecraft.world.level.block.ChestBlock.TYPE)!=net.minecraft.world.level.block.state.properties.ChestType.SINGLE,"drop-off chest did not join");
                h.assertTrue(second.getValue(net.minecraft.world.level.block.ChestBlock.TYPE)!=net.minecraft.world.level.block.state.properties.ChestType.SINGLE,"second chest did not join");
                var input=net.minecraft.world.level.block.ChestBlock.getContainer((net.minecraft.world.level.block.ChestBlock)Blocks.CHEST,first,h.getLevel(),h.absolutePos(new BlockPos(7,1,8)),true);
                h.assertTrue(input!=null && input.getContainerSize()==54,"drop-off chest is not double-wide");
                input.setItem(0,new ItemStack(Items.OAK_LOG,3));
                input.setItem(28,new ItemStack(Items.RAW_IRON,2));
                input.setItem(40,new ItemStack(Items.WHEAT,5));
                input.setItem(53,new ItemStack(Items.NAUTILUS_SHELL));
                input.setChanged();
                lua(name,"memory.set('loaded',true)"); loaded[0]=true;
            }
            if(loaded[0] && !requested[0] && stored(h,new BlockPos(7,1,3),Items.RAW_IRON)>0) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(loaded[0] && requested[0] && reloaded(h,Folks.get(name),before),"drop-off reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"drop-off sorting unfinished");
            h.assertTrue(stored(h,new BlockPos(3,1,3),Items.OAK_LOG)==3,"logs were lost or duplicated");
            h.assertTrue(stored(h,new BlockPos(7,1,3),Items.RAW_IRON)==2,"raw iron from second half was lost or duplicated");
            h.assertTrue(stored(h,new BlockPos(5,1,3),Items.WHEAT)==5,"wheat from second half was lost or duplicated");
            var input=net.minecraft.world.level.block.ChestBlock.getContainer((net.minecraft.world.level.block.ChestBlock)Blocks.CHEST,h.getBlockState(new BlockPos(7,1,8)),h.getLevel(),h.absolutePos(new BlockPos(7,1,8)),true);
            h.assertTrue(input.getItem(53).is(Items.NAUTILUS_SHELL) && input.getItem(53).getCount()==1,"unknown item was moved or lost");
            var sign=chestSign(h,new BlockPos(7,1,8));
            h.assertTrue(sign!=null && (sign.getFrontText().getMessage(0,false).getString().equals("Drop Off") || sign.getBackText().getMessage(0,false).getString().equals("Drop Off")),"drop-off sign missing");
            h.assertTrue("true".equals(lua(name,"next(memory.get('storage') or {})==nil")),
                "the observed joined chest was unnecessarily registered");
            h.assertTrue(count(name,Items.CHEST)==1 && ItemStack.matches(Folks.get(name).getInventory().getItem(0),namedChest),
                "building the drop-off spent the named chest or left extra ordinary chests");
            System.out.println("PASS joined labeled Drop Off built and sorted both halves across reload without registration");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "recess_legacy_roads")
    public static void raisedRoadIsReplacedWithBottomSlabsAcrossReload(GameTestHelper h) {
        floor(h);
        for(int x=4;x<=8;x++) { h.setBlock(x,0,3,Blocks.DIRT); h.setBlock(x,1,3,Blocks.OAK_PLANKS); }
        h.setBlock(8,0,3,Blocks.GRAVEL); h.setBlock(8,-1,3,Blocks.GRAVEL);
        h.setBlock(8,-2,3,Blocks.GRAVEL); h.setBlock(8,-3,3,Blocks.STONE);
        h.setBlock(2,1,6,Blocks.CHEST);
        ((Container)h.getBlockEntity(new BlockPos(2,1,6))).setItem(0,new ItemStack(Items.STONE_AXE));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body=chestRegistration(h,"tools",new BlockPos(2,1,6))+"memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+2)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+4)+",floorY="+o.getY()+",wood='oak',door='east'}); local value=settlement.get(); value.buildings.workshop={id='workshop',purpose='workshop',state='existing',footprint={x0="+(o.getX()+10)+",x1="+(o.getX()+12)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+4)+"},entrance={x="+(o.getX()+9)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"}}\n"
            +"local a,b=value.buildings.home.entrance,value.buildings.workshop.entrance; local id='home:workshop:'..a.x..','..a.y..','..a.z..':'..b.x..','..b.y..','..b.z; local nodes={}; for x="+(o.getX()+4)+","+(o.getX()+8)+" do nodes[#nodes+1]=string.format('%d,%d,%d',x,"+(o.getY()+1)+","+(o.getZ()+3)+") end; value.roads[id]={id=id,source=a,target=b,destination='workshop',block='oak_planks',surface='boardwalk',state='complete',progress=5,route=table.concat(nodes,';')}; memory.set('settlement',value)\n"
            +"settlement.recessRoads(); local ok,reason=settlement.buildRoad('workshop'); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(3,1,3),jobPolicy("renovate",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_SLAB,16));
        Folks.get(name).getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        Folks.get(name).getInventory().add(new ItemStack(Items.STONE_PICKAXE));
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && h.getBlockState(new BlockPos(4,0,3)).is(Blocks.OAK_SLAB)) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"road renovation reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"road renovation unfinished");
            for(int x=4;x<=8;x++) {
                h.assertBlockPresent(Blocks.OAK_SLAB,new BlockPos(x,0,3));
                h.assertTrue(h.getBlockState(new BlockPos(x,0,3)).getValue(net.minecraft.world.level.block.SlabBlock.TYPE)==net.minecraft.world.level.block.state.properties.SlabType.BOTTOM,"renovation made a top slab");
                h.assertTrue(h.getBlockState(new BlockPos(x,1,3)).isAir(),"raised road wall remains");
            }
            int placed=0;
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) if(h.getBlockState(new BlockPos(x,0,z)).is(Blocks.OAK_SLAB)) placed++;
            h.assertTrue(placed>=10 && count(name,Items.OAK_SLAB)+placed==16,"renovation lost or duplicated slabs");
            h.assertTrue(count(name,Items.STONE_AXE)==1 && stored(h,new BlockPos(2,1,6),Items.STONE_AXE)==0,"renovation did not obtain and preserve the shared working axe");
            h.assertBlockPresent(Blocks.GRAVEL,new BlockPos(8,-1,3));
            h.assertBlockPresent(Blocks.GRAVEL,new BlockPos(8,-2,3));
            h.assertTrue("true".equals(lua(name,"memory.get('__job')==nil")),"road renovation left an owned excavation");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1000, batch = "slab_snow_navigation")
    public static void walksFromBottomSlabOntoSupportedStackedSnow(GameTestHelper h) {
        floor(h);
        h.setBlock(4,0,5,Blocks.OAK_SLAB.defaultBlockState().setValue(net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM));
        h.setBlock(5,1,5,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,7));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="local original=jump; local jumps=0; jump=function() jumps=jumps+1; original() end; waitTicks(10); local ok=goTo("+(o.getX()+5.5)+","+(o.getZ()+5.5)+",0.2,600,"+(o.getY()+1)+"); memory.set('snow_debug','jumps='..jumps..'; feet='..me.x..','..me.y..','..me.z..'; blocked='..tostring(me.blocked)); return ok";
        String name=spawn(h,new BlockPos(4,1,5),taskPolicy(body));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"cannot step from a bottom slab onto stacked snow: "+lua(name,"memory.get('snow_debug')"));
            Vec3 at=h.relativeVec(Folks.get(name).position());
            h.assertTrue(Math.abs(at.x-5.5)<0.25 && Math.abs(at.z-5.5)<0.25 && at.y>1.5,"snow transition did not reach supported ground");
            h.assertBlockPresent(Blocks.SNOW,new BlockPos(5,1,5));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1000, batch = "slab_step_navigation")
    public static void walksAroundTorchPostWithoutJumping(GameTestHelper h) {
        floor(h);
        h.setBlock(5,1,5,Blocks.OAK_FENCE);
        h.setBlock(5,2,5,Blocks.TORCH);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="local original=jump; local jumps=0; jump=function() jumps=jumps+1; original() end; local ok=goTo("+(o.getX()+7.5)+","+(o.getZ()+5.5)+",0.2,600); memory.set('jumps',jumps); return ok";
        String name=spawn(h,new BlockPos(4,1,5),taskPolicy(body));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"cannot walk around the fence torch post");
            h.assertTrue("0".equals(lua(name,"memory.get('jumps')")),"navigation kept jumping at a fence");
            h.assertBlockPresent(Blocks.OAK_FENCE,new BlockPos(5,1,5));
            h.assertBlockPresent(Blocks.TORCH,new BlockPos(5,2,5));
            Vec3 at=h.relativeVec(Folks.get(name).position());
            h.assertTrue(Math.abs(at.x-7.5)<0.25 && Math.abs(at.z-5.5)<0.25,"post detour did not reach its destination");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 1000, batch = "slab_step_navigation")
    public static void climbsOneStepBetweenBottomSlabs(GameTestHelper h) {
        floor(h);
        var slab=Blocks.OAK_SLAB.defaultBlockState().setValue(net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM);
        h.setBlock(4,0,5,slab); h.setBlock(5,1,5,slab);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String name=spawn(h,new BlockPos(4,1,5),taskPolicy("waitTicks(10); return goTo("+(o.getX()+5.5)+","+(o.getZ()+5.5)+",0.2,600,"+(o.getY()+1.5)+")"));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"cannot climb one step between bottom slabs");
            Vec3 at=h.relativeVec(Folks.get(name).position());
            h.assertTrue(Math.abs(at.x-5.5)<0.25 && Math.abs(at.z-5.5)<0.25 && Math.abs(at.y-1.5)<0.1,"slab step did not reach its actual half-block height");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 12000, batch = "wide_post")
    public static void widenRoadAndRelocateOwnedLightAcrossReload(GameTestHelper h) {
        floor(h);
        var slab=Blocks.OAK_SLAB.defaultBlockState().setValue(net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM);
        int[][] route={{4,5},{5,5},{6,5},{7,5},{7,6},{7,7}};
        for(var p:route) h.setBlock(p[0],0,p[1],slab);
        h.setBlock(4,0,6,slab); h.setBlock(6,0,6,slab);
        for(int x=4;x<=8;x++) h.setBlock(x,1,4,Blocks.BRICKS);
        h.setBlock(4,1,7,Blocks.BRICKS);
        h.setBlock(4,2,7,Blocks.BRICKS); h.setBlock(4,2,6,Blocks.WALL_TORCH);
        h.setBlock(5,1,6,Blocks.OAK_FENCE); h.setBlock(5,2,6,Blocks.TORCH);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="if not memory.get('wide_fixture_ready') then memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+2)+",z0="+(o.getZ()+4)+",z1="+(o.getZ()+6)+",floorY="+o.getY()+",wood='oak',door='east'}); local v=settlement.get(); v.buildings.workshop={id='workshop',purpose='workshop',state='existing',footprint={x0="+(o.getX()+7)+",x1="+(o.getX()+9)+",z0="+(o.getZ()+9)+",z1="+(o.getZ()+11)+"},entrance={x="+(o.getX()+7)+",y="+(o.getY()+1)+",z="+(o.getZ()+8)+"}}; v.buildings.north={footprint={x0="+(o.getX()+4)+",x1="+(o.getX()+8)+",z0="+(o.getZ()+3)+",z1="+(o.getZ()+4)+"}}; local nodes={};";
        for(var p:route) body+="nodes[#nodes+1]='"+(o.getX()+p[0])+","+o.getY()+","+(o.getZ()+p[1])+",oak_slab';";
        body+="v.streetlights={{x="+(o.getX()+5)+",y="+(o.getY()+1)+",z="+(o.getZ()+6)+",fence='oak_fence',state='complete'}}; v.roads.example={id='example',source=v.buildings.home.entrance,target=v.buildings.workshop.entrance,destination='workshop',route=table.concat(nodes,';'),block='oak_slab',surface='boardwalk',state='complete',progress=6,lit=true,lights={1}}; memory.set('settlement',v); memory.set('wide_fixture_ready',true); end; local ok,reason=settlement.buildRoad('workshop'); if not ok then memory.set('failure',reason) end; return ok";
        String name=spawn(h,new BlockPos(3,1,5),jobPolicy("widen",body));
        for(ItemStack item:new ItemStack[]{new ItemStack(Items.OAK_SLAB,32),new ItemStack(Items.OAK_FENCE),new ItemStack(Items.TORCH,5),new ItemStack(Items.STONE_AXE),new ItemStack(Items.STONE_PICKAXE),new ItemStack(Items.STONE_SHOVEL)}) Folks.get(name).getInventory().add(item);
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && "true".equals(lua(name,"local p=settlement.get().streetlights[1]; return p.relocation and p.relocation.fencePlaced or false"))) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"post relocation reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"two-wide road unfinished");
            h.assertTrue("true".equals(lua(name,"local v=settlement.get(); return v.roads.example.width==2 and v.roads.example.state=='complete' and v.streetlights[1].state=='complete' and v.streetlights[1].relocation==nil")),"widening or relocation receipt incomplete");
            int tiles=0,posts=0;
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) {
                if(h.getBlockState(new BlockPos(x,0,z)).is(Blocks.OAK_SLAB)) {
                    tiles++; h.assertTrue(h.getBlockState(new BlockPos(x,1,z)).isAir(),"widened road has blocked headroom");
                    h.assertTrue(h.getBlockState(new BlockPos(x,0,z)).getValue(net.minecraft.world.level.block.SlabBlock.TYPE)==net.minecraft.world.level.block.state.properties.SlabType.BOTTOM,"widening made a top slab");
                }
                if(h.getBlockState(new BlockPos(x,1,z)).is(Blocks.OAK_FENCE)) { posts++; h.assertBlockPresent(Blocks.TORCH,new BlockPos(x,2,z)); }
            }
            for(int x=4;x<=6;x++) for(int z:new int[]{5,6}) h.assertBlockPresent(Blocks.OAK_SLAB,new BlockPos(x,0,z));
            h.assertTrue(tiles+count(name,Items.OAK_SLAB)==40,"widening duplicated or lost slabs");
            h.assertTrue(posts==1 && count(name,Items.OAK_FENCE)==1 && count(name,Items.TORCH)==5,
                "post relocation materials: posts="+posts+", fences="+count(name,Items.OAK_FENCE)+", torches="+count(name,Items.TORCH));
            h.assertTrue(h.getBlockState(new BlockPos(5,1,6)).isAir(),"old post still blocks the road");
            h.assertBlockPresent(Blocks.BRICKS,new BlockPos(4,1,7));
            h.assertBlockPresent(Blocks.WALL_TORCH,new BlockPos(4,2,6));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 10000, batch = "wide_farm")
    public static void wideRoadReroutesFarmPinchWithoutRemovingOldAccess(GameTestHelper h) {
        floor(h);
        var slab=Blocks.OAK_SLAB.defaultBlockState().setValue(net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM);
        for(int z=2;z<=6;z++) for(int y=1;y<=2;y++) h.setBlock(7,y,z,Blocks.OAK_PLANKS);
        for(int x=9;x<=11;x++) for(int z=3;z<=5;z++) h.setBlock(x,0,z,Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE,7));
        h.setBlock(10,0,2,Blocks.WATER);
        h.setBlock(12,1,3,Blocks.TORCH);
        int[][] route={{2,5},{2,6},{2,7},{3,7},{4,7},{5,7},{6,7},{7,7},{8,7},{8,6},{8,5}};
        for(var p:route) h.setBlock(p[0],0,p[1],slab);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('house',{x0="+(o.getX()+3)+",x1="+(o.getX()+7)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+6)+",floorY="+o.getY()+",wood='oak',door='west'}); memory.set('farm',{x0="+(o.getX()+9)+",x1="+(o.getX()+11)+",z0="+(o.getZ()+3)+",z1="+(o.getZ()+5)+",floorY="+o.getY()+"}); local v=settlement.get(); local nodes={};";
        for(var p:route) body+="nodes[#nodes+1]='"+(o.getX()+p[0])+","+o.getY()+","+(o.getZ()+p[1])+",oak_slab';";
        body+="v.roads.farm={id='farm',source=v.buildings.home.entrance,target={x="+(o.getX()+8)+",y="+(o.getY()+1)+",z="+(o.getZ()+4)+"},destination='farm',route=table.concat(nodes,';'),block='oak_slab',surface='boardwalk',state='complete',progress=11}; memory.set('settlement',v); local ok,reason=settlement.buildRoad('farm'); if not ok then memory.set('failure',reason) end; return ok";
        String policy=jobPolicy("wide_farm",body);
        String[] name={null};
        h.runAfterDelay(5,()->{
            for(int x=9;x<=11;x++) for(int z=3;z<=5;z++) h.setBlock(x,1,z,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,7));
            name[0]=spawn(h,new BlockPos(2,1,4),policy);
            for(ItemStack item:new ItemStack[]{new ItemStack(Items.OAK_SLAB,64),new ItemStack(Items.STONE_PICKAXE),new ItemStack(Items.STONE_SHOVEL)}) Folks.get(name[0]).getInventory().add(item);
        });
        h.succeedWhen(()->{
            h.assertTrue(name[0]!=null,"farm widening fixture pending");
            String failure=lua(name[0],"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name[0],"memory.get('done')")),"farm widening unfinished");
            h.assertTrue("true".equals(lua(name[0],"local r=settlement.get().roads.farm; return r.width==2 and r.target.z=="+(o.getZ()+6))),"farm road did not use its open edge");
            for(var p:route) h.assertBlockPresent(Blocks.OAK_SLAB,new BlockPos(p[0],0,p[1]));
            for(int x=9;x<=11;x++) for(int z=3;z<=5;z++) {
                h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(x,0,z));
                h.assertBlockProperty(new BlockPos(x,1,z),net.minecraft.world.level.block.CropBlock.AGE,7);
            }
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(7,1,4));
            int tiles=0; for(int x=0;x<16;x++) for(int z=0;z<16;z++) if(h.getBlockState(new BlockPos(x,0,z)).is(Blocks.OAK_SLAB)) tiles++;
            h.assertTrue(tiles+count(name[0],Items.OAK_SLAB)==75,"farm rerouting lost or duplicated material");
            despawn(h,name[0]);
        });
    }

    // The unchanged long approach reaches x=31: own that whole test area.
    @GameTest(template = "empty32x16", timeoutTicks = 6000, batch = "streetlights")
    public static void fenceTorchPostsKeepRoadClearAcrossReload(GameTestHelper h) {
        floor(h);
        var forced=new java.util.HashSet<net.minecraft.world.level.ChunkPos>();
        for(int x=0;x<=31;x++) for(int z=4;z<=6;z++) {
            var chunk=new net.minecraft.world.level.ChunkPos(h.absolutePos(new BlockPos(x,0,z)));
            if(forced.add(chunk)) h.getLevel().setChunkForced(chunk.x,chunk.z,true);
            if(x>=16) {
                h.setBlock(x,0,z,Blocks.STONE);
                for(int y=1;y<=5;y++) h.setBlock(x,y,z,Blocks.AIR);
            }
        }
        h.setBlock(4,1,6,Blocks.FERN);
        h.setBlock(9,1,6,Blocks.LARGE_FERN.defaultBlockState().setValue(net.minecraft.world.level.block.DoublePlantBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.LOWER));
        h.setBlock(9,2,6,Blocks.LARGE_FERN.defaultBlockState().setValue(net.minecraft.world.level.block.DoublePlantBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        for(int x=4;x<=10;x++) h.setBlock(x,0,5,Blocks.OAK_SLAB.defaultBlockState().setValue(net.minecraft.world.level.block.SlabBlock.TYPE,net.minecraft.world.level.block.state.properties.SlabType.BOTTOM));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+2)+",z0="+(o.getZ()+4)+",z1="+(o.getZ()+6)+",floorY="+o.getY()+",wood='oak',door='east'}); local value=settlement.get(); local nodes={}; for x="+(o.getX()+4)+","+(o.getX()+10)+" do nodes[#nodes+1]=string.format('%d,%d,%d,oak_slab',x,"+o.getY()+","+(o.getZ()+5)+") end; value.roads.example={id='example',source=value.buildings.home.entrance,target={x="+(o.getX()+11)+",y="+(o.getY()+1)+",z="+(o.getZ()+5)+"},destination='workshop',route=table.concat(nodes,';'),block='oak_slab',state='complete',progress=7}; memory.set('settlement',value); local ok,reason=settlement.lightRoad('example'); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(31,1,5),jobPolicy("lights",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_FENCE,3));
        Folks.get(name).getInventory().add(new ItemStack(Items.TORCH,8));
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && "true".equals(lua(name,"local s=settlement.get(); return s.streetlights and s.streetlights[1] and s.streetlights[1].state=='complete'"))) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"streetlight reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"road lighting unfinished");
            h.assertTrue("true".equals(lua(name,"settlement.get().roads.example.lit")),"road lighting was not recorded");
            int posts=0;
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) if(h.getBlockState(new BlockPos(x,1,z)).is(Blocks.OAK_FENCE)) {
                posts++; h.assertBlockPresent(Blocks.TORCH,new BlockPos(x,2,z)); h.assertTrue(z!=5,"torch post blocks the road");
            }
            h.assertTrue(posts>0 && count(name,Items.OAK_FENCE)==3-posts && count(name,Items.TORCH)==8-posts,"road lights lost or duplicated materials");
            for(int x=4;x<=10;x++) h.assertTrue(h.getBlockState(new BlockPos(x,1,5)).isAir(),"road headroom was obstructed");
            despawn(h,name);
            for(var chunk:forced) h.getLevel().setChunkForced(chunk.x,chunk.z,false);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "supplied_metals")
    public static void suppliedMetalSmeltsAndStoresAcrossReload(GameTestHelper h) {
        floor(h); h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(6,1,4,Blocks.FURNACE);
        var chest=(net.minecraft.world.level.block.entity.ChestBlockEntity)h.getBlockEntity(new BlockPos(5,1,3));
        chest.setItem(0,new ItemStack(Items.RAW_IRON,8)); chest.setItem(1,new ItemStack(Items.COAL));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('house',{wood='oak'}); memory.set('furnace',{x="+(o.getX()+6)+",y="+(o.getY()+1)+",z="+(o.getZ()+4)+"}); storage.register('metals',{x="+(o.getX()+5)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"}); local ok,reason=smeltSuppliedMetals(); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(5,1,4),jobPolicy("metals",body));
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            if(!requested[0] && "true".equals(lua(name,"local b=memory.get('metal_batch'); return b and (b.collected or 0)>0 and b.remaining>0"))) {
                requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"metal smelting reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"metal smelting unfinished");
            h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)==8,"smelting lost or duplicated ingots");
            h.assertTrue(stored(h,new BlockPos(5,1,3),Items.RAW_IRON)==0,"raw iron remains in storage");
            h.assertTrue("true".equals(lua(name,"memory.get('metal_batch')==nil")),"smelting batch did not finish");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 6000, batch = "existing_furnace_fuel")
    public static void suppliedMetalsReuseLoadedFuelWithoutSpendingWood(GameTestHelper h) {
        floor(h); h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(6,1,4,Blocks.FURNACE);
        ((Container)h.getBlockEntity(new BlockPos(5,1,3))).setItem(0,new ItemStack(Items.RAW_IRON,8));
        var furnace=(net.minecraft.world.level.block.entity.FurnaceBlockEntity)h.getBlockEntity(new BlockPos(6,1,4));
        furnace.setItem(1,new ItemStack(Items.COAL));
        var data=furnace.saveWithFullMetadata(); data.putShort("BurnTime",(short)2000); furnace.load(data);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('house',{wood='oak'}); memory.set('furnace',{x="+(o.getX()+6)+",y="+(o.getY()+1)+",z="+(o.getZ()+4)+"}); storage.register('metals',{x="+(o.getX()+5)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"}); local ok,reason=smeltSuppliedMetals(); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(5,1,4),jobPolicy("loaded_fuel",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS,6));
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"loaded furnace fuel was not reused");
            h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)==8,"loaded-fuel smelting lost or duplicated ingots");
            h.assertTrue(count(name,Items.OAK_PLANKS)==6,"smelting fetched or spent unnecessary wood fuel");
            h.assertTrue("true".equals(lua(name,"memory.get('metal_batch')==nil")),"loaded-fuel batch remained pending");
            despawn(h,name);
        });
    }

    private static void restartNative(GameTestHelper h, String name, String policy) {
        dev.monofuel.wayfolk.ReloadCoordinator.stop();
        Folks.attach(h.getLevel().getServer());
        dev.monofuel.wayfolk.ReloadCoordinator.start();
        if(!policy.isEmpty()) {
            String error=dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name,policy);
            h.assertTrue(error.isEmpty(),"cold policy restoration: "+error);
        }
    }

    @GameTest(template = "empty16", timeoutTicks = 10000, batch = "cold_metal_transfers")
    public static void coldStartupReconcilesEachMetalTransferBeforeConfirmation(GameTestHelper h) {
        floor(h); h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(6,1,4,Blocks.FURNACE);
        Container chest=(Container)h.getBlockEntity(new BlockPos(5,1,3));
        chest.setItem(0,new ItemStack(Items.RAW_IRON,8)); chest.setItem(1,new ItemStack(Items.COAL));
        BlockPos furnace=h.absolutePos(new BlockPos(6,1,4));
        String body="if not memory.get('cold_metal_ready') then memory.set('house',{wood='oak'}); "
            +chestRegistration(h,"metals",new BlockPos(5,1,3))
            +"memory.set('furnace',{x="+furnace.getX()+",y="+furnace.getY()+",z="+furnace.getZ()+"}); "
            +"memory.set('requests',{{id=7,kind='smelt_iron',status='working',sender='monofuel',delivered=0}}); memory.set('cold_metal_ready',true); end; "
            +"local ok,reason=smeltSuppliedMetals('iron_ingot',7); if not ok then memory.set('failure',reason); return false end; return true";
        String policy=jobPolicy("cold_metal",body);
        String name=spawn(h,new BlockPos(5,1,4),policy);
        java.util.Set<String> interrupted=new java.util.HashSet<>();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            String operation=lua(name,"local r=memory.get('__transfer'); return r and r.handler=='metal' and r.payload.operation or ''");
            boolean applied=switch(operation) {
                case "load" -> stored(h,new BlockPos(6,1,4),Items.RAW_IRON)>0;
                case "fuel" -> count(name,Items.COAL)==0;
                case "collect" -> count(name,Items.IRON_INGOT)>0;
                case "store" -> stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)>0;
                default -> false;
            };
            if(applied && interrupted.add(operation)) {
                restartNative(h,name,policy);
                h.assertTrue(false,"awaiting the first snapshot after cold startup");
            }
            h.assertTrue(interrupted.containsAll(java.util.Set.of("load","fuel","collect","store")),"not all metal transfer interruption points were reached");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"cold metal job unfinished");
            h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)==8,"cold recovery lost or duplicated iron");
            h.assertTrue(count(name,Items.RAW_IRON)==0 && count(name,Items.IRON_INGOT)==0,"cold recovery left owned input or output behind");
            h.assertTrue("8".equals(lua(name,"memory.get('requests')[1].delivered")),"cold recovery duplicated delivery receipts");
            h.assertTrue("true".equals(lua(name,"memory.get('__transfer')==nil and memory.get('metal_batch')==nil")),"cold transfer receipt did not finish");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 3000, batch = "cold_torch_delivery")
    public static void coldStartupReconcilesTorchDeliveryBeforeConfirmation(GameTestHelper h) {
        coldTorchDelivery(h, false);
    }

    static void coldTorchDelivery(GameTestHelper h, boolean retainedDestination) {
        floor(h);
        var destination = new BlockPos(retainedDestination ? 10 : 5, 1, 3);
        var closer = new BlockPos(4, 1, 4);
        h.setBlock(destination, Blocks.CHEST);
        if (retainedDestination) h.setBlock(closer, Blocks.CHEST);
        var absolute = h.absolutePos(destination);
        String saved = retainedDestination ? ",destination={x=" + absolute.getX() + ",y=" + absolute.getY()
            + ",z=" + absolute.getZ() + "}" : "";
        String name = spawn(h, new BlockPos(5, 1, 4), "");
        var items = Folks.get(name).getInventory();
        var named = new ItemStack(Items.TORCH, 2);
        named.setHoverName(Component.literal("Keepsake torches"));
        items.setItem(0, named.copy());
        items.setItem(1, new ItemStack(Items.TORCH, 12));
        boolean[] interrupted={false};
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            "memory.set('requests',{{id=7,kind='torches',status='queued',sender='monofuel',count=8,delivered=0" + saved + "},"
                + "{id=8,kind='craft',status='blocked',retryAt=tick+20000,retryClockTick=tick+20000,retryClock=wallClock()+1000,"
                + "outputs={{item='lantern',count=4,delivered=0,ingredientReserve={torch=4}}}}})"))
            .thenWaitUntil(()->{
                if(!interrupted[0] && stored(h,destination,Items.TORCH)==8) {
                    h.assertTrue("true".equals(lua(name,"memory.get('__transfer')~=nil")),"delivery was already confirmed before interruption");
                    interrupted[0]=true; restartNative(h,name,"");
                    h.assertTrue(false,"awaiting the first snapshot after cold startup");
                }
                String status = lua(name,"local r=(memory.get('requests') or {})[1]; return r and (r.error or r.status)");
                h.assertTrue(interrupted[0],"torch delivery interruption pending: " + status);
                h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"cold torch request did not finish");
            }).thenExecute(()->{
                h.assertTrue(stored(h,destination,Items.TORCH)==8 && count(name,Items.TORCH)==6,
                    "cold recovery changed the expected eight stored, four reserved and two named torches");
                h.assertTrue(ItemStack.matches(Folks.get(name).getInventory().getItem(0), named), "named torches changed");
                if (retainedDestination) h.assertTrue(stored(h,closer,Items.TORCH)==0,"delivery switched to the closer chest");
                h.assertTrue("8".equals(lua(name,"memory.get('requests')[1].delivered")),"cold torch receipt is incorrect");
                h.assertTrue("true".equals(lua(name,"local r=memory.get('requests'); return memory.get('__transfer')==nil and "
                    + "r[2].outputs[1].ingredientReserve.torch==4 and r[1].destination.x==" + absolute.getX()
                    + " and r[1].destination.y==" + absolute.getY() + " and r[1].destination.z==" + absolute.getZ())),
                    "cold torch receipt, destination or reserved count changed");
                System.out.println("PASS exact eight torches in the " + (retainedDestination ? "retained" : "unlabeled")
                    + " chest across a restart, with four reserved and two named torches kept");
                // Later GameTest batches share this server's loaded inventories.
                ((Container) h.getBlockEntity(destination)).clearContent();
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 10000, batch = "cold_charcoal_transfers")
    public static void coldStartupResumesCharcoalForRequestedTorches(GameTestHelper h) {
        floor(h); h.setBlock(4,1,3,Blocks.CHEST); h.setBlock(7,1,3,Blocks.CHEST);
        h.setBlock(6,1,4,Blocks.FURNACE); h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        Container wood=(Container)h.getBlockEntity(new BlockPos(4,1,3));
        wood.setItem(0,new ItemStack(Items.OAK_LOG,16)); wood.setItem(1,new ItemStack(Items.STICK,20));
        BlockPos furnace=h.absolutePos(new BlockPos(6,1,4));
        String name=spawn(h,new BlockPos(5,1,4),"");
        java.util.Set<String> interrupted=new java.util.HashSet<>();
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"wood",new BlockPos(4,1,3))+chestRegistration(h,"stone",new BlockPos(7,1,3))
            +"memory.set('house',{wood='oak'}); memory.set('furnace',{x="+furnace.getX()+",y="+furnace.getY()+",z="+furnace.getZ()+"}); "
            +"memory.set('requests',{{id=7,kind='torches',status='queued',sender='monofuel',count=16,delivered=0}})"))
            .thenWaitUntil(()->{
                String operation=lua(name,"local r=memory.get('__transfer'); return r and r.handler=='charcoal' and r.payload.operation or ''");
                boolean applied=switch(operation) {
                    case "load" -> stored(h,new BlockPos(6,1,4),Items.OAK_LOG)>0;
                    case "fuel" -> count(name,Items.STICK)==0;
                    case "collect" -> count(name,Items.CHARCOAL)>0;
                    default -> false;
                };
                if(applied && interrupted.add(operation)) {
                    restartNative(h,name,"");
                    h.assertTrue(false,"awaiting the first snapshot after cold startup");
                }
                h.assertTrue(interrupted.containsAll(java.util.Set.of("load","fuel","collect")),"charcoal transfer interruptions pending");
                h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"cold charcoal torch request unfinished");
            }).thenExecute(()->{
                h.assertTrue(stored(h,new BlockPos(7,1,3),Items.TORCH)==16 && count(name,Items.TORCH)==4,"cold charcoal recovery lost or duplicated torches");
                h.assertTrue(stored(h,new BlockPos(4,1,3),Items.OAK_LOG)==11 && stored(h,new BlockPos(4,1,3),Items.STICK)==5,"cold charcoal recovery duplicated ingredients");
                h.assertTrue("16".equals(lua(name,"memory.get('requests')[1].delivered")),"cold charcoal delivery receipt is incorrect");
                h.assertTrue("true".equals(lua(name,"memory.get('charcoal_batch')==nil and memory.get('__transfer')==nil")),"cold charcoal receipt did not finish");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 5000, batch = "loaded_charcoal_fuel")
    public static void charcoalReusesLoadedFuelWithoutSpendingWorkingSticks(GameTestHelper h) {
        floor(h); h.setBlock(7,1,7,Blocks.CRAFTING_TABLE); h.setBlock(11,1,7,Blocks.CRAFTING_TABLE);
        String[] names=new String[3];
        for(int scenario=0;scenario<3;scenario++) {
            int x=6+4*scenario;
            h.setBlock(x,1,4,Blocks.FURNACE);
            var container=(net.minecraft.world.level.block.entity.FurnaceBlockEntity)h.getBlockEntity(new BlockPos(x,1,4));
            if(scenario==0) container.setItem(1,new ItemStack(Items.COAL));
            else if(scenario==1) {
                var data=container.saveWithFullMetadata(); data.putShort("BurnTime",(short)800); container.load(data);
            } else container.setItem(1,new ItemStack(Items.STICK));
            BlockPos furnace=h.absolutePos(new BlockPos(x,1,4));
            names[scenario]=spawn(h,new BlockPos(x-1,1,4),jobPolicy("loaded_charcoal",
                "memory.set('house',{wood='oak'}); memory.set('furnace',{x="+furnace.getX()+",y="+furnace.getY()+",z="+furnace.getZ()+"}); local ok,reason=makeTorches(8); if not ok then memory.set('failure',reason); return false end; return true"));
            Folks.get(names[scenario]).getInventory().add(new ItemStack(Items.OAK_LOG,2));
            Folks.get(names[scenario]).getInventory().add(new ItemStack(Items.STICK,scenario==2?5:4));
        }
        h.succeedWhen(()->{
            for(int scenario=0;scenario<3;scenario++) {
                String name=names[scenario];
                String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail("scenario "+scenario+": "+failure);
                h.assertTrue("true".equals(lua(name,"memory.get('done')")),"charcoal fuel scenario "+scenario+" unfinished");
                h.assertTrue(count(name,Items.TORCH)==8 && count(name,Items.STICK)==(scenario==2?0:2),"charcoal fuel scenario "+scenario+" spent incorrect sticks");
                h.assertTrue(count(name,Items.OAK_LOG)==0 && count(name,Items.CHARCOAL)==0,"charcoal production used incorrect quantities");
                h.assertTrue("true".equals(lua(name,"memory.get('charcoal_batch')==nil")),"loaded charcoal batch did not finish");
            }
            for(String name:names) despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 7000, batch = "iron_after_owned_charcoal")
    public static void ironRequestFinishesOwnedCharcoalBeforeUsingTheFurnace(GameTestHelper h) {
        floor(h); h.setBlock(4,1,3,Blocks.CHEST); h.setBlock(8,1,3,Blocks.CHEST);
        h.setBlock(6,1,4,Blocks.FURNACE);
        ((Container)h.getBlockEntity(new BlockPos(4,1,3))).setItem(0,new ItemStack(Items.STICK,4));
        Container metals=(Container)h.getBlockEntity(new BlockPos(8,1,3));
        metals.setItem(0,new ItemStack(Items.RAW_IRON,4)); metals.setItem(1,new ItemStack(Items.COAL));
        ((Container)h.getBlockEntity(new BlockPos(6,1,4))).setItem(0,new ItemStack(Items.OAK_LOG,2));
        BlockPos furnace=h.absolutePos(new BlockPos(6,1,4));
        String name=spawn(h,new BlockPos(5,1,4),"");
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"wood",new BlockPos(4,1,3))+chestRegistration(h,"metals",new BlockPos(8,1,3))
            +"memory.set('house',{wood='oak'}); local f={x="+furnace.getX()+",y="+furnace.getY()+",z="+furnace.getZ()+"}; memory.set('furnace',f); "
            +"memory.set('charcoal_batch',{furnace=f,input='oak_log',remaining=2,inputRemaining=0,fuel='stick',fuelRemaining=4}); "
            +"memory.set('requests',{{id=7,kind='smelt_iron',status='queued',sender='monofuel',delivered=0}})"))
            .thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"iron request did not finish its owned furnace prerequisite"))
            .thenExecute(()->{
                h.assertTrue(stored(h,new BlockPos(8,1,3),Items.IRON_INGOT)==4 && stored(h,new BlockPos(8,1,3),Items.RAW_IRON)==0,"iron prerequisite lost or duplicated metal");
                h.assertTrue(count(name,Items.CHARCOAL)==2 && stored(h,new BlockPos(4,1,3),Items.STICK)==0,"owned charcoal was lost or duplicated");
                h.assertTrue("4".equals(lua(name,"memory.get('requests')[1].delivered")),"iron prerequisite delivery receipt is incorrect");
                h.assertTrue("true".equals(lua(name,"memory.get('charcoal_batch')==nil and memory.get('metal_batch')==nil")),"finished furnace prerequisite kept its receipt");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "requested_cane")
    public static void requestedSugarCanePlantsLoadedSuppliesAcrossReload(GameTestHelper h) {
        floor(h); h.setBlock(5,1,3,Blocks.CHEST);
        var supplies=(net.minecraft.world.level.block.entity.ChestBlockEntity)h.getBlockEntity(new BlockPos(5,1,3));
        supplies.setItem(0,new ItemStack(Items.SUGAR_CANE,3));
        supplies.setItem(1,new ItemStack(Items.BUCKET)); supplies.setItem(2,new ItemStack(Items.SAND,20));
        supplies.setCustomName(net.minecraft.network.chat.Component.literal("monofuel's stuff"));
        h.setBlock(9,0,6,Blocks.WATER);
        h.setBlock(10,-1,6,Blocks.STONE); h.setBlock(10,0,6,Blocks.SAND);
        h.setBlock(9,0,7,Blocks.GRASS_BLOCK); h.setBlock(9,0,5,Blocks.DIRT);
        h.setBlock(8,0,6,Blocks.FARMLAND);
        // The sealed arena has no sky light. Vanilla crops need light 8 to
        // survive the shape update from the farmland hydrating on a random tick.
        h.setBlock(7,0,6,Blocks.GLOWSTONE);
        h.setBlock(10,1,6,Blocks.SNOW);
        h.setBlock(9,1,7,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,5));
        h.setBlock(13,1,6,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,8));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String name=spawn(h,new BlockPos(5,1,4),normalPolicy("wait") + """
            local normalUpdate=update
            local pending
            agentTurn=function(key,_,_,actions)
              assert(actions.plant_sugar_cane)
              pending=key
              return true
            end
            function update()
              if pending then
                local key=pending;pending=nil
                on_agent_action(key,'plant_sugar_cane',{})
                on_agent_reply(key,{text=''})
              end
              return normalUpdate()
            end
            """);
        var server = h.getLevel().getServer();
        var owner = new net.minecraft.server.level.ServerPlayer(server, h.getLevel(),
            new com.mojang.authlib.GameProfile(java.util.UUID.randomUUID(), "CaneBudget"));
        server.getPlayerList().placeNewPlayer(new dev.monofuel.wayfolk.FolkConnection(), owner);
        var ownerPosition = h.absoluteVec(new Vec3(5.5, 1, 4.5));
        owner.teleportTo(h.getLevel(), ownerPosition.x, ownerPosition.y, ownerPosition.z, 0, 0);
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence()
            .thenWaitUntil(()->h.assertTrue(h.getLevel().getRawBrightness(h.absolutePos(new BlockPos(8,1,6)),0)>=8,"farm lighting is not ready"))
            .thenExecute(()->h.setBlock(8,1,6,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,4)))
            .thenExecuteAfter(2,()->{
                lua(name,
                    "memory.set('farm',{x0="+(o.getX()+8)+",x1="+(o.getX()+8)+",z0="+(o.getZ()+6)+",z1="+(o.getZ()+6)+",floorY="+o.getY()+"}); "
                    +"local v=settlement.get(); v.roads.protected={id='protected',route='"+(o.getX()+9)+","+o.getY()+","+(o.getZ()+5)+",dirt_path',block='dirt_path',state='planned'}; memory.set('settlement',v); "
                    +"memory.set('capability_requests',{{sender='CaneBudget',text='could we plant the sugar cane?',status='missing'}})");
                server.getCommands().performPrefixedCommand(owner.createCommandSourceStack(),
                    "tell " + name + " could we plant the sugar cane?");
            })
            .thenWaitUntil(()->{
                if(!requested[0] && (h.getBlockState(new BlockPos(10,1,6)).is(Blocks.SUGAR_CANE) || h.getBlockState(new BlockPos(9,1,7)).is(Blocks.SUGAR_CANE))) {
                    requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
                }
                h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"cane reload pending");
                h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"sugar-cane request did not finish");
            }).thenExecute(()->{
                h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(10,1,6));
                h.assertBlockPresent(Blocks.SUGAR_CANE,new BlockPos(9,1,7));
                h.assertBlockPresent(Blocks.SAND,new BlockPos(10,0,6));
                h.assertBlockPresent(Blocks.GRASS_BLOCK,new BlockPos(9,0,7));
                h.assertBlockPresent(Blocks.WATER,new BlockPos(9,0,6));
                h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(8,0,6));
                h.assertBlockPresent(Blocks.WHEAT,new BlockPos(8,1,6));
                h.assertBlockPresent(Blocks.DIRT,new BlockPos(9,0,5));
                h.assertTrue(!h.getBlockState(new BlockPos(9,1,5)).is(Blocks.SUGAR_CANE),"cane occupied the reserved road");
                h.assertTrue(h.getBlockState(new BlockPos(13,1,6)).getValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS)==8,"cleared unrelated snow");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.SUGAR_CANE)+count(name,Items.SUGAR_CANE)==1,"planting lost or duplicated cane");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.BUCKET)==1 && stored(h,new BlockPos(5,1,3),Items.SAND)==20,"planting spent unnecessary bucket or sand");
                h.assertTrue(supplies.getName().getString().equals("monofuel's stuff"),"planting renamed the source chest");
                h.assertTrue("2".equals(lua(name,"memory.get('requests')[1].planted")),"planting receipt is incorrect");
                h.assertTrue("done".equals(lua(name,"memory.get('capability_requests')[1].status")),"planting capability gap was not resolved");
                h.assertTrue("true".equals(lua(name,"local p=memory.get('sugar_cane_patch'); assert(p.state=='planted'); local c=p.cells[1]; return settlement.protected({x0=c.x,x1=c.x,z0=c.z,z1=c.z})")),"new crop patch is not protected");
                server.getPlayerList().remove(owner);
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "requested_pickaxe")
    public static void requestedIronPickaxeUsesSharedIngotsAndRecoversDelivery(GameTestHelper h) {
        floor(h);
        h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(7,1,3,Blocks.CHEST);
        h.setBlock(9,1,3,Blocks.CHEST); h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        Container metals=(Container)h.getBlockEntity(new BlockPos(5,1,3));
        Container wood=(Container)h.getBlockEntity(new BlockPos(7,1,3));
        Container tools=(Container)h.getBlockEntity(new BlockPos(9,1,3));
        metals.setItem(0,new ItemStack(Items.IRON_INGOT,2)); metals.setItem(1,new ItemStack(Items.RAW_IRON,8));
        wood.setItem(0,new ItemStack(Items.STICK,4));
        for(int slot=0;slot<tools.getContainerSize();slot++) tools.setItem(slot,new ItemStack(Items.DIRT,64));
        String name=spawn(h,new BlockPos(5,1,4),"");
        var kit=new ItemStack(Items.IRON_PICKAXE); kit.setDamageValue(73);
        Folks.get(name).getInventory().setItem(0,kit);
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"metals",new BlockPos(5,1,3))+chestRegistration(h,"wood",new BlockPos(7,1,3))+chestRegistration(h,"tools",new BlockPos(9,1,3))
            +"memory.set('requests',{{id=6,kind='smelt_iron',status='working',sender='monofuel',delivered=0}}); memory.set('request_sequence',6); "
            +"memory.set('capability_requests',{{sender='monofuel',text='would you kindly make me an iron pickaxe?',status='missing'}}); "
            +"decide=function(key) captured=key; return true end; on_chat(42,'monofuel','would you kindly make me an iron pickaxe?'); on_decision(captured,'task'); on_decision(captured,'craft_iron_pickaxe')"))
            .thenWaitUntil(()->h.assertTrue("blocked".equals(lua(name,"memory.get('requests')[2].status")),"missing ingots did not block the request"))
            .thenExecute(()->{
                h.assertTrue(count(name,Items.IRON_PICKAXE)==1 && stored(h,new BlockPos(7,1,3),Items.STICK)==4,"missing ingredients spent supplies or fabricated a tool");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)+count(name,Items.IRON_INGOT)==2,"missing ingredients lost iron");
                metals.setItem(0,new ItemStack(Items.IRON_INGOT,4));
                lua(name,"local r=memory.get('requests'); r[1].status='blocked'; r[1].retryAt=1000000; r[1].blockedAt=0; r[2].retryAt=0; memory.set('requests',r)");
            })
            .thenWaitUntil(()->{
                h.assertTrue(count(name,Items.IRON_PICKAXE)==2,"pickaxe was not crafted from supplied ingots");
                h.assertTrue("blocked".equals(lua(name,"memory.get('requests')[2].status")),"full Tools storage did not block delivery");
            })
            .thenExecute(()->restartNative(h,name,""))
            .thenExecuteAfter(2,()->{
                tools.setItem(0,ItemStack.EMPTY);
                lua(name,"local r=memory.get('requests'); r[2].retryAt=0; memory.set('requests',r)");
            })
            .thenWaitUntil(()->h.assertTrue(stored(h,new BlockPos(9,1,3),Items.IRON_PICKAXE)==1,"pickaxe delivery pending"))
            .thenExecute(()->{
                h.assertTrue("true".equals(lua(name,"memory.get('__transfer')~=nil")),"pickaxe delivery was already confirmed before interruption");
                restartNative(h,name,"");
            })
            .thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"memory.get('requests')[2].status")),"cold pickaxe request did not finish"))
            .thenExecute(()->{
                h.assertTrue(stored(h,new BlockPos(9,1,3),Items.IRON_PICKAXE)==1 && count(name,Items.IRON_PICKAXE)==1,"pickaxe recovery lost or duplicated a tool");
                h.assertTrue(tools.getItem(0).getDamageValue()==0,"delivered the working kit instead of the new pickaxe");
                boolean keptKit=false;
                for(var item:Folks.get(name).getInventory().items) if(item.is(Items.IRON_PICKAXE) && item.getDamageValue()==73) keptKit=true;
                h.assertTrue(keptKit,"request replaced the bot's existing working tool");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)+count(name,Items.IRON_INGOT)==3,"pickaxe did not cost exactly three ingots");
                h.assertTrue(stored(h,new BlockPos(7,1,3),Items.STICK)+count(name,Items.STICK)==2,"pickaxe did not cost exactly two sticks");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.RAW_IRON)==8,"pickaxe waited for or consumed raw iron");
                h.assertTrue("1".equals(lua(name,"memory.get('requests')[2].delivered")),"pickaxe delivery receipt is incorrect");
                h.assertTrue("done".equals(lua(name,"memory.get('capability_requests')[1].status")),"implemented capability gap was not resolved");
                h.assertTrue("true".equals(lua(name,"memory.get('__transfer')==nil")),"pickaxe delivery retained its receipt");
                despawn(h,name);
            }).thenSucceed();
    }

    private static String craftRequest(String text, String items) {
        return "local said=say; say=function(m) lastSaid=m; said(m) end; decide=function(key) captured=key; return true end; "
            + "on_chat(42,'monofuel','" + text + "'); on_decision(captured,'task'); on_decision(captured,'craft_items',{items={" + items + "}})";
    }

    @GameTest(template = "empty16", timeoutTicks = 5000, batch = "ordinary_quantity_crafting")
    public static void ordinaryTwoIronHoesUseLiveRecipesWithoutLearningRoutine(GameTestHelper h) {
        floor(h);
        BlockPos metalsAt=new BlockPos(5,1,3),woodAt=new BlockPos(7,1,3),toolsAt=new BlockPos(9,1,3);
        for(BlockPos at:new BlockPos[]{metalsAt,woodAt,toolsAt}) h.setBlock(at,Blocks.CHEST);
        h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        Container metals=(Container)h.getBlockEntity(metalsAt),wood=(Container)h.getBlockEntity(woodAt),tools=(Container)h.getBlockEntity(toolsAt);
        metals.setItem(0,new ItemStack(Items.IRON_INGOT,14)); wood.setItem(0,new ItemStack(Items.STICK,4));
        String name=spawn(h,new BlockPos(5,1,4),"");
        var own=new ItemStack(Items.IRON_HOE); own.setDamageValue(45); own.setHoverName(net.minecraft.network.chat.Component.literal("Working hoe"));
        Folks.get(name).getInventory().setItem(0,own);
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"metals",metalsAt)+chestRegistration(h,"wood",woodAt)+chestRegistration(h,"tools",toolsAt)
            +craftRequest("please make two iron hoes","{item='iron_hoe',count=2}")))
            .thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"ordinary hoes not delivered"))
            .thenExecute(()->{
                h.assertTrue(stored(h,toolsAt,Items.IRON_HOE)==2 && count(name,Items.IRON_HOE)==1,"ordinary order lost or duplicated hoes");
                h.assertTrue(total(h,name,Items.IRON_INGOT,metalsAt)==10 && total(h,name,Items.STICK,woodAt)==0,"wrong recipe materials");
                for(int i=0;i<tools.getContainerSize();i++) if(tools.getItem(i).is(Items.IRON_HOE)) h.assertTrue(tools.getItem(i).getDamageValue()==0 && !tools.getItem(i).hasCustomHoverName(),"delivered the working hoe");
                h.assertTrue("true".equals(lua(name,"memory.get('craft_skills')==nil and memory.get('__transfer')==nil")),"ordinary crafting required or created a routine");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=5000,batch="ordinary_quantity_crafting")
    public static void ordinaryEightTorchesUseGenericRecipeAndRetainWorkingSupply(GameTestHelper h) {
        floor(h);
        BlockPos metalsAt=new BlockPos(5,1,3),woodAt=new BlockPos(7,1,3),stoneAt=new BlockPos(9,1,3);
        for(BlockPos at:new BlockPos[]{metalsAt,woodAt,stoneAt}) h.setBlock(at,Blocks.CHEST);
        ((Container)h.getBlockEntity(metalsAt)).setItem(0,new ItemStack(Items.COAL,2));
        ((Container)h.getBlockEntity(woodAt)).setItem(0,new ItemStack(Items.STICK,2));
        String name=spawn(h,new BlockPos(5,1,4),"");
        Folks.get(name).getInventory().setItem(0,new ItemStack(Items.TORCH,4));
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"metals",metalsAt)+chestRegistration(h,"wood",woodAt)+chestRegistration(h,"stone",stoneAt)
            +craftRequest("please craft eight torches","{item='torch',count=8}")))
            .thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"ordinary torches were not crafted and delivered"))
            .thenExecute(()->{
                h.assertTrue(stored(h,stoneAt,Items.TORCH)==8 && count(name,Items.TORCH)==4,"generic crafting moved the bot's working torches or duplicated output");
                h.assertTrue(total(h,name,Items.COAL,metalsAt)==0 && total(h,name,Items.STICK,woodAt)==0,"wrong torch recipe material consumption");
                h.assertTrue("craft".equals(lua(name,"memory.get('requests')[1].kind")),"ordinary crafting fell back to the legacy torch job");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template="empty16",timeoutTicks=8000,batch="normal_second_farm")
    public static void normalUpkeepAddsProductivePlotWithoutMovingConstrainedFarm(GameTestHelper h) {
        floor(h);
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) {
            h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
            h.setBlock(x,6,z,Blocks.GLOWSTONE);
        }
        BlockPos suppliesAt=new BlockPos(3,1,3); h.setBlock(suppliesAt,Blocks.CHEST);
        Container supplies=(Container)h.getBlockEntity(suppliesAt);
        supplies.setItem(0,new ItemStack(Items.WHEAT_SEEDS,64));
        for(BlockPos at:new BlockPos[]{new BlockPos(3,1,5),new BlockPos(5,1,3),new BlockPos(5,1,5),new BlockPos(3,1,7),new BlockPos(5,1,7)}) h.setBlock(at,Blocks.CHEST);
        ((Container)h.getBlockEntity(new BlockPos(3,1,5))).setItem(0,new ItemStack(Items.OAK_LOG,16));
        ((Container)h.getBlockEntity(new BlockPos(5,1,3))).setItem(0,new ItemStack(Items.TORCH,32));
        ((Container)h.getBlockEntity(new BlockPos(3,1,7))).setItem(0,new ItemStack(Items.COAL,8));
        Container tools=(Container)h.getBlockEntity(new BlockPos(5,1,5));
        var freshTools=new net.minecraft.world.item.Item[]{Items.STONE_AXE,Items.STONE_PICKAXE,Items.STONE_HOE,Items.STONE_SHOVEL};
        for(int i=0;i<freshTools.length;i++) for(int spare=0;spare<2;spare++) tools.setItem(i*2+spare,new ItemStack(freshTools[i]));
        for(int x=9;x<=11;x++) for(int z=3;z<=5;z++) {
            h.setBlock(x,0,z,Blocks.FARMLAND);
            h.setBlock(x,1,z,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,4));
        }
        for(int x=8;x<=12;x++) { h.setBlock(x,0,2,Blocks.DIRT_PATH); h.setBlock(x,0,6,Blocks.DIRT_PATH); }
        for(int z=2;z<=6;z++) { h.setBlock(8,0,z,Blocks.DIRT_PATH); h.setBlock(12,0,z,Blocks.DIRT_PATH); }
        h.setBlock(12,0,9,Blocks.WATER);
        BlockPos o=h.absolutePos(BlockPos.ZERO);
        var roadNodes=new java.util.ArrayList<String>();
        for(int x=8;x<=12;x++) for(int z:new int[]{2,6}) roadNodes.add((o.getX()+x)+","+o.getY()+","+(o.getZ()+z)+",dirt_path");
        for(int z=2;z<=6;z++) for(int x:new int[]{8,12}) roadNodes.add((o.getX()+x)+","+o.getY()+","+(o.getZ()+z)+",dirt_path");
        String route=String.join(";",roadNodes);
        String name=spawn(h,new BlockPos(4,1,4),normalPolicy("expand_farm"));
        Folks.get(name).getInventory().setItem(0,new ItemStack(Items.STONE_HOE));
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            "memory.set('house',{x0="+(o.getX()+1)+",x1="+(o.getX()+7)+",z0="+(o.getZ()+1)+",z1="+(o.getZ()+7)+",floorY="+o.getY()+",wood='oak'}); "
            +chestRegistration(h,"food",suppliesAt)+chestRegistration(h,"wood",new BlockPos(3,1,5))+chestRegistration(h,"stone",new BlockPos(5,1,3))
            +chestRegistration(h,"tools",new BlockPos(5,1,5))+chestRegistration(h,"metals",new BlockPos(3,1,7))+chestRegistration(h,"inbox",new BlockPos(5,1,7))
            +"memory.set('farm',{x0="+(o.getX()+9)+",x1="+(o.getX()+11)+",z0="+(o.getZ()+3)+",z1="+(o.getZ()+5)+",floorY="+o.getY()+"}); "
            +"local v=settlement.get(); v.roads.field={id='field',destination='farm',route='"+route+"',state='complete',width=2,lit=true,progress="+roadNodes.size()+"}; memory.set('settlement',v); "
            +"memory.set('storage_labeled',true); memory.set('storage_label_style','wall'); memory.set('job','homestead'); "
            +"decide=function(key,instructions,options) if key:match('^homestead_plan:') then on_decision(key,options.expand_farm and 'expand_farm' or next(options)); return true end return false end"))
            .thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"local p=memory.get('farm_plots'); return p~=nil and #p==1 and p[1].state=='complete'")),"normal dispatcher has not completed the second plot"))
            .thenExecute(()->{
                int crops=0; for(int x=0;x<16;x++) for(int z=0;z<16;z++) if(h.getBlockState(new BlockPos(x,1,z)).is(Blocks.WHEAT)) crops++;
                h.assertTrue(crops==18,"second plot did not produce nine actual new wheat plants");
                for(int x=9;x<=11;x++) for(int z=3;z<=5;z++) { h.assertBlockPresent(Blocks.WHEAT,new BlockPos(x,1,z)); h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(x,0,z)); }
                for(int x=8;x<=12;x++) { h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(x,0,2)); h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(x,0,6)); }
                h.assertBlockPresent(Blocks.WATER,new BlockPos(12,0,9));
                h.assertTrue(total(h,name,Items.WHEAT_SEEDS,suppliesAt)==55,"second plot lost or duplicated seeds");
                despawn(h,name);
            }).thenSucceed();
    }

    private static int total(GameTestHelper h, String name, Item item, BlockPos... chests) {
        int n = count(name, item);
        for (BlockPos chest : chests) n += stored(h, chest, item);
        return n;
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, batch = "requested_crafting")
    public static void requestedCompassAndClockCraftFromSharedSuppliesAcrossRestart(GameTestHelper h) {
        floor(h);
        BlockPos metalsAt = new BlockPos(5,1,3), toolsAt = new BlockPos(9,1,3), sharedAt = new BlockPos(11,1,3);
        h.setBlock(metalsAt,Blocks.CHEST); h.setBlock(toolsAt,Blocks.CHEST); h.setBlock(sharedAt,Blocks.CHEST);
        h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        Container metals=(Container)h.getBlockEntity(metalsAt);
        Container tools=(Container)h.getBlockEntity(toolsAt);
        Container shared=(Container)h.getBlockEntity(sharedAt);
        metals.setItem(0,new ItemStack(Items.IRON_INGOT,3)); metals.setItem(1,new ItemStack(Items.GOLD_INGOT,3));
        metals.setItem(2,new ItemStack(Items.RAW_GOLD,8));
        shared.setItem(0,new ItemStack(Items.REDSTONE,2));
        for(int slot=0;slot<tools.getContainerSize();slot++) tools.setItem(slot,new ItemStack(Items.DIRT,64));
        String name=spawn(h,new BlockPos(5,1,4),"");
        var kit=new ItemStack(Items.COMPASS); kit.setHoverName(net.minecraft.network.chat.Component.literal("Kev's compass"));
        Folks.get(name).getInventory().setItem(0,kit);
        Folks.get(name).getInventory().setItem(1,new ItemStack(Items.TORCH,4));
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"metals",metalsAt)+chestRegistration(h,"tools",toolsAt)
            +"memory.set('capability_requests',{{sender='monofuel',text='could you make me a compass and a clock?',status='missing'}}); "
            +craftRequest("could you make me a compass and a clock?","{item='compass',count=1},{item='clock',count=1}")))
            .thenWaitUntil(()->h.assertTrue("blocked".equals(lua(name,"memory.get('requests')[1].status")),"missing ingots did not block the request"))
            .thenExecute(()->{
                h.assertTrue(count(name,Items.COMPASS)==1 && count(name,Items.CLOCK)==0,"missing ingredients fabricated an output");
                h.assertTrue(total(h,name,Items.IRON_INGOT,metalsAt,sharedAt)==3 && total(h,name,Items.GOLD_INGOT,metalsAt,sharedAt)==3
                    && total(h,name,Items.REDSTONE,metalsAt,sharedAt)==2,"missing ingredients spent supplies");
                String said=lua(name,"lastSaid");
                h.assertTrue(said.contains("iron ingot ×1") && said.contains("gold ingot ×1") && !said.contains("torch"),"missing ingredients were not explained: "+said);
                shared.setItem(1,new ItemStack(Items.IRON_INGOT)); shared.setItem(2,new ItemStack(Items.GOLD_INGOT));
                lua(name,"local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r)");
            })
            .thenWaitUntil(()->{
                h.assertTrue(count(name,Items.COMPASS)==2 && count(name,Items.CLOCK)==1,"outputs were not crafted from shared supplies");
                h.assertTrue("blocked".equals(lua(name,"memory.get('requests')[1].status")),"full Tools storage did not block delivery");
            })
            .thenExecute(()->restartNative(h,name,""))
            .thenExecuteAfter(2,()->{
                tools.setItem(0,ItemStack.EMPTY); tools.setItem(1,ItemStack.EMPTY);
                lua(name,"local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r)");
            })
            .thenWaitUntil(()->h.assertTrue(stored(h,toolsAt,Items.COMPASS)+stored(h,toolsAt,Items.CLOCK)>0,"crafted delivery pending"))
            .thenExecute(()->restartNative(h,name,""))
            .thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"cold crafting request did not finish"))
            .thenExecute(()->{
                h.assertTrue(stored(h,toolsAt,Items.COMPASS)==1 && stored(h,toolsAt,Items.CLOCK)==1,"outputs were lost or duplicated");
                for(int slot=0;slot<tools.getContainerSize();slot++) {
                    h.assertTrue(!tools.getItem(slot).is(Items.COMPASS) || !tools.getItem(slot).hasCustomHoverName(),"delivered the bot's own compass");
                }
                boolean keptKit=false;
                for(var item:Folks.get(name).getInventory().items) if(item.is(Items.COMPASS) && item.hasCustomHoverName()) keptKit=true;
                h.assertTrue(keptKit && count(name,Items.COMPASS)==1 && count(name,Items.CLOCK)==0,"request replaced the bot's own compass");
                h.assertTrue(total(h,name,Items.IRON_INGOT,metalsAt,sharedAt)==0 && total(h,name,Items.GOLD_INGOT,metalsAt,sharedAt)==0
                    && total(h,name,Items.REDSTONE,metalsAt,sharedAt)==0,"outputs did not cost exactly four iron, four gold and two redstone");
                h.assertTrue(stored(h,metalsAt,Items.RAW_GOLD)==8,"request consumed or smelted raw gold");
                h.assertTrue(count(name,Items.TORCH)==4 && total(h,name,Items.TORCH,metalsAt,toolsAt,sharedAt)==4,"request made or spent torches");
                h.assertTrue("1,1".equals(lua(name,"local o=memory.get('requests')[1].outputs; return o[1].delivered..','..o[2].delivered")),"delivery receipts are incorrect");
                h.assertTrue("done".equals(lua(name,"memory.get('capability_requests')[1].status")),"crafting capability gap was not resolved");
                h.assertTrue("true".equals(lua(name,"memory.get('__transfer')==nil")),"delivery retained its receipt");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 4000, batch = "requested_crafting_remainders")
    public static void requestedCakeReturnsCraftingContainers(GameTestHelper h) {
        floor(h);
        BlockPos sharedAt = new BlockPos(5,1,3), inboxAt = new BlockPos(9,1,3);
        h.setBlock(sharedAt,Blocks.CHEST); h.setBlock(inboxAt,Blocks.CHEST); h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        Container shared=(Container)h.getBlockEntity(sharedAt);
        shared.setItem(0,new ItemStack(Items.MILK_BUCKET)); shared.setItem(1,new ItemStack(Items.MILK_BUCKET));
        shared.setItem(2,new ItemStack(Items.MILK_BUCKET)); shared.setItem(3,new ItemStack(Items.SUGAR,2));
        shared.setItem(4,new ItemStack(Items.EGG)); shared.setItem(5,new ItemStack(Items.WHEAT,3));
        String name=spawn(h,new BlockPos(5,1,4),"");
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"inbox",inboxAt)
            +craftRequest("please bake a cake","{item='cake',count=1}")))
            .thenWaitUntil(()->h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"cake request did not finish"))
            .thenExecute(()->{
                h.assertTrue(stored(h,inboxAt,Items.CAKE)==1,"cake was not delivered to the Drop Off chest");
                h.assertTrue(total(h,name,Items.BUCKET,sharedAt,inboxAt)==3,"crafting did not return the milk buckets' containers");
                h.assertTrue(total(h,name,Items.MILK_BUCKET,sharedAt,inboxAt)==0 && total(h,name,Items.SUGAR,sharedAt,inboxAt)==0
                    && total(h,name,Items.EGG,sharedAt,inboxAt)==0 && total(h,name,Items.WHEAT,sharedAt,inboxAt)==0,"cake did not consume its recipe");
                var drops=h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,
                    new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,0,0)),h.absolutePos(new BlockPos(16,8,16))));
                h.assertTrue(drops.isEmpty(),"crafting dropped items on the ground");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 400, batch = "requested_crafting_space")
    public static void exactRecipeCraftRefusesWithoutSpaceOrPlannedItems(GameTestHelper h) {
        floor(h);
        h.setBlock(6,1,4,Blocks.CRAFTING_TABLE);
        String name=spawn(h,new BlockPos(5,1,4),"function update() end");
        var inventory=Folks.get(name).getInventory();
        inventory.setItem(0,new ItemStack(Items.IRON_INGOT,5)); inventory.setItem(1,new ItemStack(Items.REDSTONE,2));
        for(int slot=2;slot<36;slot++) inventory.setItem(slot,new ItemStack(Items.DIRT,64));
        String watch="local previous=on_query; on_query=function(id,r) if id==craftId then craftResult=r end; if previous then previous(id,r) end end; ";
        h.startSequence().thenExecuteAfter(2,()->lua(name,watch
            +"craftId=query.craft({recipe='minecraft:compass',output='compass',use={iron_ingot=4,redstone=1}})"))
            .thenWaitUntil(()->h.assertTrue(!"nil".equals(lua(name,"tostring(craftResult and craftResult.ok)")),"craft request pending"))
            .thenExecute(()->{
                h.assertTrue("false".equals(lua(name,"tostring(craftResult.ok)")),"craft overfilled a full inventory");
                h.assertTrue(count(name,Items.IRON_INGOT)==5 && count(name,Items.REDSTONE)==2 && count(name,Items.COMPASS)==0,"refused craft consumed ingredients");
                inventory.setItem(35,ItemStack.EMPTY);
                lua(name,"craftResult=nil; craftId=query.craft({recipe='minecraft:compass',output='compass',use={iron_ingot=3,redstone=1}})");
            })
            .thenWaitUntil(()->h.assertTrue(!"nil".equals(lua(name,"tostring(craftResult and craftResult.ok)")),"limited craft request pending"))
            .thenExecute(()->{
                h.assertTrue("false".equals(lua(name,"tostring(craftResult.ok)")),"craft exceeded its ingredient allowance");
                h.assertTrue(count(name,Items.IRON_INGOT)==5 && count(name,Items.COMPASS)==0,"over-allowance craft consumed ingredients");
                lua(name,"craftResult=nil; craftId=query.craft({recipe='minecraft:compass',output='compass',use={iron_ingot=4,redstone=1}})");
            })
            .thenWaitUntil(()->h.assertTrue("true".equals(lua(name,"tostring(craftResult and craftResult.ok)")),"exact craft did not finish"))
            .thenExecute(()->{
                h.assertTrue(count(name,Items.COMPASS)==1 && count(name,Items.IRON_INGOT)==1 && count(name,Items.REDSTONE)==1,"exact recipe consumed the wrong ingredients");
                var drops=h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.item.ItemEntity.class,
                    new net.minecraft.world.phys.AABB(h.absolutePos(new BlockPos(0,0,0)),h.absolutePos(new BlockPos(16,8,16))));
                h.assertTrue(drops.isEmpty(),"crafting dropped items on the ground");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 10000, batch = "requested_iron")
    public static void requestedIronSmeltsOnlyIronAcrossReload(GameTestHelper h) {
        floor(h); h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(6,1,4,Blocks.FURNACE);
        Container chest=(Container)h.getBlockEntity(new BlockPos(5,1,3));
        chest.setItem(0,new ItemStack(Items.RAW_IRON,9));
        chest.setItem(1,new ItemStack(Items.IRON_ORE,3));
        chest.setItem(2,new ItemStack(Items.RAW_COPPER,8));
        chest.setItem(3,new ItemStack(Items.RAW_GOLD,8));
        chest.setItem(4,new ItemStack(Items.COAL,4));
        BlockPos furnace=h.absolutePos(new BlockPos(6,1,4));
        String name=spawn(h,new BlockPos(5,1,4),"");
        boolean[] requested={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"metals",new BlockPos(5,1,3))
            +"memory.set('house',{wood='oak'}); memory.set('furnace',{x="+furnace.getX()+",y="+furnace.getY()+",z="+furnace.getZ()+"}); "
            +"decide=function(key) captured=key; return true end; on_chat(42,'monofuel','would you kindly smelt the iron'); on_decision(captured,'task'); on_decision(captured,'smelt_iron')"))
            .thenWaitUntil(()->{
                if(!requested[0] && stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)>0) {
                    requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
                }
                h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"iron request reload pending");
                h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"iron request unfinished");
            }).thenExecute(()->{
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)==12,"requested iron lost or duplicated");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.RAW_IRON)==0 && stored(h,new BlockPos(5,1,3),Items.IRON_ORE)==0,"supplied iron remains");
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.RAW_COPPER)==8 && stored(h,new BlockPos(5,1,3),Items.RAW_GOLD)==8,"iron request smelted a different metal");
                h.assertTrue("12".equals(lua(name,"memory.get('requests')[1].delivered")),"iron delivery receipt is incorrect");
                h.assertTrue("true".equals(lua(name,"memory.get('metal_batch')==nil")),"requested batch remained pending");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 10000, batch = "blocked_iron_storage")
    public static void requestedIronRetainsCollectedOutputWhenStorageIsFull(GameTestHelper h) {
        floor(h); h.setBlock(5,1,3,Blocks.CHEST); h.setBlock(6,1,4,Blocks.FURNACE);
        Container chest=(Container)h.getBlockEntity(new BlockPos(5,1,3));
        for(int slot=0;slot<chest.getContainerSize();slot++) chest.setItem(slot,new ItemStack(Items.DIRT,64));
        ((Container)h.getBlockEntity(new BlockPos(6,1,4))).setItem(1,new ItemStack(Items.COAL));
        BlockPos furnace=h.absolutePos(new BlockPos(6,1,4));
        String name=spawn(h,new BlockPos(5,1,4),"");
        Folks.get(name).getInventory().add(new ItemStack(Items.RAW_IRON,8));
        boolean[] requested={false},unblocked={false}; int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.startSequence().thenExecuteAfter(2,()->lua(name,
            chestRegistration(h,"metals",new BlockPos(5,1,3))
            +"memory.set('house',{wood='oak'}); memory.set('furnace',{x="+furnace.getX()+",y="+furnace.getY()+",z="+furnace.getZ()+"}); "
            +"decide=function(key) captured=key; return true end; on_chat(42,'monofuel','smelt the iron'); on_decision(captured,'task'); on_decision(captured,'smelt_iron')"))
            .thenWaitUntil(()->{
                if(!requested[0] && "blocked".equals(lua(name,"memory.get('requests')[1].status"))) {
                    h.assertTrue("true".equals(lua(name,"memory.get('metal_batch').collected>0")),"collected ingots have no recovery receipt");
                    h.assertTrue(count(name,Items.IRON_INGOT)>0,"blocked output was discarded");
                    requested[0]=true; dev.monofuel.wayfolk.ReloadCoordinator.request("native");
                }
                h.assertTrue(requested[0] && reloaded(h,Folks.get(name),before),"blocked iron reload pending");
                if(!unblocked[0]) {
                    chest.setItem(0,ItemStack.EMPTY);
                    lua(name,"local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r)");
                    unblocked[0]=true;
                }
                h.assertTrue("done".equals(lua(name,"memory.get('requests')[1].status")),"blocked iron did not resume");
            }).thenExecute(()->{
                h.assertTrue(stored(h,new BlockPos(5,1,3),Items.IRON_INGOT)==8,"blocked iron lost or duplicated output");
                h.assertTrue(count(name,Items.IRON_INGOT)==0 && count(name,Items.RAW_IRON)==0,"request left materials in the backpack");
                h.assertTrue("8".equals(lua(name,"memory.get('requests')[1].delivered")),"blocked delivery receipt is incorrect");
                h.assertTrue("true".equals(lua(name,"memory.get('metal_batch')==nil")),"blocked batch receipt survived completion");
                despawn(h,name);
            }).thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_roads")
    public static void boardwalkPreservesFarmAndSurvivesReload(GameTestHelper h) {
        floor(h);
        for(int x=6;x<=8;x++) for(int z=2;z<=4;z++) h.setBlock(x,0,z,Blocks.FARMLAND.defaultBlockState().setValue(net.minecraft.world.level.block.FarmBlock.MOISTURE,7));
        h.setBlock(6,0,5,Blocks.WATER);
        h.setBlock(8,1,4,Blocks.TORCH);
        h.setBlock(1,1,3,Blocks.BRICKS);
        BlockPos origin=h.absolutePos(new BlockPos(0,0,0));
        String body="decide=function(key,instructions,options,state) assert(options.boardwalk); settlement.roadDecision(key,'boardwalk'); return true end\n"
            +"memory.set('house',{x0="+origin.getX()+",x1="+(origin.getX()+2)+",z0="+(origin.getZ()+2)+",z1="+(origin.getZ()+4)+",floorY="+origin.getY()+",wood='oak',door='east'})\n"
            +"memory.set('farm',{x0="+(origin.getX()+6)+",x1="+(origin.getX()+8)+",z0="+(origin.getZ()+2)+",z1="+(origin.getZ()+4)+",floorY="+origin.getY()+"})\n"
            +"local value=settlement.get(); value.buildings.workshop={id='workshop',purpose='observed workshop',state='existing',footprint={x0="+(origin.getX()+12)+",x1="+(origin.getX()+14)+",z0="+(origin.getZ()+2)+",z1="+(origin.getZ()+4)+"},entrance={x="+(origin.getX()+11)+",y="+(origin.getY()+1)+",z="+(origin.getZ()+3)+"}}; memory.set('settlement',value)\n"
            +"local ok,reason=settlement.buildRoad('workshop'); if not ok then memory.set('failure',reason); return false end\n"
            +"value=settlement.get(); value.buildings.human_home={id='human_home',purpose='another house',state='existing',footprint={x0="+(origin.getX()+12)+",x1="+(origin.getX()+14)+",z0="+(origin.getZ()+8)+",z1="+(origin.getZ()+10)+"},entrance={x="+(origin.getX()+11)+",y="+(origin.getY()+1)+",z="+(origin.getZ()+9)+"}}; memory.set('settlement',value)\n"
            +"ok,reason=settlement.buildRoad('human_home'); if not ok then memory.set('failure',reason); return false end; return true";
        String[] name={null};
        h.runAfterDelay(5,()->{
            h.setBlock(6,1,3,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,7));
            h.setBlock(8,1,3,Blocks.WHEAT.defaultBlockState().setValue(net.minecraft.world.level.block.CropBlock.AGE,7));
            name[0]=spawn(h,new BlockPos(3,1,3),jobPolicy("roads",body));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.OAK_SLAB,64));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.STONE_PICKAXE));
            Folks.get(name[0]).getInventory().add(new ItemStack(Items.STONE_SHOVEL));
        });
        boolean[] requested={false};
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            h.assertTrue(name[0]!=null,"road fixture not started");
            String failure=lua(name[0],"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            FolkPlayer folk=Folks.get(name[0]);
            if(!requested[0] && h.getBlockState(new BlockPos(4,0,3)).is(Blocks.OAK_SLAB)) {
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"road reload pending");
            h.assertTrue("true".equals(lua(name[0],"memory.get('done')")),"road construction unfinished");
            int tiles=0;
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) if(h.getBlockState(new BlockPos(x,0,z)).is(Blocks.OAK_SLAB)) tiles++;
            h.assertTrue(tiles>16 && count(name[0],Items.OAK_SLAB)==64-tiles,"road consumed duplicate materials across reload");
            h.assertTrue("true".equals(lua(name[0],"for _,r in pairs(settlement.get().roads) do assert(r.width==2 and r.state=='complete') end; return true")),"road did not complete both lanes");
            h.assertTrue("true".equals(lua(name[0],"local expected={}; for _,r in pairs(settlement.get().roads) do for node in r.route:gmatch('[^;]+') do local x,y,z,b=node:match('(-?%d+),(-?%d+),(-?%d+),?(.*)'); assert(tonumber(y)=="+origin.getY()+"); expected[x..','..y..','..z]=true end end; return true")),"road was raised above the ground");
            for(int x=0;x<16;x++) for(int z=0;z<16;z++) {
                var state=h.getBlockState(new BlockPos(x,0,z));
                if(state.is(Blocks.OAK_SLAB)) {
                    h.assertTrue(state.getValue(net.minecraft.world.level.block.SlabBlock.TYPE)==net.minecraft.world.level.block.state.properties.SlabType.BOTTOM,"road slab was not bottom-half");
                    h.assertTrue(!Blocks.SNOW.defaultBlockState().canSurvive(h.getLevel(),h.absolutePos(new BlockPos(x,1,z))),"snow can accumulate on the road slab");
                }
            }
            int total=Integer.parseInt(lua(name[0],"local n=0; for _,r in pairs(settlement.get().roads) do n=n+r.progress end; return n"));
            h.assertTrue(total>tiles,"new road did not reuse existing road tiles");
            for(int x=6;x<=8;x++) for(int z=2;z<=4;z++) h.assertBlockPresent(Blocks.FARMLAND,new BlockPos(x,0,z));
            h.assertBlockPresent(Blocks.WHEAT,new BlockPos(6,1,3));
            h.assertBlockPresent(Blocks.WHEAT,new BlockPos(8,1,3));
            h.assertBlockPresent(Blocks.BRICKS,new BlockPos(1,1,3));
            Vec3 at=h.relativeVec(folk.position());
            h.assertTrue(Math.abs(at.x-11.5)<0.25 && Math.abs(at.z-9.5)<0.25,"road did not reach its destination");
            despawn(h,name[0]);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 20000, batch = "reload_dirt_roads")
    public static void dirtPathReusesBoardwalkAndSurvivesReload(GameTestHelper h) {
        floor(h);
        for(int x=0;x<16;x++) for(int z=0;z<16;z++) h.setBlock(x,0,z,Blocks.GRASS_BLOCK);
        for(int x=3;x<=11;x++) for(int z:new int[]{1,4}) for(int y=1;y<=2;y++) h.setBlock(x,y,z,Blocks.BEDROCK);
        h.setBlock(4,1,3,Blocks.OAK_PLANKS);
        h.setBlock(5,1,3,Blocks.OAK_PLANKS);
        h.setBlock(6,1,3,Blocks.SNOW.defaultBlockState().setValue(net.minecraft.world.level.block.SnowLayerBlock.LAYERS,7));
        h.setBlock(9,0,3,Blocks.STONE);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="decide=function(key,instructions,options,state) assert(options.boardwalk and options.dirt_path); assert(state:find('snowy cells:')); settlement.roadDecision(key,'dirt_path'); return true end\n"
            +"memory.set('house',{x0="+o.getX()+",x1="+(o.getX()+2)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+4)+",floorY="+o.getY()+",wood='oak',door='east'})\n"
            +"local value=settlement.get(); value.buildings.workshop={id='workshop',purpose='observed workshop',state='existing',footprint={x0="+(o.getX()+12)+",x1="+(o.getX()+14)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+4)+"},entrance={x="+(o.getX()+11)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"}}\n"
            +"value.roads.legacy={route='"+(o.getX()+4)+","+(o.getY()+1)+","+(o.getZ()+3)+";"+(o.getX()+5)+","+(o.getY()+1)+","+(o.getZ()+3)+"',block='oak_planks',progress=2,state='complete',destination='old connection'}; memory.set('settlement',value)\n"
            +"local ok,reason=settlement.buildRoad('workshop'); if not ok then memory.set('failure',reason); return false end; return true";
        String name=spawn(h,new BlockPos(3,1,3),jobPolicy("roads",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.WOODEN_SHOVEL));
        boolean[] requested={false};
        int before=dev.monofuel.wayfolk.ReloadCoordinator.generation();
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            FolkPlayer folk=Folks.get(name);
            if(!requested[0] && h.getBlockState(new BlockPos(6,0,3)).is(Blocks.DIRT_PATH)) {
                requested[0]=true;
                dev.monofuel.wayfolk.ReloadCoordinator.request("native");
            }
            h.assertTrue(requested[0] && reloaded(h,folk,before),"dirt path reload pending");
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"dirt path construction unfinished");
            h.assertTrue("dirt_path".equals(lua(name,"memory.get('road_surface_plan').choice")),"surface decision was not retained");
            h.assertTrue("true".equals(lua(name,"local n=0; for id,r in pairs(settlement.get().roads) do if id~='legacy' then assert(r.surface=='dirt_path' and r.state=='complete'); n=n+1 end end; return n==1")),"dirt path was not verified complete");
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(4,1,3));
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(5,1,3));
            for(int x:new int[]{6,7,8,10}) h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(x,0,3));
            h.assertBlockPresent(Blocks.STONE,new BlockPos(9,0,3));
            h.assertTrue(h.getBlockState(new BlockPos(6,1,3)).isAir(),"path snow was not cleared");
            h.assertBlockPresent(Blocks.GRASS_BLOCK,new BlockPos(7,0,5));
            h.assertTrue(count(name,Items.OAK_PLANKS)==0,"dirt path consumed or mined a boardwalk");
            Vec3 at=h.relativeVec(folk.position());
            h.assertTrue(Math.abs(at.x-11.5)<0.25 && Math.abs(at.z-3.5)<0.25,"dirt path did not reach its destination");
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "road_building")
    public static void borderingRoadDoesNotBlockBuildingResume(GameTestHelper h) {
        floor(h);
        for(int x=5;x<=9;x++) for(int z=5;z<=9;z++) {
            h.setBlock(x,4,z,Blocks.OAK_PLANKS);
            if(x==5 || x==9 || z==5 || z==9) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        }
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING,net.minecraft.core.Direction.EAST);
        h.setBlock(5,1,7,door);
        h.setBlock(5,2,7,door.setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.DOUBLE_BLOCK_HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        h.setBlock(4,1,5,Blocks.OAK_PLANKS);
        h.setBlock(4,1,6,Blocks.OAK_PLANKS);
        h.setBlock(4,0,8,Blocks.DIRT_PATH);
        h.setBlock(6,1,6,Blocks.CRAFTING_TABLE);
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String name=spawn(h,new BlockPos(7,1,7),taskPolicy(
            "local plan=housePlan("+(o.getX()+5)+","+(o.getZ()+5)+","+(o.getX()+9)+","+(o.getZ()+9)+","+o.getY()+",'oak','west')\n"
            +"local value=settlement.get(); local entry={id='workshop',purpose='workshop',state='shell',plan=plan,footprint=plan,entrance={x="+(o.getX()+4)+",y="+(o.getY()+1)+",z="+(o.getZ()+7)+"},furniture={{x="+(o.getX()+6)+",y="+(o.getY()+1)+",z="+(o.getZ()+6)+",item='crafting_table'}}}; value.buildings.workshop=entry\n"
            +"value.roads.example={route='"+(o.getX()+4)+","+(o.getY()+1)+","+(o.getZ()+5)+";"+(o.getX()+4)+","+(o.getY()+1)+","+(o.getZ()+6)+";"+(o.getX()+4)+","+o.getY()+","+(o.getZ()+8)+",dirt_path',block='oak_planks',progress=3,state='complete',destination='workshop'}; memory.set('settlement',value)\n"
            +"local ok,reason=settlement.buildShell(entry); assert(ok,reason); local furnace,error=ensureFurnace({x0="+(o.getX()-30)+",x1="+(o.getX()-24)+",z0="+o.getZ()+",floorY="+o.getY()+"}); assert(furnace,error); return true"));
        Folks.get(name).getInventory().add(new ItemStack(Items.COBBLESTONE,8));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"bordering road rejected the building");
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(4,1,6));
            h.assertBlockPresent(Blocks.DIRT_PATH,new BlockPos(4,0,8));
            h.assertBlockPresent(Blocks.FURNACE,new BlockPos(7,1,6));
            h.assertTrue(count(name,Items.COBBLESTONE)==0,"communal furnace did not use the provided stone");
            h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(5,1,7));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "home_observation")
    public static void observeHumanHomeWithoutReplacingBotPlan(GameTestHelper h) {
        floor(h);
        for(int x=5;x<=9;x++) for(int z=5;z<=9;z++) {
            h.setBlock(x,4,z,Blocks.OAK_PLANKS);
            if(x==5 || x==9 || z==5 || z==9) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        }
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING,net.minecraft.core.Direction.EAST);
        h.setBlock(5,1,7,door);
        h.setBlock(5,2,7,door.setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.DOUBLE_BLOCK_HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String name=spawn(h,new BlockPos(4,1,7),taskPolicy(
            "memory.set('house',{x0="+(o.getX()-20)+",x1="+(o.getX()-14)+",z0="+o.getZ()+",z1="+(o.getZ()+6)+",floorY="+o.getY()+",wood='spruce'})\n"
            +"local entry,reason=settlement.rememberHome({name='monofuel',x="+(o.getX()+4.5)+",y="+(o.getY()+1)+",z="+(o.getZ()+7.5)+"}); assert(entry,reason)\n"
            +"assert(entry.entrance.x=="+(o.getX()+4)+" and entry.entrance.z=="+(o.getZ()+7)+")\n"
            +"assert(entry.footprint.x0=="+(o.getX()+5)+" and entry.footprint.x1=="+(o.getX()+9)+")\n"
            +"assert(memory.get('house').x0=="+(o.getX()-20)+"); return true"));
        h.succeedWhen(()->{
            h.assertTrue("true".equals(lua(name,"done")),"human home observation unfinished");
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(9,1,7));
            h.assertBlockPresent(Blocks.OAK_DOOR,new BlockPos(5,1,7));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "storage_inspection")
    public static void recipeLookupReadsActiveRecipesWithoutChangingWork(GameTestHelper h) {
        floor(h);
        String name=spawn(h,new BlockPos(8,1,8),"local ready=false; function update() if not ready then ready=true; memory.set('job','homestead'); memory.set('__job',{phase='preserved'}) end end");
        h.runAtTickTime(2, () -> {
        FolkPlayer folk=Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.STICK,7));
        h.assertTrue("homestead".equals(lua(name,"memory.get('job')")),"recipe fixture has no current snapshot");
        Vec3 position=folk.position();
        java.util.function.Function<String,com.google.gson.JsonObject> lookup=item -> com.google.gson.JsonParser.parseString(
            dev.monofuel.wayfolk.Queries.recipe(folk,"{\"item\":\""+item+"\"}")).getAsJsonObject();
        var pickaxe=lookup.apply("iron_pickaxe");
        h.assertTrue(pickaxe.get("ok").getAsBoolean() && pickaxe.get("complete").getAsBoolean(),"pickaxe recipe unavailable");
        var entry=pickaxe.getAsJsonArray("recipes").get(0).getAsJsonObject();
        int iron=0,sticks=0;
        for(var value:entry.getAsJsonArray("slots")) {
            if(value.isJsonNull()) continue;
            String examples=value.getAsJsonObject().get("example_items").toString();
            if(examples.contains("minecraft:iron_ingot")) iron++;
            if(examples.contains("minecraft:stick")) sticks++;
        }
        h.assertTrue(iron==3 && sticks==2 && entry.get("output_count").getAsInt()==1,"incorrect pickaxe ingredients: "+entry);
        h.assertTrue(entry.get("width").getAsInt()==3 && entry.get("height").getAsInt()==3 && entry.get("requires_crafting_table").getAsBoolean(),"missing crafting shape/table");
        boolean rawIron=false;
        for(var value:lookup.apply("iron_ingot").getAsJsonArray("recipes")) {
            var recipe=value.getAsJsonObject();
            if(recipe.get("id").getAsString().equals("minecraft:iron_ingot_from_smelting_raw_iron")) {
                rawIron=recipe.get("cooking_ticks").getAsInt()==200 && recipe.get("slots").toString().contains("minecraft:raw_iron");
            }
        }
        h.assertTrue(rawIron,"missing live raw iron smelting recipe");
        for(var value:lookup.apply("torch").getAsJsonArray("recipes")) {
            var recipe=value.getAsJsonObject();
            h.assertTrue(recipe.get("output_count").getAsInt()==4,"incorrect torch output quantity");
            h.assertTrue(recipe.get("slots").toString().contains("minecraft:coal") && recipe.get("slots").toString().contains("minecraft:charcoal"),"coal/charcoal alternative was lost");
        }
        var unknown=lookup.apply("wayfolk_unknown_item");
        h.assertTrue(!unknown.get("registered_item").getAsBoolean() && unknown.getAsJsonArray("recipes").isEmpty(),"unknown item invented a recipe");
        var ore=lookup.apply("diamond_ore");
        h.assertTrue(ore.get("registered_item").getAsBoolean() && ore.getAsJsonArray("recipes").isEmpty() && ore.has("scope"),"missing fixed recipe scope");
        var manager=h.getLevel().getServer().getRecipeManager();
        var saved=new java.util.ArrayList<>(manager.getRecipes());
        try {
            var original=(net.minecraft.world.item.crafting.ShapedRecipe)manager.byKey(new net.minecraft.resources.ResourceLocation("minecraft:iron_pickaxe")).orElseThrow();
            var replacement=new net.minecraft.world.item.crafting.ShapedRecipe(original.getId(),original.getGroup(),original.category(),original.getWidth(),original.getHeight(),original.getIngredients(),new ItemStack(Items.IRON_PICKAXE,2));
            var changed=new java.util.ArrayList<net.minecraft.world.item.crafting.Recipe<?>>(saved);
            changed.removeIf(recipe -> recipe.getId().equals(original.getId()));
            changed.add(replacement);
            manager.replaceRecipes(changed);
            h.assertTrue(lookup.apply("iron_pickaxe").getAsJsonArray("recipes").get(0).getAsJsonObject().get("output_count").getAsInt()==2,"lookup reused stale recipe data");
        } finally {
            manager.replaceRecipes(saved);
        }
        h.assertTrue(count(name,Items.STICK)==7 && count(name,Items.IRON_PICKAXE)==0,"recipe lookup crafted or consumed items");
        h.assertTrue(folk.position().equals(position) && "homestead".equals(lua(name,"memory.get('job')")) && "preserved".equals(lua(name,"memory.get('__job').phase")),"recipe lookup changed work or position");
        despawn(h,name);
        h.succeed();
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "storage_inspection")
    public static void stockInspectionDoesNotRequireChestAccess(GameTestHelper h) {
        floor(h);
        h.setBlock(2,1,2,Blocks.CHEST);
        for(int x=1;x<=3;x++) for(int z=1;z<=3;z++) for(int y=1;y<=3;y++) {
            if(x!=2 || z!=2 || y==3) h.setBlock(x,y,z,Blocks.BRICKS);
        }
        var chest=(net.minecraft.world.level.block.entity.ChestBlockEntity) h.getBlockEntity(new BlockPos(2,1,2));
        chest.setItem(0,new ItemStack(Items.OAK_LOG,64));
        BlockPos p=h.absolutePos(new BlockPos(2,1,2));
        String name=spawn(h,new BlockPos(8,1,8),taskPolicy(
            "storage.register('wood',{x="+p.getX()+",y="+p.getY()+",z="+p.getZ()+"})\n"
            + "assert(assert(storage.loadedIngredients()).oak_log.count==64)\n"
            + "assert(not storage.fetch('wood','^cobblestone$',8))\nreturn true"));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name,"done")),"stock inspection unfinished");
            Vec3 position=h.relativeVec(Folks.get(name).position());
            h.assertTrue(Math.abs(position.x-8.5)<0.1 && Math.abs(position.z-8.5)<0.1,"stock inspection moved the bot");
            h.assertTrue(chest.getItem(0).getCount()==64,"stock inspection moved supplies");
            h.assertBlockPresent(Blocks.BRICKS,new BlockPos(3,1,2));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600, batch = "door_navigation")
    public static void openedDoorsStayOpenDuringNavigation(GameTestHelper h) {
        floor(h);
        String[] names=new String[2];
        for(int i=0;i<2;i++) {
            int x=5+i*5;
            var door=Blocks.OAK_DOOR.defaultBlockState()
                .setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.NORTH)
                .setValue(net.minecraft.world.level.block.DoorBlock.OPEN,i==0);
            h.setBlock(x,1,8,door);
            h.setBlock(x,2,8,door.setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
            BlockPos p=h.absolutePos(new BlockPos(x,1,8));
            names[i]=spawn(h,new BlockPos(x,1,7),taskPolicy(
                "look(0,0); coroutine.yield(); local opened=openDoorAhead(); assert(opened=="+(i==1)+")\n"
                +"local seen=assert(inspectBlock("+p.getX()+","+p.getY()+","+p.getZ()+")); assert(seen.open==true)\n"
                +"waitTicks(25); assert(not openDoorAhead()); local visible=false\n"
                +"for _,offset in ipairs({{0.5,0.5},{0.9,0.5},{0.1,0.5},{0.5,0.9},{0.5,0.1}}) do lookAt("+p.getX()+"+offset[1],"+(p.getY()+0.5)+","+p.getZ()+"+offset[2]); coroutine.yield(); local l=me.look; if l and l.x=="+p.getX()+" and l.z=="+p.getZ()+" and l.block=='oak_door' then local seen=assert(interactBlock('openDoor',l.x,l.y,l.z)); assert(seen.open==true); visible=true; break end end; assert(visible,'open door not visible')\n"
                +"return goTo("+(p.getX()+0.5)+","+(p.getZ()+2.5)+",0.2)"));
        }
        h.onEachTick(()-> {
            h.assertTrue(h.getBlockState(new BlockPos(5,1,8)).getValue(net.minecraft.world.level.block.DoorBlock.OPEN),"already-open door was closed");
            h.assertTrue(h.getBlockState(new BlockPos(5,2,8)).getValue(net.minecraft.world.level.block.DoorBlock.OPEN),"upper half was closed");
        });
        h.succeedWhen(()-> {
            for(String name:names) h.assertTrue("true".equals(lua(name,"done")),"door traversal unfinished");
            h.assertTrue(h.getBlockState(new BlockPos(10,1,8)).getValue(net.minecraft.world.level.block.DoorBlock.OPEN),"closed door did not stay open");
            for(String name:names) despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "storage_raised_road")
    public static void chestTransfersLeaveAndEnterRememberedBuildings(GameTestHelper h) {
        floor(h);
        for(int left:new int[]{2,9}) {
            for(int x=left;x<=left+4;x++) for(int z=2;z<=6;z++) if(x==left || x==left+4 || z==2 || z==6)
                for(int y=1;y<=2;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
            var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.DoorBlock.FACING,net.minecraft.core.Direction.WEST);
            h.setBlock(left,1,4,door);
            h.setBlock(left,2,4,door.setValue(net.minecraft.world.level.block.DoorBlock.HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
            h.setBlock(left+2,1,3,Blocks.CHEST);
        }
        ((Container)h.getBlockEntity(new BlockPos(4,1,3))).setItem(0,new ItemStack(Items.OAK_LOG,3));
        BlockPos o=h.absolutePos(new BlockPos(0,0,0));
        String body="memory.set('settlement',{schema=1,roads={},buildings={}}); local v=settlement.get();";
        for(int left:new int[]{2,9}) body+="v.buildings.house"+left+"={footprint={x0="+(o.getX()+left)+",x1="+(o.getX()+left+4)+",z0="+(o.getZ()+2)+",z1="+(o.getZ()+6)+"},entrance={x="+(o.getX()+left-1)+",y="+(o.getY()+1)+",z="+(o.getZ()+4)+"}};";
        body+="memory.set('settlement',v); local moved,reason=storage.transfer({x="+(o.getX()+11)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"},'wheat','deposit',7); if moved~=7 then memory.set('failure',reason or 'deposit incomplete'); return false end; moved,reason=storage.transfer({x="+(o.getX()+4)+",y="+(o.getY()+1)+",z="+(o.getZ()+3)+"},'oak_log','withdraw',3); if moved~=3 then memory.set('failure',reason or 'withdrawal incomplete'); return false end; return true";
        String name=spawn(h,new BlockPos(4,1,5),jobPolicy("door_storage",body));
        Folks.get(name).getInventory().add(new ItemStack(Items.WHEAT,7));
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name,"memory.get('done')")),"storage transfers between houses unfinished");
            h.assertTrue(stored(h,new BlockPos(11,1,3),Items.WHEAT)==7 && count(name,Items.OAK_LOG)==3,"door storage transfer lost resources");
            for(int left:new int[]{2,9}) for(int x=left;x<=left+4;x++) for(int z=2;z<=6;z++) if((x==left || x==left+4 || z==2 || z==6) && !(x==left && z==4))
                h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(x,1,z));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "storage_raised_road")
    public static void raisedRoadReachesInteriorFoodChest(GameTestHelper h) {
        floor(h);
        for(int x=5;x<=9;x++) for(int z=5;z<=9;z++) {
            h.setBlock(x,4,z,Blocks.OAK_PLANKS);
            if(x==5 || x==9 || z==5 || z==9) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        }
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING,net.minecraft.core.Direction.EAST);
        h.setBlock(5,1,7,door);
        h.setBlock(5,2,7,door.setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.DOUBLE_BLOCK_HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        h.setBlock(8,1,6,Blocks.CHEST);
        h.setBlock(8,1,4,Blocks.OAK_PLANKS);
        String name=spawn(h,new BlockPos(8,2,4),taskPolicy(
            chestRegistration(h,"food",new BlockPos(8,1,6))
            +"local ok,reason=storage.put('food','^wheat$',4); if not ok then memory.set('failure',reason); return false end; return true"));
        Folks.get(name).getInventory().add(new ItemStack(Items.WHEAT,4));
        h.succeedWhen(()->{
            String failure=lua(name,"memory.get('failure')"); if(!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name,"done")),"raised road storage transfer unfinished");
            h.assertTrue(count(name,Items.WHEAT)==0,"harvest was not deposited");
            var chest=(Container)h.getBlockEntity(new BlockPos(8,1,6));
            h.assertTrue(chest.getItem(0).is(Items.WHEAT) && chest.getItem(0).getCount()==4,"food chest did not receive harvest");
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(8,1,5));
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(8,2,5));
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(8,1,4));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 2000, batch = "storage_boundary")
    public static void labelChestFromOutsideStoppingBoundary(GameTestHelper h) {
        floor(h);
        for(int x=5;x<=9;x++) for(int z=5;z<=9;z++) {
            h.setBlock(x,4,z,Blocks.OAK_PLANKS);
            if(x==5 || x==9 || z==5 || z==9) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.OAK_PLANKS);
        }
        var door=Blocks.OAK_DOOR.defaultBlockState().setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.HORIZONTAL_FACING,net.minecraft.core.Direction.EAST);
        h.setBlock(5,1,7,door);
        h.setBlock(5,2,7,door.setValue(net.minecraft.world.level.block.state.properties.BlockStateProperties.DOUBLE_BLOCK_HALF,net.minecraft.world.level.block.state.properties.DoubleBlockHalf.UPPER));
        h.setBlock(8,1,6,Blocks.CHEST);
        var at = h.absolutePos(new BlockPos(8,1,6));
        String name=spawn(h,new BlockPos(10,1,6),taskPolicy("""
            local ok,reason=labelStorage({wood='oak'},{x=%d,y=%d,z=%d,category='stone'})
            if not ok then memory.set('failure',tostring(reason)..' at '..me.x..','..me.y..','..me.z); return false end
            return true
            """.formatted(at.getX(), at.getY(), at.getZ())));
        FolkPlayer folk=Folks.get(name);
        Vec3 position=h.absoluteVec(new Vec3(10.499913,1,6.431497));
        folk.teleportTo(h.getLevel(),position.x,position.y,position.z,0,0);
        folk.getInventory().add(new ItemStack(Items.OAK_SIGN));
        h.succeedWhen(() -> {
            String failure=lua(name,"memory.get('failure')");
            if(!failure.equals("nil")) h.fail(failure);
            h.assertTrue("true".equals(lua(name,"done")),"chest labeling route unfinished");
            h.assertBlockPresent(Blocks.AIR,new BlockPos(8,2,6));
            var sign=chestSign(h,new BlockPos(8,1,6));
            h.assertTrue(sign.getFrontText().getMessage(0,false).getString().equals("Stone &"),"chest label missing");
            h.assertBlockPresent(Blocks.OAK_PLANKS,new BlockPos(9,1,6));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600)
    public static void buildingSurveyPreservesExistingStructures(GameTestHelper h) {
        floor(h);
        BlockPos base=h.absolutePos(new BlockPos(0,0,0));
        h.setBlock(10,1,10,Blocks.BRICKS);
        String name=spawn(h,new BlockPos(7,1,7),taskPolicy(
            "memory.set('house',{x0="+base.getX()+",x1="+(base.getX()+4)+",z0="+base.getZ()+",z1="+(base.getZ()+4)+",floorY="+base.getY()+",wood='oak'})\n"
            + "local home=settlement.get().buildings.home\n"
            + "local overlap,reason=settlement.reserve('bad','overlapping building',home.plan)\n"
            + "assert(not overlap and reason:find('protected'))\n"
            + "local occupied,reason=settlement.reserve('bad','occupied building',housePlan("+(base.getX()+8)+","+(base.getZ()+8)+","+(base.getX()+12)+","+(base.getZ()+12)+","+base.getY()+",'oak','east'))\n"
            + "assert(not occupied and reason:find('existing block'))\nassert(not settlement.get().buildings.bad)\nreturn true"));
        h.succeedWhen(() -> {
            h.assertTrue("true".equals(lua(name,"done")),"building survey unfinished");
            h.assertBlockPresent(Blocks.BRICKS,new BlockPos(10,1,10));
            despawn(h,name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 8000, attempts = 2, requiredSuccesses = 1)
    public static void buildSmallHouse(GameTestHelper h) {
        floor(h);
        BlockPos a = h.absolutePos(new BlockPos(5, 0, 5));
        int x0 = a.getX(), z0 = a.getZ(), y0 = a.getY();
        String name = spawn(h, new BlockPos(7, 1, 7), taskPolicy(
            "local plan = housePlan(" + x0 + ", " + z0 + ", " + (x0 + 4) + ", " + (z0 + 4) + ", " + y0 + ", 'oak', 'west')\n"
            + "return buildHouse(plan, nil)"));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS, 64));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_PLANKS, 20));
        Folks.get(name).getInventory().add(new ItemStack(Items.OAK_DOOR, 1));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.succeedWhen(() -> {
            for (int x = 5; x <= 9; x++) {
                for (int z = 5; z <= 9; z++) {
                    h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 4, z));
                    boolean edge = x == 5 || x == 9 || z == 5 || z == 9;
                    for (int y = 1; y <= 3; y++) {
                        BlockPos p = new BlockPos(x, y, z);
                        if (x == 5 && z == 7 && y <= 2) {
                            h.assertBlockPresent(Blocks.OAK_DOOR, p);
                        } else if (edge) {
                            h.assertBlockPresent(Blocks.OAK_PLANKS, p);
                        } else if (h.getBlockState(p).is(Blocks.DIRT)) {
                            h.fail("pillar left at " + xyz(p));
                        }
                    }
                }
            }
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 400, batch = "reload")
    public static void memorySurvivesReload(GameTestHelper h) {
        floor(h);
        String name = spawn(h, new BlockPos(3, 1, 3), "function update() end");
        h.startSequence()
            .thenExecuteAfter(2, () -> lua(name, "memory.set('home', {x = 1, y = 2, z = 3})"))
            .thenExecute(() -> dev.monofuel.wayfolk.ReloadCoordinator.request("lua"))
            .thenWaitUntil(() -> h.assertTrue("committed".equals(
                dev.monofuel.wayfolk.ReloadCoordinator.status().get("phase").getAsString()), "Lua reload still pending"))
            .thenExecute(() -> {
                h.assertTrue("3".equals(lua(name, "memory.get('home').z")), "memory lost across reload");
                despawn(h, name);
            })
            .thenSucceed();
    }

    @GameTest(template = "empty16", timeoutTicks = 10000)
    public static void buildAroundChestAndBench(GameTestHelper h) {
        floor(h);
        for (int x = 3; x <= 13; x++) {
            for (int z = 3; z <= 13; z++) {
                h.setBlock(x, 1, z, Blocks.SNOW);
            }
        }
        BlockPos chest = new BlockPos(8, 1, 8);
        BlockPos bench = new BlockPos(8, 1, 9);
        h.setBlock(chest, Blocks.CHEST);
        h.setBlock(bench, Blocks.CRAFTING_TABLE);
        Container storage = (Container) h.getLevel().getBlockEntity(h.absolutePos(chest));
        storage.setItem(0, new ItemStack(Items.OAK_LOG, 48));
        BlockPos base = h.absolutePos(new BlockPos(5, 0, 5));
        BlockPos storagePos = h.absolutePos(chest);
        String name = spawn(h, new BlockPos(8, 1, 7), taskPolicy(
            "local plan = housePlan(" + base.getX() + ", " + base.getZ() + ", "
            + (base.getX() + 6) + ", " + (base.getZ() + 6) + ", " + base.getY() + ", 'oak', 'west')\n"
            + "return buildHouse(plan, {x = " + storagePos.getX() + ", y = " + storagePos.getY()
            + ", z = " + storagePos.getZ() + "})"));
        Folks.get(name).getInventory().add(new ItemStack(Items.DIRT, 8));
        h.succeedWhen(() -> {
            h.assertBlockPresent(Blocks.CHEST, chest);
            h.assertBlockPresent(Blocks.CRAFTING_TABLE, bench);
            h.assertTrue(storage.countItem(Items.OAK_LOG) == 16, "unused logs were not returned to storage");
            for (int x = 5; x <= 11; x++) {
                for (int z = 5; z <= 11; z++) {
                    h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, 4, z));
                    for (int y = 1; y <= 3; y++) {
                        if (x == 5 && z == 8 && y <= 2) {
                            h.assertBlockPresent(Blocks.OAK_DOOR, new BlockPos(x, y, z));
                        } else if (x == 5 || x == 11 || z == 5 || z == 11) {
                            h.assertBlockPresent(Blocks.OAK_PLANKS, new BlockPos(x, y, z));
                        } else {
                            h.assertBlockNotPresent(Blocks.DIRT, new BlockPos(x, y, z));
                        }
                    }
                }
            }
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 350)
    public static void walkAroundWall(GameTestHelper h) {
        floor(h);
        for (int x = 6; x <= 9; x++) {
            for (int z = 5; z <= 6; z++) {
                for (int y = 1; y <= 3; y++) {
                    h.setBlock(x, y, z, Blocks.STONE);
                }
            }
        }
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 1, 10)));
        String name = spawn(h, new BlockPos(8, 1, 3),
            taskPolicy("return goTo(" + goal.x + ", " + goal.z + ", 0.5, 300)"));
        h.succeedWhen(() -> {
            FolkPlayer folk = Folks.get(name);
            double dx = folk.getX() - goal.x, dz = folk.getZ() - goal.z;
            h.assertTrue(dx * dx + dz * dz < 0.5 * 0.5, "did not walk around the wall");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 300)
    public static void climbSteps(GameTestHelper h) {
        floor(h);
        for (int z = 5; z <= 9; z++) {
            for (int x = 6; x <= 10; x++) {
                for (int y = 1; y <= Math.min(3, z - 4); y++) {
                    h.setBlock(x, y, z, Blocks.STONE);
                }
            }
        }
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 4, 8)));
        String name = spawn(h, new BlockPos(8, 1, 3),
            taskPolicy("return goTo(" + goal.x + ", " + goal.z + ", 0.5, 250)"));
        h.succeedWhen(() -> {
            FolkPlayer folk = Folks.get(name);
            h.assertTrue(folk.position().distanceToSqr(goal) < 0.5 * 0.5, "did not climb the steps");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 150)
    public static void stopAtUnclimbableWall(GameTestHelper h) {
        floor(h);
        for (int x = 0; x < 16; x++) {
            for (int y = 1; y <= 3; y++) {
                h.setBlock(x, y, 5, Blocks.STONE);
            }
        }
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 1, 10)));
        String name = spawn(h, new BlockPos(8, 1, 3),
            taskPolicy("return goTo(" + goal.x + ", " + goal.z + ", 0.5, 600, " + goal.y + ")"));
        h.succeedWhen(() -> {
            h.assertTrue("false".equals(lua(name, "tostring(done)")), "did not report the blocked route");
            h.assertTrue(Folks.get(name).onGround(), "still jumping at the wall");
            despawn(h, name);
        });
    }

    @GameTest(template = "empty16", timeoutTicks = 600)
    public static void startSnowyFarm(GameTestHelper h) {
        floor(h);
        for (int x = 5; x <= 7; x++) {
            for (int z = 5; z <= 7; z++) {
                h.setBlock(x, 0, z, Blocks.GRASS_BLOCK);
                h.setBlock(x, 1, z, Blocks.SNOW);
            }
        }
        BlockPos base = h.absolutePos(new BlockPos(5, 0, 5));
        Vec3 goal = Vec3.atBottomCenterOf(h.absolutePos(new BlockPos(8, 1, 6)));
        String name = spawn(h, new BlockPos(5, 1, 6), taskPolicy(
            "if not beginFarm({x0=" + base.getX() + ",x1=" + (base.getX() + 2)
            + ",z0=" + base.getZ() + ",z1=" + (base.getZ() + 2) + ",floorY=" + base.getY() + "}) then return false end\n"
            + "return surveyRouteTo(" + goal.x + "," + goal.z + ",0.2,tick+300)"));
        FolkPlayer folk = Folks.get(name);
        folk.getInventory().add(new ItemStack(Items.WOODEN_HOE));
        folk.getInventory().add(new ItemStack(Items.WHEAT_SEEDS, 4));
        folk.getInventory().add(new ItemStack(Items.TORCH));
        h.succeedWhen(() -> {
            h.assertBlockPresent(Blocks.TORCH, new BlockPos(6, 1, 6));
            int crops = 0;
            for (int x = 5; x <= 7; x++) {
                for (int z = 5; z <= 7; z++) {
                    if (h.getLevel().getBlockState(h.absolutePos(new BlockPos(x, 1, z))).is(Blocks.WHEAT)) {
                        h.assertBlockPresent(Blocks.FARMLAND, new BlockPos(x, 0, z));
                        crops++;
                    }
                }
            }
            h.assertTrue(crops == 4, "did not plant all four seeds");
            h.assertTrue("true".equals(lua(name, "tostring(done)")), "did not walk off the planted farmland");
            h.assertTrue(folk.position().distanceToSqr(goal) < 0.5 * 0.5, "did not finish the farm route");
            despawn(h, name);
        });
    }
}
