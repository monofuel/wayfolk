package dev.monofuel.wayfolk.client;

import com.google.gson.*;
import dev.monofuel.wayfolk.client.nim.Wayfolk;
import java.nio.file.*;
import net.minecraft.client.*;
import net.minecraft.client.gui.screens.*;
import net.minecraft.client.multiplayer.*;
import net.minecraft.client.multiplayer.resolver.ServerAddress;
import net.minecraft.core.BlockPos;
import net.minecraft.network.chat.Component;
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
    private static final boolean GOALS=Boolean.getBoolean("wayfolk.autopilot.goals");
    private static final boolean SPLIT_FURNACE=Boolean.getBoolean("wayfolk.autopilot.splitFurnace");
    private static final boolean FURNACE_RECONNECT=Boolean.getBoolean("wayfolk.autopilot.furnaceReconnect");
    private static final String FURNACE_RECOVERY=System.getProperty("wayfolk.autopilot.furnaceRecovery","");
    private static final boolean RETAIN_FURNACE_FUEL=FURNACE_RECOVERY.equals("preflightFuel");
    private static final String MINING_RECEIPT=System.getProperty("wayfolk.autopilot.miningReceipt","");
    private static final boolean RESUME_GOALS=Boolean.getBoolean("wayfolk.autopilot.resumeGoals");
    private static final boolean WOOD_FUEL=Boolean.getBoolean("wayfolk.autopilot.woodFuel");
    private static final boolean ACQUISITION=Boolean.getBoolean("wayfolk.autopilot.acquisition");
    private static final boolean BASICS=Boolean.getBoolean("wayfolk.autopilot.basics");
    private static final boolean TREES=Boolean.getBoolean("wayfolk.autopilot.trees");
    private static final boolean TREE_PILLAR=Boolean.getBoolean("wayfolk.autopilot.treePillar");
    private static final boolean TREE_PILLAR_SUPPLY=Boolean.getBoolean("wayfolk.autopilot.treePillarSupply");
    private static final boolean RECIPE_TIMBER_SHORTFALL="1".equals(System.getenv("WAYFOLK_REHEARSE_RECIPE_TIMBER"));
    private static final String TIMBER_REQUEST="Make five crafting benches";
    private static final boolean PYRAMID_SUPPLY=Boolean.getBoolean("wayfolk.autopilot.pyramidSupply");
    private static final String FAR_TABLE_SCENE=System.getenv().getOrDefault("WAYFOLK_REHEARSE_FAR_TABLE", "");
    private static final boolean TABLE_RECEIPT=FAR_TABLE_SCENE.equals("receipt");
    private static final boolean SEALED_FAR_TABLE=FAR_TABLE_SCENE.equals("sealed") || TABLE_RECEIPT;
    private static final boolean FAR_TABLE=FAR_TABLE_SCENE.equals("1") || SEALED_FAR_TABLE;
    private static final BlockPos FAR_WORKSTATION = new BlockPos(33, 64, 0);
    private static final BlockPos HIDDEN_WORKSTATION = new BlockPos(18, 64, -4);
    private static boolean reachedFarWorkstation;
    private static BlockPos interruptedTable;
    private static final boolean STATION_SITE=Boolean.getBoolean("wayfolk.autopilot.stationSite");
    private static final boolean DIRT_RESUME=Boolean.getBoolean("wayfolk.autopilot.dirtResume");
    private static BlockPos interruptedDirt;
    private static final boolean TREE_WIDE=Boolean.getBoolean("wayfolk.autopilot.treeWide");
    private static final boolean MODEL_TREE_WIDE=TREE_WIDE&&Boolean.getBoolean("wayfolk.autopilot.testModel");
    private static final int WIDE_TABLES=Boolean.getBoolean("wayfolk.autopilot.testModel")?1:2;
    private static final boolean TREE_CANCEL=Boolean.getBoolean("wayfolk.autopilot.treeCancel");
    private static String acceptedKey;
    private static boolean shot, upperLogSelected;
    private static boolean resumedSplitFurnace;
    private static boolean resumedFurnaceFuel;
    private static PilotContainer furnaceInspection;
    private static long originalCookStart, originalCookDeadline;
    private static int manuallyRecoveredOre;
    private static BlockPos receiptOre;
    private static int activePickSlot;
    private static BlockPos cancelledSupport;
    private static BlockPos interruptedSoil;
    private static boolean cleanedCancelledSupport;
    private static boolean wideTakeoverChecked;
    private static int widePausedLogs;
    private static net.minecraft.world.phys.Vec3 widePausedPosition;
    private static final Minecraft MC=Minecraft.getInstance();
    private static final Path OUTPUT=Path.of("rehearsal-result.txt");
    private static void fail(String why) {
        try {Files.writeString(OUTPUT,"FAILED stage="+stage+" tick="+ticks+" feet="+(MC.player==null?"disconnected":MC.player.position())+" "+why+"\n"+Autopilot.INSTANCE.view());}catch(Exception ignored){}
        System.err.println("AUTOPILOT REHEARSAL FAILED: "+why); MC.stop(); stage=99;
    }
    private static void check(boolean ok,String why) { if(!ok) throw new AssertionError(why); }
    private static int count(net.minecraft.world.item.Item item) {
        return MC.player.getInventory().items.stream().filter(s->s.is(item)&&!PilotWorld.custom(s)).mapToInt(s->s.getCount()).sum();
    }
    private static int namedSpruce() {
        return MC.player.getInventory().items.stream().filter(s->s.is(Items.SPRUCE_LOG)&&s.hasCustomHoverName())
            .mapToInt(s->s.getCount()).sum();
    }
    private static int wideLogs() {
        int count=0;
        for(int x=8;x<=9;x++) for(int z=0;z<=1;z++) for(int y=64;y<=67;y++) {
            if(MC.level.getBlockState(new BlockPos(x,y,z)).is(net.minecraft.world.level.block.Blocks.SPRUCE_LOG)) count++;
        }
        return count;
    }
    private static void photo(String file) {
        Screenshot.grab(MC.gameDirectory,file,MC.getInstance().getMainRenderTarget(),c->{});
    }
    @SubscribeEvent public static void tick(TickEvent.ClientTickEvent event) {
        if(!Boolean.getBoolean("wayfolk.autopilot.rehearsal") || event.phase!=TickEvent.Phase.END || stage==99) return;
        ticks++;
        if(System.nanoTime()-wallStart>java.util.concurrent.TimeUnit.SECONDS.toNanos(ACQUISITION?900:GOALS||PYRAMID_SUPPLY?600:240)) {fail("finite rehearsal deadline");return;}
        try {
            var pilot=Autopilot.INSTANCE;
            if(stage==0 && MC.screen instanceof TitleScreen) {
                if(CORRECTIONS) GLFW.glfwSetWindowSize(MC.getWindow().getWindow(),1320,880);
                int port=Integer.getInteger("wayfolk.autopilot.testPort",25571);
                String address="127.0.0.1:"+port;
                ConnectScreen.startConnecting(MC.screen,MC,ServerAddress.parseString(address),new ServerData("Isolated vanilla rehearsal",address,false),false);
                stage=1;
            } else if(stage==1 && MC.player!=null && MC.level!=null) {
                // The separate console fixture signals readiness with the gold marker.
                // The model-driven tree starts without oak logs or recipe ingredients.
                MC.options.pauseOnLostFocus=false; MC.options.guiScale().set(CORRECTIONS?3:2); MC.resizeDisplay();
                MC.options.getSoundSourceOptionInstance(net.minecraft.sounds.SoundSource.MASTER).set(0.0);
                if(!RESUME_GOALS && (count(Items.OAK_LOG)!=(STATION_SITE||DIRT_RESUME||MODEL_TREE_WIDE?0:ACQUISITION?0:GOALS?3:CORRECTIONS?0:2) || MC.player.getY()<63.9 || MC.player.getY()>64.1) ||
                    !MC.level.getBlockState(new BlockPos(-3,64,2)).is(net.minecraft.world.level.block.Blocks.GOLD_BLOCK)) return;
                if (FAR_TABLE && (count(Items.IRON_INGOT) != 3 || countNamedIronIngots() != 1 || count(Items.STICK) != 2
                    || count(Items.OAK_PLANKS) != (SEALED_FAR_TABLE ? 4 : 0)
                    || MC.player.blockPosition().getX() != 0 || MC.player.blockPosition().getZ() != 0
                    || !MC.level.getBlockState(FAR_WORKSTATION).is(net.minecraft.world.level.block.Blocks.CRAFTING_TABLE)
                    || !MC.level.getBlockState(HIDDEN_WORKSTATION).is(net.minecraft.world.level.block.Blocks.CRAFTING_TABLE))) return;
                if(STATION_SITE && (count(Items.OAK_PLANKS)!=7 || count(Items.STICK)!=2
                    || MC.player.blockPosition().getX()!=0 || MC.player.blockPosition().getZ()!=0)) return;
                if(DIRT_RESUME && (MC.player.blockPosition().getX()!=0 || MC.player.blockPosition().getZ()!=0
                    || MC.player.getInventory().items.stream().noneMatch(s->s.is(Items.DIRT)&&s.hasCustomHoverName()))) return;
                if(PYRAMID_SUPPLY && count(Items.STONE_PICKAXE)!=1) return;
                if(RECIPE_TIMBER_SHORTFALL && (count(Items.SPRUCE_LOG)!=1 || namedSpruce()!=2)) return;
                GLFW.glfwFocusWindow(MC.getWindow().getWindow()); MC.setScreen(null);
                MC.player.setYRot(CORRECTIONS?180:0); MC.player.setXRot(0);
                startPosition=MC.player.position();
                pilot.open(); stage=2;started=ticks;
            } else if(stage==2 && pilot.ready() && ticks-started>20) {
                var f=Autopilot.class.getDeclaredField("actor"); f.setAccessible(true);actor=(String)f.get(pilot);
                check(MC.getSingleplayerServer()==null,"rehearsal must use remote vanilla authority");
                if (FAR_TABLE) {
                    check(FAR_WORKSTATION.distSqr(MC.player.blockPosition()) > 24 * 24, "table is within the old observation limit");
                    String instrumented = Wayfolk.evalLua(actor, """
                        local scan=findBlocks
                        function findBlocks(name,radius,after)
                          local rows=scan(name,radius,after)
                          if name=='crafting_table' and not memory.get('fixture_first_station_scan') then
                            local far,hidden=false,false
                            for _,p in ipairs(rows or {}) do
                              if p.x==33 and p.y==64 and p.z==0 then far=true end
                              if p.x==18 and p.y==64 and p.z==-4 then hidden=true end
                            end
                            memory.set('fixture_first_station_scan',{far=far,hidden=hidden})
                          end
                          return rows
                        end
                        return true
                        """);
                    check(instrumented.equals("true"), instrumented);
                    if (TABLE_RECEIPT) {
                        String waiting = Wayfolk.evalLua(actor, """
                            local place=placeAt
                            function placeAt(...)
                              local ok=place(...)
                              if ok and select(5,...)=='^crafting_table$' then waitTicks(30) end
                              return ok
                            end
                            return true
                            """);
                        check(waiting.equals("true"), waiting);
                    }
                    goal("Make one iron pickaxe", "craft_items", "{items={{item='iron_pickaxe',count=1}},malformed=0}");
                    if (TABLE_RECEIPT) acceptedKey=taskReceipt().get("key").getAsString();
                    stage=108;return;
                }
                if(RECIPE_TIMBER_SHORTFALL) {
                    check(count(Items.SPRUCE_PLANKS)==0&&count(Items.CRAFTING_TABLE)==0,"crafted supplies were present before the request");
                    goal(TIMBER_REQUEST,"craft_items","{items={{item='crafting_table',count=5}},malformed=0}");
                    acceptedKey=taskReceipt().get("key").getAsString();
                    stage=111;return;
                }
                if(DIRT_RESUME) {
                    check(count(Items.DIRT)==0, "ordinary dirt must be gathered");
                    goal("Harvest three dirt","mine_resource","{items={{item='dirt',count=3}},malformed=0}");
                    acceptedKey=taskReceipt().get("key").getAsString();
                    stage=83;
                    return;
                }
                if(STATION_SITE) {
                    check(MC.level.getBlockState(new BlockPos(1,64,0)).is(net.minecraft.world.level.block.Blocks.GLASS)
                        && MC.level.getBlockState(new BlockPos(2,64,0)).isAir()
                        && MC.level.getBlockState(new BlockPos(-2,64,0)).isAir(),
                        "the opposite candidate faces were not observed");
                    tool();
                    acceptedKey=taskReceipt().get("key").getAsString();
                    return;
                }
                if(PYRAMID_SUPPLY) {
                    if(RESUME_GOALS) {
                        var saved=taskReceipt();
                        int placed=saved.getAsJsonObject("structurePlan").get("placed").getAsInt();
                        check(pilot.goal().equals("Make a pyramid of cobblestone")&&(placed==0||placed==5)&&
                            count(Items.COBBLESTONE)==35-placed&&
                            saved.getAsJsonObject("buildSupply").get("harvested").getAsInt()==35&&!pilot.control.controlling(),
                            "saved quarry trip or original pyramid goal changed");
                        pilot.resume();
                    } else {
                        check(count(Items.COBBLESTONE)==0&&new PilotWorld(MC).find("stone",12).isEmpty(),"pyramid materials were supplied or initially visible");
                        goal("Make a pyramid of cobblestone","build_structure","{items={{item='cobblestone',count=1}},structure={shape='pyramid',width=5,height=3,depth=5},malformed=0}");
                    }
                    acceptedKey=taskReceipt().get("key").getAsString();stage=71;return;
                }
                if(TREE_WIDE) {
                    check(count(Items.SPRUCE_LOG)==0&&count(Items.CRAFTING_TABLE)==0
                        && (!MODEL_TREE_WIDE || count(Items.OAK_LOG)==0 && count(Items.OAK_PLANKS)==0
                            && count(Items.SPRUCE_PLANKS)==0),"wood or recipe ingredients were pre-supplied");
                    String request=WIDE_TABLES==1?"Harvest four spruce logs and then make one crafting table":
                        "Harvest four spruce logs and then make two crafting tables";
                    if(Boolean.getBoolean("wayfolk.autopilot.testModel")) pilot.submit(request);
                    else goal(request,"gather_and_craft","{items={{item='spruce_log',count=4},{item='crafting_table',count=2}},malformed=0}");
                    acceptedKey=taskReceipt().get("key").getAsString();stage=95;return;
                }
                if(TREES || TREE_PILLAR) {
                    if(TREE_PILLAR && RESUME_GOALS) {
                        var receipt=taskReceipt();
                        check(!pilot.control.controlling()&&pilot.phase().equals("paused")&&receipt.get("breaks").getAsInt()==8,"saved eight-cut tree boundary was not restored");
                        check(pilot.goal().equals("Harvest four logs and make one crafting table")&&count(Items.SPRUCE_LOG)==6,"saved pickup and crafting goal changed");
                        acceptedKey=receipt.get("key").getAsString();shot=true;pilot.resume();stage=92;return;
                    }
                    check(count(Items.SPRUCE_LOG)==0&&count(Items.DIRT)==(TREE_PILLAR_SUPPLY?0:13),"initial tree stock changed");
                    if(TREE_PILLAR_SUPPLY) goal("Make one crafting bench","craft_items","{items={{item='crafting_table',count=1}},malformed=0}");
                    else if(TREE_PILLAR) goal("Harvest four logs and make one crafting table","gather_and_craft","{items={{item='logs',count=4},{item='crafting_table',count=1}},malformed=0}");
                    else goal("Collect two logs","gather_wood","{items={{item='logs',count=2}},malformed=0}");
                    acceptedKey=taskReceipt().get("key").getAsString();stage=92;return;
                }
                if(BASICS) {
                    if(RESUME_GOALS) {
                        check(pilot.goal().equals("Harvest three dirt")&&!pilot.control.controlling(),"same failed dirt goal/control not retained");
                        check(count(Items.SPRUCE_LOG)==4&&count(Items.DIRT)==13,"original physical wood/dirt stock changed before resume");
                        acceptedKey=taskReceipt().get("key").getAsString();
                        pilot.resume();stage=91;return;
                    }
                    var bridge=new PilotWorld(MC);
                    var grass=new BlockPos(1,64,0);var snow=new BlockPos(2,64,0);
                    check(MC.level.getBlockState(grass).is(net.minecraft.world.level.block.Blocks.GRASS),"ordinary grass fixture not received");
                    check(MC.level.getBlockState(snow).is(net.minecraft.world.level.block.Blocks.SNOW),"thin snow fixture not received");
                    check(bridge.walkThrough(MC.level.getBlockState(grass),grass)&&bridge.walkThrough(MC.level.getBlockState(snow),snow),"client adapter erased passable grass/snow");
                    check(!bridge.walkThrough(net.minecraft.world.level.block.Blocks.WHEAT.defaultBlockState(),grass)&&!bridge.walkThrough(net.minecraft.world.level.block.Blocks.POWDER_SNOW.defaultBlockState(),snow)&&!bridge.walkThrough(net.minecraft.world.level.block.Blocks.WITHER_ROSE.defaultBlockState(),grass),"crop, powder snow or harmful flower became walkable");
                    var query=new JsonObject();query.addProperty("x",8.5);query.addProperty("z",0.5);query.addProperty("radius",2.5);
                    var path=JsonParser.parseString(bridge.path(query)).getAsJsonObject();
                    check(path.get("reached").getAsBoolean(),"actual client snapshot did not produce a shared native route through vegetation/snow");
                    Files.writeString(Path.of("basics-route.json"),path.toString());
                    check(count(Items.SPRUCE_LOG)==0&&count(Items.DIRT)==13,"initial ordinary stock changed");
                    goal("Harvest four logs","gather_wood","{items={{item='logs',count=4}},malformed=0}");
                    acceptedKey=taskReceipt().get("key").getAsString();stage=90;return;
                }
                if(Boolean.getBoolean("wayfolk.autopilot.uiOnly")) {
                    var feet=MC.player.blockPosition();
                    Files.writeString(Path.of("observed-feet.txt"),MC.player.position()+"\n"+new PilotWorld(MC).region((feet.getX()-2)+","+(feet.getY()-1)+","+(feet.getZ()-2)+","+(feet.getX()+2)+","+(feet.getY()+3)+","+(feet.getZ()+2)));
                    MC.setScreen(new AutopilotOverlayScreen());
                    stage=6;started=ticks;return;
                }
                if(ACQUISITION) {
                    if(RESUME_GOALS) {
                        check(!pilot.control.controlling(),"reconnect silently took control");
                        check(pilot.goal().equals("Make an iron pickaxe from materials you find") || pilot.goal().equals("Mine one diamond"),"missing original acquisition goal");
                        acceptedKey=taskReceipt().get("key").getAsString();
                        pilot.resume();stage=pilot.goal().equals("Mine one diamond")?81:80;return;
                    }
                    check(MC.player.getInventory().items.stream().filter(s->!s.isEmpty()&&!PilotWorld.custom(s)).count()==0,"ordinary starting inventory must be empty");
                    check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"retained custom stock missing");
                    check(new PilotWorld(MC).find("*_log",12).isEmpty(),"tree must be outside the starting visible search");
                    goal("Make an iron pickaxe from materials you find","craft_items","{items={{item='iron_pickaxe',count=1}},malformed=0}");
                    acceptedKey=taskReceipt().get("key").getAsString();stage=80;return;
                }
                if(GOALS) {
                    if(!MINING_RECEIPT.isEmpty()) {
                        check(count(Items.RAW_IRON)==2 && countNamedRawIron()==2,"mining receipt fixture stock changed");
                        goal("Mine one raw iron","mine_resource","{items={{item='raw_iron',count=1}},malformed=0}");
                        acceptedKey=taskReceipt().get("key").getAsString();stage=62;return;
                    }
                    if(FURNACE_RECONNECT) {
                        check(count(Items.RAW_IRON)==9 && count(Items.COAL)==2 && count(Items.IRON_INGOT)==1 &&
                            countNamedIronIngots()==2,"furnace reconnect fixture stock changed");
                        goal("Make nine iron ingots","craft_items","{items={{item='iron_ingot',count=9}},malformed=0}");
                        stage=75;return;
                    }
                    if(RESUME_GOALS) {
                        check(!pilot.control.controlling(),"reconnect silently took control");
                        check(pilot.goal().equals("Make an iron pickaxe") || pilot.goal().equals("Mine some diamonds"),"no retained goal for this physical continuation");
                        boolean diamonds=pilot.goal().equals("Mine some diamonds");
                        pilot.resume();stage=diamonds?72:70;return;
                    }
                    check(count(Items.RAW_IRON)==3 && count(Items.COAL)==(WOOD_FUEL?0:1) && count(Items.COBBLESTONE)==43,"physical goal supplies not ready");
                    if(SPLIT_FURNACE) {
                        var slots=MC.player.getInventory().items;
                        check(slots.get(0).is(Items.RAW_IRON) && !PilotWorld.custom(slots.get(0)) && slots.get(0).getCount()==1 &&
                            slots.get(4).is(Items.RAW_IRON) && !PilotWorld.custom(slots.get(4)) && slots.get(4).getCount()==2 &&
                            countNamedRawIron()==2,"split furnace fixture requires two ordinary stacks and protected raw iron");
                    }
                    goal("Make an iron pickaxe","craft_items","{items={{item='iron_pickaxe',count=1}},malformed=0}");stage=70;return;
                }
                if(!Boolean.getBoolean("wayfolk.autopilot.testModel")) Wayfolk.evalLua(actor,"pilotGoal=function() return true end;return true");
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
                    "local r=memory.get('autopilot');on_goal(r.key,'craft_items',{items={{item='crafting_table',count=1}},malformed=0});return true":
                    "local r=memory.get('autopilot');on_goal(r.key,'gather_and_craft',{items={{item='oak_log',count=3},{item='crafting_table',count=1}},malformed=0});return true");
                stage=3;started=ticks;
            } else if(stage==3) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("gather/craft: "+pilot.detail());
                var r=taskReceipt();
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
                var task=taskReceipt();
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
                    check(!taskReceipt().has("workBlock"),"completed goal retained an unfinished harvest receipt");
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
            } else if (stage == 108) {
                if (MC.player.distanceToSqr(net.minecraft.world.phys.Vec3.atBottomCenterOf(FAR_WORKSTATION)) <= 9) reachedFarWorkstation = true;
                if (pilot.phase().equals("blocked")) throw new AssertionError("far table: " + pilot.detail());
                if (TABLE_RECEIPT && interruptedTable == null) {
                    check(!pilot.phase().equals("done"), "the real placement never reached the takeover boundary");
                    var stations = taskReceipt().getAsJsonObject("stations");
                    var work = stations == null ? null : stations.getAsJsonObject("crafting_table");
                    var pending = work == null ? null : work.getAsJsonObject("pending");
                    if (pending == null) return;
                    var cell = receiptCell(pending);
                    if (!MC.level.getBlockState(cell).is(net.minecraft.world.level.block.Blocks.CRAFTING_TABLE)
                        || count(Items.CRAFTING_TABLE) != 0) return;
                    interruptedTable = cell;
                    pilot.pause("Takeover after vanilla placed the table and before its receipt was saved.");
                    check(pilot.phase().equals("paused") && !pilot.control.controlling()
                        && count(Items.IRON_PICKAXE) == 0, "takeover did not precede the original recipe");
                    check(taskReceipt().getAsJsonObject("stations").getAsJsonObject("crafting_table").has("pending"),
                        "the placement was already settled");
                    pilot.resume();
                    return;
                }
                if (!pilot.phase().equals("done")) return;
                check(Wayfolk.evalLua(actor, "local s=memory.get('fixture_first_station_scan');return s and s.far and not s.hidden").equals("true"),
                    "the first view missed the visible table or exposed the hidden one");
                check(pilot.goal().equals("Make one iron pickaxe"), "the original recipe was replaced");
                check(reachedFarWorkstation != SEALED_FAR_TABLE, "the recipe used the wrong workstation approach");
                check(count(Items.IRON_PICKAXE) == 1 && count(Items.IRON_INGOT) == 0 && count(Items.STICK) == 0
                    && countNamedIronIngots() == 1, "far recipe inventory or named stock changed");
                check(MC.level.getBlockState(FAR_WORKSTATION).is(net.minecraft.world.level.block.Blocks.CRAFTING_TABLE),
                    "the existing workstation changed");
                if (TABLE_RECEIPT) {
                    var receipt = taskReceipt();
                    var work = receipt.getAsJsonObject("stations").getAsJsonObject("crafting_table");
                    var accepted = work.getAsJsonObject("position");
                    check(acceptedKey.equals(receipt.get("key").getAsString()) && !work.has("pending")
                        && accepted != null && interruptedTable.equals(receiptCell(accepted)),
                        "the original recipe left the interrupted physical placement unresolved");
                }
                if (SEALED_FAR_TABLE) {
                    var table = pilot.view().workstation();
                    check(table != null && table.x() < 12 && count(Items.OAK_PLANKS) == 0
                        && MC.level.getBlockState(new BlockPos(table.x(), table.y(), table.z()))
                            .is(net.minecraft.world.level.block.Blocks.CRAFTING_TABLE), "the safe local table was not placed and used");
                }
                Files.writeString(OUTPUT, (SEALED_FAR_TABLE ? "PASS safe local table after refusing the distant approach"
                    : "PASS the visible table 33 blocks away supplied the original physical iron pickaxe recipe") + "\n" + pilot.view());
                MC.stop();stage=99;return;
            } else if(stage==95) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("wide tree: "+pilot.detail()+" "+pilot.view());
                var receipt=taskReceipt();
                check(receipt.get("key").getAsString().equals(acceptedKey),"wide tree goal switched");
                int logsRemaining=wideLogs();
                if(MODEL_TREE_WIDE && !wideTakeoverChecked && logsRemaining<16 && logsRemaining>0) {
                    AutopilotEvents.key(new net.minecraftforge.client.event.InputEvent.Key(GLFW.GLFW_KEY_F8,0,GLFW.GLFW_PRESS,0));
                    pausedAt=ticks;
                    stage=97;
                    return;
                }
                if(!pilot.phase().equals("done")) return;
                check(!MODEL_TREE_WIDE || wideTakeoverChecked,
                    "the model-driven harvest did not exercise F8 takeover");
                check(receipt.getAsJsonObject("tree").getAsJsonArray("cells").size()==4,"wide footprint was not retained");
                var plan=receipt.getAsJsonArray("plan");
                check(plan.get(0).getAsJsonObject().get("target").getAsInt()==4&&plan.get(1).getAsJsonObject().get("target").getAsInt()==WIDE_TABLES,"natural goal output changed");
                for(int x=8;x<=9;x++) for(int z=0;z<=1;z++) for(int y=64;y<=67;y++) {
                    check(MC.level.getBlockState(new BlockPos(x,y,z)).isAir(),"remaining trunk at "+x+","+y+","+z);
                }
                check(count(Items.SPRUCE_LOG)==16-WIDE_TABLES&&count(Items.CRAFTING_TABLE)==WIDE_TABLES,"sixteen pickups and the requested tables were not conserved");
                check(MC.level.getBlockState(new BlockPos(12,64,-2)).is(net.minecraft.world.level.block.Blocks.SPRUCE_LOG),"nearby constructed log was cut");
                check(count(Items.DIRT)==13&&!pilot.control.controlling(),"ground stock or return of control changed");
                var activity=pilot.recentActivity();
                check(!activity.isEmpty() && activity.size()<=8 && activity.get(0).equals(pilot.detail()),
                    "activity is unbounded or missing the final status");
                check(activity.stream().filter(line->line.equals("Crafted 1 × crafting table.")).count()==WIDE_TABLES,
                    "activity did not retain each confirmed table craft exactly once");
                check(activity.stream().filter(line->line.equals("Crafted 4 × spruce planks.")).count()==WIDE_TABLES,
                    "activity lost a confirmed prerequisite craft");
                Files.writeString(OUTPUT,"PASS four-column trunk with 16 survival cuts, exact four-log plus "+WIDE_TABLES+" table goal, existing log marker and ground stock preserved, confirmed craft activity, "+(wideTakeoverChecked?"configured model, F8 takeover and explicit resume":"controlled interpretation")+"\n"+String.join("\n",activity)+"\n"+pilot.view());
                pilot.open();stage=7;started=ticks;
            } else if(stage==97) {
                check(!pilot.control.controlling() && pilot.phase().equals("paused"),"F8 did not give the player control");
                check(taskReceipt().get("key").getAsString().equals(acceptedKey),
                    "takeover changed the active goal");
                // Observe after any block update already in flight has reached the client.
                if(ticks-pausedAt==4) {
                    widePausedLogs=wideLogs();
                    widePausedPosition=MC.player.position();
                }
                if(ticks-pausedAt<24) return;
                check(widePausedLogs>0 && wideLogs()==widePausedLogs && count(Items.CRAFTING_TABLE)==0,
                    "the paused executor continued cutting or crafting");
                check(MC.player.position().distanceTo(widePausedPosition)<0.25,"the paused executor kept moving");
                wideTakeoverChecked=true;
                pilot.resume();
                stage=95;
            } else if(stage==92) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("whole tree on slope: "+pilot.detail()+" "+pilot.view());
                var receipt=taskReceipt();
                check(receipt.get("key").getAsString().equals(acceptedKey),"tree goal switched");
                if(TREE_CANCEL && cancelledSupport!=null && MC.level.getBlockState(cancelledSupport).isAir()) cleanedCancelledSupport=true;
                if(TREE_PILLAR_SUPPLY && !shot && receipt.has("workBlock") && receipt.get("workBlock").isJsonObject()) {
                    var cut=receipt.getAsJsonObject("workBlock");
                    if(cut.has("pillarSupply") && cut.getAsJsonObject("pillarSupply").has("cut")) {
                        var soil=cut.getAsJsonObject("pillarSupply").getAsJsonObject("cut");
                        var pos=new BlockPos(soil.get("x").getAsInt(),soil.get("y").getAsInt(),soil.get("z").getAsInt());
                        if(soil.has("attempted") && MC.level.getBlockState(pos).isAir()) {
                            interruptedSoil=pos;
                            check(count(Items.SPRUCE_LOG)==0,"supply interruption happened after the tree cut");
                            pilot.pause("Controlled takeover after an ordinary dirt cut.");
                            MC.getConnection().getConnection().disconnect(Component.literal("Isolated supply reconnect"));
                            MC.clearLevel(new TitleScreen());stage=93;started=ticks;return;
                        }
                    }
                }
                if(TREE_PILLAR && !TREE_PILLAR_SUPPLY && !shot && count(Items.DIRT)<13 && MC.player.onGround() && MC.player.getY()>=65) {
                    check(count(Items.SPRUCE_LOG)==0,"first pillar interruption happened after the cut");
                    if(TREE_CANCEL) {
                        cancelledSupport=MC.player.blockPosition().below();
                        check(MC.level.getBlockState(cancelledSupport).is(net.minecraft.world.level.block.Blocks.DIRT),"cancellation was not on owned dirt");
                        pilot.cancel();stage=96;started=ticks;return;
                    }
                    pilot.pause("Controlled takeover on a real dirt pillar.");
                    check(!pilot.control.controlling(),"takeover on pillar failed");
                    MC.getConnection().getConnection().disconnect(Component.literal("Isolated pillar reconnect"));
                    MC.clearLevel(new TitleScreen());stage=93;started=ticks;return;
                }
                if(!TREE_PILLAR && receipt.has("workBlock") && receipt.get("workBlock").isJsonObject() && count(Items.SPRUCE_LOG)==0) {
                    var cut=receipt.getAsJsonObject("workBlock");
                    if(cut.has("attempted") && cut.get("attempted").getAsBoolean()) {
                        check(cut.get("y").getAsInt()==65,"first cut did not follow the actual upper-log ray");
                        upperLogSelected=true;
                    }
                }
                if(!TREE_PILLAR && !shot && count(Items.SPRUCE_LOG)>=2 && !pilot.phase().equals("done")) {
                    pilot.pause("Controlled takeover during unfinished trunk.");
                    check(!pilot.control.controlling(),"takeover failed");
                    check(taskReceipt().getAsJsonArray("plan").get(0).getAsJsonObject().get("target").getAsInt()==2,"pause changed original target");
                    pilot.resume();shot=true;return;
                }
                if(!pilot.phase().equals("done")) return;
                if(TREE_PILLAR) {
                    check(shot&&count(Items.SPRUCE_LOG)==7&&count(Items.CRAFTING_TABLE)==1,"whole crown/pillar reconnect/pickups/table incomplete");
                    if(TREE_CANCEL) check(cleanedCancelledSupport,"replacement goal did not clear the cancelled pillar");
                    for(int y=64;y<=71;y++) check(MC.level.getBlockState(new BlockPos(8,y,0)).isAir(),"crown log remains at "+y);
                    for(int x=6;x<=10;x++) for(int z=-2;z<=2;z++) for(int y=64;y<=68;y++) {
                        if(x==6 && y==64 && z==-2) continue;
                        check(!MC.level.getBlockState(new BlockPos(x,y,z)).is(net.minecraft.world.level.block.Blocks.DIRT),"pillar dirt remains");
                    }
                    check(MC.level.getBlockState(new BlockPos(6,64,-2)).is(net.minecraft.world.level.block.Blocks.DIRT),"nearby original dirt was dug");
                    int dirt=count(Items.DIRT);
                    check((TREE_PILLAR_SUPPLY?dirt>=1&&dirt<=4:dirt==13)&&MC.player.onGround()&&MC.player.getY()<65,"did not recover dirt and return to ground");
                    check(MC.player.getInventory().items.stream().filter(s->s.is(Items.DIRT)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"named dirt changed");
                    check(!pilot.control.controlling(),"completion did not return control");
                    Files.writeString(OUTPUT,"PASS actual eight-log spruce from below with owned dirt pillar, "+(TREE_PILLAR_SUPPLY?"fresh ordinary dirt from zero, interrupted acquisition and reconnect":TREE_CANCEL?"cancel and replacement handover":"takeover/reconnect")+", complete crown and pickups, ground return, dirt cleanup and requested crafting table\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                check(shot&&upperLogSelected&&count(Items.SPRUCE_LOG)==6,"whole trunk/upper-log ray/pause/pickups incomplete");
                for(int y=64;y<=69;y++) check(MC.level.getBlockState(new BlockPos(8,y,0)).isAir(),"floating trunk remains at "+y);
                check(MC.level.getBlockState(new BlockPos(7,64,0)).is(net.minecraft.world.level.block.Blocks.DIRT),"standing ledge was dug");
                check(count(Items.DIRT)==13,"borrowed or consumed unrelated soil");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.DIRT)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"named dirt changed");
                check(!pilot.control.controlling(),"completion did not return control");
                Files.writeString(OUTPUT,"PASS natural spruce below approached feet; first cut follows upper-log ray; requested2 target2 retained; whole6 trunk removed/fresh6 pickups; takeover/resume; original ledge and13plain+2named dirt preserved\n"+pilot.view());
                MC.stop();stage=99;
            } else if(stage==93 && MC.player==null && ticks-started>20) {
                String address="127.0.0.1:"+Integer.getInteger("wayfolk.autopilot.testPort",25571);
                ConnectScreen.startConnecting(new TitleScreen(),MC,ServerAddress.parseString(address),new ServerData("Isolated vanilla rehearsal",address,false),false);
                stage=94;started=ticks;
            } else if(stage==94 && MC.player!=null && pilot.ready() && ticks-started>25) {
                check(!pilot.control.controlling() && pilot.phase().equals("paused"),"reconnect silently took control");
                var receipt=taskReceipt();
                check(receipt.get("key").getAsString().equals(acceptedKey)&&receipt.getAsJsonArray("plan").get(0).getAsJsonObject().get("target").getAsInt()==(TREE_PILLAR_SUPPLY?1:4),"reconnect changed the accepted tree goal");
                if(TREE_PILLAR_SUPPLY) {
                    var soil=receipt.getAsJsonObject("workBlock").getAsJsonObject("pillarSupply").getAsJsonObject("cut");
                    check(pilot.goal().equals("Make one crafting bench")&&
                        interruptedSoil.equals(new BlockPos(soil.get("x").getAsInt(),soil.get("y").getAsInt(),soil.get("z").getAsInt())),
                        "reconnect lost the original goal or exact dirt cut");
                }
                MC.setScreen(null);pilot.resume();shot=true;stage=92;
            } else if(stage==96 && ticks-started>14) {
                check(!pilot.control.controlling() && pilot.phase().equals("cancelled"),"cancelled goal reactivated");
                check(MC.level.getBlockState(cancelledSupport).is(net.minecraft.world.level.block.Blocks.DIRT)&&count(Items.SPRUCE_LOG)==0,"cancel caused a cut or removed the user's standing block");
                String oldKey=acceptedKey;
                goal("Harvest four logs and make one crafting table","gather_and_craft","{items={{item='logs',count=4},{item='crafting_table',count=1}},malformed=0}");
                acceptedKey=taskReceipt().get("key").getAsString();
                check(!acceptedKey.equals(oldKey),"replacement reused the cancelled goal");
                shot=true;stage=92;
            } else if(stage==111) {
                var saved=taskReceipt();
                check(pilot.goal().equals(TIMBER_REQUEST)&&saved.get("key").getAsString().equals(acceptedKey),"the timber goal changed");
                if(pilot.phase().equals("blocked"))
                    throw new AssertionError(pilot.detail()+" with "+count(Items.SPRUCE_LOG)+" ordinary logs, "+namedSpruce()+" named logs and "+count(Items.CRAFTING_TABLE)+" benches");
                if(!pilot.phase().equals("done")) return;
                for(int y=64;y<=67;y++)
                    check(MC.level.getBlockState(new BlockPos(8,y,0)).isAir(),"part of the selected trunk remains at "+y);
                check(count(Items.CRAFTING_TABLE)==5&&count(Items.SPRUCE_LOG)==0&&namedSpruce()==2,
                    "ordinary recipe outputs or named inventory changed");
                check(!pilot.control.controlling(),"completion did not return control");
                Files.writeString(OUTPUT,"PASS the original five benches used one carried ordinary log and four fresh cuts; two named logs intact\n"+pilot.view());
                MC.stop();stage=99;
            } else if(stage==90) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("natural wood goal: "+pilot.detail()+" "+pilot.view());
                check(taskReceipt().get("key").getAsString().equals(acceptedKey),"wood goal switched");
                if(!pilot.phase().equals("done")) return;
                check(count(Items.SPRUCE_LOG)==4,"four fresh wood pickups not confirmed");
                Files.writeString(Path.of("basics-wood-result.json"),pilot.view().toString());
                goal("Harvest three dirt","mine_resource","{items={{item='dirt',count=3}},malformed=0}");
                acceptedKey=taskReceipt().get("key").getAsString();stage=91;
            } else if(stage==91) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("natural dirt goal: "+pilot.detail()+" "+pilot.view());
                check(taskReceipt().get("key").getAsString().equals(acceptedKey),"dirt goal switched");
                if(!pilot.phase().equals("done")) return;
                check(count(Items.DIRT)==16&&count(Items.SPRUCE_LOG)==4,"fresh dirt or original wood quantity changed");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.DIRT)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"named dirt was consumed or counted");
                Files.writeString(OUTPUT,"PASS actual client snapshot -> shared native vegetation/snow route; natural four-log and three-dirt goals; camera away; original13plain+2named dirt preserved; no supplied logs\n"+pilot.view());
                MC.stop();stage=99;
            } else if(stage==83) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("dirt selection: "+pilot.detail());
                var output=taskReceipt().getAsJsonArray("plan").get(0).getAsJsonObject();
                if(!output.has("cut")) return;
                var cut=output.getAsJsonObject("cut");
                interruptedDirt=new BlockPos(cut.get("x").getAsInt(),cut.get("y").getAsInt(),cut.get("z").getAsInt());
                check(cut.get("stage").getAsString().equals("breaking") && count(Items.DIRT)==0
                    && MC.level.getBlockState(interruptedDirt).is(net.minecraft.world.level.block.Blocks.DIRT),
                    "takeover missed the intact selected block");
                pilot.pause("Test takeover beside the selected dirt.");
                check(!pilot.control.controlling(),"takeover did not release control");
                Files.writeString(Path.of("dirt-paused.txt"),interruptedDirt.toShortString());
                stage=84;
            } else if(stage==84 && MC.player.getX() < -7 && MC.player.onGround()) {
                check(!pilot.control.controlling() && pilot.phase().equals("paused"), "user move resumed Autopilot");
                check(MC.player.distanceToSqr(net.minecraft.world.phys.Vec3.atCenterOf(interruptedDirt)) > 7 * 7,
                    "the selected dirt is still in reach");
                pilot.resume();
                stage=85;
            } else if(stage==85) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("same dirt after user moved: "+pilot.detail());
                var task=taskReceipt();
                check(task.get("key").getAsString().equals(acceptedKey),"the original dirt goal changed");
                if(!pilot.phase().equals("done")) return;
                var output=task.getAsJsonArray("plan").get(0).getAsJsonObject();
                check(output.get("harvested").getAsInt()==3 && !output.has("cut") && count(Items.DIRT)==3,
                    "the original three fresh dirt pickups did not reconcile");
                check(MC.level.getBlockState(interruptedDirt).isAir(),"the retained soil cut was abandoned");
                for(int x:new int[]{4,6,8}) {
                    check(MC.level.getBlockState(new BlockPos(x,64,0)).isAir(),"a requested dirt block was not removed");
                    check(MC.level.getBlockState(new BlockPos(x,63,0)).is(net.minecraft.world.level.block.Blocks.STONE),
                        "the supporting route was dug");
                }
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.DIRT)&&s.hasCustomHoverName())
                    .mapToInt(s->s.getCount()).sum()==2 && !pilot.control.controlling(),
                    "named dirt or returned control changed");
                Files.writeString(OUTPUT,"PASS same dirt cut after takeover and movement: exact three fresh pickups and named two retained\n"+pilot.view());
                MC.stop();stage=99;
            } else if(stage==80) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("ordinary acquisition: "+pilot.detail()+" "+pilot.view());
                check(taskReceipt().get("key").getAsString().equals(acceptedKey),"acquisition switched accepted goal");
                if(Boolean.getBoolean("wayfolk.autopilot.toolReplacement") &&
                    MC.player.getInventory().items.stream().anyMatch(s->s.is(Items.STONE_PICKAXE)&&s.getDamageValue()>0)) {
                    var task=taskReceipt();
                    var dig=task.getAsJsonObject("searches").getAsJsonObject("raw_iron").getAsJsonObject("dig");
                    if(dig.has("pending")&&!dig.get("pending").isJsonNull()) return;
                    check(count(Items.WOODEN_PICKAXE)==3&&count(Items.STONE_PICKAXE)==1&&count(Items.IRON_PICKAXE)==0,
                        "the saved wooden recipe, replacement quantity or original output changed");
                    check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName())
                        .mapToInt(s->s.getCount()).sum()==2,"the replacement spent named stone");
                    pilot.takeControl();
                    Files.writeString(OUTPUT,"PASS original mining goal resumed, retained wooden recipe completed, then a fresh stone replacement used in survival\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                if(!pilot.phase().equals("done")) return;
                check(count(Items.IRON_PICKAXE)==1 && count(Items.RAW_IRON)==0 && count(Items.IRON_INGOT)==0,"fresh iron processing and output missing");
                var task=taskReceipt();
                var raw=task.getAsJsonArray("plan").get(0).getAsJsonObject().getAsJsonObject("dependencies").getAsJsonObject("iron_ingot").getAsJsonObject("raw");
                check(raw.get("harvested").getAsInt()==3 && raw.get("breaks").getAsInt()==3,"no fresh iron mining receipt");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"custom stock consumed during acquisition");
                Files.writeString(Path.of("acquisition-iron-result.txt"),"PASS empty ordinary inventory; distant tree; normal tools/access cuts/fresh iron/furnace/fuel/iron pickaxe; same goal; custom2 retained\n"+pilot.view());
                photo("autopilot-acquired-iron.png");
                goal("Mine one diamond","mine_resource","{items={{item='diamond',count=1}},malformed=0}");
                acceptedKey=taskReceipt().get("key").getAsString();stage=81;
            } else if(stage==81) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("ordinary diamond acquisition: "+pilot.detail()+" "+pilot.view());
                check(taskReceipt().get("key").getAsString().equals(acceptedKey),"diamond acquisition switched goal");
                if(!pilot.phase().equals("done")) return;
                var step=taskReceipt().getAsJsonArray("plan").get(0).getAsJsonObject();
                check(count(Items.DIAMOND)==1 && step.get("harvested").getAsInt()==1 && step.get("breaks").getAsInt()==1,"fresh requested diamond proof missing");
                check(taskReceipt().getAsJsonObject("searches").getAsJsonObject("diamond").has("dig") || taskReceipt().getAsJsonObject("searches").getAsJsonObject("diamond").has("access"),"buried diamond must require actual natural access cuts");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"custom stock changed");
                Files.writeString(OUTPUT,"PASS ordinary client progression from empty supplies: distant wood, tools, prospecting, fresh iron, furnace/fuel, iron pickaxe then fresh diamond; exact goals/custody retained\n"+pilot.view());
                pilot.open();stage=7;started=ticks;
            } else if(stage==62) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("mining approach: "+pilot.detail());
                var step=taskReceipt().getAsJsonArray("plan").get(0).getAsJsonObject();
                var cut=step.getAsJsonObject("cut");
                if(cut==null || !cut.get("stage").getAsString().equals("breaking")) return;
                var chosen=MC.player.getInventory().getSelected();
                if(!chosen.is(Items.IRON_PICKAXE) || chosen.getDamageValue()!=0 || !MC.gameMode.isDestroying()) return;
                receiptOre=new BlockPos(cut.get("x").getAsInt(),cut.get("y").getAsInt(),cut.get("z").getAsInt());
                check(MC.level.getBlockState(receiptOre).is(net.minecraft.world.level.block.Blocks.IRON_ORE),"takeover must occur before a break");
                activePickSlot=MC.player.getInventory().selected;
                check(activePickSlot!=1,"the unused alternate pickaxe was selected");
                if(MINING_RECEIPT.equals("manual")) {
                    pilot.takeControl();stage=63;started=ticks;
                } else if(MINING_RECEIPT.equals("approach")) {
                    pilot.takeControl();
                    MC.getConnection().getConnection().disconnect(Component.literal("Isolated mining approach reconnect"));
                    MC.clearLevel(new TitleScreen());stage=67;started=ticks;
                } else stage=69;
            } else if(stage==63 && ticks-started>4) {
                MC.player.getInventory().selected=1;
                MC.player.lookAt(net.minecraft.commands.arguments.EntityAnchorArgument.Anchor.EYES,net.minecraft.world.phys.Vec3.atCenterOf(receiptOre));
                var hit=MC.player.pick(4.5,1,false);
                check(hit instanceof net.minecraft.world.phys.BlockHitResult block && block.getBlockPos().equals(receiptOre),"manual fixture could not aim at the ore");
                MC.gameMode.startDestroyBlock(receiptOre,((net.minecraft.world.phys.BlockHitResult)hit).getDirection());
                stage=64;
            } else if(stage==64) {
                if(MC.level.getBlockState(receiptOre).is(net.minecraft.world.level.block.Blocks.IRON_ORE)) {
                    var hit=MC.player.pick(4.5,1,false);
                    check(hit instanceof net.minecraft.world.phys.BlockHitResult block && block.getBlockPos().equals(receiptOre),"manual fixture lost the ore ray");
                    MC.gameMode.continueDestroyBlock(receiptOre,((net.minecraft.world.phys.BlockHitResult)hit).getDirection());return;
                }
                var slots=MC.player.getInventory().items;
                if(slots.get(1).getDamageValue()!=231) return;
                check(MC.level.getBlockState(receiptOre).isAir() && slots.get(activePickSlot).getDamageValue()==0,
                    "fixture did not manually break with only the other pickaxe");
                MC.gameMode.stopDestroyBlock();pilot.resume();stage=69;
            } else if(stage==67 && MC.player==null && ticks-started>20) {
                String address="127.0.0.1:"+Integer.getInteger("wayfolk.autopilot.testPort",25571);
                ConnectScreen.startConnecting(new TitleScreen(),MC,ServerAddress.parseString(address),new ServerData("Isolated vanilla rehearsal",address,false),false);
                stage=68;started=ticks;
            } else if(stage==68 && MC.player!=null && pilot.ready() && ticks-started>25) {
                check(!pilot.control.controlling() && pilot.phase().equals("paused") &&
                    MC.level.getBlockState(receiptOre).is(net.minecraft.world.level.block.Blocks.IRON_ORE),
                    "reconnect did not preserve the paused unbroken target");
                var task=taskReceipt();
                check(task.get("key").getAsString().equals(acceptedKey) && count(Items.RAW_IRON)==2,
                    "mining approach reconnect changed the original goal or stock");
                pilot.resume();stage=69;
            } else if(stage==69) {
                if(pilot.phase().equals("working")) return;
                var task=taskReceipt();
                var step=task.getAsJsonArray("plan").get(0).getAsJsonObject();
                var slots=MC.player.getInventory().items;
                check(task.get("key").getAsString().equals(acceptedKey) && step.get("target").getAsInt()==3 && countNamedRawIron()==2,
                    "mining goal or protected stock changed");
                if(MINING_RECEIPT.equals("manual")) {
                    check(pilot.phase().equals("blocked") && pilot.detail().contains("no confirmed tool-use receipt") &&
                        step.get("harvested").getAsInt()==0 && step.getAsJsonObject("cut").get("stage").getAsString().equals("breaking") &&
                        slots.get(activePickSlot).getDamageValue()==0 && slots.get(1).getDamageValue()==231,
                        "manual break with a different pickaxe was not refused on the retained receipt");
                } else {
                    check(pilot.phase().equals("done") && step.get("breaks").getAsInt()==1 && step.get("harvested").getAsInt()==1 &&
                        slots.get(activePickSlot).getDamageValue()==1 && slots.get(1).getDamageValue()==230 && count(Items.RAW_IRON)==3,
                        "actual ordinary mining and exact tool wear were not confirmed");
                    if(MINING_RECEIPT.equals("approach")) {
                        var supportKey=receiptOre.getX()+","+receiptOre.getY()+","+receiptOre.getZ();
                        check(receiptOre.equals(new BlockPos(3,64,0)) && MC.level.getBlockState(receiptOre.below()).is(net.minecraft.world.level.block.Blocks.GRASS_BLOCK) &&
                            !task.getAsJsonObject("walkedSupports").has(supportKey),"ore or its floor was used as a return support");
                    }
                }
                check(!pilot.control.controlling(),"terminal mining case retained control");
                Files.writeString(OUTPUT,"PASS "+(MINING_RECEIPT.equals("manual")?"alternate manual pickaxe break refused with exact original goal":
                    MINING_RECEIPT.equals("approach")?"one fresh ore after detouring and explicit reconnect, with the target excluded from actual return supports":
                    "backpack pickaxe moved to hotbar, one fresh ore obtained with exact wear")+"\n"+pilot.view());
                MC.stop();stage=99;return;
            } else if(stage==70) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("iron goal: "+pilot.detail()+" "+pilot.view());
                var task=taskReceipt();
                if(RETAIN_FURNACE_FUEL && !resumedFurnaceFuel) {
                    var step=smeltingStep(task);
                    if(step!=null && step.has("fuel") && !step.has("smelt")) {
                        check(step.getAsJsonObject("fuel").get("item").getAsString().equals("oak_planks")
                            && count(Items.COAL)==0,"the original prerequisite must be ordinary plank fuel");
                        acceptedKey=task.get("key").getAsString();
                        pilot.takeControl();
                        check(!pilot.control.controlling(),"takeover did not pause the furnace preparation");
                        Files.writeString(Path.of("offer-furnace-fuel.txt"),"paused before the furnace batch\n");
                        stage=73;started=ticks;return;
                    }
                }
                if(SPLIT_FURNACE && !resumedSplitFurnace) {
                    var batch=furnaceBatch(task);
                    if(batch!=null && batch.get("inputDeposited").getAsInt()==1 && !batch.has("pending")) {
                        acceptedKey=task.get("key").getAsString();
                        pilot.takeControl();
                        check(!pilot.control.controlling(),"take control did not pause the furnace job");
                        stage=74;started=ticks;return;
                    }
                }
                if(!pilot.phase().equals("done")) return;
                check(count(Items.IRON_PICKAXE)==1 && count(Items.RAW_IRON)==0 && count(Items.IRON_INGOT)==0,"iron processing/output conservation");
                if(RETAIN_FURNACE_FUEL) {
                    var batch=furnaceBatch(task);
                    check(resumedFurnaceFuel && task.get("key").getAsString().equals(acceptedKey)
                        && batch.get("fuel").getAsString().equals("oak_planks") && batch.get("fuelDeposited").getAsInt()==2
                        && batch.get("collected").getAsInt()==3 && count(Items.COAL)==1 && count(Items.OAK_PLANKS)==0
                        && countNamedRawIron()==2 && !pilot.control.controlling(),
                        "the retained plank preparation was switched after takeover");
                    Files.writeString(OUTPUT,"PASS original plank preparation across explicit takeover with alternate coal untouched\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                check(count(Items.COBBLESTONE)==35 && count(Items.COAL)==0 && count(Items.OAK_LOG)==1 && count(Items.OAK_PLANKS)==(WOOD_FUEL?0:2) && count(Items.STICK)==2,"station/fuel/wood conservation");
                check(furnaceBatch(task).get("collected").getAsInt()==3,"no actual furnace receipt");
                if(SPLIT_FURNACE) {
                    check(resumedSplitFurnace && task.get("key").getAsString().equals(acceptedKey),"split furnace goal did not complete after takeover on the same receipt");
                    check(countNamedRawIron()==2,"split furnace consumed protected raw iron");
                    Files.writeString(OUTPUT,"PASS split furnace raw1+2, takeover/resume, ingots3, iron pickaxe1, protected raw2 retained\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                photo("autopilot-iron-complete.png");
                Files.writeString(Path.of("goals-iron-result.txt"),"PASS actual vanilla raw3+"+(WOOD_FUEL?"planks2":"coal1")+" -> ingots3 -> iron pickaxe1; furnace8 cobble/table1 placed normally; custom2 retained\n"+pilot.view());
                goal("Make a pyramid of cobblestone","build_structure","{items={{item='cobblestone',count=1}},structure={shape='pyramid',width=5,height=3,depth=5},malformed=0}");stage=71;
            } else if(stage==73 && ticks-started>10 && count(Items.COAL)==1) {
                var task=taskReceipt();
                check(!pilot.control.controlling() && task.get("key").getAsString().equals(acceptedKey)
                    && smeltingStep(task).getAsJsonObject("fuel").get("item").getAsString().equals("oak_planks")
                    && count(Items.RAW_IRON)==3 && countNamedRawIron()==2, "paused smelting preparation or stock changed");
                pilot.resume();resumedFurnaceFuel=true;stage=70;
            } else if(stage==74 && ticks-started>10) {
                var task=taskReceipt();
                check(task.get("key").getAsString().equals(acceptedKey) && furnaceBatch(task).get("inputDeposited").getAsInt()==1 &&
                    count(Items.RAW_IRON)==2 && countNamedRawIron()==2,"paused furnace receipt or stock changed");
                pilot.resume();resumedSplitFurnace=true;stage=70;
            } else if(stage==75) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("furnace before reconnect: "+pilot.detail());
                var task=taskReceipt();
                var batch=furnaceBatch(task);
                if(batch==null || batch.has("pending") || batch.get("fuelDeposited").getAsInt()!=2 || !batch.has("untilAt")) return;
                check(batch.get("inputDeposited").getAsInt()==9 && batch.get("collected").getAsInt()==0 &&
                    count(Items.RAW_IRON)==0 && count(Items.IRON_INGOT)==1,"pre-disconnect furnace custody");
                acceptedKey=task.get("key").getAsString();
                originalCookStart=batch.get("cookStarted").getAsLong();
                originalCookDeadline=batch.get("untilAt").getAsLong();
                pilot.takeControl();
                if(!FURNACE_RECOVERY.isEmpty()) {
                    disconnectFurnace();return;
                }
                stage=76;started=ticks;
            } else if(stage==76 && ticks-started>=2000) {
                if(furnaceInspection==null) {
                    var position=furnaceBatch(taskReceipt()).getAsJsonObject("position").deepCopy();
                    position.addProperty("action","inspect");
                    furnaceInspection=new PilotContainer(MC,0,actor,position,ticks);
                }
                var contents=furnaceInspection.tick(ticks);
                if(contents==null) return;
                check(contents.get("ok").getAsBoolean() && contents.getAsJsonArray("items").size()==1,"cooked fixture contents are unavailable");
                var output=contents.getAsJsonArray("items").get(0).getAsJsonObject();
                check(output.get("slot").getAsInt()==2 && output.get("item").getAsString().equals("iron_ingot") &&
                    output.get("count").getAsInt()==9 && !output.get("custom").getAsBoolean(),"the actual furnace did not cook nine ordinary ingots");
                disconnectFurnace();
            } else if(stage==79 && MC.player==null && ticks-started>20 &&
                    (!FURNACE_RECOVERY.equals("live") || java.time.Instant.now().getEpochSecond()>originalCookDeadline)) {
                String address="127.0.0.1:"+Integer.getInteger("wayfolk.autopilot.testPort",25571);
                ConnectScreen.startConnecting(new TitleScreen(),MC,ServerAddress.parseString(address),new ServerData("Isolated vanilla rehearsal",address,false),false);
                stage=77;started=ticks;
            } else if(stage==77 && MC.player!=null && pilot.ready() && ticks-started>25) {
                check(!pilot.control.controlling() && pilot.phase().equals("paused"),"furnace reconnect silently took control");
                var task=taskReceipt();
                var batch=furnaceBatch(task);
                check(task.get("key").getAsString().equals(acceptedKey) &&
                    task.getAsJsonArray("plan").get(0).getAsJsonObject().get("target").getAsInt()==10 &&
                    batch.get("inputDeposited").getAsInt()==9 && batch.get("fuelDeposited").getAsInt()==2 &&
                    batch.get("collected").getAsInt()==0 && count(Items.IRON_INGOT)==1 && countNamedIronIngots()==2,
                    "furnace reconnect changed the accepted goal or custody");
                if(!FURNACE_RECOVERY.isEmpty()) {
                    var position=batch.getAsJsonObject("position");
                    var pos=new BlockPos(position.get("x").getAsInt(),position.get("y").getAsInt(),position.get("z").getAsInt());
                    if(furnaceInspection==null) {
                        MC.player.lookAt(net.minecraft.commands.arguments.EntityAnchorArgument.Anchor.EYES,net.minecraft.world.phys.Vec3.atCenterOf(pos));
                        var args=position.deepCopy();args.addProperty("action","inspect");
                        furnaceInspection=new PilotContainer(MC,0,actor,args,ticks);
                    }
                    var contents=furnaceInspection.tick(ticks);
                    if(contents==null) return;
                    check(contents.get("ok").getAsBoolean(),"incomplete furnace observation failed");
                    int ore=0;
                    for(var item:contents.getAsJsonArray("items")) {
                        var slot=item.getAsJsonObject();
                        if(slot.get("slot").getAsInt()==0 && slot.get("item").getAsString().equals("raw_iron")) ore=slot.get("count").getAsInt();
                    }
                    check(ore>0 && contents.getAsJsonObject("cooking").get("lit").getAsBoolean(),
                        "fixture needs genuine incomplete, lit furnace contents after reconnect");
                    Files.writeString(Path.of("furnace-on-reconnect.json"),contents.toString()+"\n");
                    if(FURNACE_RECOVERY.equals("missingInput")) {
                        var hit=MC.player.pick(4.5,1,false);
                        check(hit instanceof net.minecraft.world.phys.BlockHitResult block && block.getBlockPos().equals(pos),"manual furnace face unavailable");
                        MC.gameMode.useItemOn(MC.player,net.minecraft.world.InteractionHand.MAIN_HAND,(net.minecraft.world.phys.BlockHitResult)hit);
                        stage=65;return;
                    }
                    check(java.time.Instant.now().getEpochSecond()>originalCookDeadline,"resume would precede the original cooking deadline");
                }
                MC.setScreen(null);pilot.resume();stage=78;
            } else if(stage==65 && MC.player.containerMenu instanceof net.minecraft.world.inventory.FurnaceMenu menu && menu.getStateId()!=0) {
                var ore=menu.getSlot(0).getItem();
                check(ore.is(Items.RAW_IRON) && !PilotWorld.custom(ore),"manual removal requires ordinary remaining ore");
                manuallyRecoveredOre=ore.getCount();
                MC.gameMode.handleInventoryMouseClick(menu.containerId,0,0,net.minecraft.world.inventory.ClickType.QUICK_MOVE,MC.player);
                stage=66;started=ticks;
            } else if(stage==66 && ticks-started>5) {
                check(count(Items.RAW_IRON)==manuallyRecoveredOre && MC.player.containerMenu.getSlot(0).getItem().isEmpty(),
                    "manual vanilla removal was not confirmed");
                MC.player.closeContainer();pilot.resume();stage=78;
            } else if(stage==78) {
                if(FURNACE_RECOVERY.equals("missingInput")) {
                    if(pilot.phase().equals("working")) return;
                    var task=taskReceipt();
                    var batch=furnaceBatch(task);
                    check(pilot.phase().equals("blocked") && pilot.detail().contains("retained furnace supplies changed") &&
                        task.get("key").getAsString().equals(acceptedKey) && batch.get("untilAt").getAsLong()==originalCookDeadline &&
                        !batch.has("recoveryUntilAt") && !batch.has("pending") && batch.get("collected").getAsInt()==0 &&
                        count(Items.RAW_IRON)==manuallyRecoveredOre && count(Items.IRON_INGOT)==1 && countNamedIronIngots()==2,
                        "changed input must block without replacing ingredients or extending the clock");
                    Files.writeString(OUTPUT,"PASS manual removal of ordinary furnace input blocked the same goal with original clock and custody\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                if(pilot.phase().equals("blocked")) throw new AssertionError("furnace after reconnect: "+pilot.detail());
                if(!pilot.phase().equals("done")) return;
                var task=taskReceipt();
                var batch=furnaceBatch(task);
                check(task.get("key").getAsString().equals(acceptedKey) &&
                    task.getAsJsonArray("plan").get(0).getAsJsonObject().get("target").getAsInt()==10 &&
                    batch.get("inputDeposited").getAsInt()==9 && batch.get("fuelDeposited").getAsInt()==2 &&
                    batch.get("collected").getAsInt()==9 && !batch.has("pending"),
                    "reconnected furnace did not complete its exact original batch");
                check(count(Items.IRON_INGOT)==10 && countNamedIronIngots()==2 &&
                    count(Items.RAW_IRON)==0 && count(Items.COAL)==0 && !pilot.control.controlling(),"furnace reconnect conservation");
                if(FURNACE_RECOVERY.equals("live")) {
                    check(batch.get("cookStarted").getAsLong()==originalCookStart && batch.get("untilAt").getAsLong()==originalCookDeadline &&
                        batch.get("recoveryUntilAt").getAsLong()>originalCookDeadline,"recovery lost the original cooking clock or actual progress window");
                }
                Files.writeString(OUTPUT,"PASS "+(FURNACE_RECOVERY.equals("live")?"unfinished at reconnect after original deadline":"nine cooked ingots at disconnect")+
                    "; explicit same-goal resume collected nine once, old ingot and named two retained\n"+pilot.view());
                MC.stop();stage=99;return;
            } else if(stage==71) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("structure goal: "+pilot.detail()+" "+pilot.view());
                if(!pilot.phase().equals("done")) return;
                var r=taskReceipt();
                check(r.getAsJsonObject("structurePlan").get("placed").getAsInt()==35 && count(Items.COBBLESTONE)==0,"actual pyramid material count");
                for(var cell:r.getAsJsonObject("structurePlan").getAsJsonArray("cells")) {
                    var c=cell.getAsJsonObject();check(MC.level.getBlockState(new BlockPos(c.get("x").getAsInt(),c.get("y").getAsInt(),c.get("z").getAsInt())).is(net.minecraft.world.level.block.Blocks.COBBLESTONE),"missing actual pyramid block");
                }
                if(PYRAMID_SUPPLY) {
                    check(pilot.goal().equals("Make a pyramid of cobblestone")&&r.get("key").getAsString().equals(acceptedKey)&&
                        r.getAsJsonObject("buildSupply").get("harvested").getAsInt()==35,"original goal or fresh supply receipt changed");
                    check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&PilotWorld.custom(s)).mapToInt(s->s.getCount()).sum()==2,"named cobblestone changed");
                    check(!pilot.control.controlling(),"pyramid completion did not return control");
                    Files.writeString(OUTPUT,"PASS same 35-block pyramid after discovering and mining all 35 ordinary cobblestone; named two retained\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                photo("autopilot-pyramid-complete.png");
                Files.writeString(Path.of("goals-pyramid-result.txt"),"PASS actual vanilla 5x5/3x3/1 stepped pyramid, 35 ordinary cobblestone consumed; original goal retained\n"+pilot.view());
                goal("Mine some diamonds","mine_resource","{items={{item='diamond',count=8}},malformed=0}");stage=72;
            } else if(stage==72) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("diamond goal: "+pilot.detail()+" "+pilot.view());
                if(!pilot.phase().equals("done")) return;
                var step=taskReceipt().getAsJsonArray("plan").get(0).getAsJsonObject();
                check(step.get("harvested").getAsInt()==8 && step.get("breaks").getAsInt()==8 && count(Items.DIAMOND)==8,"fresh diamond extraction receipt");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.IRON_PICKAXE)&&!PilotWorld.custom(s)).findFirst().orElseThrow().getDamageValue()==8,"actual mining tool wear");
                check(MC.player.getInventory().items.stream().filter(s->s.is(Items.COBBLESTONE)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum()==2,"custom stock changed");
                check(MC.level.getBlockState(new BlockPos(3,64,1)).is(net.minecraft.world.level.block.Blocks.OAK_LOG),"constructed log changed");
                photo("autopilot-diamonds-complete.png");
                String completed=RESUME_GOALS?"resumed retained accepted diamond goal, no reinterpretation; ":"iron pickaxe from raw3/fuel/station recipe; stepped cobblestone pyramid35; ";
                Files.writeString(OUTPUT,"PASS actual vanilla "+completed+"fresh diamond8 with8 breaks/tool damage8; custom2/constructed log retained; "+(Boolean.getBoolean("wayfolk.autopilot.testModel")?"real configured model interpretations":"controlled interpretation, normal physical executor")+"\n"+pilot.view());
                pilot.open();stage=7;started=ticks;
            } else if(stage==61) {
                if(pilot.phase().equals("blocked")) throw new AssertionError("normal table menu craft: "+pilot.detail());
                if(!pilot.phase().equals("done")) return;
                var table=pilot.view().workstation();
                check(table!=null && MC.level.getBlockState(new BlockPos(table.x(),table.y(),table.z()))
                    .is(net.minecraft.world.level.block.Blocks.CRAFTING_TABLE) && count(Items.CRAFTING_TABLE)==0,
                    "the one crafted table must remain at the observed workstation");
                if(STATION_SITE) {
                    check(table.x()==-2&&table.y()==64&&table.z()==0
                        && MC.level.getBlockState(new BlockPos(1,64,0)).is(net.minecraft.world.level.block.Blocks.GLASS)
                        && MC.level.getBlockState(new BlockPos(2,64,0)).isAir(), "an occluded face was edited");
                    check(taskReceipt().get("key").getAsString().equals(acceptedKey)
                        && count(Items.WOODEN_PICKAXE)==1 && count(Items.OAK_PLANKS)==0 && count(Items.STICK)==0
                        && MC.player.getInventory().items.stream().anyMatch(s->s.is(Items.CRAFTING_TABLE)&&s.hasCustomHoverName()),
                        "the original pickaxe, exact ordinary inputs or named table changed");
                    Files.writeString(OUTPUT,"PASS alternate observed workstation face on vanilla: one original wooden pickaxe, exact seven planks and two sticks, named table and glass intact\n"+pilot.view());
                    MC.stop();stage=99;return;
                }
                check(count(Items.WOODEN_PICKAXE)==1 && count(Items.OAK_LOG)==2 && count(Items.OAK_PLANKS)==3 && count(Items.STICK)==2,
                    "3x3 output/old-stock/input conservation");
                finish();
            }
        } catch(Throwable e) { e.printStackTrace();fail(e.toString()); }
    }
    private static BlockPos receiptCell(JsonObject receipt) {
        return new BlockPos(receipt.get("x").getAsInt(), receipt.get("y").getAsInt(), receipt.get("z").getAsInt());
    }

    private static JsonObject taskReceipt() {
        // Recovery assertions inspect the saved task, which has more fields than the display.
        String receipt = Wayfolk.evalLua(actor, """
            local function quote(text)
              local escape = string.char(92)
              return '"' .. text:gsub('[%z\\1-\\31"\\\\]', function(character)
                return escape .. string.format('u%04x', string.byte(character))
              end) .. '"'
            end
            local function encode(value)
              local kind = type(value)
              if kind == 'string' then return quote(value) end
              if kind == 'nil' then return 'null' end
              if kind ~= 'table' then return tostring(value) end
              local fields = {}
              local length = #value
              local list = length > 0
              for key in pairs(value) do
                if math.type(key) ~= 'integer' or key < 1 or key > length then list = false; break end
              end
              if list then
                for index = 1, length do fields[index] = encode(value[index]) end
                return '[' .. table.concat(fields, ',') .. ']'
              end
              for key, entry in pairs(value) do fields[#fields + 1] = quote(tostring(key)) .. ':' .. encode(entry) end
              return '{' .. table.concat(fields, ',') .. '}'
            end
            return encode(memory.get('autopilot'))
            """);
        check(!receipt.startsWith("error:"), receipt);
        return JsonParser.parseString(receipt).getAsJsonObject();
    }

    private static JsonObject smeltingStep(JsonObject task) {
        var plan=task.getAsJsonArray("plan");
        if(plan==null || plan.isEmpty()) return null;
        var step=plan.get(0).getAsJsonObject();
        if(step.has("smelt") || step.has("fuel")) return step;
        var dependencies=step.getAsJsonObject("dependencies");
        if(dependencies==null || !dependencies.has("iron_ingot")) return null;
        return dependencies.getAsJsonObject("iron_ingot");
    }
    private static JsonObject furnaceBatch(JsonObject task) {
        var step=smeltingStep(task);
        return step==null?null:step.getAsJsonObject("smelt");
    }
    private static int countNamedRawIron() {
        return MC.player.getInventory().items.stream().filter(s->s.is(Items.RAW_IRON)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum();
    }
    private static int countNamedIronIngots() {
        return MC.player.getInventory().items.stream().filter(s->s.is(Items.IRON_INGOT)&&s.hasCustomHoverName()).mapToInt(s->s.getCount()).sum();
    }
    private static void disconnectFurnace() {
        MC.getConnection().getConnection().disconnect(Component.literal("Isolated furnace reconnect"));
        MC.clearLevel(new TitleScreen());stage=79;started=ticks;
    }
    private static void goal(String text,String action,String details) {
        if(!Boolean.getBoolean("wayfolk.autopilot.testModel")) Wayfolk.evalLua(actor,"pilotGoal=function() return true end;return true");
        Autopilot.INSTANCE.submit(text);
        if(!Boolean.getBoolean("wayfolk.autopilot.testModel")) Wayfolk.evalLua(actor,"local r=memory.get('autopilot');on_goal(r.key,'"+action+"',"+details+");return true");
    }
    private static void tool() {
        Wayfolk.evalLua(actor,"pilotGoal=function() return true end;return true");
        Autopilot.INSTANCE.submit("Make one wooden pickaxe from my carried supplies");
        Wayfolk.evalLua(actor,"local r=memory.get('autopilot');on_goal(r.key,'craft_items',{items={{item='wooden_pickaxe',count=1}},malformed=0});return true");
        stage=61;
    }
    private static void finish() throws Exception {
        var p=Autopilot.INSTANCE;
        p.open();
        Files.writeString(OUTPUT,"PASS remote VANILLA server / actual survival harvest3 / craft table1 / old2+new3-1=4 logs / placed that table for actual 3x3 pickaxe1, leaving2logs+3planks+2sticks / custom2 retained / manual pause+disconnect+reconnect+explicit resume / exact target retained / control returned / "+(Boolean.getBoolean("wayfolk.autopilot.testModel")?"real configured model combined harvest+craft goal":"controlled interpretation only")+"\n"+p.view());
        stage=7;started=ticks;
    }
    @SubscribeEvent public static void rendered(TickEvent.RenderTickEvent event) {
        if(event.phase!=TickEvent.Phase.END) return;
        if(stage==6 && ticks-started>15) {
            checkHudClear();
            photo("autopilot-driving-overlay.png");
            Autopilot.INSTANCE.open();stage=7;started=ticks;
        } else if(stage==7 && ticks-started>15) {
            checkHudClear();
            photo("autopilot-complete-monitor.png");
            MC.options.guiScale().set(CORRECTIONS?2:3);MC.resizeDisplay();stage=8;started=ticks;
        } else if(stage==8 && ticks-started>15) {
            checkHudClear();
            photo("autopilot-compact-monitor.png");
            press("Activity");stage=9;started=ticks;
        } else if(stage==9 && ticks-started>15) {
            photo("autopilot-activity.png");press("Memories");stage=10;started=ticks;
        } else if(stage==10 && ticks-started>15) {
            photo("autopilot-memories.png");stage=11;started=ticks;
        } else if(stage==11 && ticks-started>20) {
            if(Boolean.getBoolean("wayfolk.autopilot.uiOnly")) {
                try {Files.writeString(Path.of("ui-rehearsal-result.txt"),"PASS driving overlay and Task/Activity/Memories rendered with the hotbar area clear at the rehearsal sizes; no gameplay order or model request\n");}
                catch(Exception e) {throw new IllegalStateException(e);}
            }
            System.out.println("AUTOPILOT REHEARSAL PASS");MC.stop();stage=99;
        }
    }
    private static void checkHudClear() {
        int hudTop=MC.getWindow().getGuiScaledHeight()-48;
        check(MC.screen.children().stream()
            .filter(net.minecraft.client.gui.components.AbstractWidget.class::isInstance)
            .map(net.minecraft.client.gui.components.AbstractWidget.class::cast)
            .allMatch(widget->widget.getY()+widget.getHeight()+4<=hudTop),
            "Autopilot controls overlap the vanilla hotbar area");
    }
    private static void press(String text) {
        MC.screen.children().stream().filter(c->c instanceof net.minecraft.client.gui.components.Button b && b.getMessage().getString().equals(text))
            .map(c->(net.minecraft.client.gui.components.Button)c).findFirst().orElseThrow().onPress();
    }
}
