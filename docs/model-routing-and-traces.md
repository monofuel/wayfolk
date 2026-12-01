# Azem, MLE Switchyard and Minecraft agent traces

Wayfolk can provide low-stakes tasks with observable outcomes: harvest wheat,
deliver a tool, navigate around a fence or build a road without damaging the
farm. These make useful agent traces because we can compare what a model was
asked, what it observed, what it chose and what actually happened.

The default configuration sends Lightning chat and planning through
Switchyard's fixed `local` route, keeping inference on Azem while collecting
data through Switchyard's dashboard, retained metrics and call archive.
Kev's System One decisions stay directly on Azem through an independent endpoint.
Automatic local/cloud escalation is not enabled.

## Default bot configuration

These are the defaults when native workers start, including after native reload:

```sh
export WAYFOLK_LLM_BASE_URL=https://switchyard.mle.monofuel.dev/v1
export WAYFOLK_LLM_MODEL=local
export WAYFOLK_DECIDE_MODEL=local
export WAYFOLK_LLM_API_KEY=unused
export WAYFOLK_SYSTEMONE_BASE_URL=http://10.11.2.22:1234/v1
export WAYFOLK_SYSTEMONE_API_KEY=none
export WAYFOLK_ROAD_MODEL=kev-4b
export WAYFOLK_CHAT_ROUTE_MODEL=kev-4b
```

No launch variables are required for this profile. Switchyard accepts the SDK's
default placeholder key as well. Existing explicit endpoint/model variables
still override these defaults. For a custom direct endpoint, the default
chat/planning model is the raw Lightning ID; Switchyard defaults to `local`.
The System One endpoint never inherits `WAYFOLK_LLM_BASE_URL`.

Casual chat and typed choice decisions request reasoning `none`; tool exchanges
leave effort unspecified unless explicitly configured. `WAYFOLK_DECIDE_REASONING`
overrides choice reasoning; `WAYFOLK_INTENT_REASONING` overrides it for human
action decisions only. Action decisions also return typed item IDs and counts
for `craft_items` through the same structured output; System One is not used
for that payload. Switchyard's route policy can
override these requests. Routed calls default to 32,768 generated
tokens, including reasoning. `WAYFOLK_LLM_MAX_OUTPUT_TOKENS` overrides that
allowance; it is separate from the model's input context capacity.
The complete routed chat exchange shares a 120-second deadline, configurable
with `WAYFOLK_LLM_TIMEOUT_SECONDS`. Direct model requests retain their
30-second default. Requests stay off the game tick and participate in bounded
reload. Chat classification has an independent worker, so it does not queue behind
background planning in Wayfolk. The shared backend can still serialize requests;
long background reasoning can delay foreground chat there. A sole available base
chore needs no model selection; multi-option planning uses the configured wait.

The 2026-10-16 live stall reproduced this backend contention: a two-choice
background request with unspecified effort generated 9,732 reasoning tokens
over 206 seconds. It continued after Wayfolk's 120-second client timeout;
requests with reasoning `none` queued behind it. Azem reported a 1,048,576-token
loaded context and one parallel slot. After restoring `none` for typed choices
and letting the old request finish, replaying the player's wheat question used
`inspect_storage` and delivered the verified count of 48 in about five seconds.
Tool-using chat retained provider-default reasoning. Independent client workers
do not provide backend preemption or guarantee cancellation after a timeout.
Azem's cron watchdog was subsequently found passing `--parallel 1` for both
Nemotrons in `~/.config/lms-reaper.json`. Both entries and running instances
were changed to four slots, preserving their 1,048,576-token context setting
and every other reported load setting. Kev already used four slots.
Every chat round retains `x-mle-request-id` and the served-model header when
returned, alongside the exact request, response and tool results in its Markdown
dump. Session/task headers and automatic outcome feedback are not implemented.

## Direct Azem access

All bot inference uses `openai_leap`. Azem's LM Studio base URL is
`http://10.11.2.22:1234/v1`.

| Purpose | Model and API |
| --- | --- |
| Conversation and factual tool use | `nvidia/nemotron-3.5-lightning-30b-a3b@q8_0`, Responses |
| Physical request selection and homestead planning | Lightning, Chat Completions with structured output |
| Road-surface choices and the small conversation/status/task menu | `kev-4b`, System One at `/v1/systemone` |

Kev is a decision model, not a chat model. Keep Lightning on the larger
physical-action menu; Kev has not passed that menu's checks.

