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
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.monster.Zombie;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.Vec3;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Opt-in real-model, normal-dispatch survival tests in this copy's owned world. */
@GameTestHolder("wayfolk_survival")
@PrefixGameTestTemplate(false)
public class WayfolkSurvivalRehearsalTests {
    private static final Item[] ARMOR={Items.IRON_BOOTS,Items.IRON_LEGGINGS,Items.IRON_CHESTPLATE,Items.IRON_HELMET};
    private static final EquipmentSlot[] SLOTS={EquipmentSlot.FEET,EquipmentSlot.LEGS,EquipmentSlot.CHEST,EquipmentSlot.HEAD};
    private static final java.util.Set<String> OWNED_BOTS=new java.util.HashSet<>();
    private static final java.util.List<ServerPlayer> OWNED_VISITORS=new java.util.ArrayList<>();
    private static final java.util.List<Zombie> OWNED_MOBS=new java.util.ArrayList<>();

    private static void resetOwned(GameTestHelper h) {
        if(!(h.getLevel().getServer() instanceof net.minecraft.gametest.framework.GameTestServer))
            throw new IllegalStateException("survival rehearsals require their owned isolated GameTest server");
        // These cases supply and count their real hostiles. The nominal
        // three-mob R25 case observed five (their provenance is unproved).
        // Prevent additional natural spawning in this disposable server;
        // never change the continuing world's rules to satisfy a rehearsal.
        h.getLevel().getGameRules().getRule(net.minecraft.world.level.GameRules.RULE_DOMOBSPAWNING)
            .set(false,h.getLevel().getServer());
        // Inference uses wall-clock deadlines. Every normal-model rehearsal
        // runs at ordinary survival pace instead of exhausting thousands of
        // accelerated fixture ticks before a legitimate response can arrive.
        h.onEachTick(()->{
            try { Thread.sleep(50); } catch(InterruptedException error) {
                Thread.currentThread().interrupt(); throw new IllegalStateException(error);
            }
        });
        // A failed predecessor must not keep acting in the next fixture.
        for(var mob:OWNED_MOBS) mob.discard();
        for(var player:OWNED_VISITORS) h.getLevel().getServer().getPlayerList().remove(player);
        for(var name:OWNED_BOTS) if(Folks.get(name)!=null) {
            CompoundTag snapshot=new CompoundTag(); Folks.get(name).saveWithoutId(snapshot);
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("owned prior fixture cleanup {} health={} inventory={}",name,Folks.get(name).getHealth(),snapshot.getList("Inventory",10));
            WayfolkTests.despawn(h,name);
        }
        OWNED_MOBS.clear(); OWNED_VISITORS.clear(); OWNED_BOTS.clear();
    }

    private static Zombie adjacentZombie(GameTestHelper h,dev.monofuel.wayfolk.FolkPlayer folk) {
        for(var offset:new int[][]{{1,0},{0,1},{-1,0},{0,-1}}) {
            BlockPos cell=BlockPos.containing(folk.getX()+offset[0],folk.getY(),folk.getZ()+offset[1]);
            if(!h.getLevel().getBlockState(cell).getCollisionShape(h.getLevel(),cell).isEmpty()
                || !h.getLevel().getBlockState(cell.above()).getCollisionShape(h.getLevel(),cell.above()).isEmpty()
                || h.getLevel().getBlockState(cell.below()).getCollisionShape(h.getLevel(),cell.below()).isEmpty()) continue;
            var mob=EntityType.ZOMBIE.create(h.getLevel());
            mob.setBaby(false); mob.setPersistenceRequired();
            mob.moveTo(cell.getX()+0.5,folk.getY(),cell.getZ()+0.5);
            mob.setTarget(folk); h.getLevel().addFreshEntity(mob); OWNED_MOBS.add(mob);
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("real zombie contact fixture at {} beside {} at {}",mob.position(),folk.identityName(),folk.position());
            return mob;
        }
        throw new IllegalStateException("no clear supported adjacent cell for the isolated hostile");
    }

    private static ServerPlayer visitor(GameTestHelper h,String name) {
        var server=h.getLevel().getServer();
        var player=new ServerPlayer(server,h.getLevel(),new GameProfile(UUID.randomUUID(),name));
        server.getPlayerList().placeNewPlayer(new FolkConnection(),player);
        Vec3 at=h.absoluteVec(new Vec3(13.5,1,13.5));
        player.teleportTo(h.getLevel(),at.x,at.y,at.z,0,0);
        OWNED_VISITORS.add(player);
        return player;
    }

    private static void tell(ServerPlayer player,String bot,String text) {
        player.server.getCommands().performPrefixedCommand(player.createCommandSourceStack(),
            "tell "+bot+" [Isolated survival rehearsal] "+text);
    }

