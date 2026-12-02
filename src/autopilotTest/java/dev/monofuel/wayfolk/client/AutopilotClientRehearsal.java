package dev.monofuel.wayfolk.client;

import com.google.gson.*;
import dev.monofuel.wayfolk.client.nim.Wayfolk;
import java.nio.file.*;
import net.minecraft.client.*;
import net.minecraft.client.gui.screens.*;
import net.minecraft.client.multiplayer.*;
import net.minecraft.client.multiplayer.resolver.ServerAddress;
import net.minecraft.core.BlockPos;
import net.minecraft.world.item.Items;
import net.minecraftforge.api.distmarker.Dist;
import net.minecraftforge.client.event.RenderGuiEvent;
import net.minecraftforge.event.TickEvent;
import net.minecraftforge.eventbus.api.SubscribeEvent;
import net.minecraftforge.fml.common.Mod;
import org.lwjgl.glfw.GLFW;

/** Finite private-display rehearsal against a separately owned vanilla server.
 * This test source set is never packaged in the released mod. */
@Mod.EventBusSubscriber(modid="wayfolk",value=Dist.CLIENT,bus=Mod.EventBusSubscriber.Bus.FORGE)
public final class AutopilotClientRehearsal {
    private static int stage,ticks,started,pausedAt;
    private static long wallStart=System.nanoTime();
    private static String actor;
    private static net.minecraft.world.phys.Vec3 startPosition;
    private static final boolean CORRECTIONS=Boolean.getBoolean("wayfolk.autopilot.corrections");
    private static boolean shot;
    private static final Minecraft MC=Minecraft.getInstance();
    private static final Path OUTPUT=Path.of("rehearsal-result.txt");
    private static void fail(String why) {
        try {Files.writeString(OUTPUT,"FAILED stage="+stage+" tick="+ticks+" "+why+"\n"+Autopilot.INSTANCE.view());}catch(Exception ignored){}
        System.err.println("AUTOPILOT REHEARSAL FAILED: "+why); MC.stop(); stage=99;
    }
    private static void check(boolean ok,String why) { if(!ok) throw new AssertionError(why); }
    private static int count(net.minecraft.world.item.Item item) {
        return MC.player.getInventory().items.stream().filter(s->s.is(item)&&!PilotWorld.custom(s)).mapToInt(s->s.getCount()).sum();
    }
    private static void photo(String file) {
        Screenshot.grab(MC.gameDirectory,file,MC.getInstance().getMainRenderTarget(),c->{});
    }
    @SubscribeEvent public static void tick(TickEvent.ClientTickEvent event) {
        if(!Boolean.getBoolean("wayfolk.autopilot.rehearsal") || event.phase!=TickEvent.Phase.END || stage==99) return;
        ticks++;
        if(System.nanoTime()-wallStart>java.util.concurrent.TimeUnit.SECONDS.toNanos(240)) {fail("finite rehearsal deadline");return;}
        try {
            var pilot=Autopilot.INSTANCE;
            if(stage==0 && MC.screen instanceof TitleScreen) {
                if(CORRECTIONS) GLFW.glfwSetWindowSize(MC.getWindow().getWindow(),1320,880);
                int port=Integer.getInteger("wayfolk.autopilot.testPort",25571);
                String address="127.0.0.1:"+port;
                ConnectScreen.startConnecting(MC.screen,MC,ServerAddress.parseString(address),new ServerData("Isolated vanilla rehearsal",address,false),false);
                stage=1;
            } else if(stage==1 && MC.player!=null && MC.level!=null) {
                // The separate console fixture must signal readiness by giving
                // exactly two old logs. No privileged world writes in this client.
                MC.options.pauseOnLostFocus=false; MC.options.guiScale().set(CORRECTIONS?3:2); MC.resizeDisplay();
                MC.options.getSoundSourceOptionInstance(net.minecraft.sounds.SoundSource.MASTER).set(0.0);
                if(count(Items.OAK_LOG)!=(CORRECTIONS?0:2) || MC.player.getY()<63.9 || MC.player.getY()>64.1 ||
                    !MC.level.getBlockState(new BlockPos(-3,64,2)).is(net.minecraft.world.level.block.Blocks.GOLD_BLOCK)) return;
                GLFW.glfwFocusWindow(MC.getWindow().getWindow()); MC.setScreen(null);
                MC.player.setYRot(CORRECTIONS?180:0); MC.player.setXRot(0);
                startPosition=MC.player.position();
                pilot.open(); stage=2;started=ticks;
            } else if(stage==2 && pilot.ready() && ticks-started>20) {
                var f=Autopilot.class.getDeclaredField("actor"); f.setAccessible(true);actor=(String)f.get(pilot);
                check(MC.getSingleplayerServer()==null,"rehearsal must use remote vanilla authority");
                if(Boolean.getBoolean("wayfolk.autopilot.uiOnly")) {stage=7;started=ticks;return;}
                if(!Boolean.getBoolean("wayfolk.autopilot.testModel")) Wayfolk.evalLua(actor,"decide=function() return true end;return true");
                pilot.remember("Private demo note: leave the stone marker and custom cobblestone untouched.");
                photo("autopilot-task.png");
                pilot.submit(CORRECTIONS?"Make one crafting bench":"Gather 3 oak logs and make one crafting table");
                check(pilot.control.controlling(),"explicit handover failed: "+pilot.notice());
                if(CORRECTIONS) {
                    check(MC.screen instanceof AutopilotOverlayScreen && !MC.mouseHandler.isMouseGrabbed(),"AI did not release the cursor");
                    GLFW.glfwSetCursorPos(MC.getWindow().getWindow(),620,210);
                    net.minecraftforge.common.MinecraftForge.EVENT_BUS.post(new net.minecraftforge.client.event.InputEvent.MouseButton.Pre(0,GLFW.GLFW_PRESS,0));
                    check(pilot.control.controlling(),"mouse interaction revoked autopilot");
                    pilot.open();
                    MC.screen.children().stream().filter(c->c instanceof net.minecraft.client.gui.components.EditBox).map(c->(net.minecraft.client.gui.components.EditBox)c).findFirst().orElseThrow().setValue("A draft only, not a new goal");
                    check(pilot.goal().equals("Make one crafting bench") && pilot.control.controlling(),"editing the monitor switched the goal or control");
                    MC.screen.onClose();
                }
                if(!Boolean.getBoolean("wayfolk.autopilot.testModel")) Wayfolk.evalLua(actor,CORRECTIONS?
                    "local r=memory.get('autopilot');on_decision(r.key,'craft_items',{items={{item='crafting_table',count=1}},malformed=0});return true":
                    "local r=memory.get('autopilot');on_decision(r.key,'gather_and_craft',{items={{item='oak_log',count=3},{item='crafting_table',count=1}},malformed=0});return true");
                stage=3;started=ticks;
            } else if(stage==3) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("gather/craft: "+pilot.detail());
                var r=pilot.view().getAsJsonObject("task");
                if(r.has("breaks") && r.get("breaks").getAsInt()>=1 && count(Items.OAK_LOG)>=(CORRECTIONS?1:3)) {
                    if(CORRECTIONS) AutopilotEvents.key(new net.minecraftforge.client.event.InputEvent.Key(GLFW.GLFW_KEY_F8,0,GLFW.GLFW_PRESS,0));
                    else pilot.pause("Controlled manual takeover during a real harvest.");
                    pausedAt=ticks;
                    stage=4;
                }
            } else if(stage==4 && ticks-pausedAt>=12) {
                check(!pilot.control.controlling(),"pause acquired control");
                check(pilot.phase().equals("paused"),"pause did not persist");
                MC.getConnection().getConnection().disconnect(net.minecraft.network.chat.Component.literal("Isolated reconnect check"));
                MC.clearLevel(new TitleScreen());stage=40;started=ticks;
            } else if(stage==40 && MC.player==null && ticks-started>20) {
                String address="127.0.0.1:"+Integer.getInteger("wayfolk.autopilot.testPort",25571);
                ConnectScreen.startConnecting(new TitleScreen(),MC,ServerAddress.parseString(address),new ServerData("Isolated reconnect",address,false),false);
                stage=41;started=ticks;
            } else if(stage==41 && pilot.ready() && MC.player!=null && ticks-started>30) {
                check(!pilot.control.controlling(),"reconnect silently resumed");
                var task=pilot.view().getAsJsonObject("task");
                check(task.getAsJsonArray("plan").get(0).getAsJsonObject().get("target").getAsInt()==(CORRECTIONS?1:5),"reconnect changed original target");
                GLFW.glfwFocusWindow(MC.getWindow().getWindow());MC.setScreen(null);
                pilot.resume();stage=5;
            } else if(stage==5) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("resumed harvest: "+pilot.detail());
                if(!pilot.phase().equals("done")) return;
                check(count(Items.CRAFTING_TABLE)==1,"actual crafting table missing");
                if(CORRECTIONS) {
                    check(count(Items.OAK_LOG)==0 && count(Items.OAK_PLANKS)==0,"unnecessary resources harvested or lost");
                    check(MC.player.position().distanceTo(startPosition)>3,"no actual resource approach");
                    check(pilot.goal().equals("Make one crafting bench"),"original goal was replaced by a substep");
                    check(!pilot.view().getAsJsonObject("task").has("workBlock"),"completed goal retained an unfinished harvest receipt");
                    check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"custom stock changed");
                    check(!pilot.control.controlling(),"completion retained character inputs");
                    pilot.open();
                    Files.writeString(OUTPUT,"PASS real vanilla goal: crafting bench from empty ordinary inventory; camera away; autonomous tree discovery/actual route/harvest1/recipe output1; free cursor and monitor drafting do not change goal; F8 takeover and reconnect preserve exact original target; custom2 retained\n"+pilot.view());
                    stage=7;started=ticks;return;
                }
                check(count(Items.OAK_LOG)==4,"old2+new3-1 recipe log conservation");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"custom stock changed");
                check(MC.level.getBlockState(new BlockPos(3,64,5)).is(net.minecraft.world.level.block.Blocks.STONE),"unrelated marker changed");
                check(!pilot.control.controlling(),"completion did not return control");
                photo("autopilot-harvest-complete.png");
                tool();
            } else if(stage==61) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("normal table menu craft: "+pilot.detail());
                if(!pilot.phase().equals("done")) return;
                check(count(Items.WOODEN_PICKAXE)==1 && count(Items.CRAFTING_TABLE)==1 && count(Items.OAK_LOG)==2 && count(Items.OAK_PLANKS)==3 && count(Items.STICK)==2,"3x3 output/old-stock/input conservation");
                finish();
            }
        } catch(Throwable e) { e.printStackTrace();fail(e.toString()); }
    }
    private static void tool() {
        Wayfolk.evalLua(actor,"decide=function() return true end;return true");
        Autopilot.INSTANCE.submit("Make one wooden pickaxe from my carried supplies");
        Wayfolk.evalLua(actor,"local r=memory.get('autopilot');on_decision(r.key,'craft_items',{items={{item='wooden_pickaxe',count=1}},malformed=0});return true");
        stage=61;
    }
    private static void finish() throws Exception {
        var p=Autopilot.INSTANCE;
        p.open();
        Files.writeString(OUTPUT,"PASS remote VANILLA server / actual survival harvest3 / craft table1 / old2+new3-1=4 logs / subsequent actual 3x3 pickaxe1 leaves2logs+3planks+2sticks / custom2 retained / manual pause+disconnect+reconnect+explicit resume / exact target retained / control returned / "+(Boolean.getBoolean("wayfolk.autopilot.testModel")?"real configured model combined harvest+craft goal":"controlled interpretation only")+"\n"+p.view());
        stage=7;started=ticks;
    }
    @SubscribeEvent public static void rendered(TickEvent.RenderTickEvent event) {
        if(event.phase!=TickEvent.Phase.END) return;
        if(stage==7 && ticks-started>15) {
            photo("autopilot-complete-monitor.png");
            MC.options.guiScale().set(CORRECTIONS?2:3);MC.resizeDisplay();stage=8;started=ticks;
        } else if(stage==8 && ticks-started>15) {
            photo("autopilot-compact-monitor.png");
            press("Thinking");stage=9;started=ticks;
        } else if(stage==9 && ticks-started>15) {
            photo("autopilot-thinking.png");press("Memories");stage=10;started=ticks;
        } else if(stage==10 && ticks-started>15) {
            photo("autopilot-memories.png");stage=11;started=ticks;
        } else if(stage==11 && ticks-started>20) {
            if(Boolean.getBoolean("wayfolk.autopilot.uiOnly")) {
                try {Files.writeString(Path.of("ui-rehearsal-result.txt"),"PASS Task/Thinking/Memories rendered at GUI scales2/3; no gameplay order or model request\n");}
                catch(Exception e) {throw new IllegalStateException(e);}
            }
            System.out.println("AUTOPILOT REHEARSAL PASS");MC.stop();stage=99;
        }
    }
    private static void press(String text) {
        MC.screen.children().stream().filter(c->c instanceof net.minecraft.client.gui.components.Button b && b.getMessage().getString().equals(text))
            .map(c->(net.minecraft.client.gui.components.Button)c).findFirst().orElseThrow().onPress();
    }
}