To bypass Switchyard for a direct comparison, set this profile on the game process:

```sh
export WAYFOLK_LLM_BASE_URL=http://10.11.2.22:1234/v1
export WAYFOLK_LLM_MODEL=nvidia/nemotron-3.5-lightning-30b-a3b@q8_0
export WAYFOLK_LLM_API_KEY=none
export WAYFOLK_SYSTEMONE_BASE_URL=http://10.11.2.22:1234/v1
export WAYFOLK_SYSTEMONE_API_KEY=none
export WAYFOLK_DECIDE_MODEL=nvidia/nemotron-3.5-lightning-30b-a3b@q8_0
export WAYFOLK_ROAD_MODEL=kev-4b
export WAYFOLK_CHAT_ROUTE_MODEL=kev-4b
```

These settings are read when the native workers start. Model work stays off
the game tick and participates in the existing bounded shutdown/reload protocol.
The complete chat exchange defaults to a 30-second deadline, configured by
`WAYFOLK_LLM_TIMEOUT_SECONDS`. Direct access is the useful baseline for latency,
reproducible model comparisons and local-only trace collection.

## MLE Switchyard access

The MLE app hosts NVIDIA's upstream Switchyard server in a rootless container
on solution-nine. The model backends are Azem and OpenRouter. It also provides
a [dashboard](https://switchyard.mle.monofuel.dev/) with retained metrics,
model and call views, and archive health. The live
[client guide](https://switchyard.mle.monofuel.dev/llms.txt) documents the API.

| Client setting | Value |
| --- | --- |
| OpenAI-compatible base URL | `https://switchyard.mle.monofuel.dev/v1` |
| Authentication | No client API key on the trusted VLAN; use `unused` if required |
| Conversation header | `x-switchyard-session-id`, stable for one conversation |
| Task correlation header | `x-switchyard-intake-task`, identifying the Wayfolk task |
| Supported inference interfaces | Responses, Chat Completions, streaming and function tools |

The model field selects a route:

| Route | Behavior |
| --- | --- |
| `local` | Azem Lightning only; honors requested reasoning effort |
| `cloud` | `deepseek/deepseek-v4-flash-0731` through OpenRouter, pinned to DeepInfra |
| `auto-kev` | Kev judges each user turn; stage signals select local or cloud for continuations |
| `auto-lightning` | Lightning judges each user turn; stage signals select local or cloud for continuations |

`auto-kev` is MLE's documented general-purpose default; Wayfolk explicitly uses
`local`. The `auto-kev` judge uses Kev's System One API
internally; the client still makes ordinary chat or Responses requests using
the route name. It does not make `kev-4b` a Switchyard chat model or establish
a public `/systemone` endpoint for Wayfolk's decision calls.

Wayfolk's `openai_leap` Responses requests target that base URL with
`model="local"` and explicit message/tool history. The pinned SDK has no custom
request-header option, so session/task correlation headers remain future work;
the default integration correlates chat rounds using response request IDs.

Keep the full conversation and tool history on the client when models may
switch. Responses continuation IDs return to their original backend and rely
on process-local state that disappears on a Switchyard restart. A session ID
retains routing state; it does not replace conversation history. Tool
continuations do not rerun the user-turn judge. If classification fails,
Switchyard retains the session's prior tier or uses local for a new session.
The fixed `local` and `cloud` routes return provider failures without crossing
to the other provider.

MLE owns upstream model names, thresholds, provider settings and deployment.
This description follows its live `llms.txt`, read on 2026-10-16. Consult that
guide before an experiment; the repository's
[Switchyard documentation](../../../Monolab/monolab-engine/docs/switchyard.md)
and [configuration](../../../Monolab/monolab-engine/apps/switchyard/config.lua)
provide implementation details. A route appearing in `/v1/models` establishes
configuration, not current backend availability or a loaded model.

## First experiment: local Lightning through Switchyard

Use `local`, not an automatic route, for the first data collection experiment.
It selects the existing Azem Lightning model and returns provider failures
without falling back to cloud. Routing through Switchyard adds observability
without requiring escalation as a reason to use it. The route honors explicit
reasoning settings; omitted effort uses the provider default. Keep choice
decisions and casual chat at `none` while tool exchanges retain reasoning.

Start with bounded survival tasks: observe storage, harvest and replant wheat,
deliver a supplied iron pickaxe, navigate around a fence, or maintain a short
road section. Minecraft is low-stakes but still requires tool use, planning,
state tracking, recovery and distinguishing an observation from an assumption.
Player corrections and failed attempts are useful evidence too.

Give each episode a task ID, keep its conversation session ID stable and
retain the response header `x-mle-request-id` for every inference call. When
present, `x-model-router-selected-model` identifies the selected backend.
Keep those IDs alongside Wayfolk's job IDs, tool calls, world checks and local
Markdown dumps so a dashboard call can be traced to an actual game outcome.
Any Kev calls that remain direct to Azem are outside Switchyard's capture;
record their provenance separately instead of claiming full episode coverage.

The first milestone is a small, inspectable collection of successful, failed
and interrupted local-only episodes, joined to independent world checks.
There is no need to decide on an escalation policy to collect this baseline.

## Dashboard metrics and retained traces

Switchyard exposes JSON APIs as well as its human dashboard:

| Endpoint | Use |
| --- | --- |
| `GET /observability/v1/metrics?range=86400&route=local&role=client` | Logical local-route requests over the last day |
| `GET /observability/v1/calls?range=86400&route=local&role=client&limit=50` | Recorded calls and their request IDs |
| `GET /observability/v1/calls/REQUEST_ID` | Call details, payload events and routing spans |
| `GET /observability/v1/calls?parentId=REQUEST_ID&range=86400` | Correlated child calls, when linked |
| `GET /observability/v1/sessions/SESSION_ID?range=86400` | Calls associated with a conversation |
| `GET /observability/v1/status` | Capture, spool, upload and archive health |

Use `role=client` to count logical API requests, `worker` for provider attempts
and `classifier` for routing-judge attempts. Do not add them together as user
requests. Useful measures include error/cancellation rate, latency and time
to first token, token usage, tool failures, recovery attempts and independently
verified task success. Latency percentiles are histogram estimates. Syntax
validation coverage is not proof of valid behavior or full schema validation.

Honor `historyComplete` and usage/cost coverage fields: missing data is unknown,
not zero or free. Page call lists with `next` as `after`, keeping the same
filters and a fixed time window; detail events use `nextEvent` as `afterEvent`.
The dashboard previews are bounded, while the JSON API pages recorded payloads.
Preserve chunk ordering when reconstructing a streamed response. Missing spans
or unlinked judge calls do not establish a routing decision or parent call.

Check current capture errors, `captureLosses`, pending captures, upload progress
and storage health before describing a run as complete. `uploadFailures` is a
cumulative historical counter and does not alone establish a current outage.
The service durably spools captures for its `switchyard-archive` object bucket;
this complements Wayfolk's local records rather than replacing world evidence.

## Reporting tool and task outcomes

Switchyard cannot infer that wheat was replanted or a pickaxe reached the right
chest from an HTTP 200 or a well-formed tool call. A future Wayfolk integration
should report observed outcomes through `POST /observability/v1/feedback`:

```json
{
  "eventId": "wayfolk-episode001-task-outcome",
  "type": "task-outcome",
  "outcome": "success",
  "requestId": "REQUEST_ID_FROM_RESPONSE_HEADER",
  "sessionId": "wayfolk-world001-wayfarer-conversation001",
  "taskId": "wayfolk-episode001",
  "verified": true
}
```

Report `tool-result`, `tool-recovery` and `task-outcome` separately. Set
`verified=true` on a task outcome only after an independent world check;
preserve failure, cancellation and unknown outcomes accurately. Prefer the
originating request ID for model attribution and include tool-call IDs where
applicable. An episode can contain several calls; do not mark each call as a
separate completed task or credit an earlier failed plan for a later repair.

Use stable unique event IDs of 16–128 ASCII letters, digits, underscores or
dashes. Repeating an ID with the same content is idempotent; changed content
returns 409. A 200 acknowledges durable queuing, and metrics update
asynchronously. Keep feedback delivery off the game tick and retain pending
feedback independently of job completion. Reporting to the dashboard must not
stall gameplay or trigger a repeat of an already completed world action.

## Remaining integration work

Both [chat](../native/folks.nim) and [decisions](../native/decide.nim) use
`WAYFOLK_LLM_BASE_URL` for Lightning. Direct System One decisions have their own
endpoint, `WAYFOLK_SYSTEMONE_BASE_URL`, preserving Kev access on Azem. Keep that
separation when changing routes; Switchyard route IDs and raw model IDs differ.

Use `openai_leap` for every inference call, including routed requests. Carry
a stable session ID for each bot conversation or planning episode, without
mixing unrelated jobs. Preserve complete message/tool history across a route
change and record the requested route and actual served model when available.
Mark unknown backend identity explicitly. Verify HTTPS trust using the intended
certificate configuration; do not disable certificate verification.

Recheck structured decisions and tool-call compatibility through the actual
route before enabling it. Switchyard's upstream deadlines are much longer
than Wayfolk's default chat budget: keep the overall exchange bounded and
confirm that reload can still quiesce busy workers. Start with an explicit
route in a controlled experiment rather than silently introducing cloud use.

## When escalation might help

There is no requirement to escalate every conversation. Possible experiments:

- Start local for familiar chores and ordinary conversation. Escalate a bounded
  planning exchange after repeated, observed failures despite fresh observations.
- Compare local and routed planning on a saved starting world, such as choosing
  a two-wide road around protected crops or resolving a multi-step crafting request.
- Ask a stronger model to critique a failed plan using its actual tool results,
  then require the revised plan to pass the same world checks.

A stronger model cannot supply a missing physical skill, repair KV, make an
unavailable tool succeed or turn a timeout into proof of execution. Record
those failures accurately. If an action's outcome is uncertain, inspect the
world or its receipt before retrying. Treat a capability gap as implementation
work through the existing [development workflow](dev-mcp.md).

Evaluate escalation by verified completion rate, failures, latency, cost and
human interruptions. A route that sounds more confident has not passed a task.

## Traces we can collect

The existing `openai_leap` Markdown dumps in `<gameDir>/wayfolk/chat-dumps/`
contain exact chat requests, raw responses, tool rounds and delivered text.
`WAYFOLK_CHAT_DUMP_DIR` overrides the directory. Dev MCP adds structured events,
inspection and references to chat dumps. These are useful debugging records;
a joined, replayable episode dataset is still future work.

For an episode, retain or link:

- The original human request or autonomous goal, episode/conversation/job IDs,
  world identity, starting checkpoint, Minecraft/mod versions, native build and
  Lua bundle IDs, and relevant dirty-source hashes.
- The exact context supplied to each model, tool definitions, arguments and
  results, decisions, executed actions, timestamps and game ticks. Keep provider
  reasoning only when actually returned; do not invent hidden reasoning.
- Requested model/route, actual backend when known, session ID, reasoning
  settings, latency, reported token usage and any escalation boundary.
- Errors, timeouts, retries, interruptions, human corrections and any coding
  worker intervention. Distinguish a model's decision from a later harness fix.
- Independent outcome checks: delivered inventory and destination, harvested
  and replanted crops, walked road lanes, preserved buildings and exact material
  changes where relevant. Save failed and partial attempts as well as successes.

Avoid recording every tick or attaching the entire base to every prompt. Keep
focused observations and meaningful action/checkpoint changes. For comparisons,
use copies of a saved world and the same observation/tool interface. Shared
survival play is low-stakes, but player builds and supplies still matter; use
throwaway worlds for destructive or uncertain experiments.

## Debugging, evaluation and future dataset use

Keep raw traces gitignored, with credentials and unrelated personal information
excluded from exports. Preserve raw failures and provenance separately from
curated examples. Local-only, cloud-assisted and human/coding-agent-assisted
episodes need distinct labels; an automatic route can produce a mixed episode.
Hosting an open model remotely does not by itself establish dataset eligibility.
Switchyard redacts configured credentials, but prompts and outputs can still
contain sensitive content. Captured and archived does not mean approved for
training or sharing; review exports and retain provenance at those boundaries.

Trace collection does not require training a model inside Wayfolk. The mod's
scope remains the game harness, skills, observations, recovery and evaluation.
If traces later feed a dataset, use the separate cleanroom workflow: retain
task/context and corrections, regenerate candidate responses with local/open
models, sanitize, score against observable outcomes and review before export.
Keep proprietary coding-agent/model output out of training targets. Treat
cloud-assisted and mixed histories as requiring that separate review, including
cloud text appearing in later local-model context.

A useful first experiment is a small collection of verified Minecraft episodes
through Switchyard's fixed local Lightning route, with both successes and
failures. Use its dashboard and call archive alongside Wayfolk's world checks
to establish a baseline before deciding whether escalation improves anything.
