package dev.monofuel.wayfolk.test;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.Wayfolk;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.CompletableFuture;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder(Wayfolk.MODID)
@PrefixGameTestTemplate(false)
public final class McpTests {
    private static JsonObject call(HttpClient client, String tool, JsonObject arguments) throws Exception {
        JsonObject params = new JsonObject(); params.addProperty("name", tool); params.add("arguments", arguments);
        JsonObject request = new JsonObject(); request.addProperty("jsonrpc", "2.0"); request.addProperty("id", tool);
        request.addProperty("method", "tools/call"); request.add("params", params);
        var http = HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + System.getenv("WAYFOLK_DEV_MCP_PORT") + "/mcp"))
            .header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(request.toString())).build();
        var response = client.send(http, HttpResponse.BodyHandlers.ofString());
        if (response.statusCode() != 200) throw new AssertionError(response.body());
        return JsonParser.parseString(response.body()).getAsJsonObject().getAsJsonObject("result").getAsJsonObject("structuredContent");
    }

    private static JsonObject args(JsonObject status, String name) {
        JsonObject value = new JsonObject(); value.add("worldId", status.get("worldId")); value.add("generation", status.get("generation"));
        value.addProperty("folk", name); value.addProperty("owner", "gametest");
        return value;
    }

    private static void require(boolean condition, Object detail) { if (!condition) throw new AssertionError(detail); }

    /** A read may race the previous test's activation; refresh its generation, never retry a mutation. */
    private static JsonObject inspectCurrent(HttpClient client, String name, String tool, JsonObject input) throws Exception {
        long deadline=System.nanoTime()+5_000_000_000L;
        JsonObject last=null;
        do {
            JsonObject status=call(client,"status",new JsonObject());
            JsonObject inspect=args(status,name); inspect.remove("owner");
            inspect.addProperty("read_tool",tool); inspect.add("read_arguments",input);
            last=call(client,"inspect",inspect);
            if(last.get("ok").getAsBoolean()) {
                JsonObject result=new JsonObject(); result.add("status",status); result.add("arguments",inspect); result.add("observation",last);
                return result;
            }
            String error=last.has("error")?last.get("error").getAsString():"";
            require(error.equals("stale_runtime") || error.equals("reloading"),"focused inspection failed: "+last);
            Thread.sleep(20);
        } while(System.nanoTime()<deadline);
        throw new AssertionError("inspection did not reach a current generation: "+last);
    }

    private static JsonObject awaitReload(HttpClient client, String requestId, String phase) throws Exception {
        long deadline = System.nanoTime() + 15_000_000_000L;
        while (System.nanoTime() < deadline) {
            JsonObject status = call(client, "reload_status", new JsonObject());
            JsonObject reload = status.getAsJsonObject("reload");
            if (!reload.get("requestId").getAsString().equals(requestId)) { Thread.sleep(20); continue; }
            String current = reload.get("phase").getAsString();
            if (current.equals(phase)) return status;
            if (current.equals("rejected") && !phase.equals("rejected")) throw new AssertionError(status);
            Thread.sleep(20);
        }
        throw new AssertionError("reload deadline");
    }

    @GameTest(template="empty16", batch="dev_mcp", timeoutTicks=20000)
    public static void liveBridgeAndAtomicLua(GameTestHelper h) {
        String name = "McpTest";
        BlockPos position = h.absolutePos(new BlockPos(2,1,2));
        h.setBlock(2,0,2,net.minecraft.world.level.block.Blocks.STONE);
        Folks.spawn(h.getLevel().getServer(), name);
        Folks.get(name).teleportTo(h.getLevel(), position.getX()+0.5, position.getY(), position.getZ()+0.5, 0, 0);
        dev.monofuel.wayfolk.nim.Wayfolk.setPolicy(name, "function update() end");
        CompletableFuture<Void> work = CompletableFuture.runAsync(() -> {
            try {
                var client = HttpClient.newHttpClient();
                JsonObject status = call(client, "status", new JsonObject());
                JsonObject claim = new JsonObject(); claim.addProperty("owner", "gametest"); claim.addProperty("issue", "atomic Lua bridge");
                require(call(client,"claim_work",claim).get("ok").getAsBoolean(), "claim failed");
                JsonObject initial = inspectCurrent(client,name,"inspect_self",new JsonObject());
                status=initial.getAsJsonObject("status");
                JsonObject self=initial.getAsJsonObject("observation");
                require(self.get("ok").getAsBoolean(), "focused inspection failed: " + self);
                JsonObject recipeArgs = new JsonObject(); recipeArgs.addProperty("item", "iron_pickaxe");
                JsonObject recipeRead=inspectCurrent(client,name,"lookup_recipe",recipeArgs);
                status=recipeRead.getAsJsonObject("status");
                JsonObject recipe=recipeRead.getAsJsonObject("observation");
                require(recipe.get("ok").getAsBoolean() && recipe.getAsJsonArray("recipes").size() > 0, "asynchronous recipe query failed");
                JsonObject eval = args(status,name); eval.addProperty("code", "42");
                require(call(client,"eval_lua",eval).get("result").getAsString().equals("42"), "Lua eval failed");
                Path directory = Path.of(Wayfolk.luaDir());
                JsonObject original = new JsonObject();
                for (String file : new String[]{"lib.lua","skills.lua","build.lua","policy.lua"}) original.addProperty(file, Files.readString(directory.resolve(file)));
                JsonObject broken = original.deepCopy(); broken.addProperty("lib.lua", "this is broken Lua !");
                JsonObject deploy = args(status,name); deploy.remove("folk"); deploy.add("bundle", broken);
                JsonObject rejectedRequest = call(client,"deploy_lua",deploy);
                require(rejectedRequest.get("ok").getAsBoolean(), "deployment not accepted");
                JsonObject rejected = awaitReload(client,rejectedRequest.get("request").getAsString(),"rejected");
                require(rejected.get("generation").equals(status.get("generation")), "rejection changed generation");
                for (var file : original.entrySet()) require(Files.readString(directory.resolve(file.getKey())).equals(file.getValue().getAsString()), "rejected source published");
                JsonObject valid = new JsonObject();
                for (String file : new String[]{"policy.lua","build.lua","skills.lua","lib.lua"}) valid.add(file,original.get(file));
                valid.addProperty("lib.lua", original.get("lib.lua").getAsString()+"\n");
                deploy.add("bundle", valid);
                JsonObject validRequest = call(client,"deploy_lua",deploy);
                require(validRequest.get("ok").getAsBoolean(), "valid deployment rejected");
                JsonObject committed = awaitReload(client,validRequest.get("request").getAsString(),"committed");
                require(!committed.get("generation").equals(status.get("generation")), "generation did not advance");
                for (var file : valid.entrySet()) require(Files.readString(directory.resolve(file.getKey())).equals(file.getValue().getAsString()), "bundle publication incomplete");
                require(call(client,"eval_lua",eval).get("error").getAsString().equals("stale_runtime"), "stale write accepted");
                JsonObject fresh = args(committed,name); fresh.addProperty("code", "42");
                require(call(client,"eval_lua",fresh).get("result").getAsString().equals("42"), "eval after reload failed");
                JsonObject finish = new JsonObject(); finish.addProperty("owner","gametest"); finish.addProperty("cursor", committed.get("cursor").getAsLong());
                finish.addProperty("verified",true); finish.addProperty("evidence","source files and protected eval verified after rejection and activation");
                require(call(client,"finish_work",finish).get("ok").getAsBoolean(), "finish failed");
            } catch (Exception e) { throw new RuntimeException(e); }
        });
        h.succeedWhen(() -> {
            h.assertTrue(work.isDone(), "MCP work still running");
            try { work.join(); }
            catch (RuntimeException e) { Folks.despawn(h.getLevel().getServer(), name); h.fail("MCP integration failed: " + e); }
            Folks.despawn(h.getLevel().getServer(), name);
        });
    }
}
