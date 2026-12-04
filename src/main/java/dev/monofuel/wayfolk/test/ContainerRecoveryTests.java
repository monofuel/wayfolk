package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.ReloadCoordinator;
import dev.monofuel.wayfolk.Wayfolk;
import java.nio.file.Files;
import java.nio.file.Path;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.network.chat.Component;
import net.minecraft.world.Container;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.Blocks;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

@GameTestHolder("wayfolk_container_recovery")
@PrefixGameTestTemplate(false)
public final class ContainerRecoveryTests {
    @GameTest(template = "empty16", timeoutTicks = 1800)
    public static void recoverLostBarrelDepositWithoutRepeatingIt(GameTestHelper h) throws Exception {
        WayfolkTests.floor(h);
        BlockPos receiving = new BlockPos(8, 1, 6);
        BlockPos position = h.absolutePos(receiving);
        h.setBlock(receiving, Blocks.BARREL);
        var barrel = (Container) h.getBlockEntity(receiving);
        var namedSource = new ItemStack(Items.OAK_PLANKS, 3);
        namedSource.setHoverName(Component.literal("Keep the marked boards"));
        var namedTarget = new ItemStack(Items.OAK_PLANKS, 2);
        namedTarget.setHoverName(Component.literal("Keep the barrel's marked boards"));
        barrel.setItem(0, namedTarget.copy());
        String policy = Files.readString(Path.of(Wayfolk.luaDir()).resolve("policy.lua")) + "\n" + """
            jobs.registerTransfer('barrel_fixture',function(_,moved)
              memory.set('fixture_confirmed',(memory.get('fixture_confirmed') or 0)+moved)
            end)
            local interact=interactBlock
            interactBlock=function(action,...)
              local result,why=interact(action,...)
              if action=='transfer' and result and not memory.get('fixture_lost') then
                memory.set('fixture_lost',result.moved)
                waitTicks(1)
                return nil,'fixture dropped the already applied transfer reply'
              end
              return result,why
            end
            jobs.register('barrel_fixture',function()
              local target={x=%d,y=%d,z=%d}
              local seen=assert(inspectBlock(target.x,target.y,target.z))
              target.block=seen.block
              local moved,why=jobs.transfer('barrel_fixture',target,'oak_planks','deposit',4,nil,{},1,true)
              memory.set('fixture_result',{moved=moved,why=why})
              return moved==4,why
            end)
            function update()
              if tasks.current() then tasks.step() end
            end
            """.formatted(position.getX(), position.getY(), position.getZ());
        String name = WayfolkTests.spawn(h, new BlockPos(5, 1, 6), policy);
        var folk = Folks.get(name);
        folk.getInventory().setItem(0, namedSource.copy());
        folk.getInventory().setItem(1, new ItemStack(Items.OAK_PLANKS, 5));
        h.runAfterDelay(3, () -> WayfolkTests.lua(name, "jobs.start('barrel_fixture')"));
        int generation = ReloadCoordinator.generation();
        boolean[] reload = {false};
        h.onEachTick(() -> {
            if (reload[0] || !"true".equals(WayfolkTests.lua(name, "memory.get('fixture_result')~=nil"))) return;
            h.assertTrue(WayfolkTests.stored(h, receiving, Items.OAK_PLANKS)==6
                    && ItemStack.matches(barrel.getItem(0), namedTarget)
                    && ItemStack.matches(folk.getInventory().getItem(0), namedSource),
                "the real transfer altered more than the four ordinary boards");
            String result = WayfolkTests.lua(name, "local r=memory.get('fixture_result');return r.moved==4 and 'done' or r.why");
            h.assertTrue("done".equals(result), "the applied barrel transfer was not reconciled: " + result);
            h.assertTrue(ReloadCoordinator.request("native").startsWith("reload requested"), "native reload did not start");
            reload[0] = true;
        });
        h.succeedWhen(() -> {
            h.assertTrue(reload[0] && WayfolkTests.reloaded(h, folk, generation), "native reload pending");
            h.assertTrue("true".equals(WayfolkTests.lua(name, """
                return memory.get('fixture_lost')==4 and memory.get('fixture_confirmed')==4
                  and memory.get('fixture_result').moved==4 and not memory.get('__transfer')
                """)), "receipt was lost or committed twice");
            h.assertTrue(WayfolkTests.stored(h, receiving, Items.OAK_PLANKS)==6
                    && WayfolkTests.count(name, Items.OAK_PLANKS)==4
                    && ItemStack.matches(folk.getInventory().getItem(0), namedSource)
                    && ItemStack.matches(barrel.getItem(0), namedTarget), "the barrel or carried stock changed after reload");
            WayfolkTests.despawn(h, name);
        });
    }
}
