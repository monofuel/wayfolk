package dev.monofuel.wayfolk;

import com.google.gson.*;
import dev.monofuel.wayfolk.nim.Wayfolk;
import dev.monofuel.wayfolk.client.PilotControl;
import java.nio.*;
import java.nio.file.*;

/** Loads both real JNI libraries into one JVM, including equal actor names. */
public final class AutopilotIsolationTest {
    private static void check(boolean ok,String why) { if(!ok) throw new AssertionError(why); }
    private static ByteBuffer snapshot(int id,double x) {
        var w=ByteBuffer.allocateDirect((int)Wayfolk.WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        w.putInt((int)Wayfolk.HEADER_FOLK_COUNT,1);
        w.putInt((int)(Wayfolk.FOLKS_OFFSET+Wayfolk.FOLK_ENTITY_ID),id);
        w.putDouble((int)(Wayfolk.FOLKS_OFFSET+Wayfolk.FOLK_POS_X),x);
        w.putDouble((int)(Wayfolk.FOLKS_OFFSET+Wayfolk.FOLK_POS_Y),64);
        w.put((int)(Wayfolk.FOLKS_OFFSET+Wayfolk.FOLK_ON_GROUND),(byte)1);
        return w;
    }
    public static void main(String[] args) throws Exception {
        var data=Files.createTempDirectory("wayfolk-autopilot-isolation-");
        Wayfolk.load(args[0]); Wayfolk.reload(args[1]); Wayfolk.start(data.resolve("server/lua").toString());
        var server=snapshot(7,10); var serverActions=ByteBuffer.allocateDirect((int)Wayfolk.ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        Wayfolk.bindBuffers(server,server.capacity(),serverActions,serverActions.capacity());
        Wayfolk.addFolk("Wayfarer",7); check(Wayfolk.setPolicy("Wayfarer","function update() memory.set('server_ticks',(memory.get('server_ticks') or 0)+1) end").isEmpty(),"server policy");
        Wayfolk.tick(); Wayfolk.requestQuiescence();
        long until=System.nanoTime()+java.util.concurrent.TimeUnit.SECONDS.toNanos(5);
        while(!Wayfolk.quiescent() && System.nanoTime()<until) Thread.onSpinWait();
        check(Wayfolk.quiescent(),"unused server workers drain");
        String before=Wayfolk.exportState();

        dev.monofuel.wayfolk.client.nim.Wayfolk.load(args[2]);
        dev.monofuel.wayfolk.client.nim.Wayfolk.start(data.resolve("client/lua").toString());
        dev.monofuel.wayfolk.client.nim.Wayfolk.setNames(1,"minecraft:air\nminecraft:crafting_table");
        var client=snapshot(7,30); var clientActions=ByteBuffer.allocateDirect((int)Wayfolk.ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        dev.monofuel.wayfolk.client.nim.Wayfolk.bindBuffers(client,client.capacity(),clientActions,clientActions.capacity());
        dev.monofuel.wayfolk.client.nim.Wayfolk.addFolk("Wayfarer",7);
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.setPolicy("Wayfarer",Files.readString(Path.of("native/autopilot.lua"))).isEmpty(),"autopilot loads shared skills");
        dev.monofuel.wayfolk.client.nim.Wayfolk.tick();
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.evalLua("Wayfarer","decide=function(key) captured=key;return true end; return me.x").equals("30.0"),"client owns its snapshot");
        check(Wayfolk.evalLua("Wayfarer","me.x").equals("10.0"),"server snapshot untouched");
        String payload="quote\"; memory.set('injected',true); --\n\\ multilingual café";
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotControl("Wayfarer","remember",payload).equals("ok"),"bounded control accepted");
        var view=JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotView("Wayfarer")).getAsJsonObject();
        check(view.getAsJsonArray("memories").get(0).getAsString().equals(payload),"text is data, UTF8 retained");
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.evalLua("Wayfarer","memory.get('injected')==nil").equals("true"),"control does not evaluate payload");
        dev.monofuel.wayfolk.client.nim.Wayfolk.pilotControl("Wayfarer","goal","Make one crafting table");
        dev.monofuel.wayfolk.client.nim.Wayfolk.pilotControl("Wayfarer","pause","Manual takeover");
        dev.monofuel.wayfolk.client.nim.Wayfolk.evalLua("Wayfarer","on_decision(captured,'craft_items',{items={{item='crafting_table',count=1}},malformed=0});return true");
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotView("Wayfarer").contains("paused"),"late plan stays paused");
        dev.monofuel.wayfolk.client.nim.Wayfolk.pilotControl("Wayfarer","cancel","");
        dev.monofuel.wayfolk.client.nim.Wayfolk.evalLua("Wayfarer","on_decision(captured,'craft_items',{items={{item='crafting_table',count=1}},malformed=0});return true");
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotView("Wayfarer").contains("cancelled"),"late result cannot undo cancellation");
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.evalLua("Wayfarer", """
            local task=memory.get('autopilot')
            task.material='cobblestone'
            task.structure={shape='pyramid',width=5,depth=5,height=3}
            task.structurePlan={placed=1,bounds={0,64,0,4,66,4},cells={{x=1,y=64,z=1,placed=true},{x=2,y=64,z=1}}}
            task.plan={{item='cobblestone',count=35,confirmed=35},{item='crafting_table',count=1}}
            memory.set('autopilot',task)
            memory.set('crafting_table',{x=-4,y=64,z=9})
            return true
            """).equals("true"), "stored goal details");
        var monitor = JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotView("Wayfarer"))
            .getAsJsonObject();
        var display = monitor.getAsJsonObject("task");
        check(display.getAsJsonObject("structure").get("width").getAsInt() == 5
            && display.getAsJsonObject("structurePlan").getAsJsonArray("cells").size() == 2
            && display.getAsJsonObject("structurePlan").get("placed").getAsInt() == 1
            && display.getAsJsonArray("plan").get(0).getAsJsonObject().get("confirmed").getAsInt() == 35
            && !display.getAsJsonArray("plan").get(1).getAsJsonObject().has("confirmed"),
            "monitor preserves the accepted shape and observed counts");
        check(monitor.getAsJsonObject("workstation").get("x").getAsInt() == -4
            && monitor.getAsJsonObject("workstation").get("y").getAsInt() == 64
            && monitor.getAsJsonObject("workstation").get("z").getAsInt() == 9,
            "the real crafting workstation coordinates reach the client adapter");
        dev.monofuel.wayfolk.client.nim.Wayfolk.pilotCheckpoint("Wayfarer");
        while (dev.monofuel.wayfolk.client.nim.Wayfolk.pendingWrites() > 0)
            dev.monofuel.wayfolk.client.nim.Wayfolk.takeWrite();
        dev.monofuel.wayfolk.client.nim.Wayfolk.evalLua("Wayfarer",
            "memory.set('autopilot',memory.get('autopilot')); return true");
        dev.monofuel.wayfolk.client.nim.Wayfolk.pilotCheckpoint("Wayfarer");
        check(dev.monofuel.wayfolk.client.nim.Wayfolk.pendingWrites() == 0, "unchanged monitor state queued a redundant write");
        check(before.equals(Wayfolk.exportState()),"client controls changed server state");
        Wayfolk.tick(); check(Wayfolk.evalLua("Wayfarer","memory.get('server_ticks')").equals("2"),"Wayfarer keeps ticking");
        check(Wayfolk.evalLua("Wayfarer","memory.get('autopilot_notes')==nil").equals("true"),"private notes isolated");
        var terrain=new JsonObject();terrain.add("low",JsonParser.parseString("[0,63,0]"));terrain.add("high",JsonParser.parseString("[3,66,2]"));
        terrain.add("start",JsonParser.parseString("[0,64,0]"));terrain.addProperty("x",2.12);terrain.addProperty("z",1.04);terrain.addProperty("radius",0.35);
        var cells=new JsonArray();
        for(int y=63;y<=66;y++) for(int z=0;z<=2;z++) for(int x=0;x<=3;x++) cells.add(y==63?"stone":"air");
        terrain.add("cells",cells);
        var route=JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject();
        check(route.get("reached").getAsBoolean() && !route.getAsJsonArray("nodes").isEmpty(),"fractional drop target retains existing cell-centre tolerance");
        terrain.addProperty("x",1.2);terrain.addProperty("z",0.5);terrain.addProperty("targetY",65);
        cells.set(12+1,new JsonPrimitive("stone"));
        route=JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject();
        check(route.get("reached").getAsBoolean() && !route.getAsJsonArray("nodes").isEmpty() && route.getAsJsonArray("nodes").get(0).getAsJsonObject().get("y").getAsInt()==65,"same-XZ tolerance must still walk to the requested grounded height");
        terrain.addProperty("x",0.5);
        check(!JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject().get("reached").getAsBoolean(),"same XZ on another level is not arrival");
        terrain.remove("targetY");
        terrain.addProperty("x",2.12);terrain.addProperty("z",1.04);
        cells.set(12+1,new JsonPrimitive("air"));
        for(int i=0;i<12;i++) cells.set(i,new JsonPrimitive("water"));
        check(!JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject().get("reached").getAsBoolean(),"unknown/fluid support is not a route");
        for(int i=0;i<12;i++) cells.set(i,new JsonPrimitive("stone"));
        cells.set(13,new JsonPrimitive("iron_ore"));
        terrain.addProperty("x",2.5);terrain.addProperty("z",0.5);terrain.addProperty("targetY",64);
        terrain.add("avoidSupport",JsonParser.parseString("{\"x\":1,\"y\":64,\"z\":0}"));
        route=JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject();
        check(route.get("reached").getAsBoolean(),"a safe detour exists");
        boolean sideStep=false;
        for(var entry:route.getAsJsonArray("nodes")) {
            var node=entry.getAsJsonObject();
            check(node.get("x").getAsDouble()!=1.5 || node.get("y").getAsInt()!=65 || node.get("z").getAsDouble()!=0.5,
                "the route must not stand on the ore");
            sideStep|=node.get("z").getAsDouble()>0.5;
        }
        check(sideStep,"the route should detour around the ore");
        for(int i=4;i<12;i++) cells.set(i,new JsonPrimitive("water"));
        check(!JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject().get("reached").getAsBoolean(),
            "refuse a route that necessarily stands on the designated support");
        cells.set(13,new JsonPrimitive("air"));
        cells.set(37,new JsonPrimitive("iron_ore"));
        terrain.add("avoidSupport",JsonParser.parseString("{\"x\":1,\"y\":66,\"z\":0}"));
        check(JsonParser.parseString(dev.monofuel.wayfolk.client.nim.Wayfolk.pilotPath(terrain.toString())).getAsJsonObject().get("reached").getAsBoolean(),
            "the exact support exclusion must not obstruct travel below it");
        var controls=new PilotControl(); controls.handOver(); long epoch=controls.epoch(); controls.takeOver();
        check(!controls.accepts(epoch),"manual takeover revokes pending control"); controls.handOver(); check(!controls.accepts(epoch),"resume does not revive stale input");
        System.out.println("PASS two real JNI cores / same-name actor, buffers, memory, takeover, cancellation, delayed plan and continued Wayfarer");
        // Worker teardown is owned by this finite JVM; no Minecraft service or model call was started.
        System.exit(0);
    }
}
