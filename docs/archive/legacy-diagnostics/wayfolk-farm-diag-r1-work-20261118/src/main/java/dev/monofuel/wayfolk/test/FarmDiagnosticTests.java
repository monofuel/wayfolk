package dev.monofuel.wayfolk.test;

import dev.monofuel.wayfolk.Folks;
import dev.monofuel.wayfolk.DevLog;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.world.level.LightLayer;
import net.minecraftforge.gametest.GameTestHolder;
import net.minecraftforge.gametest.PrefixGameTestTemplate;

/** Read-only timing instrumentation around the unchanged required farm case. */
@GameTestHolder("wayfolk_farmdiag")
@PrefixGameTestTemplate(false)
public final class FarmDiagnosticTests {
    @GameTest(template="empty16",timeoutTicks=8000,batch="farm_original_diagnosis")
    public static void originalFarmWithReadOnlyTrace(GameTestHelper h) {
        FarmExpansionTests.enlargeIrrigatedFarmAcrossReload(h);
        String[] previous={""};
        h.onEachTick(()->{
            if (h.getTick()<5) return;
            StringBuilder state=new StringBuilder();
            for(int x=7;x<=9;x++) for(int z=6;z<=8;z++) {
                if(x==8 && z==7) continue;
                BlockPos at=h.absolutePos(new BlockPos(x,1,z));
                state.append(x).append(',').append(z).append(':')
                    .append(h.getLevel().getBlockState(at)).append(" soil=")
                    .append(h.getLevel().getBlockState(at.below())).append(" light=")
                    .append(h.getLevel().getBrightness(LightLayer.BLOCK,at)).append(';');
            }
            String now=state.toString();
            if(!now.equals(previous[0])) {
                previous[0]=now;
                DevLog.info("FARM_DIAG tick="+h.getTick()+" old="+now);
                for(String name:Folks.names()) {
                    var folk=Folks.get(name);
                    DevLog.info("FARM_DIAG bot="+name+" pos="+folk.position()+" selected="+folk.getMainHandItem());
                }
            }
        });
    }
}
