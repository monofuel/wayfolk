package dev.monofuel.wayfolk.test;

import com.mojang.authlib.GameProfile;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.FolkConnection;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Queries;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Clearly synthetic initial state in an owned world; real chat, paths and crafting. */
@GameTestHolder("wayfolk_mine_return")
@PrefixGameTestTemplate(false)
public class MineReturnTests {
    private static final String CRAFT="[Isolated mine-return rehearsal] Please craft one chest and put it in shared storage.";
    @GameTest(template="empty16",timeoutTicks=12000,batch="mine_return_legacy")
    public static void legacyBlockedMineReturnsBeforeCraftingAcrossReload(GameTestHelper h) throws java.io.IOException {
        run(h,true,false);
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="mine_return_recorded")
    public static void actualMiningBreadcrumbsReturnBeforeCraftingAcrossReload(GameTestHelper h) throws java.io.IOException {
        run(h,false,false);
    }

    private static void carve(GameTestHelper h,int x0,int x1,int y0,int y1,int z0,int z1) {
        for(int x=x0;x<=x1;x++) for(int y=y0;y<=y1;y++) for(int z=z0;z<=z1;z++) h.setBlock(x,y,z,Blocks.AIR);
    }

    static void run(GameTestHelper h,boolean legacy,boolean controlled) throws java.io.IOException {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("mine return requires the owned isolated GameTest world");
        WayfolkTests.floor(h);
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING).set(false,h.getLevel().getServer());
        if(!controlled) h.onEachTick(()->{try {Thread.sleep(50);} catch(InterruptedException e) {Thread.currentThread().interrupt();throw new IllegalStateException(e);}});
        // The owned arena extends vertically above its reusable empty16 base.
        // No other case occupies this x/z column; all stairs remain above minY.
        for(int x=0;x<16;x++) for(int y=1;y<=28;y++) for(int z=0;z<16;z++) h.setBlock(x,y,z,Blocks.STONE);
        carve(h,0,6,24,26,0,3);
        carve(h,2,2,24,26,4,8);
        carve(h,2,14,24,26,8,8);
        for(int i=0;i<6;i++) carve(h,3+i,3+i,23-i,25-i,9,9);
        carve(h,8,8,17,19,10,10);
        for(int i=0;i<6;i++) carve(h,7-i,7-i,16-i,18-i,10,10);
        carve(h,2,2,10,12,11,11);
        for(int i=0;i<4;i++) carve(h,3+i,3+i,9-i,11-i,11,11);
        carve(h,6,12,6,8,11,11);
        h.setBlock(10,7,12,Blocks.COPPER_ORE); // never a substitute for requested iron
        BlockPos wood=new BlockPos(1,24,1),tools=new BlockPos(3,24,1),buildingSupplies=new BlockPos(5,24,1);
        for(BlockPos p:new BlockPos[]{wood,tools,buildingSupplies}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(4,24,2,Blocks.CRAFTING_TABLE);
        var woodInventory=(net.minecraft.world.Container)h.getBlockEntity(wood);
        woodInventory.setItem(0,new ItemStack(Items.OAK_PLANKS,24));
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        if(controlled) {
            NewOwnerWoodTests.label(h,buildingSupplies,"Exit Order");
            production=OrdinaryCraftSupplyTests.requestPolicy("craft_items","{items={{item='chest',count=1}},name='Exit Order'}")+"""
                local checkpoint=jobs.checkpoint
                jobs.checkpoint=function(p)
                  checkpoint(p)
                  if p and p.phase=='returning through the mine entrance' and not memory.get('fixture_legacy_pending') then
                    local e=memory.get('mine_exit')
                    if e and e.legacy and e.pending then
                      memory.set('fixture_legacy_pending',{request=e.request,at=e.at,steps=e.steps,point=e.pending})
                      while not memory.get('fixture_legacy_resume') do checkpoint(p);coroutine.yield() end
                    end
                  end
                end
                local commit=nativeCommitLegacyMineAscent
                nativeCommitLegacyMineAscent=function(expected,current,...)
                  local result=commit(expected,current,...)
                  local prior=memory.get('fixture_legacy_pending')
                  if prior and result=='mineExitReached' and expected.request==prior.request and expected.at==prior.at
                      and expected.steps==prior.steps and not memory.get('fixture_legacy_receipt') then
                    memory.set('fixture_legacy_receipt',{point=expected.pending,steps=current.steps,clear=current.pending==nil,
                      feet={x=me.x,y=me.y,z=me.z,grounded=me.onGround}})
                  end
                  return result
                end
                """;
        }
        String name=WayfolkTests.spawn(h,legacy?new BlockPos(6,6,11):new BlockPos(2,24,2),production);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_PICKAXE));
        var personal=new ItemStack(Items.RAW_IRON,2);
        personal.setHoverName(net.minecraft.network.chat.Component.literal("Keep synthetic personal ore"));
        folk.getInventory().setItem(1,personal);
        folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
        var player=new ServerPlayer(h.getLevel().getServer(),h.getLevel(),new GameProfile(UUID.randomUUID(),"ExitCheck"));
        player.server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 entrance=h.absoluteVec(new Vec3(2.5,24,8.5));
        player.teleportTo(h.getLevel(),entrance.x,entrance.y,entrance.z,0,0);
        boolean[] mineOrdered={legacy},craftOrdered={false},reloaded={false},finished={false},snapshotSeen={false};
        boolean[] ascentSeen={!controlled};
        int[] reloadGeneration={0};
        String[] originalBeforeCraft={null};
        long started=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.legacyChestHint(h,"wood",wood)+WayfolkTests.legacyChestHint(h,"tools",tools)+WayfolkTests.legacyChestHint(h,"stone",buildingSupplies));
            if(legacy) {
                // Explicit fixture setup of an old retained accepted request,
                // not a new human instruction or manufactured traversal history.
                WayfolkTests.lua(name,"memory.set('request_sequence',1);memory.set('job',nil);memory.set('requests',{{id=1,kind='mine_ore',item='raw_iron',family='iron',unit='items',count=4,"+
                    "status='blocked',error='isolated old survey found no matching iron',retryAt=tick+48000,blockedAt=tick,dimension='minecraft:overworld',"+
                    "target={x="+entrance.x+",y="+entrance.y+",z="+entrance.z+"},sender='ExitCheck',actor='"+player.getUUID()+"',recipient='"+player.getUUID()+"',"+
                    "source={key='isolated-retained-old-mine',text='Synthetic retained request, not a new order'},minedBlocks=0,yield={},stored={},original={raw_iron=2}}})");
                var direct=JsonParser.parseString(Queries.walkingPath(folk,"{\"x\":"+entrance.x+",\"z\":"+entrance.z+",\"radius\":0.2,\"targetY\":"+entrance.y+"}")).getAsJsonObject();
                h.assertTrue(!direct.get("ok").getAsBoolean(),"legacy fixture did not exceed the real native vertical query bound");
                originalBeforeCraft[0]=WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.original and ('present:'..tostring(r.original.raw_iron)) or 'absent'");
                craftOrdered[0]=true;
                if(controlled) {
                    var server=h.getLevel().getServer();
                    h.assertTrue(server.getCommands().performPrefixedCommand(server.createCommandSourceStack(),
                        "wayfolk owner "+name+" "+player.getGameProfile().getName())==1,"fixture owner setup failed");
                    ReloadCoordinator.privateChat(name,player.getId(),"ExitCheck",
                        "Make one chest and put it in Exit Order.",player.getStringUUID());
                } else player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" "+CRAFT);
            } else {
                player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" [Isolated mine-return rehearsal] Remember that this is our mine entrance.");
            }
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"return bot died");
            if(!mineOrdered[0]) {
                String known=WayfolkTests.lua(name,"local p=recallLocation('mine entrance','"+player.getUUID()+"',true);return p and math.abs(p.x-("+entrance.x+"))<0.2 and math.abs(p.y-("+entrance.y+"))<0.2 and math.abs(p.z-("+entrance.z+"))<0.2 or false");
                if(!snapshotSeen[0] && known.equals("error: no snapshot yet")) return;
                snapshotSeen[0]=true;
                if(known.equals("true")) {
                    mineOrdered[0]=true;
                    player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" [Isolated mine-return rehearsal] Mine four raw iron at the mine entrance and put what you collect in shared storage.");
                }
                return;
            }
            if(!craftOrdered[0]) {
                String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
                if(!state.equals("blocked")) return;
                h.assertTrue(h.relativeVec(folk.position()).y<=7.2,"normal mine did not reach the lower shaft before blocking");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1];local e=memory.get('mine_exit');return r.minedBlocks==0 and next(r.yield)==nil and next(r.stored)==nil and e and e.request==1 and #e.points>=7 and e.legacy==nil")),
                    "normal traversal did not retain its actual return breadcrumbs");
                // A normal zero-break request has no pickup baseline yet.
                // Preserve that actual receipt state, as well as the independently
                // checked plain/custom inventory, instead of inventing a baseline.
                originalBeforeCraft[0]=WayfolkTests.lua(name,"local r=memory.get('requests')[1];return r.original and ('present:'..tostring(r.original.raw_iron)) or 'absent'");
                craftOrdered[0]=true;
                player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+" "+CRAFT);
                return;
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[2] and r[2].status or 'pending'");
            if(state.equals("pending")) {
                String terminal=WayfolkTests.lua(name,"for _,c in ipairs(memory.get('pending_chats') or {}) do if c.actor=='"+player.getUUID()+"' and c.text=="+new com.google.gson.Gson().toJson(CRAFT)+" and c.suspended then return c.validationError or 'suspended interpretation' end end;return 'pending'");
                if(!terminal.equals("pending")) h.fail("craft interpretation ended without acceptance: "+terminal);
            }
            if(state.equals("blocked")) h.fail("return/crafting blocked: "+WayfolkTests.lua(name,"memory.get('requests')[2].error"));
            double y=h.relativeVec(folk.position()).y;
            if(controlled && !reloaded[0] && "true".equals(WayfolkTests.lua(name,"""
                local s=memory.get('fixture_legacy_pending')
                local e=memory.get('mine_exit')
                local p=e and e.pending
                return s and p and s.at==e.at and e.request==1 and e.steps==0 and p.x==s.point.x and
                  p.y==s.point.y and p.z==s.point.z and p.y>me.y+.5
                """))) {
                h.assertTrue(y<7 && WayfolkTests.stored(h,buildingSupplies,Items.CHEST)==0,"reload came after the first climb or delivery");
                reloaded[0]=true;
                reloadGeneration[0]=ReloadCoordinator.generation();
                h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"),"legacy climb reload was not admitted");
            }
            if(controlled && reloaded[0] && !ascentSeen[0] && WayfolkTests.reloaded(h,folk,reloadGeneration[0])) {
                ascentSeen[0]="true".equals(WayfolkTests.lua(name,"""
                    if not memory.get('fixture_legacy_resume') then memory.set('fixture_legacy_resume',true) end
                    local r=memory.get('fixture_legacy_receipt')
                    if not r then return false end
                    local p=memory.get('fixture_legacy_pending').point
                    local a,t=r.feet,r.point
                    return t.x==p.x and t.y==p.y and t.z==p.z and r.steps==1 and r.clear and
                      a.grounded and (a.x-p.x)^2+(a.z-p.z)^2<=.64 and math.abs(a.y-p.y)<=.6
                    """));
            }
            if(!controlled && !reloaded[0] && y>6.4 && y<18 && "true".equals(WayfolkTests.lua(name,"memory.get('mine_exit')~=nil"))) {
                reloaded[0]=true;reloadGeneration[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(!state.equals("done")) return;
            h.assertTrue(ascentSeen[0] && reloaded[0] && ReloadCoordinator.generation()>reloadGeneration[0]
                && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"returning-leg reload or original physical arrival was not observed");
            h.assertTrue(y>=23.4 && y<=25.2,"completed crafting without physically reaching the upper workshop");
            h.assertTrue(WayfolkTests.stored(h,buildingSupplies,Items.CHEST)==1 && WayfolkTests.stored(h,wood,Items.CHEST)==0,"one actual crafted chest was not delivered to building supplies");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)==16,"plank/output conservation failed");
            int named=0,plain=0;
            for(var stack:folk.getInventory().items) if(stack.is(Items.RAW_IRON)) { if(stack.hasCustomHoverName()) named+=stack.getCount();else plain+=stack.getCount(); }
            h.assertTrue(named==2 && plain==2,"return/craft consumed, deposited or duplicated starting personal/plain ore");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local rows=memory.get('requests');local a,b=rows[1],rows[2];return #rows==2 and a.status=='blocked' and a.count==4 and a.item=='raw_iron' and a.minedBlocks==0 and next(a.yield)==nil and next(a.stored)==nil and (a.original and ('present:'..tostring(a.original.raw_iron)) or 'absent')=='"+originalBeforeCraft[0]+"' and a.recipient=='"+player.getUUID()+"' and b.kind=='craft' and b.outputs[1].item=='chest' and b.outputs[1].count==1 and b.outputs[1].delivered==1 and b.recipient=='"+player.getUUID()+"' and memory.get('mine_exit')==nil and memory.get('__transfer')==nil")),
                "return lost/substituted/replayed a request, private recipient or delivery receipt");
            h.assertBlockPresent(Blocks.COPPER_ORE,new BlockPos(10,7,12));
            if(controlled) h.assertTrue("true".equals(WayfolkTests.lua(name,"""
                local rows=memory.get('requests')
                return rows[1].target.x==%s and rows[1].target.y==%s and rows[1].target.z==%s and
                  rows[1].returnedFromMine==true and rows[2].destination=='Exit Order'
                """.formatted(entrance.x,entrance.y,entrance.z))),"the old mine anchor or original chest destination changed");
            org.slf4j.LoggerFactory.getLogger("WayfolkMineReturn").info("mine return: legacy={}, actualUpperY={}, deliveredChest=1, planksRemaining=16, plainOre=2, namedOre=2, originalMineMined=0, committedReload=true, elapsedMs={}",legacy,y,(System.nanoTime()-started)/1000000);
            finished[0]=true;player.server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);h.succeed();
        });
    }
}
