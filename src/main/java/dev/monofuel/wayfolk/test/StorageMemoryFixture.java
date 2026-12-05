package dev.monofuel.wayfolk.test;

import net.minecraft.core.BlockPos;

/** Seed archived chest hints explicitly in fixtures that model an older save. */
final class StorageMemoryFixture {
    private StorageMemoryFixture() {}

    static String hint(String category, BlockPos position) {
        return hint(category, "{x=" + position.getX() + ",y=" + position.getY() + ",z=" + position.getZ() + "}");
    }

    static String hint(String category, String position) {
        return """
            do
              local saved=memory.get('storage') or {}
              local hints=saved['%s'] or {}
              hints[#hints+1]=%s
              saved['%s']=hints
              memory.set('storage',saved)
            end
            """.formatted(category, position, category);
    }
}
