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
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.Container;
import net.minecraft.world.Difficulty;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.monster.Creeper;
import net.minecraft.world.entity.monster.Monster;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameRules;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Controlled interpretation, actual survival movement and owned request recovery. */
@GameTestHolder("wayfolk_survival_recovery")
@PrefixGameTestTemplate(false)
public class SurvivalRecoveryTests {
    @GameTest(template="empty16",timeoutTicks=3000)
    public static void creeperRetreatRetainsPrivateCraftThroughReload(GameTestHelper h) throws java.io.IOException {
        exercise(h,false);
    }

    static void exercise(GameTestHelper h,boolean ranged) throws java.io.IOException {
        exercise(h,ranged,-1);
    }

    static void exercise(GameTestHelper h,boolean ranged,int coverX) throws java.io.IOException {
        exercise(h,ranged,coverX,0);
    }

    static void exercise(GameTestHelper h,boolean ranged,int coverX,double mixedCreeperDistance) throws java.io.IOException {
        boolean mixed=mixedCreeperDistance>0;
        boolean nearFuse=mixed && mixedCreeperDistance<3;
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("survival recovery requires the owned isolated server");
        var server=h.getLevel().getServer();
        h.getLevel().getGameRules().getRule(GameRules.RULE_DOMOBSPAWNING).set(false,server);
        server.setDifficulty(Difficulty.NORMAL,true);
        for(int x=-14;x<=29;x++) for(int z=-14;z<=29;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=5;y++) h.setBlock(x,y,z,Blocks.AIR);
        }
        if(ranged) {
            // An actual reachable refuge, never a supplied fake safety result.
            for(int x=-14;x<=29;x++) for(int z=-14;z<=29;z++) h.setBlock(x,8,z,Blocks.BEDROCK);
            for(int z=3;z<=9;z++) for(int y=1;y<=3;y++) h.setBlock(coverX,y,z,Blocks.STONE);
        }
        BlockPos wood=new BlockPos(12,1,6),store=new BlockPos(12,1,10),table=new BlockPos(14,1,8);
        h.setBlock(wood,Blocks.CHEST);h.setBlock(store,Blocks.CHEST);h.setBlock(table,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,16));
        String policy=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"))+
            "\n-- Isolated normal-route interpretation only; no model calls.\n"+
            "decide=function(key,instructions,options) "+
            "if key:match('^chat_route:') then assert(options.task);on_decision(key,'task') "+
            "elseif key:match('^intent:') then assert(options.craft_items);on_decision(key,'craft_items',{name='',items={{item='chest',count=1}}}) "+
            "elseif key:match('^homestead_plan:') then on_decision(key,'wait') end;return true end\n";
        String name=WayfolkTests.spawn(h,new BlockPos(3,1,6),policy);
        var folk=Folks.get(name);
        folk.setItemSlot(EquipmentSlot.FEET,new ItemStack(Items.IRON_BOOTS));
        folk.setItemSlot(EquipmentSlot.LEGS,new ItemStack(Items.IRON_LEGGINGS));
        folk.setItemSlot(EquipmentSlot.CHEST,new ItemStack(Items.IRON_CHESTPLATE));
        folk.setItemSlot(EquipmentSlot.HEAD,new ItemStack(Items.IRON_HELMET));
        folk.getInventory().setItem(0,new ItemStack(Items.IRON_SWORD));
        folk.getInventory().setItem(1,new ItemStack(Items.BREAD,8));
        folk.getInventory().setItem(2,new ItemStack(Items.RAW_IRON,2));
        var named=new ItemStack(Items.RAW_IRON,2);
        named.setHoverName(net.minecraft.network.chat.Component.literal("Retain personal stock"));
        folk.getInventory().setItem(3,named);
        var player=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),"RecoveryCheck"));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 visitor=h.absoluteVec(new Vec3(26.5,1,26.5));
        player.teleportTo(h.getLevel(),visitor.x,visitor.y,visitor.z,0,0);
        Monster[] enemy={null},closerMelee={null};Vec3[] contact={null};
        boolean[] sent={false},reloaded={false},escaped={false},finished={false},mixedRetreat={false};
        int[] generation={0};double[] separation={0};
        int[] coverTicks={0};
        boolean[] actualArrow={false};
        float[] peakSwell={0};
        long[] encounterTick={-1};
        long started=System.nanoTime();
        h.runAfterDelay(3,()->WayfolkTests.lua(name,
            WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"stone",store)+
            "memory.set('crafting_table',{x="+h.absolutePos(table).getX()+",y="+h.absolutePos(table).getY()+",z="+h.absolutePos(table).getZ()+"});"));
        h.onEachTick(()->{
            if(finished[0]) return;
            try {Thread.sleep(50);} catch(InterruptedException error) {Thread.currentThread().interrupt();throw new IllegalStateException(error);}
            if(!folk.isAlive() || !player.isAlive()) {finished[0]=true;h.fail("participant died during actual retreat/request recovery");return;}
            if(!sent[0] && h.getTick()>100) {
                sent[0]=true;
                server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),"tell "+name+
                    " [Isolated survival recovery] Craft one chest and put it in shared storage.");
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(enemy[0]==null && state.equals("working")) {
                contact[0]=folk.position();
                encounterTick[0]=h.getTick();
                enemy[0]=ranged?EntityType.SKELETON.create(h.getLevel()):EntityType.CREEPER.create(h.getLevel());
                if(ranged) enemy[0].setItemSlot(EquipmentSlot.MAINHAND,new ItemStack(Items.BOW));
                enemy[0].setPersistenceRequired();
                enemy[0].moveTo(folk.getX()+(mixed?mixedCreeperDistance:2.5),folk.getY(),folk.getZ());
                enemy[0].setTarget(folk);h.getLevel().addFreshEntity(enemy[0]);
                if(mixed) {
                    closerMelee[0]=EntityType.ZOMBIE.create(h.getLevel());
                    closerMelee[0].setPersistenceRequired();
                    closerMelee[0].setItemSlot(EquipmentSlot.HEAD,new ItemStack(Items.LEATHER_HELMET));
                    closerMelee[0].moveTo(folk.getX()+1.5,folk.getY(),folk.getZ()+0.6);
                    closerMelee[0].setTarget(folk);
                    h.getLevel().addFreshEntity(closerMelee[0]);
                    h.assertTrue(folk.hasLineOfSight(closerMelee[0]) && folk.hasLineOfSight(enemy[0])
                        && folk.distanceTo(closerMelee[0])<folk.distanceTo(enemy[0]),"mixed encounter did not start with a closer visible melee mob");
                }
                org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRecovery").info("actual private craft working; hostile={} at={} bot={} health={}",ranged?"skeleton":"creeper",enemy[0].position(),folk.position(),folk.getHealth());
            }
            if(nearFuse && enemy[0] instanceof Creeper creeper && !escaped[0]) {
                float swell=creeper.getSwelling(1);
                peakSwell[0]=Math.max(peakSwell[0],swell);
                if(h.getTick()-encounterTick[0]<45 || !creeper.isAlive()) {
                    org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRecovery").info(
                        "near-fuse tick={} swell={} direction={} live={} gap={} travel={} sprint={} health={}",
                        h.getTick()-encounterTick[0],swell,creeper.getSwellDir(),creeper.isAlive(),
                        folk.distanceTo(creeper),folk.position().distanceTo(contact[0]),folk.isSprinting(),folk.getHealth());
                }
            }
            if(mixed && closerMelee[0]!=null && !mixedRetreat[0] && "true".equals(WayfolkTests.lua(name,
                "(memory.get('survival_attacks') or 0)>0 and (memory.get('survival_retreats') or 0)==0"))) {
                h.fail("melee swing preceded retreat from the visible creeper; zombie health="+closerMelee[0].getHealth());
            }
            if(enemy[0]!=null && !reloaded[0] && !mixedRetreat[0]
                && "true".equals(WayfolkTests.lua(name,"(memory.get('survival_retreats') or 0)>0"))) {
                if(mixed) {
                    h.assertTrue("true".equals(WayfolkTests.lua(name,
                    "survival.phase=='retreating from creeper' and (memory.get('survival_attacks') or 0)==0")),
                        "first defensive action did not prioritize the visible creeper");
                    mixedRetreat[0]=true;
                } else {
                    reloaded[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
                }
            }
            if(ranged && enemy[0]!=null && !escaped[0]) {
                if(coverX< -1) {
                    var bounds=folk.getBoundingBox().inflate(30);
                    for(var arrow:h.getLevel().getEntitiesOfClass(net.minecraft.world.entity.projectile.AbstractArrow.class,bounds))
                        if(arrow.getOwner()==enemy[0]) actualArrow[0]=true;
                }
                var ray=h.getLevel().clip(new net.minecraft.world.level.ClipContext(enemy[0].getEyePosition(),folk.getEyePosition(),
                    net.minecraft.world.level.ClipContext.Block.COLLIDER,net.minecraft.world.level.ClipContext.Fluid.NONE,enemy[0]));
                if(ray.getType()==net.minecraft.world.phys.HitResult.Type.BLOCK) coverTicks[0]++;else coverTicks[0]=0;
            }
            if(enemy[0]!=null && !escaped[0] && enemy[0].isAlive() && folk.distanceTo(enemy[0])>=7 && folk.position().distanceTo(contact[0])>=3 && (!ranged || coverTicks[0]>=10)) {
                escaped[0]=true;separation[0]=folk.distanceTo(enemy[0]);
                // The finite encounter ends only after real safe separation.
                // This is an escape check, never a claim the creeper was killed.
                enemy[0].discard();
                if(closerMelee[0]!=null) closerMelee[0].discard();
            }
            if(mixed && mixedRetreat[0] && escaped[0] && !reloaded[0] && state.equals("working")
                && folk.onGround() && "true".equals(WayfolkTests.lua(name,"not survival.active and not memory.get('__transfer')"))) {
                reloaded[0]=true;generation[0]=ReloadCoordinator.generation();ReloadCoordinator.request("lua");
            }
            if(enemy[0]!=null && !escaped[0] && !enemy[0].isAlive()) {
                finished[0]=true;
                h.fail("hostile disappeared or exploded before safe separation; bot="+folk.position()
                    +", hostile="+enemy[0].position()+", health="+folk.getHealth());
                return;
            }
            if(state.equals("blocked")) {finished[0]=true;h.fail("normal craft blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));return;}
            if(!state.equals("done")) return;
            h.assertTrue(escaped[0] && reloaded[0] && ReloadCoordinator.generation()>generation[0] && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"craft finished without actual escape+committed interruption reload");
            if(nearFuse) h.assertTrue(peakSwell[0]>0,"the close creeper never primed");
            if(coverX< -1) h.assertTrue(actualArrow[0]&&"true".equals(WayfolkTests.lua(name,"(memory.get('survival_retreats') or 0)>=2")),"distant-cover escape lacked an actual vanilla arrow or second retreat");
            h.assertTrue(WayfolkTests.stored(h,store,Items.CHEST)==1 && WayfolkTests.count(name,Items.CHEST)==0,"one actual chest was not delivered exactly");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==8,"plank recipe conservation failed");
            int plain=0,custom=0;
            for(var stack:folk.getInventory().items) if(stack.is(Items.RAW_IRON)) {if(stack.hasCustomHoverName()) custom+=stack.getCount();else plain+=stack.getCount();}
            h.assertTrue(plain==2 && custom==2,"retreat or reload spent old/plain personal stock");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests');return #r==1 and r[1].id==1 and r[1].kind=='craft' and r[1].recipient=='"+player.getUUID()+"' and r[1].actor=='"+player.getUUID()+"' and r[1].outputs[1].item=='chest' and r[1].outputs[1].count==1 and r[1].outputs[1].delivered==1 and memory.get('__transfer')==nil")),"accepted private receipt/quantity/transfer ownership changed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"survival.active==false")),"finished encounter left defensive state stuck");
            if(mixed) System.out.println("PASS visible creeper took priority over closer zombie; actual retreat and private craft completed across reload.");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRecovery").info("hostile={} actual escape={}m, coverTicks={}, private chest1 delivered, planks8 retained, plain2+named2, committed reload={}, health={}, elapsedMs={}; controlled interpretation, not main-world hostile acceptance",ranged?"skeleton":"creeper",separation[0],coverTicks[0],ReloadCoordinator.generation(),folk.getHealth(),(System.nanoTime()-started)/1000000);
            finished[0]=true;server.getPlayerList().remove(player);WayfolkTests.despawn(h,name);server.setDifficulty(Difficulty.PEACEFUL,true);h.succeed();
        });
    }
}
