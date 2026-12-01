# Model configuration

Wayfolk uses **`local-max` through Switchyard** for conversation, factual
questions, request interpretation, homestead planning, road choices and chat
routing. This is a route alias: Switchyard selects its current backend.
`auto-kev` is deprecated and is not a default anywhere in Wayfolk.
Slow reasoning is acceptable during testing; preserve its debug traces rather
than changing models or reasoning settings solely to shorten the wait.

Models and endpoints are configured on the Minecraft/server process. The
repository defaults use the author's infrastructure; another installation
needs access to those services or explicit configuration for its own backend.
Wayfolk does not load models or change shared serving profiles.

## Defaults and overrides

| Setting | Default |
| --- | --- |
| `WAYFOLK_LLM_BASE_URL` | `https://switchyard.mle.monofuel.dev/v1` |
| `WAYFOLK_LLM_MODEL` | `local-max` on Switchyard |
| `WAYFOLK_DECIDE_MODEL` | `local-max` on Switchyard |
| `WAYFOLK_ROAD_MODEL` | Inherits the decision model |
| `WAYFOLK_CHAT_ROUTE_MODEL` | Inherits the decision model |
| `WAYFOLK_LLM_API_KEY` | Placeholder; set your service's key if required |

For the standard profile:

```sh
export WAYFOLK_LLM_BASE_URL=https://switchyard.mle.monofuel.dev/v1
export WAYFOLK_LLM_MODEL=local-max
export WAYFOLK_DECIDE_MODEL=local-max
```

Remove old `WAYFOLK_ROAD_MODEL` / `WAYFOLK_CHAT_ROUTE_MODEL` overrides to let
those paths inherit the decision model, or explicitly set both to `local-max`.
Setting only the conversation model does not override separately configured
decision/road/routing models. Existing explicit choices remain authoritative.

For a custom endpoint, set the base URL and model IDs it supports. The existing
direct-endpoint fallback model ID is Lightning; do not assume that ID is
available on an arbitrary server. Conversations use the Responses API;
structured decisions use Chat Completions. Both go through `openai_leap`.

## Budgets and reasoning

Switchyard aliases, including `local-max`, retain the existing 32,768-token
output allowance and 120-second request timeout. These allowances are separate
from the backend's input context and loaded profile. Direct requests retain
the existing 30-second default.

`WAYFOLK_LLM_MAX_OUTPUT_TOKENS` and `WAYFOLK_LLM_TIMEOUT_SECONDS` explicitly
override those allowances. Casual replies and typed choices retain their
existing reasoning settings. `WAYFOLK_DECIDE_REASONING` and
`WAYFOLK_INTENT_REASONING` control decision reasoning; factual tool exchanges
leave reasoning unspecified by default. The router may apply its own policy.

## Legacy System One support

An explicit `kev-4b` decision-model override still uses `/v1/systemone`, with
`WAYFOLK_SYSTEMONE_BASE_URL` and `WAYFOLK_SYSTEMONE_API_KEY` providing its
independent endpoint and credentials. This is compatibility support, not the
default route, and changing the chat endpoint does not redirect System One.
No automatic fallback to Kev, cloud services or another endpoint is added.

## Applying configuration and inspecting replies

Settings are read when native workers start. A supported compatible native
reload recreates those workers; process environment changes require the usual
server startup workflow. Follow [the development workflow](dev-mcp.md) and
preserve current human use, voice sessions and accepted work.

Chat traces live in `<gameDir>/wayfolk/chat-dumps/` unless
`WAYFOLK_CHAT_DUMP_DIR` overrides it. They include requests, responses and
returned router identifiers when available. These are private captures: keep
them out of Git. A requested route alias alone does not prove which physical
model served a particular reply.
