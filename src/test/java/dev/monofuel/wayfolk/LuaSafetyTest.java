package dev.monofuel.wayfolk;

import dev.monofuel.wayfolk.nim.Wayfolk;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

public final class LuaSafetyTest {
    private static void rejected(String code) {
        String error = Wayfolk.evalLua("Probe", code);
        if (!error.startsWith("error:")) throw new AssertionError("unsafe Lua accepted: " + code + " => " + error);
        if (!Wayfolk.evalLua("Probe", "6 * 7").equals("42")) throw new AssertionError("Lua unusable after rejected input");
    }

    public static void main(String[] args) throws Exception {
        Wayfolk.load(args[0]); Wayfolk.reload(args[1]);
        Thread runtime = new Thread(() -> {
            Wayfolk.start(""); Wayfolk.addFolk("Probe", 7);
            ByteBuffer world = ByteBuffer.allocateDirect((int)Wayfolk.WORLD_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
            ByteBuffer actions = ByteBuffer.allocateDirect((int)Wayfolk.ACTION_BUFFER_SIZE).order(ByteOrder.LITTLE_ENDIAN);
            world.putInt((int)Wayfolk.HEADER_FOLK_COUNT, 1);
            world.putInt((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ENTITY_ID), 7);
            world.putDouble((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_POS_Y), 64);
            world.put((int)(Wayfolk.FOLKS_OFFSET + Wayfolk.FOLK_ON_GROUND), (byte)1);
            Wayfolk.bindBuffers(world, world.capacity(), actions, actions.capacity()); Wayfolk.tick();
            if (!Wayfolk.evalLua("Probe", "memory.set('deleted', 1); memory.set('deleted', (function() end)()); return memory.get('deleted') == nil").equals("true")) {
                throw new AssertionError("omitted Lua value did not delete memory key");
            }
            rejected("setmetatable({}, {__tostring=function() error('bad tostring') end})");
            rejected("setmetatable({}, {__tostring=function() while true do end end})");
            rejected("setmetatable({}, {__gc=function() while true do end end})");
            rejected("local m={}; local t=setmetatable({},m); m.__gc=function() while true do end end; setmetatable(t,m)");
            rejected("move(0/0, 0)"); rejected("look(math.huge, 0)"); rejected("blocks.at(math.maxinteger, 0, 0)");
            rejected("query.region(-2147483648,64,0,2147483647,64,0)");
            rejected("local t = {}; t.self = t; memory.set('cycle', t)");
            rejected("memory.set('large', string.rep('x', 65537))");
            rejected("local t = {}; for i=1, 100 do t = {child=t} end; memory.set('deep', t)");
            rejected("while true do end");
            rejected("local co = coroutine.create(function() while true do resetBudget(coroutine.running()) end end); resetBudget(co); local ok,e = coroutine.resume(co); if not ok then error(e) end");
            rejected("local t = {}; for i=1, 100000 do t[i] = string.rep('x', 4096) end");
            for (String source : new String[] {
                "while true do end", "memory.set('bootstrap', 1); function update() end",
                "move(1, 0); function update() end", "query.findBlocks('stone'); function update() end",
                "reply('bootstrap'); function update() end", "update = 1",
                "function update() end; on_chat = 1", "local t={}; for i=1,100000 do t[i]=string.rep('x',4096) end; function update() end"
            }) {
                if (Wayfolk.setPolicy("Probe", source).isEmpty()) throw new AssertionError("invalid bootstrap accepted");
                if (!Wayfolk.evalLua("Probe", "42").equals("42")) throw new AssertionError("bootstrap replaced active state");
            }
            if (!Wayfolk.setPolicy("Probe", "function update() end").isEmpty()) throw new AssertionError("valid policy rejected");
            Wayfolk.evalLua("Probe", "me.name=nil; setmetatable(me, {__newindex=function() error('bad snapshot') end})");
            Wayfolk.tick();
            if (!Wayfolk.setPolicy("Probe", "function update() move(0.5, 0) end").isEmpty()) throw new AssertionError("could not recover state");
            Wayfolk.tick();
            if (actions.getFloat((int)Wayfolk.ACTION_FORWARD) != 0.5f) throw new AssertionError("recovered bot did not tick");
            Wayfolk.requestQuiescence(); Wayfolk.requestDispose();
            while (!Wayfolk.disposed()) Thread.onSpinWait();
            Wayfolk.shutdown();
        }, "Server thread");
        runtime.setUncaughtExceptionHandler((thread, error) -> { error.printStackTrace(); System.exit(2); });
        runtime.start(); runtime.join();
    }
}
