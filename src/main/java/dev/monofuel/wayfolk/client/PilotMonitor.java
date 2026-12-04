package dev.monofuel.wayfolk.client;

import com.google.gson.Gson;
import java.util.List;

/** The goal, progress and notes displayed by this client's Autopilot screens. */
record PilotMonitor(Task task, List<String> memories, Cell workstation) {
    private static final Gson GSON = new Gson();

    static PilotMonitor empty() {
        return new PilotMonitor(null, List.of(), null);
    }

    static PilotMonitor read(String wire) {
        return GSON.fromJson(wire, PilotMonitor.class);
    }

    record Task(int id, String goal, String phase, String detail, List<Step> plan,
        Structure structure, String material, BuildPlan structurePlan) {}

    record Step(String item, int count, Integer confirmed) {}

    record Structure(int width, int depth, int height, String shape) {}

    record BuildPlan(int placed, List<Cell> cells) {}

    record Cell(int x, int y, int z) {}
}
