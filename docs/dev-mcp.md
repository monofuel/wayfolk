# Live development with MCPort

Build `nix develop -c ./gradlew devJar`. Install the `-dev.jar` only with
Minecraft closed. Start the usual explicit Wayfolk dev mode. The dev artifact
loads `libwayfolk_mcp.so` once and serves JSON HTTP at
`http://127.0.0.1:25596/mcp`. `WAYFOLK_DEV_MCP_PORT` overrides the port; update
`.codex/config.toml` to match. The production jar contains no MCP library and
opens no MCP listener, even when dev environment variables are set.

The listener runs inside the JVM. Native and Lua reload do not reload it.
The MCP library uses libc allocation (`useMalloc`): retained event buffers
outlive journal threads and must not refer to an exited thread's Nim allocator.
Changing its JNI bindings, Java code or MCPort requires a closed-client jar
update. There is no companion process, SSE endpoint or Codex daemon.
Native compilation, packaging and tests use `build/native/companion`. They
leave the continuing server's manifest in `build/reload-v1` alone. Run
`nix develop -c ./gradlew publishNative` to explicitly publish a tested
local build to that watched manifest, then verify the active generation.
World-dependent requests carry `worldId` and `generation` from `status`.
Refresh after stale-runtime errors. A timed-out dispatched mutation has an
uncertain outcome: inspect it before choosing whether to retry.

An existing active Codex session can use this loop:

1. Read `goal.md`, `AGENTS.md` and `status`. Resume the durable consumer cursor
   from the returned work progress. Keep paused work paused.
2. Call `wait_for_events` with that cursor. The default wait is 25 seconds;
   the maximum is 45 seconds. Save the returned cursor. A cursor gap requires
   fresh status/inspection before making decisions.
3. Treat ordinary conversation as conversation. Player corrections, actual
   unsupported requests and significant failures are development evidence.
   Coalesce repeated reports of the same issue. Inspect focused world facts
   and the reply's `trace` using `read_chat_trace` before changing behavior.
4. `claim_work` with a stable session owner and issue. Renew the five-minute
   lease while working. Only one writer can deploy or run mutations at once.
5. Implement the scoped fix. Use `deploy_lua` with all four files as one bundle,
   or publish a native build through the existing immutable manifest. Observe
   `reload_status`; rejection keeps the previous runtime. Never overwrite the
   running jar.
6. `replay_message` can submit the recorded original human-chat event after
   a capability or interpretation fix. Verify the requested result in the
   world and that normal upkeep resumes, then `finish_work` with evidence and
   the consumer cursor. Reload success alone is not completion.

The server does not start an agent or wake a paused session. Poll only as part
of existing authorized work. Bot inference uses Switchyard's `local`
route through openai_leap; explicit overrides follow the
[model configuration](model-routing-and-traces.md).
`/wayfolk dev status`, `pause` and `resume` control development work and
mutations; bot gameplay continues. Routine task progress and diagnostics stay
in logs/status, never in player chat.

The project MCP configuration is read when a Codex session starts in this
repository. An already-running session can call `scripts/wf mcp status` or
`scripts/wf mcp wait_for_events '{"cursor":0,"timeout_seconds":25}'`. This
bounded command uses the same MCP tools and needs no companion worker.

Lua deployment retains source generations beside the usual `wayfolk/lua`
directory link. A single atomic link replacement publishes all four files;
the previous target remains available for rollback. An interrupted initial
directory migration has a durable recovery record.

The gitignored `<gameDir>/wayfolk/dev-mcp/` directory holds the durable event
journal and consumer/work progress. Event payloads contain copied JSON and
trace references, not Minecraft objects or native function pointers.