    @GameTest(template="empty16",timeoutTicks=15000,batch="survival_equip_combat_reload")
    public static void normalPreparationEquipsStoredArmorAndSurvivesRealMeleeAcrossReload(GameTestHelper h) throws java.io.IOException {
        resetOwned(h);
        WayfolkTests.floor(h);
        var server=h.getLevel().getServer();
        // Difficulty and supplied fixtures belong only to the disposable GameTest world.
        server.setDifficulty(Difficulty.NORMAL,true);
        BlockPos gear=new BlockPos(5,1,3),food=new BlockPos(8,1,3),wood=new BlockPos(11,1,3),tools=new BlockPos(5,1,6);
        for(var p:new BlockPos[]{gear,food,wood,tools}) h.setBlock(p,Blocks.CHEST);
        Container shared=(Container)h.getBlockEntity(gear);
        for(int i=0;i<ARMOR.length;i++) shared.setItem(i,new ItemStack(ARMOR[i]));
        Container weapons=(Container)h.getBlockEntity(tools);
        weapons.setItem(0,new ItemStack(Items.IRON_SWORD));
        var worn=new ItemStack(Items.IRON_SWORD); worn.setDamageValue(worn.getMaxDamage()-2); weapons.setItem(1,worn);
        var personal=new ItemStack(Items.DIAMOND_HELMET);
        personal.setHoverName(net.minecraft.network.chat.Component.literal("Player-owned helmet"));
        shared.setItem(6,personal);
        ((Container)h.getBlockEntity(food)).setItem(0,new ItemStack(Items.BREAD,16));
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,8));
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),production);
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getFoodData().setFoodLevel(12);
        folk.getFoodData().setSaturation(0);
        ServerPlayer player=visitor(h,"SurvivalCheck");
        int generation=ReloadCoordinator.generation();
        boolean[] reloaded={false},busyAsked={false},spawned={false},kitSent={false};
        float[] minimumHealth={20};
        Zombie[] enemy={null};
        long started=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"tools",tools)+WayfolkTests.chestRegistration(h,"inbox",gear)
                +WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"wood",wood));
            tell(player,name,"Please put on our stored iron armor, take a healthy sword and food, and get yourself ready to handle hostile mobs.");
        });
        h.succeedWhen(()->{
            minimumHealth[0]=Math.min(minimumHealth[0],folk.getHealth());
            h.assertTrue(folk.isAlive(),"bot died during the survival rehearsal");
            String failure=WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status=='blocked' and r[1].error or 'none'");
            if(!failure.equals("none")) h.fail("preparation blocked: "+failure);
            if(!busyAsked[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].status~='done'"))) {
                busyAsked[0]=true;
                tell(player,name,"What are you doing, and have you actually put on the armor yet?");
            }
            boolean anyArmor=false;
            for(var slot:SLOTS) anyArmor|=!folk.getItemBySlot(slot).isEmpty();
            if(anyArmor && !reloaded[0]) { reloaded[0]=true; ReloadCoordinator.request("lua"); }
            h.assertTrue(reloaded[0] && ReloadCoordinator.generation()>generation && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"equipment reload has not committed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r>=1 and r[1].kind=='survival' and r[1].status=='done'")),"normal preparation not finished");
            for(int i=0;i<ARMOR.length;i++) {
                ItemStack actual=folk.getItemBySlot(SLOTS[i]);
                h.assertTrue(actual.is(ARMOR[i]) && actual.getDamageValue()<actual.getMaxDamage()-16,"actual equipment slot not equipped/healthy: "+SLOTS[i]);
                h.assertTrue(WayfolkTests.stored(h,gear,ARMOR[i])+WayfolkTests.count(name,ARMOR[i])==0,"armor duplicated or left stored after equipping");
            }
            h.assertTrue(shared.getItem(6).is(Items.DIAMOND_HELMET) && shared.getItem(6).hasCustomHoverName(),"personal helmet changed");
            h.assertTrue(weapons.getItem(1).is(Items.IRON_SWORD) && weapons.getItem(1).getDamageValue()==worn.getDamageValue(),"worn sword was consumed or selected");
            if(!kitSent[0]) {
                kitSent[0]=true;
                tell(player,name,"Also craft two sticks and put them in shared storage.");
            }
            // Wait out the ordinary joining-player invulnerability, without altering it.
            if(!spawned[0] && h.getTick()>100) {
                spawned[0]=true;
                enemy[0]=adjacentZombie(h,folk);
            }
            h.assertTrue(spawned[0] && !enemy[0].isAlive(),"hostile has not been physically defeated");
            h.assertTrue(minimumHealth[0]<20,"no actual incoming survival damage was observed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"(memory.get('survival_attacks') or 0)>=3")),"no charged normal melee attacks were observed");
            h.assertTrue(WayfolkTests.count(name,Items.IRON_SWORD)==1,"healthy weapon missing or duplicated");
            boolean wornByCombat=false;
            for(var slot:SLOTS) wornByCombat|=folk.getItemBySlot(slot).getDamageValue()>0;
            h.assertTrue(wornByCombat,"incoming combat did not wear the equipped armor");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return #r==2 and r[2].status=='done' and r[2].outputs[1].item=='stick' and r[2].outputs[1].delivered==2 and memory.get('__transfer')==nil")),"ordinary follow-up did not finish through the normal dispatcher");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.STICK)==2 && WayfolkTests.count(name,Items.STICK)==2,"stick outputs/recipe multiples lost or duplicated");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==6,"follow-up plank conservation failed");
            h.assertTrue(folk.getFoodData().getFoodLevel()>=18 && folk.getHealth()>=19.9,"food/health recovery has not completed");
            int mealsLeft=WayfolkTests.stored(h,food,Items.BREAD)+WayfolkTests.count(name,Items.BREAD);
            h.assertTrue(mealsLeft<16 && mealsLeft>=12,"actual food was not eaten, or disappeared without bounded recovery");
            CompoundTag nbt=new CompoundTag(); folk.saveWithoutId(nbt);
            int armorSlots=0;
            for(var tag:nbt.getList("Inventory",10)) {
                CompoundTag stack=(CompoundTag)tag;
                if(stack.getByte("Slot")>=100 && stack.getByte("Slot")<=103) armorSlots++;
            }
            h.assertTrue(armorSlots==4,"saved NBT does not contain all four equipment slots");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal preparation/reload/real melee/queued craft completed in {}ms; minHealth={}, finalHealth={}, food={}, attacks={}, NBT={}",
                (System.nanoTime()-started)/1000000,minimumHealth[0],folk.getHealth(),folk.getFoodData().getFoodLevel(),WayfolkTests.lua(name,"memory.get('survival_attacks')"),nbt.getList("Inventory",10));
            server.getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            server.setDifficulty(Difficulty.PEACEFUL,true);
        });
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="survival_retreat_interrupt")
    public static void outnumberedBotRetreatsAndAnswersComeThenStop(GameTestHelper h) throws java.io.IOException {
        resetOwned(h);
        WayfolkTests.floor(h);
        var server=h.getLevel().getServer();
        // This larger owned arena gives a real walking retreat room; no live world is edited.
        for(int x=-12;x<=28;x++) for(int z=-12;z<=28;z++) {
            h.setBlock(x,0,z,Blocks.STONE);
            for(int y=1;y<=8;y++) h.setBlock(x,y,z,Blocks.AIR);
            h.setBlock(x,9,z,Blocks.BEDROCK);
        }
        for(int x=-13;x<=29;x++) for(int z=-13;z<=29;z++) {
            h.setBlock(x,9,z,Blocks.BEDROCK);
            if(x==-13 || x==29 || z==-13 || z==29)
                for(int y=0;y<=8;y++) h.setBlock(x,y,z,Blocks.BEDROCK);
        }
        server.setDifficulty(Difficulty.NORMAL,true);
        String production=Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua"));
        String name=WayfolkTests.spawn(h,new BlockPos(8,1,8),production);
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        for(int i=0;i<ARMOR.length;i++) folk.setItemSlot(SLOTS[i],new ItemStack(ARMOR[i]));
        folk.getInventory().setItem(0,new ItemStack(Items.IRON_SWORD));
        folk.getInventory().setItem(1,new ItemStack(Items.BREAD,8));
        ServerPlayer player=visitor(h,"RetreatCheck");
        Vec3 safeMeeting=h.absoluteVec(new Vec3(25.5,1,25.5));
        player.teleportTo(h.getLevel(),safeMeeting.x,safeMeeting.y,safeMeeting.z,0,0);
        Vec3 initial=folk.position();
        java.util.List<Zombie> enemies=new java.util.ArrayList<>();
        boolean[] came={false},stopped={false},finished={false};
        double[] retreatProgress={0};
        // succeedWhen retries assertion failures. Death must instead terminate
        // the case immediately, rather than sleeping through its whole budget.
        h.onEachTick(()->{
            if(finished[0]) return;
            if(!folk.isAlive() || !player.isAlive()) {
                finished[0]=true;
                for(var enemy:enemies) enemy.discard();
                server.getPlayerList().remove(player); WayfolkTests.despawn(h,name);
                server.setDifficulty(Difficulty.PEACEFUL,true);
                h.fail("a participant died during the bounded safe-retreat rehearsal");
            }
        });
        h.runAfterDelay(100,()->{
            for(int i=0;i<3;i++) {
                var enemy=EntityType.ZOMBIE.create(h.getLevel());
                enemy.setBaby(false); enemy.setPersistenceRequired();
                enemy.moveTo(initial.x+2+i,initial.y,initial.z-2+i*2);
                enemy.setTarget(folk); h.getLevel().addFreshEntity(enemy); enemies.add(enemy); OWNED_MOBS.add(enemy);
            }
        });
        h.succeedWhen(()->{
            h.assertTrue("true".equals(WayfolkTests.lua(name,"(memory.get('survival_retreats') or 0)>0")),"normal threat loop has not chosen retreat");
            h.assertTrue(folk.position().distanceTo(initial)>3,"retreat did not produce actual walking progress");
            if(!came[0]) {
                retreatProgress[0]=folk.position().distanceTo(initial);
                came[0]=true; tell(player,name,"Come meet me now, instead of what you were doing.");
            }
            h.assertTrue(folk.distanceTo(player)<=3.5,"come has not interrupted the defensive job and reached the actual player");
            if(!stopped[0]) {
                stopped[0]=true;
                for(var enemy:enemies) enemy.discard();
                tell(player,name,"Stop working and wait here, please.");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('mode')=='stay' and not tasks.current() and #(memory.get('pending_chats') or {})==0")),"stop was not honored through normal chat");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"survival.active==false")),"cancelled defensive coroutine left survival stuck active");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("outnumbered loop retreat progress before come={} blocks, final displacement={} after normal come/stop, alive health={}; retreats={}",
                retreatProgress[0],folk.position().distanceTo(initial),folk.getHealth(),WayfolkTests.lua(name,"memory.get('survival_retreats')"));
            finished[0]=true;
            server.getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            server.setDifficulty(Difficulty.PEACEFUL,true);
        });
    }

    @GameTest(template="empty16",timeoutTicks=6000,batch="survival_mixed_meals")
    public static void normalPreparationCountsMixedMealsAndLeavesThemCarried(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        BlockPos gear=new BlockPos(5,1,3),food=new BlockPos(8,1,3);
        h.setBlock(gear,Blocks.CHEST); h.setBlock(food,Blocks.CHEST);
        Container shared=(Container)h.getBlockEntity(gear);
        for(int i=0;i<ARMOR.length;i++) shared.setItem(i,new ItemStack(ARMOR[i]));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.IRON_SWORD));
        folk.getInventory().setItem(1,new ItemStack(Items.COOKED_BEEF,2));
        folk.getInventory().setItem(2,new ItemStack(Items.BREAD,6));
        var player=visitor(h,"MixedMeals");
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"inbox",gear)+WayfolkTests.chestRegistration(h,"food",food));
            tell(player,name,"Equip the armor we already have, and get your weapon and food ready for survival.");
        });
        h.succeedWhen(()->{
            String failure=WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status=='blocked' and r[1].error or 'none'");
            if(!failure.equals("none")) h.fail("mixed-meal preparation blocked: "+failure);
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].kind=='survival' and r[1].status=='done'")),"mixed-meal normal preparation not complete");
            for(int i=0;i<ARMOR.length;i++) h.assertTrue(folk.getItemBySlot(SLOTS[i]).is(ARMOR[i]),"mixed-meal preparation did not equip actual armor");
            h.assertTrue(WayfolkTests.count(name,Items.COOKED_BEEF)==2 && WayfolkTests.count(name,Items.BREAD)==6,"mixed meals were needlessly consumed/lost");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local f=memory.get('survival_food'); return type(f)=='table' and f.cooked_beef==2 and f.bread==6")),"mixed food reserves were not retained separately");
            h.assertTrue(WayfolkTests.stored(h,food,Items.COOKED_BEEF)+WayfolkTests.stored(h,food,Items.BREAD)==0,"fixture acquired extra food");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal mixed-meal equipment request completed with cooked_beef2+bread6 conserved and reserved");
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
        });
    }

    static void armorBatchConservesSuppliesAndVisits(GameTestHelper h,boolean limited) throws java.io.IOException {
        armorBatchConservesSuppliesAndVisits(h,limited,false);
    }

    static void armorBatchConservesSuppliesAndVisits(GameTestHelper h,boolean limited,boolean split) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        org.slf4j.LoggerFactory.getLogger("WayfolkArmorBatch").info("active skills batch={} source={}",
            Files.readString(Path.of(Wayfolk.luaDir()).resolve("skills.lua")).contains("local function takeArmorBatch"),Wayfolk.luaDir());
        BlockPos gear=new BlockPos(12,1,3),tools=new BlockPos(2,1,3),food=new BlockPos(8,1,3);
        for(var cell:new BlockPos[]{gear,tools,food}) h.setBlock(cell,Blocks.CHEST);
        Container shared=(Container)h.getBlockEntity(gear);
        for(int i=0;i<ARMOR.length;i++) shared.setItem(i,new ItemStack(ARMOR[i]));
        Container other=(Container)h.getBlockEntity(tools);
        if(split) for(int i=0;i<2;i++) { other.setItem(i,shared.getItem(i)); shared.setItem(i,ItemStack.EMPTY); }
        var personal=new ItemStack(Items.DIAMOND_HELMET);
        personal.setHoverName(net.minecraft.network.chat.Component.literal("Keep this personal helmet"));
        shared.setItem(6,personal);
        String name=WayfolkTests.spawn(h,new BlockPos(2,1,8),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.IRON_SWORD));
        folk.getInventory().setItem(1,new ItemStack(Items.COOKED_BEEF,8));
        if(limited) for(int slot=2;slot<34;slot++) folk.getInventory().setItem(slot,new ItemStack(Items.COBBLESTONE,64));
        var player=visitor(h,limited?"ArmorTight":"ArmorBatch");
        boolean[] inside={false},reloaded={false},finished={false};
        int[] visits={0};
        int generation=ReloadCoordinator.generation();
        Vec3 target=Vec3.atCenterOf(h.absolutePos(gear));
        long started=System.nanoTime();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"tools",tools)+WayfolkTests.chestRegistration(h,"inbox",gear)
                +WayfolkTests.chestRegistration(h,"food",food));
            if(limited) WayfolkTests.lua(name, """
                local checkpoint=jobs.checkpoint
                jobs.checkpoint=function(progress)
                  if progress and progress.phase=='equipping survival armor' and not memory.get('fixture_armor_checkpoint') then
                    memory.set('fixture_armor_checkpoint',true)
                    while not reloadRequested do coroutine.yield() end
                  end
                  return checkpoint(progress)
                end
                """);
            tell(player,name,"Get our existing shared iron armor on and prepare your weapon and food for survival.");
        });
        h.onEachTick(()->{
            if(finished[0]) return;
            h.assertTrue(folk.isAlive(),"armor batching bot died");
            double distance=folk.position().distanceToSqr(target);
            if(!inside[0] && distance<9) { inside[0]=true; visits[0]++; }
            if(inside[0] && distance>25) inside[0]=false;
            if(limited && !reloaded[0]) {
                boolean ready="true".equals(WayfolkTests.lua(name,
                    "return memory.get('fixture_armor_checkpoint') and #(memory.get('pending_chats') or {})==0"));
                if(ready) {
                    int equipped=0;
                    for(var slot:SLOTS) if(!folk.getItemBySlot(slot).isEmpty()) equipped++;
                    h.assertTrue(equipped>0 && equipped<SLOTS.length,"reload must begin after the first armor piece, before the kit finishes");
                    h.assertTrue(ReloadCoordinator.request("lua").startsWith("reload requested"),"armor reload did not start");
                    reloaded[0]=true;
                }
            }
            String state=WayfolkTests.lua(name,"local r=memory.get('requests');return r and r[1] and r[1].status or 'pending'");
            if(state.equals("blocked")) h.fail("normal armor batching blocked: "+WayfolkTests.lua(name,"memory.get('requests')[1].error"));
            if(!state.equals("done")) return;
            h.assertTrue(visits[0]<=(limited?2:1),"normal preparation returned to the same armor chest "+visits[0]+" times");
            for(int i=0;i<ARMOR.length;i++) {
                h.assertTrue(folk.getItemBySlot(SLOTS[i]).is(ARMOR[i]),"missing equipped batch part "+SLOTS[i]);
                h.assertTrue(WayfolkTests.count(name,ARMOR[i])+WayfolkTests.stored(h,gear,ARMOR[i])+WayfolkTests.stored(h,tools,ARMOR[i])==0,"batch armor duplicated/left behind");
            }
            h.assertTrue(shared.getItem(6).is(Items.DIAMOND_HELMET) && shared.getItem(6).hasCustomHoverName(),"batch took a custom personal piece");
            h.assertTrue(WayfolkTests.count(name,Items.COOKED_BEEF)==8 && WayfolkTests.count(name,Items.IRON_SWORD)==1,"batch lost existing meals/weapon");
            if(limited) {
                h.assertTrue(reloaded[0] && ReloadCoordinator.generation()>generation && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"tight-capacity reload not committed");
                h.assertTrue(WayfolkTests.count(name,Items.COBBLESTONE)==32*64,"tight-capacity stock lost/duplicated");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"#memory.get('requests')==1 and memory.get('__transfer')==nil")),"batch duplicated request or left transfer pending");
            org.slf4j.LoggerFactory.getLogger("WayfolkArmorBatch").info("normal armor batch limited={} split={} visits={} completedTicks={} elapsedMs={} carried={}",
                limited,split,visits[0],h.getTick(),(System.nanoTime()-started)/1000000,folk.getInventory().items);
            finished[0]=true;
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name); h.succeed();
        });
    }

    @GameTest(template="empty16",timeoutTicks=6000,batch="survival_missing_food_work")
    public static void missingFoodReportsBlockerAndReturnsControlToOrdinaryCraft(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        BlockPos wood=new BlockPos(5,1,3),store=new BlockPos(10,1,3);
        h.setBlock(wood,Blocks.CHEST); h.setBlock(store,Blocks.CHEST); h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.OAK_PLANKS,8));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        // Initial hunger/injury is isolated fixture state, never a live-world grant.
        h.getLevel().getServer().setDifficulty(Difficulty.NORMAL,true);
        folk.setHealth(14); folk.getFoodData().setFoodLevel(10); folk.getFoodData().setSaturation(0);
        var player=visitor(h,"NoMealCheck");
        long[] accepted={-1};
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"stone",store));
            tell(player,name,"Please craft one chest and put it in shared storage.");
        });
        h.succeedWhen(()->{
            if(accepted[0]<0 && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1"))) accepted[0]=h.getTick();
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].status=='done' and r[1].outputs[1].delivered==1")),"ordinary crafting stalled behind unavailable food/healing");
            h.assertTrue(accepted[0]>=0 && h.getTick()-accepted[0]<800,"recovery monopolized the ordinary crafting job");
            h.assertTrue(WayfolkTests.stored(h,store,Items.CHEST)==1 && WayfolkTests.count(name,Items.CHEST)==0,"requested chest not physically delivered exactly once");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.OAK_PLANKS)+WayfolkTests.count(name,Items.OAK_PLANKS)==0,"chest materials not conserved");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local b=memory.get('survival_blocker'); return type(b)=='table' and b.reason:find('food',1,true)~=nil and b.at<=tick")),"missing food blocker is not factual/timestamped");
            int attempts=Integer.parseInt(WayfolkTests.lua(name,"memory.get('survival_care_attempts') or 0"));
            h.assertTrue(attempts>0 && attempts<=(h.getTick()-accepted[0])/100+3,"missing-food checks re-entered every movement checkpoint");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("missing-food ordinary chest delivered in {} job ticks, bounded careAttempts={}, health={}, food={}",h.getTick()-accepted[0],attempts,folk.getHealth(),folk.getFoodData().getFoodLevel());
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        });
    }

    @GameTest(template="empty16",timeoutTicks=16000,batch="survival_prepare_owed_outputs")
    public static void preparationLeavesStoredOwedTypesForFreshBlockedCraftAcrossReload(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        BlockPos wood=new BlockPos(5,1,3),metals=new BlockPos(7,1,3),food=new BlockPos(9,1,3),tools=new BlockPos(12,1,3),gear=new BlockPos(12,1,6);
        for(var p:new BlockPos[]{wood,metals,food,tools,gear}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        Container sharedTools=(Container)h.getBlockEntity(tools),sharedFood=(Container)h.getBlockEntity(food);
        var oldSword=new ItemStack(Items.IRON_SWORD); oldSword.setDamageValue(7);
        sharedTools.setItem(0,oldSword.copy());
        sharedFood.setItem(0,new ItemStack(Items.BREAD,8));
        sharedFood.setItem(1,new ItemStack(Items.COOKED_BEEF,2));
        sharedFood.setItem(2,new ItemStack(Items.CARROT,10));
        Container sharedGear=(Container)h.getBlockEntity(gear);
        for(int i=0;i<ARMOR.length;i++) sharedGear.setItem(i,new ItemStack(ARMOR[i]));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_AXE));
        var player=visitor(h,"OwedGearCheck");
        boolean[] prepSent={false},reloadSent={false},restocked={false};
        int generation=ReloadCoordinator.generation();
        long[] preparationStarted={-1},preparationAccepted={-1};
        long[] preparationSentNanos={0};
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"metals",metals)
                +WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"tools",tools)+WayfolkTests.chestRegistration(h,"inbox",gear));
            tell(player,name,"Please craft one new iron sword and two bread, and deliver the finished items to shared storage.");
        });
        h.succeedWhen(()->{
            h.assertTrue(folk.isAlive(),"preparation participant died");
            if(!prepSent[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].kind=='craft' and r[1].status=='blocked'"))) {
                prepSent[0]=true; preparationStarted[0]=h.getTick();
                preparationSentNanos[0]=System.nanoTime();
                h.assertTrue(WayfolkTests.stored(h,tools,Items.IRON_SWORD)==1 && WayfolkTests.stored(h,food,Items.BREAD)==8,"blocked craft spent preexisting outputs");
                tell(player,name,"While those ingredients are missing, put on our stored armor and get yourself ready for hostile mobs with a healthy weapon and food.");
            }
            boolean anyArmor=false;
            if(preparationAccepted[0]<0 && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return #r==2 and r[2].kind=='survival'"))) {
                preparationAccepted[0]=h.getTick();
                org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal preparation interpretation accepted after {}ms/{} accelerated fixture ticks; physical work bound starts at acceptance",
                    (System.nanoTime()-preparationSentNanos[0])/1000000,h.getTick()-preparationStarted[0]);
            }
            for(var slot:SLOTS) anyArmor|=!folk.getItemBySlot(slot).isEmpty();
            if(anyArmor && !reloadSent[0]) {
                int worn=0; for(var slot:SLOTS) if(!folk.getItemBySlot(slot).isEmpty()) worn++;
                h.assertTrue(worn<4 && "working".equals(WayfolkTests.lua(name,"memory.get('requests')[2].status")),"reload missed active partial preparation");
                reloadSent[0]=true; ReloadCoordinator.request("lua");
            }
            if(reloadSent[0] && ReloadCoordinator.status().get("phase").getAsString().equals("rejected"))
                h.fail("equipment fixture reload rejected: "+ReloadCoordinator.status());
            h.assertTrue(prepSent[0] && reloadSent[0] && ReloadCoordinator.generation()>generation
                && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"normal preparation/reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==2 and r[2].kind=='survival' and r[2].status=='done'")),"preparation did not return control beside the blocked craft");
            if(!restocked[0]) {
                h.assertTrue(preparationAccepted[0]>=0 && h.getTick()-preparationAccepted[0]<1200,"accepted preparation monopolized the blocked request");
                for(int i=0;i<ARMOR.length;i++) h.assertTrue(folk.getItemBySlot(SLOTS[i]).is(ARMOR[i]),"armor is not actually equipped");
                h.assertTrue(WayfolkTests.stored(h,tools,Items.IRON_SWORD)==1 && WayfolkTests.count(name,Items.IRON_SWORD)==0,"preparation withdrew the owed sword type");
                h.assertTrue(WayfolkTests.stored(h,food,Items.BREAD)==8 && WayfolkTests.count(name,Items.BREAD)==0,"preparation withdrew the owed bread type");
                h.assertTrue(WayfolkTests.count(name,Items.STONE_AXE)==1,"alternate healthy weapon was lost");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local f=memory.get('survival_food'); return f.cooked_beef==2 and f.carrot==6 and memory.get('survival_weapon')=='stone_axe'")),"eight mixed unowed meals/alternate weapon were not retained");
                // Explicit isolated restocking event: the original missing recipe
                // inputs become available only AFTER preparation proved conservation.
                // No outputs are granted and the main world is never touched.
                ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.STICK));
                ((Container)h.getBlockEntity(metals)).setItem(0,new ItemStack(Items.IRON_INGOT,2));
                sharedFood.setItem(3,new ItemStack(Items.WHEAT,6));
                restocked[0]=true;
                org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("owed-output preparation preserved sword1/bread8; isolated restock stick1/iron2/wheat6, no output grants");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r[1].status=='done' and r[1].outputs[1].delivered==r[1].outputs[1].count and r[1].outputs[2].delivered==r[1].outputs[2].count and not memory.get('__transfer')")),"fresh original craft not produced/delivered after restocking");
            h.assertTrue(WayfolkTests.stored(h,tools,Items.IRON_SWORD)==2 && WayfolkTests.count(name,Items.IRON_SWORD)==0,"old sword was miscredited as new production");
            h.assertTrue(WayfolkTests.stored(h,food,Items.BREAD)==10 && WayfolkTests.count(name,Items.BREAD)==0,"old bread was miscredited as new production");
            h.assertTrue(WayfolkTests.stored(h,food,Items.COOKED_BEEF)+WayfolkTests.count(name,Items.COOKED_BEEF)==2
                && WayfolkTests.stored(h,food,Items.CARROT)+WayfolkTests.count(name,Items.CARROT)==10,"mixed food was lost/duplicated");
            h.assertTrue(WayfolkTests.stored(h,wood,Items.STICK)+WayfolkTests.count(name,Items.STICK)==0
                && WayfolkTests.stored(h,metals,Items.IRON_INGOT)+WayfolkTests.count(name,Items.IRON_INGOT)==0
                && WayfolkTests.stored(h,food,Items.WHEAT)+WayfolkTests.count(name,Items.WHEAT)==0,"fresh crafting ingredients did not conserve exactly");
            h.assertTrue(sharedTools.getItem(0).getCount()==1 && ItemStack.isSameItemSameTags(oldSword,sharedTools.getItem(0)),"old healthy sword/NBT changed");
            int fresh=0;
            for(int slot=1;slot<sharedTools.getContainerSize();slot++) if(sharedTools.getItem(slot).is(Items.IRON_SWORD)) {
                var sword=sharedTools.getItem(slot);
                h.assertTrue(sword.getDamageValue()==0 && !sword.hasCustomHoverName(),"new sword is not fresh");
                fresh+=sword.getCount();
            }
            h.assertTrue(fresh==1,"one fresh sword was not added beside the original");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal blocked craft -> preparation/reload -> fresh exact sword1/bread2 delivery conserved original stock and mixed meals");
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
        });
    }

    @GameTest(template="empty16",timeoutTicks=6000,batch="survival_hidden_retreat_returns")
    public static void successfulHiddenTargetRetreatReturnsToTheActiveCraft(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        h.getLevel().getServer().setDifficulty(Difficulty.NORMAL,true);
        BlockPos store=new BlockPos(14,1,1);
        h.setBlock(store,Blocks.CHEST); h.setBlock(8,1,6,Blocks.CRAFTING_TABLE);
        // A shaded, sealed hostile remains genuinely out of melee reach while
        // the bot's supported retreat corridor stays open inside the arena.
        for(int x=11;x<=13;x++) for(int z=7;z<=9;z++) {
            h.setBlock(x,4,z,Blocks.BRICKS);
            if(x!=12 || z!=8) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.BRICKS);
        }
        String name=WayfolkTests.spawn(h,new BlockPos(8,1,8),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_AXE));
        folk.getInventory().setItem(1,new ItemStack(Items.OAK_PLANKS,8));
        var player=visitor(h,"HiddenRetreatCheck");
        boolean[] spawned={false}; long[] accepted={-1};
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"stone",store));
            // Observe one real guard invocation, forwarding all decisions and
            // goTo calls unchanged. Idle survival_watch cannot satisfy this.
            WayfolkTests.lua(name,"""
                local originalGoTo,depth=goTo,0
                goTo=function(...)
                  local defensive=survival.active
                  local outer=defensive and depth==0
                  if defensive then depth=depth+1 end
                  if outer then memory.set('test_hidden_legs',(memory.get('test_hidden_legs') or 0)+1) end
                  local result=table.pack(originalGoTo(...))
                  if defensive then depth=depth-1 end
                  return table.unpack(result,1,result.n)
                end
                local originalGuard=survival.guard
                survival.guard=function(...)
                  local active=survival.active
                  local r=(memory.get('requests') or {})[1]
                  local working=r and r.status=='working'
                  local before=memory.get('survival_retreats') or 0
                  local legs=memory.get('test_hidden_legs') or 0
                  local x,z,started=me.x,me.z,tick
                  local result=originalGuard(...)
                  local retreats=(memory.get('survival_retreats') or 0)-before
                  if not active and working and not memory.get('test_hidden_return') and retreats>0 then
                    memory.set('test_hidden_return',{legs=(memory.get('test_hidden_legs') or 0)-legs,
                      retreats=retreats,elapsed=tick-started,distance=math.sqrt((me.x-x)^2+(me.z-z)^2),
                      at=tick,requestState=memory.get('requests')[1].status})
                  end
                  return result
                end
                """);
            tell(player,name,"Please craft one chest and deliver it to shared storage.");
        });
        h.succeedWhen(()->{
            h.assertTrue(folk.isAlive(),"hidden-retreat participant died");
            if(!spawned[0] && "working".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status"))) {
                spawned[0]=true; accepted[0]=h.getTick();
                // Explicit isolated initial injury, not claimed incoming damage.
                folk.setHealth(6); folk.getFoodData().setFoodLevel(20); folk.getFoodData().setSaturation(0);
                var at=h.absoluteVec(new Vec3(12.5,1,8.5));
                var mob=EntityType.ZOMBIE.create(h.getLevel());
                mob.setBaby(false); mob.setPersistenceRequired(); mob.moveTo(at.x,at.y,at.z);
                mob.setTarget(folk); h.getLevel().addFreshEntity(mob); OWNED_MOBS.add(mob);
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local p=memory.get('test_hidden_return'); return p and p.retreats==1 and p.legs>=1 and p.legs<=3 and p.elapsed<=600 and p.distance>=6 and p.requestState=='working'")),"one bounded hidden-target retreat did not return control during crafting");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return #r==1 and r[1].status=='done' and r[1].outputs[1].delivered==1 and memory.get('test_hidden_return').at<r[1].finishedAt and not memory.get('__transfer')")),"active craft did not resume and deliver after retreat");
            h.assertTrue(h.getTick()-accepted[0]<1200,"hidden targeting monopolized useful work");
            h.assertTrue(WayfolkTests.stored(h,store,Items.CHEST)==1 && WayfolkTests.count(name,Items.CHEST)==0
                && WayfolkTests.count(name,Items.OAK_PLANKS)==0,"fresh chest production/delivery did not conserve eight planks");
            h.assertTrue(folk.getHealth()>=6,"sealed hostile damaged the injured fixture participant");
            for(var mob:OWNED_MOBS) h.assertTrue(mob.isAlive(),"hidden hostile was synthetically defeated");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("actual successful hidden-target guard return={} followed by normal chest delivery in {} accepted-job ticks; injury was staged, no incoming-damage/protected-human claim",WayfolkTests.lua(name,"local p=memory.get('test_hidden_return'); return p.distance..' blocks/'..p.legs..' leg at '..p.at"),h.getTick()-accepted[0]);
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            for(var mob:OWNED_MOBS) mob.discard();
            h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        });
    }

    @GameTest(template="empty16",timeoutTicks=6000,batch="survival_sealed_threats_work")
    public static void twoSealedHostilesReturnControlToNormalCrafting(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        h.getLevel().getServer().setDifficulty(Difficulty.NORMAL,true);
        // A closed, roofed room makes all three retreat alternatives genuinely
        // unreachable. Crafting and delivery remain usable inside the room.
        for(int x=3;x<=13;x++) for(int z=5;z<=11;z++) {
            h.setBlock(x,4,z,Blocks.BRICKS);
            if(x>=5 && x<=11 && (x==5 || x==11 || z==5 || z==11)) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.BRICKS);
        }
        BlockPos store=new BlockPos(9,1,9),supply=new BlockPos(10,1,6);
        h.setBlock(store,Blocks.CHEST); h.setBlock(supply,Blocks.CHEST); h.setBlock(8,1,7,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(supply)).setItem(0,new ItemStack(Items.OAK_PLANKS,24));
        String name=WayfolkTests.spawn(h,new BlockPos(6,1,6),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.STONE_AXE));
        var player=visitor(h,"SealedThreatCheck");
        // Keep the observer protected inside the same room. Outside the room,
        // one zombie can legitimately switch to that visible human instead of
        // remaining a hidden threat to the bot; this is not exposed-human coverage.
        Vec3 observer=h.absoluteVec(new Vec3(6.5,1,10.5));
        player.teleportTo(h.getLevel(),observer.x,observer.y,observer.z,0,0);
        boolean[] spawned={false},statusAsked={false}; long[] accepted={-1};
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"stone",store)+WayfolkTests.chestRegistration(h,"wood",supply));
            // Forward actual threat selection and navigation unchanged; retain
            // which real entities were selected and failed physical route calls.
            WayfolkTests.lua(name,"""
                local originalThreat=survival.threat
                survival.threat=function(v)
                  local enemy=originalThreat(v)
                  local r=(memory.get('requests') or {})[1]
                  if survival.active and r and r.status=='working' and v then
                    memory.set('test_sealed_observation',v.hostiles)
                    if enemy then
                      local seen=memory.get('test_sealed_targets') or {}
                      seen[tostring(enemy.id)]=true
                      memory.set('test_sealed_targets',seen)
                      memory.set('test_sealed_first_selection',memory.get('test_sealed_first_selection') or tick)
                    end
                  end
                  return enemy
                end
                local originalGoTo=goTo
                goTo=function(...)
                  local active=survival.active
                  local result=table.pack(originalGoTo(...))
                  local r=(memory.get('requests') or {})[1]
                  if active and not result[1] and r and r.status=='working' then
                    memory.set('test_sealed_failed_legs',(memory.get('test_sealed_failed_legs') or 0)+1)
                    memory.set('test_sealed_last_failure',tick)
                  end
                  return table.unpack(result,1,result.n)
                end
                local nativeSay=say
                say=function(message,key)
                  nativeSay(message,key)
                  if key==memory.get('test_activity_key') then
                    memory.set('test_activity_answer',message)
                    memory.set('test_activity_request_state',memory.get('requests')[1].status)
                  end
                end
                local nativeDecision=on_decision
                on_decision=function(key,choice,details)
                  if key:match('^chat_route:') and choice=='activity' then memory.set('test_activity_key',key:gsub('^chat_route:','intent:')) end
                  return nativeDecision(key,choice,details)
                end
                """);
            tell(player,name,"Please craft three chests and deliver them to shared storage.");
        });
        h.succeedWhen(()->{
            h.assertTrue(folk.isAlive(),"closed-room participant died");
            if(!spawned[0] && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].status=='working'"))) {
                spawned[0]=true; accepted[0]=h.getTick();
                for(int x:new int[]{4,12}) {
                    var mob=EntityType.ZOMBIE.create(h.getLevel());
                    var at=h.absoluteVec(new Vec3(x+0.5,1,8.5));
                    mob.setBaby(false); mob.setPersistenceRequired(); mob.moveTo(at.x,at.y,at.z);
                    mob.setTarget(folk); h.getLevel().addFreshEntity(mob); OWNED_MOBS.add(mob);
                }
            }
            String targetsValue=WayfolkTests.lua(name,"local n=0; for _ in pairs(memory.get('test_sealed_targets') or {}) do n=n+1 end; return n");
            String legsValue=WayfolkTests.lua(name,"memory.get('test_sealed_failed_legs') or 0");
            h.assertTrue(targetsValue.matches("[0-9]+") && legsValue.matches("[0-9]+"),
                "sealed-hostile snapshot is not ready: "+targetsValue+" / "+legsValue);
            int targets=Integer.parseInt(targetsValue);
            int failedLegs=Integer.parseInt(legsValue);
            if(targets>=1 && !statusAsked[0]) {
                statusAsked[0]=true;
                h.assertTrue("working".equals(WayfolkTests.lua(name,"memory.get('requests')[1].status")),"busy status missed the active craft");
                tell(player,name,"What are you working on right now?");
            }
            h.assertTrue(spawned[0] && targets==2 && failedLegs>=6,"both real hidden targets did not exercise blocked retreat during active crafting");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return #r==1 and r[1].kind=='craft' and r[1].status=='done' and r[1].outputs[1].delivered==3 and not memory.get('__transfer') and #(memory.get('pending_chats') or {})==0")),"sealed hostiles monopolized the normal craft/status loop");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; return memory.get('test_sealed_first_selection')<r.finishedAt and memory.get('test_sealed_last_failure')<r.finishedAt and memory.get('test_activity_answer')~=nil")),"defensive work/status did not actually overlap the craft before delivery");
            long replies=dev.monofuel.wayfolk.DevLog.since(0).stream().filter(e->e.line().equals("private reply from "+name+" to "+player.getUUID()+" delivered")).count();
            h.assertTrue(replies>=3,"acknowledgement, busy reply and completion did not reach the actual private recipient");
            h.assertTrue(h.getTick()-accepted[0]<1200,"unreachable hostile retries did not return control promptly");
            h.assertTrue(WayfolkTests.stored(h,store,Items.CHEST)==3 && WayfolkTests.count(name,Items.CHEST)==0
                && WayfolkTests.count(name,Items.OAK_PLANKS)==0 && WayfolkTests.stored(h,supply,Items.OAK_PLANKS)==0,"closed-room fresh chest production/delivery did not conserve supplies");
            h.assertTrue(folk.getHealth()==20,"sealed mobs somehow damaged the protected room occupant");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local b=memory.get('survival_blocker'); return type(b)=='table' and b.at<=tick and b.reason:find('approach',1,true)~=nil")),"the unreachable approach has no truthful timestamped blocker");
            for(var mob:OWNED_MOBS) h.assertTrue(mob.isAlive(),"sealed hostile was synthetically defeated");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("two real hidden targets during craft: {} targets/{} blocked retreat legs, three-chest delivery in {} ticks; activity reply={} at request status={}; no exposed-human protection claim",targets,failedLegs,h.getTick()-accepted[0],WayfolkTests.lua(name,"memory.get('test_activity_answer')"),WayfolkTests.lua(name,"memory.get('test_activity_request_state')"));
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            for(var mob:OWNED_MOBS) mob.discard();
            h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        });
    }

    @GameTest(template="empty16",timeoutTicks=12000,batch="survival_busy_same_item_receipts")
    public static void hostileDefensePreservesParkedSwordAndBreadDelivery(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        h.getLevel().getServer().setDifficulty(Difficulty.NORMAL,true);
        BlockPos wood=new BlockPos(5,1,3),metals=new BlockPos(7,1,3),food=new BlockPos(9,1,3),tools=new BlockPos(12,1,3);
        for(var p:new BlockPos[]{wood,metals,food,tools}) h.setBlock(p,Blocks.CHEST);
        h.setBlock(7,1,7,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(wood)).setItem(0,new ItemStack(Items.STICK,1));
        ((Container)h.getBlockEntity(metals)).setItem(0,new ItemStack(Items.IRON_INGOT,2));
        ((Container)h.getBlockEntity(food)).setItem(0,new ItemStack(Items.WHEAT,12));
        String name=WayfolkTests.spawn(h,new BlockPos(4,1,4),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        for(int i=0;i<ARMOR.length;i++) folk.setItemSlot(SLOTS[i],new ItemStack(ARMOR[i]));
        ItemStack ownSword=new ItemStack(Items.IRON_SWORD); ownSword.setDamageValue(40);
        ItemStack ownBread=new ItemStack(Items.BREAD,2); ownBread.setHoverName(net.minecraft.network.chat.Component.literal("Own provisions"));
        folk.getInventory().setItem(0,ownSword); folk.getInventory().setItem(1,ownBread);
        folk.getInventory().setItem(2,new ItemStack(Items.STONE_AXE)); folk.getInventory().setItem(3,new ItemStack(Items.CARROT,8));
        var player=visitor(h,"BusyGearCheck");
        boolean[] swordThreat={false},breadThreat={false};
        h.runAfterDelay(100,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"wood",wood)+WayfolkTests.chestRegistration(h,"metals",metals)
                +WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"tools",tools));
            // Instrument the real actions, without substituting decisions or results.
            WayfolkTests.lua(name,"local original=attackHostile; attackHostile=function(id) local reserved=storage.requestedOutstanding('iron_sword')>0; local result,reason=original(id); if reserved and result and result.performed then memory.set('test_reserved_sword_defense',true) end return result,reason end; local useOriginal=useHeldItem; useHeldItem=function(slot,item) local reserved=storage.requestedOutstanding('bread')>0; local result,reason=useOriginal(slot,item); if reserved and result and item=='carrot' then memory.set('test_reserved_food_recovery',true) end return result,reason end");
            tell(player,name,"Please craft one iron sword and four bread, then put the new supplies in shared storage.");
        });
        h.succeedWhen(()->{
            if(!folk.isAlive()) h.fail("busy-craft defense participant died");
            boolean parkedSword=false,parkedBread=false;
            for(int slot=27;slot<36;slot++) {
                var item=folk.getInventory().getItem(slot);
                parkedSword|=item.is(Items.IRON_SWORD) && item.getDamageValue()==40;
                parkedBread|=item.is(Items.BREAD) && item.hasCustomHoverName();
            }
            if(!swordThreat[0] && parkedSword && "true".equals(WayfolkTests.lua(name,"storage.requestedOutstanding('iron_sword')>0"))) {
                swordThreat[0]=true; adjacentZombie(h,folk);
            }
            if(!breadThreat[0] && parkedBread && "true".equals(WayfolkTests.lua(name,"storage.requestedOutstanding('bread')>0"))) {
                breadThreat[0]=true;
                folk.getFoodData().setFoodLevel(10); folk.getFoodData().setSaturation(0);
                adjacentZombie(h,folk);
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].status=='done'")),"busy same-item request not finished");
            h.assertTrue(swordThreat[0] && breadThreat[0],"fixture did not exercise both parked same-item phases");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"memory.get('test_reserved_sword_defense') and memory.get('test_reserved_food_recovery')")),"normal defense/eating did not run while same-item delivery was outstanding");
            Container deliveredTools=(Container)h.getBlockEntity(tools),deliveredFood=(Container)h.getBlockEntity(food);
            h.assertTrue(WayfolkTests.stored(h,tools,Items.IRON_SWORD)==1 && WayfolkTests.count(name,Items.IRON_SWORD)==1,"own/requested swords lost or duplicated");
            for(int i=0;i<deliveredTools.getContainerSize();i++) if(deliveredTools.getItem(i).is(Items.IRON_SWORD))
                h.assertTrue(deliveredTools.getItem(i).getDamageValue()==0 && !deliveredTools.getItem(i).hasCustomHoverName(),"defense delivered the used working sword instead of the fresh craft");
            h.assertTrue(WayfolkTests.stored(h,food,Items.BREAD)==4 && WayfolkTests.count(name,Items.BREAD)==2,"requested bread was eaten or duplicated");
            for(int i=0;i<deliveredFood.getContainerSize();i++) if(deliveredFood.getItem(i).is(Items.BREAD))
                h.assertTrue(!deliveredFood.getItem(i).hasCustomHoverName(),"own named provisions were delivered");
            boolean ownIntact=false;
            for(var item:folk.getInventory().items) if(item.is(Items.BREAD) && item.hasCustomHoverName() && item.getCount()==2) ownIntact=true;
            h.assertTrue(ownIntact,"own provisions/NBT were consumed or changed");
            h.assertTrue(WayfolkTests.count(name,Items.CARROT)<8,"unreserved food was not actually eaten");
            h.assertTrue(WayfolkTests.stored(h,metals,Items.IRON_INGOT)+WayfolkTests.count(name,Items.IRON_INGOT)==0
                && WayfolkTests.stored(h,food,Items.WHEAT)+WayfolkTests.count(name,Items.WHEAT)==0,"requested recipe ingredients were not conserved");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal busy sword/bread request defended and ate alternate food while parked own copies/NBT and fresh exact deliveries were preserved");
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            for(var mob:OWNED_MOBS) mob.discard();
            h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        });
    }
    @GameTest(template="empty16",timeoutTicks=12000,batch="survival_recipe_inputs")
    public static void goldenCarrotInputSurvivesReloadAndRealFoodRecovery(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        h.getLevel().getServer().setDifficulty(Difficulty.PEACEFUL,true);
        BlockPos food=new BlockPos(1,1,1),metals=new BlockPos(3,1,1);
        h.setBlock(food,Blocks.CHEST); h.setBlock(metals,Blocks.CHEST);
        h.setBlock(14,1,14,Blocks.CRAFTING_TABLE);
        // Reproduce the observed nearest-table failure deterministically within
        // this arena, rather than relying on a neighboring test's sealed table.
        for(int x=5;x<=11;x++) for(int z=5;z<=11;z++) {
            h.setBlock(x,4,z,Blocks.BRICKS);
            if(x==5 || x==11 || z==5 || z==11) for(int y=1;y<=3;y++) h.setBlock(x,y,z,Blocks.BRICKS);
        }
        h.setBlock(8,1,8,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(food)).setItem(0,new ItemStack(Items.CARROT));
        ((Container)h.getBlockEntity(metals)).setItem(0,new ItemStack(Items.GOLD_NUGGET,8));
        String name=WayfolkTests.spawn(h,new BlockPos(2,1,2),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.BREAD,2));
        var player=visitor(h,"RecipeInputCheck");
        boolean[] reloading={false},hungry={false};
        int generation=ReloadCoordinator.generation();
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"metals",metals));
            tell(player,name,"Please craft one golden carrot and put the new item in shared storage.");
        });
        h.succeedWhen(()->{
            h.assertTrue(folk.isAlive(),"ingredient-reserve participant died");
            if(!reloading[0] && WayfolkTests.count(name,Items.CARROT)==1
                && "true".equals(WayfolkTests.lua(name,"storage.requestedOutstanding('carrot',true)==1"))) {
                reloading[0]=true; ReloadCoordinator.request("lua");
            }
            if(reloading[0] && ReloadCoordinator.status().get("phase").getAsString().equals("rejected"))
                h.fail("ingredient-reserve reload rejected: "+ReloadCoordinator.status());
            if(!hungry[0] && reloading[0] && ReloadCoordinator.generation()>generation
                && ReloadCoordinator.status().get("phase").getAsString().equals("committed")) {
                h.assertTrue(WayfolkTests.count(name,Items.CARROT)==1,"reload missed the carried recipe-input phase");
                h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests')[1]; return r.status=='working' and r.outputs[1].ingredientReserve.carrot==1")),"reload lost the active recipe input receipt");
                // Explicit isolated hunger, not claimed damage or a main-world change.
                folk.getFoodData().setFoodLevel(10); folk.getFoodData().setSaturation(0);
                hungry[0]=true;
                WayfolkTests.lua(name,"local original=useHeldItem; useHeldItem=function(slot,item) local held=storage.requestedOutstanding('carrot',true); local result,reason=original(slot,item); if held>0 and result then memory.set('test_ingredient_food',item) end; return result,reason end");
            }
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].kind=='craft' and r[1].status=='done' and r[1].outputs[1].delivered==1 and not memory.get('__transfer')")),"ordinary golden-carrot request did not finish");
            h.assertTrue(reloading[0] && hungry[0],"fixture missed active input reload/hunger");
            h.assertTrue("bread".equals(WayfolkTests.lua(name,"memory.get('test_ingredient_food')")),"recovery did not eat alternate food while the raw carrot was reserved");
            h.assertTrue(WayfolkTests.count(name,Items.BREAD)<2 && folk.getFoodData().getFoodLevel()>10,"alternate food was not actually consumed");
            h.assertTrue(WayfolkTests.stored(h,food,Items.GOLDEN_CARROT)==1 && WayfolkTests.count(name,Items.GOLDEN_CARROT)==0,"fresh golden carrot was lost or duplicated");
            h.assertTrue(WayfolkTests.stored(h,food,Items.CARROT)+WayfolkTests.count(name,Items.CARROT)==0
                && WayfolkTests.stored(h,metals,Items.GOLD_NUGGET)+WayfolkTests.count(name,Items.GOLD_NUGGET)==0,"one raw carrot/eight nuggets did not become exactly one new output");
            h.assertTrue("0".equals(WayfolkTests.lua(name,"storage.requestedOutstanding('carrot',true)")),"terminal crafting retained an ingredient reservation");
            BlockPos usableTable=h.absolutePos(new BlockPos(14,1,14));
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local t=memory.get('crafting_table'); return t.x=="+usableTable.getX()+" and t.y=="+usableTable.getY()+" and t.z=="+usableTable.getZ())),"request did not select the reachable table beyond the sealed nearer one");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal golden-carrot craft retained its actual input through Lua reload and alternate-bread recovery, with exact carrot1/nuggets8 -> output1; hunger was isolated staging");
            h.getLevel().getServer().getPlayerList().remove(player); WayfolkTests.despawn(h,name);
        });
    }
    /** Invoked by the separate focused holder; never runs in the continuing world. */
    public static void futureRecipeInputSurvivesIntermediateCraftAndReload(GameTestHelper h) throws java.io.IOException {
        resetOwned(h); WayfolkTests.floor(h);
        var server=h.getLevel().getServer();
        server.setDifficulty(Difficulty.NORMAL,true);
        BlockPos food=new BlockPos(1,1,1),metals=new BlockPos(14,1,1);
        h.setBlock(food,Blocks.CHEST); h.setBlock(metals,Blocks.CHEST);
        h.setBlock(14,1,14,Blocks.CRAFTING_TABLE);
        ((Container)h.getBlockEntity(metals)).setItem(0,new ItemStack(Items.GOLD_INGOT));
        String name=WayfolkTests.spawn(h,new BlockPos(2,1,2),Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")));
        OWNED_BOTS.add(name);
        var folk=Folks.get(name);
        folk.getInventory().setItem(0,new ItemStack(Items.CARROT));
        folk.getInventory().setItem(1,new ItemStack(Items.BREAD,2));
        var player=visitor(h,"FutureInputCheck");
        Vec3 observer=h.absoluteVec(new Vec3(4.5,1,12.5));
        player.teleportTo(h.getLevel(),observer.x,observer.y,observer.z,0,0);
        boolean[] hungry={false},reloading={false},finished={false};
        int generation=ReloadCoordinator.generation();
        long[] started={0};
        h.onEachTick(()->{
            if(finished[0]) return;
            if(!folk.isAlive()) { finished[0]=true; h.fail("future-input participant died"); }
            if(hungry[0] && WayfolkTests.count(name,Items.CARROT)==0
                && WayfolkTests.count(name,Items.GOLDEN_CARROT)==0 && WayfolkTests.stored(h,food,Items.GOLDEN_CARROT)==0) {
                CompoundTag nbt=new CompoundTag(); folk.saveWithoutId(nbt);
                org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("future-input failure: carrot consumed before output, food={}, inventory={}, use={}",folk.getFoodData().getFoodLevel(),nbt.getList("Inventory",10),WayfolkTests.lua(name,"local p=memory.get('test_future_food'); return p and p.item..':'..p.hold or 'none'"));
                finished[0]=true;
                h.fail("the final recipe's raw carrot was consumed during prerequisite work");
            }
        });
        h.runAfterDelay(3,()->{
            WayfolkTests.lua(name,WayfolkTests.chestRegistration(h,"food",food)+WayfolkTests.chestRegistration(h,"metals",metals));
            WayfolkTests.lua(name,"""
                local originalUse=useHeldItem
                useHeldItem=function(slot,item)
                  local hold=storage.requestedOutstanding('carrot',true)
                  local result=table.pack(originalUse(slot,item))
                  if result[1] then memory.set('test_future_food',{item=item,hold=hold,at=tick}) end
                  return table.unpack(result,1,result.n)
                end
                local nativeSay=say
                say=function(message,key)
                  nativeSay(message,key)
                  if key==memory.get('test_future_activity_key') then
                    memory.set('test_future_activity',{text=message,state=memory.get('requests')[1].status,at=tick})
                  end
                end
                local nativeDecision=on_decision
                on_decision=function(key,choice,details)
                  if key:match('^chat_route:') and choice=='activity' then memory.set('test_future_activity_key',key:gsub('^chat_route:','intent:')) end
                  return nativeDecision(key,choice,details)
                end
                """);
            // No instructions to make nuggets or preserve ingredients: one normal order.
            tell(player,name,"Please craft one golden carrot and deliver it to shared storage.");
        });
        h.succeedWhen(()->{
            if(!hungry[0] && WayfolkTests.count(name,Items.CARROT)==1 && "true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and r[1] and r[1].status=='working' and storage.requestedOutstanding('gold_ingot',true)>0"))) {
                hungry[0]=true; started[0]=h.getTick();
                // Explicit staged injury/hunger makes the raw carrot the best
                // unreserved meal; alternative bread must be used instead.
                folk.setHealth(14); folk.getFoodData().setFoodLevel(17); folk.getFoodData().setSaturation(0);
                tell(player,name,"What are you working on right now?");
            }
            if(hungry[0] && !reloading[0] && WayfolkTests.count(name,Items.GOLD_NUGGET)==9
                && WayfolkTests.count(name,Items.CARROT)==1 && WayfolkTests.count(name,Items.GOLDEN_CARROT)==0) {
                reloading[0]=true; ReloadCoordinator.request("lua");
            }
            if(reloading[0] && ReloadCoordinator.status().get("phase").getAsString().equals("rejected"))
                h.fail("future-input reload rejected: "+ReloadCoordinator.status());
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local r=memory.get('requests'); return r and #r==1 and r[1].kind=='craft' and r[1].status=='done' and r[1].outputs[1].delivered==1 and not memory.get('__transfer')")),"one ordinary prerequisite order has not delivered");
            h.assertTrue(hungry[0] && reloading[0] && ReloadCoordinator.generation()>generation
                && ReloadCoordinator.status().get("phase").getAsString().equals("committed"),"future-input case missed active prerequisite/reload stages");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local p=memory.get('test_future_food'); return p and p.item=='bread' and p.hold>0")),"alternate food was not used while the final raw carrot was held");
            h.assertTrue(WayfolkTests.stored(h,food,Items.GOLDEN_CARROT)==1 && WayfolkTests.count(name,Items.GOLDEN_CARROT)==0,"golden carrot was not delivered exactly once");
            h.assertTrue(WayfolkTests.stored(h,metals,Items.GOLD_INGOT)+WayfolkTests.count(name,Items.GOLD_INGOT)==0
                && WayfolkTests.stored(h,metals,Items.GOLD_NUGGET)+WayfolkTests.count(name,Items.GOLD_NUGGET)==1
                && WayfolkTests.count(name,Items.CARROT)==0,"ingot1/carrot1 did not conserve output1 plus leftover nugget1");
            h.assertTrue(WayfolkTests.count(name,Items.BREAD)<2 && folk.getFoodData().getFoodLevel()>=18,"real alternative food recovery was not observed");
            h.assertTrue("true".equals(WayfolkTests.lua(name,"local p=memory.get('test_future_activity'); return p and p.state=='working' and not p.text:find('not working',1,true)")),"normal busy status did not reach the original recipient during the physical work");
            h.assertTrue("0".equals(WayfolkTests.lua(name,"storage.requestedOutstanding('carrot',true)")),"finished prerequisite order retained its raw input hold");
            org.slf4j.LoggerFactory.getLogger("WayfolkSurvivalRehearsal").info("normal one-order ingot1/carrot1 -> nugget9 -> delivered golden_carrot1 + leftover nugget1; alternate bread, busy status and active Lua reload verified over {} physical ticks; hunger/injury staged",h.getTick()-started[0]);
            finished[0]=true;
            server.getPlayerList().remove(player); WayfolkTests.despawn(h,name);
            server.setDifficulty(Difficulty.PEACEFUL,true);
        });
    }
}
